import Foundation

/// Outcome returned by a scheduled task executor closure (typically wired to `LocalAgentLoopRunner`).
public struct ScheduledTaskExecutionResult: Equatable, Sendable {
    public let succeeded: Bool
    public let summary: String
    public let errorMessage: String?

    public init(succeeded: Bool, summary: String, errorMessage: String? = nil) {
        self.succeeded = succeeded
        self.summary = summary
        self.errorMessage = errorMessage
    }
}

/// Closure executing one `ScheduledTask` (e.g. via `LocalAgentLoopRunner` with `AgentTurnLimit.untilDone`).
public typealias ScheduledTaskExecutor = @Sendable (ScheduledTask) async throws -> ScheduledTaskExecutionResult

/// Actor coordinating periodic evaluation, overlap protection, run history persistence,
/// and manual `Run Now` triggers for local `ScheduledTask` automations while MaiaChat is open.
public actor ScheduledTaskScheduler {
    public static let defaultPollIntervalSeconds: TimeInterval = 15

    private let store: ScheduledTaskStore
    private let pollIntervalSeconds: TimeInterval
    private let calendar: Calendar
    private let clock: @Sendable () -> Date
    private let safetyGuard: ComputerUseSafetyGuard
    private var executor: ScheduledTaskExecutor
    private var onTasksUpdated: (@Sendable ([ScheduledTask]) -> Void)?

    private var tasks: [ScheduledTask]
    private var activeTaskIDs: Set<UUID> = []
    private var pollTask: Task<Void, Never>?

    public init(
        store: ScheduledTaskStore = ScheduledTaskStore(),
        pollIntervalSeconds: TimeInterval = ScheduledTaskScheduler.defaultPollIntervalSeconds,
        calendar: Calendar = .current,
        clock: @escaping @Sendable () -> Date = { Date() },
        safetyGuard: ComputerUseSafetyGuard = .shared,
        onTasksUpdated: (@Sendable ([ScheduledTask]) -> Void)? = nil,
        executor: @escaping ScheduledTaskExecutor
    ) {
        self.store = store
        self.pollIntervalSeconds = max(1, pollIntervalSeconds)
        self.calendar = calendar
        self.clock = clock
        self.safetyGuard = safetyGuard
        self.onTasksUpdated = onTasksUpdated
        self.executor = executor

        // Recover any tasks that were left in `.running` across an unexpected app exit.
        let loaded = store.load()
        let now = clock()
        self.tasks = loaded.map { task in
            var copy = task
            if copy.lastStatus == .running {
                copy.lastStatus = .idle
            }
            if copy.isEnabled && copy.nextRunAt == nil {
                copy.nextRunAt = copy.schedule.nextFireDate(after: now, calendar: calendar)
            }
            return copy
        }
    }

    public func setOnTasksUpdated(_ handler: (@Sendable ([ScheduledTask]) -> Void)?) {
        self.onTasksUpdated = handler
    }

    public func setExecutor(_ executor: @escaping ScheduledTaskExecutor) {
        self.executor = executor
    }

    public func allTasks() -> [ScheduledTask] {
        tasks
    }

    public func isTaskRunning(_ id: UUID) -> Bool {
        activeTaskIDs.contains(id)
    }

    /// Starts the background polling loop (15s default) while MaiaChat is open.
    public func start() {
        guard pollTask == nil else { return }
        let intervalNanos = UInt64(pollIntervalSeconds * 1_000_000_000)
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: intervalNanos)
                if Task.isCancelled { break }
                guard let self else { break }
                _ = await self.tick()
            }
        }
    }

    public func stop() {
        pollTask?.cancel()
        pollTask = nil
    }

    /// Adds a new task or updates an existing task by `id`, persisting immediately.
    @discardableResult
    public func upsert(_ task: ScheduledTask) -> [ScheduledTask] {
        var normalized = task
        let now = clock()
        if normalized.isEnabled {
            if normalized.nextRunAt == nil {
                normalized.nextRunAt = normalized.schedule.nextFireDate(after: now, calendar: calendar)
            }
        } else {
            normalized.nextRunAt = nil
        }

        if let index = tasks.firstIndex(where: { $0.id == normalized.id }) {
            let existing = tasks[index]
            if existing.schedule != normalized.schedule && normalized.isEnabled {
                normalized.nextRunAt = normalized.schedule.nextFireDate(after: now, calendar: calendar)
            }
            tasks[index] = normalized
        } else {
            tasks.insert(normalized, at: 0)
        }
        persistAndNotify()
        return tasks
    }

    @discardableResult
    public func delete(id: UUID) -> [ScheduledTask] {
        tasks.removeAll { $0.id == id }
        activeTaskIDs.remove(id)
        persistAndNotify()
        return tasks
    }

    @discardableResult
    public func setEnabled(id: UUID, isEnabled: Bool) -> [ScheduledTask] {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else {
            return tasks
        }
        tasks[index].isEnabled = isEnabled
        if isEnabled {
            tasks[index].nextRunAt = tasks[index].schedule.nextFireDate(after: clock(), calendar: calendar)
        } else {
            tasks[index].nextRunAt = nil
        }
        persistAndNotify()
        return tasks
    }

    /// Evaluates all enabled tasks due at or before `now` and runs them sequentially
    /// without ever overlapping two runs of the same task.
    @discardableResult
    public func tick(now overrideNow: Date? = nil) async -> [UUID] {
        let evaluationTime = overrideNow ?? clock()
        let dueIDs: [UUID] = tasks.compactMap { task in
            guard task.isEnabled else { return nil }
            guard !activeTaskIDs.contains(task.id) else { return nil }
            let dueAt = task.nextRunAt ?? task.createdAt
            return dueAt <= evaluationTime ? task.id : nil
        }

        var executedIDs: [UUID] = []
        for id in dueIDs {
            if await executeTask(id: id, triggeredAt: evaluationTime) != nil {
                executedIDs.append(id)
            }
        }
        return executedIDs
    }

    /// Immediately runs the specified task if it exists and is not already executing.
    @discardableResult
    public func runNow(taskID: UUID) async -> ScheduledTaskRunRecord? {
        await executeTask(id: taskID, triggeredAt: clock())
    }

    private func executeTask(id: UUID, triggeredAt: Date) async -> ScheduledTaskRunRecord? {
        guard !activeTaskIDs.contains(id) else {
            return nil
        }
        guard let startIndex = tasks.firstIndex(where: { $0.id == id }) else {
            return nil
        }

        activeTaskIDs.insert(id)
        defer { activeTaskIDs.remove(id) }

        tasks[startIndex].lastStatus = .running
        let snapshot = tasks[startIndex]
        persistAndNotify()

        let startedAt = triggeredAt
        let record: ScheduledTaskRunRecord

        if snapshot.allowComputerControl && safetyGuard.isPanicked {
            let reason = safetyGuard.panicReason ?? "Panic-Stop is active"
            let finishedAt = max(startedAt, clock())
            record = ScheduledTaskRunRecord(
                startedAt: startedAt,
                finishedAt: finishedAt,
                status: .failed,
                summary: "Blocked by ComputerUseSafetyGuard Panic-Stop",
                errorMessage: "Panic-Stop active: \(reason). Reset Panic-Stop before running Computer Control automations.",
                usedComputerControl: true
            )
        } else {
            do {
                let result = try await executor(snapshot)
                let finishedAt = max(startedAt, clock())
                let trimmedSummary = result.summary.trimmingCharacters(in: .whitespacesAndNewlines)
                record = ScheduledTaskRunRecord(
                    startedAt: startedAt,
                    finishedAt: finishedAt,
                    status: result.succeeded ? .succeeded : .failed,
                    summary: trimmedSummary.isEmpty ? (result.succeeded ? "Completed" : "Failed") : trimmedSummary,
                    errorMessage: result.errorMessage,
                    usedComputerControl: snapshot.allowComputerControl
                )
            } catch {
                let finishedAt = max(startedAt, clock())
                record = ScheduledTaskRunRecord(
                    startedAt: startedAt,
                    finishedAt: finishedAt,
                    status: .failed,
                    summary: "Execution failed",
                    errorMessage: error.localizedDescription,
                    usedComputerControl: snapshot.allowComputerControl
                )
            }
        }

        if let endIndex = tasks.firstIndex(where: { $0.id == id }) {
            tasks[endIndex].recordRun(record)
            if tasks[endIndex].isEnabled {
                tasks[endIndex].nextRunAt = tasks[endIndex].schedule.nextFireDate(
                    after: record.finishedAt,
                    calendar: calendar
                )
            } else {
                tasks[endIndex].nextRunAt = nil
            }
            persistAndNotify()
        }

        return record
    }

    private func persistAndNotify() {
        try? store.save(tasks)
        let copy = tasks
        onTasksUpdated?(copy)
    }
}

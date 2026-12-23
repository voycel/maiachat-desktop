import Foundation

/// Recurrence cadence for a locally scheduled MaiaChat automation.
public enum TaskSchedule: Codable, Hashable, Sendable {
    case everyMinutes(Int)
    case everyHours(Int)
    case daily(hour: Int, minute: Int)

    /// Computes the next fire timestamp strictly after `referenceDate`.
    public func nextFireDate(after referenceDate: Date, calendar: Calendar = .current) -> Date {
        switch self {
        case .everyMinutes(let rawMinutes):
            let minutes = max(1, rawMinutes)
            return referenceDate.addingTimeInterval(TimeInterval(minutes * 60))

        case .everyHours(let rawHours):
            let hours = max(1, rawHours)
            return referenceDate.addingTimeInterval(TimeInterval(hours * 3600))

        case .daily(let rawHour, let rawMinute):
            let hour = min(23, max(0, rawHour))
            let minute = min(59, max(0, rawMinute))
            var components = calendar.dateComponents([.year, .month, .day], from: referenceDate)
            components.hour = hour
            components.minute = minute
            components.second = 0
            components.nanosecond = 0

            if let todayCandidate = calendar.date(from: components), todayCandidate > referenceDate {
                return todayCandidate
            }
            if let todayBase = calendar.date(from: components),
               let tomorrow = calendar.date(byAdding: .day, value: 1, to: todayBase)
            {
                return tomorrow
            }
            return referenceDate.addingTimeInterval(24 * 3600)
        }
    }

    /// Concise human-readable schedule summary for Studio rows and run cards.
    public var displayLabel: String {
        switch self {
        case .everyMinutes(let rawMinutes):
            let m = max(1, rawMinutes)
            return m == 1 ? "Every 1 minute" : "Every \(m) minutes"
        case .everyHours(let rawHours):
            let h = max(1, rawHours)
            return h == 1 ? "Every 1 hour" : "Every \(h) hours"
        case .daily(let rawHour, let rawMinute):
            let h = min(23, max(0, rawHour))
            let m = min(59, max(0, rawMinute))
            return String(format: "Daily at %02d:%02d", h, m)
        }
    }
}

/// Execution state for a scheduled task or individual run record.
public enum ScheduledTaskRunStatus: String, Codable, Hashable, Sendable {
    case idle
    case running
    case succeeded
    case failed

    public var displayLabel: String {
        switch self {
        case .idle: "Idle"
        case .running: "Running"
        case .succeeded: "Succeeded"
        case .failed: "Failed"
        }
    }
}

/// Persisted outcome record for a single execution of a `ScheduledTask`.
public struct ScheduledTaskRunRecord: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public let startedAt: Date
    public let finishedAt: Date
    public let status: ScheduledTaskRunStatus
    public let summary: String
    public let errorMessage: String?
    public let usedComputerControl: Bool

    public var durationSeconds: TimeInterval {
        max(0, finishedAt.timeIntervalSince(startedAt))
    }

    public init(
        id: UUID = UUID(),
        startedAt: Date,
        finishedAt: Date,
        status: ScheduledTaskRunStatus,
        summary: String,
        errorMessage: String? = nil,
        usedComputerControl: Bool = false
    ) {
        self.id = id
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.status = status
        self.summary = summary
        self.errorMessage = errorMessage
        self.usedComputerControl = usedComputerControl
    }
}

/// A recurring automation prompt executed locally by MaiaChat while the app is open.
public struct ScheduledTask: Identifiable, Codable, Hashable, Sendable {
    public static let maxRunHistoryCount = 10

    public let id: UUID
    public var name: String
    public var prompt: String
    public var workspacePath: String
    public var schedule: TaskSchedule
    public var isEnabled: Bool
    public var allowComputerControl: Bool
    public let createdAt: Date
    public var lastRunAt: Date?
    public var nextRunAt: Date?
    public var lastStatus: ScheduledTaskRunStatus
    public var lastSummary: String?
    public var runHistory: [ScheduledTaskRunRecord]

    public init(
        id: UUID = UUID(),
        name: String,
        prompt: String,
        workspacePath: String,
        schedule: TaskSchedule,
        isEnabled: Bool = true,
        allowComputerControl: Bool = false,
        createdAt: Date = Date(),
        lastRunAt: Date? = nil,
        nextRunAt: Date? = nil,
        lastStatus: ScheduledTaskRunStatus = .idle,
        lastSummary: String? = nil,
        runHistory: [ScheduledTaskRunRecord] = []
    ) {
        self.id = id
        self.name = name
        self.prompt = prompt
        self.workspacePath = workspacePath
        self.schedule = schedule
        self.isEnabled = isEnabled
        self.allowComputerControl = allowComputerControl
        self.createdAt = createdAt
        self.lastRunAt = lastRunAt
        self.nextRunAt = nextRunAt ?? (isEnabled ? schedule.nextFireDate(after: createdAt) : nil)
        self.lastStatus = lastStatus
        self.lastSummary = lastSummary
        self.runHistory = Array(runHistory.prefix(Self.maxRunHistoryCount))
    }

    /// Appends a newest-first run record and enforces the 10-run history cap.
    public mutating func recordRun(_ record: ScheduledTaskRunRecord) {
        lastRunAt = record.finishedAt
        lastStatus = record.status
        lastSummary = record.summary
        var updated = [record] + runHistory
        if updated.count > Self.maxRunHistoryCount {
            updated = Array(updated.prefix(Self.maxRunHistoryCount))
        }
        runHistory = updated
    }

    /// One-click disabled-by-default starter template for testing scheduled browser checks.
    public static func ebayGPUDealTemplate(workspacePath: String, now: Date = Date()) -> ScheduledTask {
        ScheduledTask(
            name: "eBay GPU Deal Check",
            prompt: "Open Chrome or Safari, go to ebay.co.uk, search for \"NVIDIA RTX 4060 Ti 16GB\" graphics card using computer_list_apps, computer_focus_app, computer_mouse, and computer_keyboard, and report the top 3 Buy It Now prices with a short summary.",
            workspacePath: workspacePath,
            schedule: .everyHours(2),
            isEnabled: false,
            allowComputerControl: true,
            createdAt: now,
            nextRunAt: nil,
            lastStatus: .idle,
            lastSummary: nil,
            runHistory: []
        )
    }
}

/// JSON file store persisting scheduled tasks under `~/Library/Application Support/MaiaChat/scheduled-tasks.json`.
public struct ScheduledTaskStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? Self.defaultFileURL()
    }

    public static func defaultFileURL(fileManager: FileManager = .default) -> URL {
        let baseDir = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appending(path: "Library/Application Support", directoryHint: .isDirectory)
        return baseDir
            .appending(path: "MaiaChat", directoryHint: .isDirectory)
            .appending(path: "scheduled-tasks.json", directoryHint: .notDirectory)
    }

    public func load() -> [ScheduledTask] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return []
        }
        do {
            let data = try Data(contentsOf: fileURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode([ScheduledTask].self, from: data)
        } catch {
            return []
        }
    }

    public func save(_ tasks: [ScheduledTask]) throws {
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(tasks)
        try data.write(to: fileURL, options: [.atomic])
    }
}

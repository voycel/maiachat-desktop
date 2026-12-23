import Foundation

/// One disjoint work slice assigned by the Orchestrator to a parallel Swarm worker.
public struct SwarmWorkerSlice: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let role: String
    public let ownedFiles: [String]
    public let instructions: String

    public init(
        id: String,
        role: String,
        ownedFiles: [String],
        instructions: String
    ) {
        self.id = id
        self.role = role
        self.ownedFiles = ownedFiles
        self.instructions = instructions
    }
}

/// Structured parallel execution plan produced by the Orchestrator in Step 1 of Swarm mode.
public struct SwarmPlan: Codable, Hashable, Sendable {
    public let summary: String
    public let slices: [SwarmWorkerSlice]
    public let verificationCommand: String?

    public init(
        summary: String,
        slices: [SwarmWorkerSlice],
        verificationCommand: String? = nil
    ) {
        self.summary = summary
        self.slices = slices
        self.verificationCommand = verificationCommand
    }
}

/// Execution lifecycle status for a single parallel Swarm worker.
public enum SwarmWorkerStatus: String, Codable, Hashable, Sendable {
    case queued
    case running
    case completed
    case failed
}

/// Live observable snapshot of one Swarm worker displayed on the Swarm Board and recorded in metrics.
public struct SwarmWorkerState: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let role: String
    public let modelLabel: String
    public let isLocal: Bool
    public let ownedFiles: [String]
    public var status: SwarmWorkerStatus
    public var turns: Int
    public var promptTokens: Int
    public var outputTokens: Int
    public var decodeTPS: Double?
    public var currentAction: String
    public var filesWritten: [String]
    public var summary: String
    public var error: String?
    public var logEntries: [String]

    public init(
        id: String,
        role: String,
        modelLabel: String,
        isLocal: Bool,
        ownedFiles: [String],
        status: SwarmWorkerStatus = .queued,
        turns: Int = 0,
        promptTokens: Int = 0,
        outputTokens: Int = 0,
        decodeTPS: Double? = nil,
        currentAction: String = "Queued",
        filesWritten: [String] = [],
        summary: String = "",
        error: String? = nil,
        logEntries: [String] = []
    ) {
        self.id = id
        self.role = role
        self.modelLabel = modelLabel
        self.isLocal = isLocal
        self.ownedFiles = ownedFiles
        self.status = status
        self.turns = turns
        self.promptTokens = promptTokens
        self.outputTokens = outputTokens
        self.decodeTPS = decodeTPS
        self.currentAction = currentAction
        self.filesWritten = filesWritten
        self.summary = summary
        self.error = error
        self.logEntries = logEntries
    }
}

/// Resolved endpoint specification for a Swarm worker (supports any local engine OR cloud API).
public struct SwarmWorkerEndpointSpec: Hashable, Sendable {
    public let endpoint: LocalEndpointConfig
    public let label: String
    public let isLocal: Bool

    public init(endpoint: LocalEndpointConfig, label: String, isLocal: Bool) {
        self.endpoint = endpoint
        self.label = label
        self.isLocal = isLocal
    }
}

/// Complete configuration for a native Local/Cloud multi-agent Swarm run.
public struct SwarmConfiguration: Sendable {
    public let workspaceURL: URL
    public let orchestrator: LocalEndpointConfig
    public let orchestratorLabel: String
    public let defaultWorker: SwarmWorkerEndpointSpec
    public let perWorkerOverrides: [Int: SwarmWorkerEndpointSpec]
    public let workerCount: Int
    public let workerTurnLimit: AgentTurnLimit
    public let maxWorkerIterations: Int
    public let maxReviewRounds: Int
    public let verificationCommand: String?
    public let approvalPolicy: AgentApprovalPolicy
    public let autoApproveReadOnlyTools: Bool
    public let localThinkingEffort: LocalThinkingEffort
    public let activeContextLimitTokens: Int?
    public let enforceFileOwnership: Bool
    /// When true, monitors local worker decode speed & prompt context and dynamically steps active
    /// concurrency down (`4 → 2 → 1`) when KV-cache bandwidth saturation occurs, then scales back up.
    public let adaptiveConcurrency: Bool
    /// Optional snapshot of ready Media Studio models injected into planner & worker system prompts.
    public let mediaStudioCapabilities: MediaStudioCapabilitySummary?

    public init(
        workspaceURL: URL,
        orchestrator: LocalEndpointConfig,
        orchestratorLabel: String,
        defaultWorker: SwarmWorkerEndpointSpec,
        perWorkerOverrides: [Int: SwarmWorkerEndpointSpec] = [:],
        workerCount: Int = 3,
        workerTurnLimit: AgentTurnLimit? = nil,
        maxWorkerIterations: Int? = nil,
        maxReviewRounds: Int = 3,
        verificationCommand: String? = nil,
        approvalPolicy: AgentApprovalPolicy = .autoWorkspace,
        autoApproveReadOnlyTools: Bool = true,
        localThinkingEffort: LocalThinkingEffort = .auto,
        activeContextLimitTokens: Int? = nil,
        enforceFileOwnership: Bool = true,
        adaptiveConcurrency: Bool = true,
        mediaStudioCapabilities: MediaStudioCapabilitySummary? = nil
    ) {
        self.workspaceURL = workspaceURL
        self.orchestrator = orchestrator
        self.orchestratorLabel = orchestratorLabel
        self.defaultWorker = defaultWorker
        self.perWorkerOverrides = perWorkerOverrides
        self.workerCount = min(4, max(2, workerCount))
        if let workerTurnLimit {
            self.workerTurnLimit = workerTurnLimit
        } else if let maxWorkerIterations {
            self.workerTurnLimit = AgentTurnLimit(maxTurns: maxWorkerIterations)
        } else {
            self.workerTurnLimit = .untilDone
        }
        self.maxWorkerIterations = self.workerTurnLimit.effectiveLimit()
        self.maxReviewRounds = min(6, max(1, maxReviewRounds))
        self.verificationCommand = verificationCommand
        self.approvalPolicy = approvalPolicy
        self.autoApproveReadOnlyTools = autoApproveReadOnlyTools
        self.localThinkingEffort = localThinkingEffort
        self.activeContextLimitTokens = activeContextLimitTokens
        self.enforceFileOwnership = enforceFileOwnership
        self.adaptiveConcurrency = adaptiveConcurrency
        self.mediaStudioCapabilities = mediaStudioCapabilities
    }

    public func endpointSpec(forWorkerIndex index: Int) -> SwarmWorkerEndpointSpec {
        perWorkerOverrides[index] ?? defaultWorker
    }
}

/// Streaming events emitted during a multi-agent Swarm run.
public enum SwarmEvent: Sendable {
    case phaseChanged(role: String, summary: String)
    case planReady(SwarmPlan, [SwarmWorkerState])
    case orchestratorTurnCompleted(LocalChatMessage)
    case workerStarted(workerID: String, modelLabel: String)
    case workerToolCall(workerID: String, toolName: String, summary: String, isError: Bool)
    case workerFileWritten(workerID: String, path: String, action: String, modelLabel: String)
    case workerTurnStats(
        workerID: String,
        turns: Int,
        promptTokens: Int,
        outputTokens: Int,
        decodeTPS: Double?,
        telemetry: LocalStreamTelemetry?
    )
    case workerCompleted(workerID: String, state: SwarmWorkerState)
    case workerFailed(workerID: String, error: String, state: SwarmWorkerState)
    case concurrencyLimitChanged(activeLimit: Int, maxWorkers: Int, reason: String)
    case workerWaitStateChanged(workerID: String, waiting: Bool, activeLimit: Int, maxWorkers: Int)
    case verificationStarted(command: String)
    case verificationCompleted(command: String, exitCode: Int, output: String)
    case reviewCompleted(round: Int, approved: Bool, notes: String, affectedWorkerIDs: [String])
    case completed(summary: String, workers: [SwarmWorkerState])
    case failed(String)
}

/// Adaptive concurrency governor for local multi-agent Swarms.
/// Starts at full parallelism (`maxWorkers`) for fast low-context throughput, detects KV-cache memory
/// bandwidth saturation (`promptTokens` + decode `tok/s` collapse), steps active local turns down
/// (`4 → 2 → 1`) to preserve single-worker peak speed and prevent unified-memory thrashing, and steps
/// back up if low-context speed recovers.
public actor SwarmConcurrencyGovernor {
    public struct Adjustment: Equatable, Sendable {
        public let previousLimit: Int
        public let newLimit: Int
        public let reason: String
    }

    public let maxWorkers: Int
    public let enabled: Bool
    public private(set) var activeLimit: Int
    public private(set) var inFlight: Int = 0
    public private(set) var baselineTPS: Double = 0

    private var consecutiveFastLowContextTurns: Int = 0
    private var waiters: [(id: UUID, continuation: CheckedContinuation<Int, Never>)] = []

    public init(maxWorkers: Int, enabled: Bool = true) {
        self.maxWorkers = max(1, maxWorkers)
        self.enabled = enabled
        self.activeLimit = max(1, maxWorkers)
    }

    /// Acquires a concurrency slot, suspending if `inFlight >= activeLimit`.
    /// Returns the number of concurrent turns in flight once acquired, or `0` if cancelled.
    public func acquire(
        onWaitingChanged: (@Sendable (_ waiting: Bool, _ activeLimit: Int) -> Void)? = nil
    ) async -> Int {
        if Task.isCancelled { return 0 }
        if !enabled {
            inFlight += 1
            return inFlight
        }
        if inFlight < activeLimit {
            inFlight += 1
            return inFlight
        }
        let waiterID = UUID()
        onWaitingChanged?(true, activeLimit)
        let acquiredActiveCount = await withTaskCancellationHandler {
            await withCheckedContinuation { (cont: CheckedContinuation<Int, Never>) in
                if Task.isCancelled {
                    cont.resume(returning: 0)
                } else if inFlight < activeLimit {
                    inFlight += 1
                    cont.resume(returning: inFlight)
                } else {
                    waiters.append((id: waiterID, continuation: cont))
                }
            }
        } onCancel: {
            Task { await self.cancelWaiter(id: waiterID) }
        }
        onWaitingChanged?(false, activeLimit)
        return acquiredActiveCount
    }

    /// Releases a previously acquired slot, evaluates live turn telemetry, and wakes queued workers.
    public func release(
        promptTokens: Int,
        decodeTPS: Double?,
        activeDuringTurn: Int
    ) -> Adjustment? {
        if inFlight > 0 {
            inFlight -= 1
        }
        let adjustment = evaluateTelemetry(
            promptTokens: promptTokens,
            decodeTPS: decodeTPS,
            activeDuringTurn: activeDuringTurn
        )
        wakeEligibleWaiters()
        return adjustment
    }

    /// Pure telemetry evaluation (exposed for deterministic unit tests as well as live turns).
    public func evaluateTelemetry(
        promptTokens: Int,
        decodeTPS: Double?,
        activeDuringTurn: Int
    ) -> Adjustment? {
        guard enabled, maxWorkers > 1, let tps = decodeTPS, tps > 0 else { return nil }

        // Establish baseline decode speed from early / low-context turns.
        if baselineTPS == 0 || (promptTokens > 0 && promptTokens < 16_000 && tps > baselineTPS) {
            baselineTPS = max(baselineTPS, tps)
        }

        let ctxK = max(1, promptTokens / 1000)

        // 1. Step DOWN when concurrent KV-cache reads saturate memory bandwidth.
        // Fast hybrid/MoE models (e.g. 80-360 tok/s) never hit these low-speed thresholds.
        if activeLimit > 1, activeDuringTurn >= 2 {
            let severeCollapse = (tps < 20.0 && promptTokens >= 14_000)
                || (promptTokens >= 36_000 && tps < 28.0 && (baselineTPS <= 0 || tps < baselineTPS * 0.62))
            if severeCollapse {
                let old = activeLimit
                activeLimit = 1
                consecutiveFastLowContextTurns = 0
                return Adjustment(
                    previousLimit: old,
                    newLimit: 1,
                    reason: "Adaptive \(old)→1: decode dropped to \(Int(tps.rounded())) tok/s at \(ctxK)K ctx — switching to single-worker peak speed"
                )
            }

            let moderatePressure = promptTokens >= 18_000
                && (tps < 28.0 || (baselineTPS >= 35.0 && tps < baselineTPS * 0.50))
            if moderatePressure {
                let old = activeLimit
                let next = max(1, old / 2)
                if next < old {
                    activeLimit = next
                    consecutiveFastLowContextTurns = 0
                    return Adjustment(
                        previousLimit: old,
                        newLimit: next,
                        reason: "Adaptive \(old)→\(next): KV bandwidth pressure (\(Int(tps.rounded())) tok/s at \(ctxK)K ctx)"
                    )
                }
            }
        }

        // 2. Step UP when low-context speed cleanly recovers across consecutive turns.
        if activeLimit < maxWorkers, promptTokens > 0, promptTokens < 16_000 {
            let recoveryFloor = max(45.0, baselineTPS * 0.72)
            if tps >= recoveryFloor {
                consecutiveFastLowContextTurns += 1
                if consecutiveFastLowContextTurns >= 2 {
                    let old = activeLimit
                    let next = min(maxWorkers, old * 2)
                    activeLimit = next
                    consecutiveFastLowContextTurns = 0
                    return Adjustment(
                        previousLimit: old,
                        newLimit: next,
                        reason: "Adaptive \(old)→\(next): speed recovered (\(Int(tps.rounded())) tok/s at \(ctxK)K ctx)"
                    )
                }
            } else {
                consecutiveFastLowContextTurns = 0
            }
        } else {
            consecutiveFastLowContextTurns = 0
        }

        return nil
    }

    private func cancelWaiter(id: UUID) {
        if let idx = waiters.firstIndex(where: { $0.id == id }) {
            let entry = waiters.remove(at: idx)
            entry.continuation.resume(returning: 0)
        }
    }

    private func wakeEligibleWaiters() {
        while inFlight < activeLimit, !waiters.isEmpty {
            let next = waiters.removeFirst()
            inFlight += 1
            next.continuation.resume(returning: inFlight)
        }
    }
}

/// Native macOS Local & Cloud Multi-Agent Swarm Runner:
/// - Step 1: Orchestrator decomposes work into `2..workerCount` non-overlapping `owned_files` slices.
/// - Step 2: Disjoint `allowedWritePaths` guardrail prevents parallel workers from colliding on disk.
/// - Step 3: Launches all workers concurrently via Swift `withTaskGroup` (homogeneous local or mixed local+cloud).
/// - Step 4: Runs unified verification + Orchestrator review, re-dispatching only affected workers on `REVISE`.
public actor StudioSwarmRunner {
    private let client: LocalDirectClient

    public init(client: LocalDirectClient = LocalDirectClient()) {
        self.client = client
    }

    public func run(
        prompt: String,
        history: [LocalChatMessage],
        configuration: SwarmConfiguration,
        approveTool: (@Sendable (AgentToolApprovalRequest) async -> Bool)? = nil,
        mediaToolHandler: MediaStudioToolHandler? = nil
    ) -> AsyncStream<SwarmEvent> {
        let localClient = self.client
        return AsyncStream { continuation in
            let task = Task {
                await Self.executeSwarm(
                    prompt: prompt,
                    history: history,
                    configuration: configuration,
                    client: localClient,
                    approveTool: approveTool,
                    mediaToolHandler: mediaToolHandler,
                    continuation: continuation
                )
                continuation.finish()
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    // MARK: - Swarm Pipeline Execution

    private static func executeSwarm(
        prompt: String,
        history: [LocalChatMessage],
        configuration: SwarmConfiguration,
        client: LocalDirectClient,
        approveTool: (@Sendable (AgentToolApprovalRequest) async -> Bool)?,
        mediaToolHandler: MediaStudioToolHandler? = nil,
        continuation: AsyncStream<SwarmEvent>.Continuation
    ) async {
        // Step 1: Orchestrator Decomposition (read-only)
        continuation.yield(.phaseChanged(
            role: "Orchestrator",
            summary: "Decomposing task into up to \(configuration.workerCount) disjoint parallel slices"
        ))

        let workspaceInventory = await buildWorkspaceFileListing(at: configuration.workspaceURL)
        let planSystemPrompt = """
        You are the Orchestrator for a parallel multi-agent Swarm in MaiaChat.
        Workspace root: \(configuration.workspaceURL.path)

        Your ONLY job right now is to decompose the user's request into \(configuration.workerCount) (or fewer if the task is small) strictly non-overlapping worker slices that can execute IN PARALLEL without editing the same files.

        Rules:
        - Inspect ONLY if strictly necessary (<= 2 read turns); prefer the workspace inventory already provided.
        - Every slice MUST have disjoint `owned_files` (no two slices may share a file or overlapping directory!).
        - Use workspace-relative paths ONLY (never paths outside the workspace).
        - Put an explicit Shared Interface Contract inside `summary` AND repeat the exact shared filenames, global namespace / exports, function signatures, DOM element IDs, and CSS class names inside every slice's `instructions` so all parallel workers integrate cleanly on Round 1 with zero mismatches.
        - Output a single JSON object wrapped in ```json ... ``` with this exact schema:
        ```json
        {
          "summary": "Brief 1-2 sentence architecture overview",
          "verification_command": "optional shell command to verify all slices together, or null",
          "slices": [
            {
              "id": "worker-1",
              "role": "Short role name (e.g. Backend API)",
              "owned_files": ["backend/app.py", "backend/models.py"],
              "instructions": "Concrete implementation brief with exact interfaces/contracts."
            }
          ]
        }
        ```
        """

        let planPrompt = """
        USER REQUEST:
        \(prompt)

        CURRENT WORKSPACE FILES:
        \(workspaceInventory)

        Produce the JSON SwarmPlan splitting this work across up to \(configuration.workerCount) disjoint parallel workers.
        """

        let orchRunner = LocalAgentLoopRunner(client: client)
        let planConfig = AgentLoopConfiguration(
            mode: .plan,
            workspaceURL: configuration.workspaceURL,
            routing: HybridRoutingConfig(primaryLocal: configuration.orchestrator, executionMode: .single),
            maxIterations: 4,
            verificationCommand: nil,
            autoApproveReadOnlyTools: true,
            approvalPolicy: .fullAccess,
            systemPrompt: planSystemPrompt,
            temperature: 0.2,
            localThinkingEffort: .auto,
            mediaStudioCapabilities: configuration.mediaStudioCapabilities
        )

        var planRawText = ""
        var planFailedError: String?
        let planStream = await orchRunner.run(
            prompt: planPrompt,
            history: history.suffix(6).map { $0 },
            configuration: planConfig,
            mediaToolHandler: mediaToolHandler
        )
        for await event in planStream {
            if Task.isCancelled { return }
            switch event {
            case .assistantTurnCompleted(var msg):
                msg.authorLabel = "Orchestrator · \(configuration.orchestratorLabel)"
                continuation.yield(.orchestratorTurnCompleted(msg))
            case .completed(let text, _, _, _):
                planRawText = text
            case .failed(let err):
                planFailedError = err
            default:
                break
            }
        }

        if let planFailedError, planRawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            continuation.yield(.failed("Orchestrator decomposition failed: \(planFailedError)"))
            return
        }

        let plan = parseSwarmPlan(
            from: planRawText,
            maxWorkers: configuration.workerCount,
            fallbackPrompt: prompt
        )

        var workerStates: [SwarmWorkerState] = plan.slices.enumerated().map { idx, slice in
            let spec = configuration.endpointSpec(forWorkerIndex: idx)
            return SwarmWorkerState(
                id: slice.id,
                role: slice.role,
                modelLabel: spec.label,
                isLocal: spec.isLocal,
                ownedFiles: slice.ownedFiles,
                status: .queued,
                currentAction: "Queued"
            )
        }

        continuation.yield(.planReady(plan, workerStates))

        // Step 2 & 3 + Step 4 Review Loop
        var slicesToRun = plan.slices
        var revisionFeedbackByWorker: [String: String] = [:]
        var finalSummary = plan.summary
        let governor = SwarmConcurrencyGovernor(
            maxWorkers: max(1, plan.slices.count),
            enabled: configuration.adaptiveConcurrency
        )

        for round in 1...configuration.maxReviewRounds {
            if Task.isCancelled { return }

            let activeIDs = slicesToRun.map(\.id).joined(separator: ", ")
            continuation.yield(.phaseChanged(
                role: "Swarm",
                summary: round == 1
                    ? "Running \(slicesToRun.count) parallel workers (\(activeIDs))"
                    : "Revision round \(round): re-dispatching \(activeIDs)"
            ))

            let sliceIndexByID = Dictionary(uniqueKeysWithValues: plan.slices.enumerated().map { ($1.id, $0) })

            let roundResults: [SwarmWorkerState] = await withTaskGroup(of: SwarmWorkerState.self) { group in
                for slice in slicesToRun {
                    let slotIdx = sliceIndexByID[slice.id] ?? 0
                    let spec = configuration.endpointSpec(forWorkerIndex: slotIdx)
                    let revisionNotes = revisionFeedbackByWorker[slice.id]
                    let existingState = workerStates.first(where: { $0.id == slice.id })

                    group.addTask {
                        await Self.executeSingleWorker(
                            slice: slice,
                            plan: plan,
                            userPrompt: prompt,
                            revisionNotes: revisionNotes,
                            priorState: existingState,
                            workerSpec: spec,
                            configuration: configuration,
                            client: client,
                            governor: spec.isLocal ? governor : nil,
                            approveTool: approveTool,
                            mediaToolHandler: mediaToolHandler,
                            continuation: continuation
                        )
                    }
                }

                var collected: [SwarmWorkerState] = []
                for await result in group {
                    collected.append(result)
                }
                return collected
            }

            // Merge updated worker states preserving canonical slice order.
            for updated in roundResults {
                if let idx = workerStates.firstIndex(where: { $0.id == updated.id }) {
                    workerStates[idx] = updated
                }
            }

            // Step 4a: Unified Verification Command
            let verifyCmd = [configuration.verificationCommand, plan.verificationCommand]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first(where: { !$0.isEmpty })

            var verificationReport = "No verification command configured."
            var verificationPassed = true
            if let verifyCmd {
                continuation.yield(.phaseChanged(role: "Verification", summary: "Running \(verifyCmd)"))
                continuation.yield(.verificationStarted(command: verifyCmd))
                let (exitCode, output) = await LocalAgentLoopRunner.runShellCommand(
                    verifyCmd,
                    in: configuration.workspaceURL
                )
                verificationPassed = (exitCode == 0)
                let clipped = String(output.prefix(8_000))
                continuation.yield(.verificationCompleted(command: verifyCmd, exitCode: Int(exitCode), output: clipped))
                verificationReport = "Command: `\(verifyCmd)`\nExit code: \(exitCode)\nOutput:\n\(clipped)"
            }

            // Step 4b: Orchestrator Review over Combined Diff + Worker Summaries
            continuation.yield(.phaseChanged(
                role: "Orchestrator",
                summary: "Reviewing combined Swarm output (round \(round)/\(configuration.maxReviewRounds))"
            ))

            let manager = WorkspaceManager()
            let rawDiff = (try? await manager.gitDiff(at: configuration.workspaceURL, staged: false, path: nil)) ?? ""
            let diffExcerpt: String
            if !rawDiff.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                diffExcerpt = String(rawDiff.prefix(28_000))
            } else {
                // Fresh non-git workspace or untracked new files: assemble a clean digest of written files
                // so the Orchestrator can review actual code immediately without wasting read turns.
                let writtenPaths = Array(NSOrderedSet(array: workerStates.flatMap(\.filesWritten))) as? [String] ?? []
                let fallbackPaths = writtenPaths.isEmpty ? plan.slices.flatMap(\.ownedFiles) : writtenPaths
                diffExcerpt = Self.buildWrittenFilesDigest(at: configuration.workspaceURL, relativePaths: fallbackPaths, maxChars: 28_000)
            }

            let workerDigest = workerStates.map { w -> String in
                let filesText = w.filesWritten.isEmpty ? "none" : w.filesWritten.joined(separator: ", ")
                let statusStr = w.error.map { "FAILED: \($0)" } ?? w.status.rawValue.uppercased()
                let briefSummary = w.summary.trimmingCharacters(in: .whitespacesAndNewlines)
                return "- \(w.id) (\(w.role) · \(w.modelLabel)) [\(statusStr)] owned=[\(w.ownedFiles.joined(separator: ", "))] written=[\(filesText)] summary=\(String(briefSummary.prefix(400)))"
            }.joined(separator: "\n")

            let reviewSystemPrompt = """
            You are the Orchestrator reviewing the combined output of a parallel multi-agent Swarm.
            Inspect the worker summaries, verification result, and combined git diff.
            Respond starting with EITHER:
            - `APPROVED:` followed by a crisp summary of the completed work, OR
            - `REVISE:` followed by the exact `worker-N` IDs that need fixes and specific actionable corrections for each.
            Do NOT modify files yourself.
            """

            let reviewPrompt = """
            ORIGINAL USER REQUEST:
            \(prompt)

            SWARM WORKERS:
            \(workerDigest)

            UNIFIED VERIFICATION:
            \(verificationReport)

            COMBINED GIT DIFF:
            \(diffExcerpt)

            Return `APPROVED: ...` if everything is complete and verified, or `REVISE: ...` naming the exact affected worker IDs (e.g. `worker-1`) and concrete fixes.
            """

            let reviewConfig = AgentLoopConfiguration(
                mode: .plan,
                workspaceURL: configuration.workspaceURL,
                routing: HybridRoutingConfig(primaryLocal: configuration.orchestrator, executionMode: .single),
                maxIterations: 3,
                verificationCommand: nil,
                autoApproveReadOnlyTools: true,
                approvalPolicy: .fullAccess,
                systemPrompt: reviewSystemPrompt,
                temperature: 0.1,
                localThinkingEffort: .auto
            )

            var reviewText = ""
            let reviewStream = await orchRunner.run(
                prompt: reviewPrompt,
                history: [],
                configuration: reviewConfig
            )
            for await event in reviewStream {
                if Task.isCancelled { return }
                switch event {
                case .assistantTurnCompleted(var msg):
                    msg.authorLabel = "Orchestrator · \(configuration.orchestratorLabel)"
                    continuation.yield(.orchestratorTurnCompleted(msg))
                case .completed(let text, _, _, _):
                    reviewText = text
                case .failed(let err):
                    reviewText = verificationPassed
                        ? "APPROVED: Swarm completed all slices (Orchestrator review unavailable: \(err))."
                        : "REVISE: Verification failed and review errored (\(err))."
                default:
                    break
                }
            }

            let verdict = LocalAgentLoopRunner.parseOrchestratorReviewVerdict(reviewText)
            switch verdict {
            case .approved(let notes):
                continuation.yield(.reviewCompleted(round: round, approved: true, notes: notes, affectedWorkerIDs: []))
                finalSummary = notes.isEmpty ? reviewText : notes
                continuation.yield(.completed(summary: finalSummary, workers: workerStates))
                return

            case .revise(let notes):
                let affectedIDs = parseAffectedWorkerIDs(from: notes, slices: plan.slices)
                continuation.yield(.reviewCompleted(round: round, approved: false, notes: notes, affectedWorkerIDs: affectedIDs))
                finalSummary = notes

                if round >= configuration.maxReviewRounds {
                    continuation.yield(.completed(summary: finalSummary, workers: workerStates))
                    return
                }

                let targetIDs = Set(affectedIDs)
                slicesToRun = plan.slices.filter { targetIDs.contains($0.id) }
                if slicesToRun.isEmpty {
                    slicesToRun = plan.slices
                }
                revisionFeedbackByWorker = [:]
                for s in slicesToRun {
                    revisionFeedbackByWorker[s.id] = notes
                }
            }
        }

        continuation.yield(.completed(summary: finalSummary, workers: workerStates))
    }

    // MARK: - Single Worker Execution

    private static func executeSingleWorker(
        slice: SwarmWorkerSlice,
        plan: SwarmPlan,
        userPrompt: String,
        revisionNotes: String?,
        priorState: SwarmWorkerState?,
        workerSpec: SwarmWorkerEndpointSpec,
        configuration: SwarmConfiguration,
        client: LocalDirectClient,
        governor: SwarmConcurrencyGovernor? = nil,
        approveTool: (@Sendable (AgentToolApprovalRequest) async -> Bool)?,
        mediaToolHandler: MediaStudioToolHandler? = nil,
        continuation: AsyncStream<SwarmEvent>.Continuation
    ) async -> SwarmWorkerState {
        var state = priorState ?? SwarmWorkerState(
            id: slice.id,
            role: slice.role,
            modelLabel: workerSpec.label,
            isLocal: workerSpec.isLocal,
            ownedFiles: slice.ownedFiles
        )
        state.status = .running
        state.error = nil
        state.currentAction = revisionNotes == nil ? "Starting slice…" : "Applying review fixes…"
        state.logEntries.append(revisionNotes == nil
            ? "Started \(slice.role) on \(workerSpec.label)"
            : "Revision pass started on \(workerSpec.label)")

        continuation.yield(.workerStarted(workerID: slice.id, modelLabel: workerSpec.label))

        let ownedList = slice.ownedFiles.isEmpty
            ? "(any workspace file)"
            : slice.ownedFiles.joined(separator: ", ")

        let otherSlicesSummary = plan.slices
            .filter { $0.id != slice.id }
            .map { "- \($0.id) (\($0.role)): owns [\($0.ownedFiles.joined(separator: ", "))]" }
            .joined(separator: "\n")

        let workerSystemPrompt = """
        You are Swarm worker `\(slice.id)` (\(slice.role)) working in parallel inside workspace: \(configuration.workspaceURL.path).
        CRITICAL RULES:
        - You may READ any file in the workspace (`read_file`, `list_files`, `search_files`, `git_diff`).
        - You MUST ONLY create or edit your owned files: [\(ownedList)]. Writes outside your owned files are blocked by the Swarm guardrail.
        - Other workers running concurrently handle:
        \(otherSlicesSummary.isEmpty ? "(none)" : otherSlicesSummary)
        - Finish reading within 2-3 turns, write your owned files cleanly with `write_file`/`edit_file`, keep `<think>` reasoning concise, and finish with a crisp summary of what you wrote.
        """

        var workerPromptParts: [String] = [
            "OVERALL PROJECT GOAL:\n\(userPrompt)",
            "PLAN SUMMARY:\n\(plan.summary)",
            "YOUR SLICE (\(slice.id) · \(slice.role)):\nOwned files: \(ownedList)\n\nInstructions:\n\(slice.instructions)",
        ]
        if let revisionNotes, !revisionNotes.isEmpty {
            workerPromptParts.append("ORCHESTRATOR REVISION FEEDBACK (fix these issues in your owned files):\n\(revisionNotes)")
        }

        let allowedPaths: Set<String>? = (configuration.enforceFileOwnership && !slice.ownedFiles.isEmpty)
            ? Set(slice.ownedFiles)
            : nil

        let workerConfig = AgentLoopConfiguration(
            mode: .agent,
            workspaceURL: configuration.workspaceURL,
            routing: HybridRoutingConfig(primaryLocal: workerSpec.endpoint, executionMode: .single),
            turnLimit: configuration.workerTurnLimit,
            verificationCommand: nil,
            autoApproveReadOnlyTools: configuration.autoApproveReadOnlyTools,
            approvalPolicy: configuration.approvalPolicy,
            systemPrompt: workerSystemPrompt,
            temperature: 0.2,
            localThinkingEffort: configuration.localThinkingEffort,
            activeContextLimitTokens: configuration.activeContextLimitTokens,
            allowedWritePaths: allowedPaths,
            mediaStudioCapabilities: configuration.mediaStudioCapabilities
        )

        let runner = LocalAgentLoopRunner(client: client)
        let workerApproval: LocalAgentLoopRunner.ApprovalHandler = approveTool ?? { _ in true }
        let workerID = slice.id
        let maxWorkersCount = max(1, plan.slices.count)
        let turnGate: SwarmTurnGate? = governor.map { gov in
            SwarmTurnGate(
                acquire: {
                    await gov.acquire { waiting, activeLimit in
                        continuation.yield(.workerWaitStateChanged(
                            workerID: workerID,
                            waiting: waiting,
                            activeLimit: activeLimit,
                            maxWorkers: maxWorkersCount
                        ))
                    }
                },
                release: { promptTokens, decodeTPS, activeDuringTurn in
                    if let adj = await gov.release(
                        promptTokens: promptTokens,
                        decodeTPS: decodeTPS,
                        activeDuringTurn: activeDuringTurn
                    ) {
                        continuation.yield(.concurrencyLimitChanged(
                            activeLimit: adj.newLimit,
                            maxWorkers: maxWorkersCount,
                            reason: adj.reason
                        ))
                    }
                }
            )
        }
        let stream = await runner.run(
            prompt: workerPromptParts.joined(separator: "\n\n"),
            history: [],
            configuration: workerConfig,
            approveTool: workerApproval,
            turnGate: turnGate,
            mediaToolHandler: mediaToolHandler
        )

        var pendingCallsByID: [String: LocalToolCall] = [:]

        for await event in stream {
            if Task.isCancelled {
                state.status = .failed
                state.error = "Cancelled"
                state.currentAction = "Cancelled"
                continuation.yield(.workerFailed(workerID: slice.id, error: "Cancelled", state: state))
                return state
            }

            switch event {
            case .iterationStarted(let iter, _, _):
                state.currentAction = "Step \(iter)…"

            case .runNotice(let notice):
                state.currentAction = notice
                state.logEntries.append("• \(notice)")

            case .paused(_, let summary, let iters):
                state.currentAction = "Paused at step \(iters)"
                state.logEntries.append("Paused: \(String(summary.prefix(160)))")

            case .stream(.telemetry(let telemetry)):
                if let tps = telemetry.decodeTokensPerSecond, tps > 0 {
                    state.decodeTPS = tps
                }
                continuation.yield(.workerTurnStats(
                    workerID: slice.id,
                    turns: state.turns,
                    promptTokens: state.promptTokens,
                    outputTokens: state.outputTokens,
                    decodeTPS: state.decodeTPS,
                    telemetry: nil
                ))

            case .toolRequested(let call):
                pendingCallsByID[call.id] = call
                let targetSummary = toolCallCompactSummary(call)
                state.currentAction = targetSummary
                state.logEntries.append("→ \(targetSummary)")
                continuation.yield(.workerToolCall(
                    workerID: slice.id,
                    toolName: call.name,
                    summary: targetSummary,
                    isError: false
                ))

            case .toolCompleted(let id, let name, let output, let isError):
                let call = pendingCallsByID.removeValue(forKey: id)
                if isError {
                    let shortErr = String(output.prefix(160))
                    state.logEntries.append("✕ \(name): \(shortErr)")
                    continuation.yield(.workerToolCall(
                        workerID: slice.id,
                        toolName: name,
                        summary: shortErr,
                        isError: true
                    ))
                } else if (name == "write_file" || name == "edit_file"
                           || name == "generate_image" || name == "generate_video"),
                          let call,
                          let rawPath = call.decodedArguments()["path"] as? String {
                    let path = StudioRunMetrics.normalizeAttributedPath(
                        rawPath,
                        workspacePath: configuration.workspaceURL.path
                    )
                    if !path.isEmpty {
                        if !state.filesWritten.contains(path) {
                            state.filesWritten.append(path)
                        }
                        state.logEntries.append("✓ \(name) \(path)")
                        continuation.yield(.workerFileWritten(
                            workerID: slice.id,
                            path: path,
                            action: name,
                            modelLabel: workerSpec.label
                        ))
                    }
                }

            case .assistantTurnCompleted(let msg):
                state.turns += 1
                if let telemetry = msg.telemetry {
                    state.promptTokens += telemetry.promptTokens
                    state.outputTokens += telemetry.completionTokens
                    if let tps = telemetry.decodeTokensPerSecond, tps > 0 {
                        state.decodeTPS = tps
                    }
                    continuation.yield(.workerTurnStats(
                        workerID: slice.id,
                        turns: state.turns,
                        promptTokens: state.promptTokens,
                        outputTokens: state.outputTokens,
                        decodeTPS: state.decodeTPS,
                        telemetry: telemetry
                    ))
                }

            case .completed(let finalText, _, _, _):
                state.summary = finalText.trimmingCharacters(in: .whitespacesAndNewlines)
                state.status = .completed
                state.currentAction = state.filesWritten.isEmpty
                    ? "Completed"
                    : "Done · \(state.filesWritten.count) \(state.filesWritten.count == 1 ? "file" : "files")"
                state.logEntries.append("Completed (\(state.turns) turns)")
                continuation.yield(.workerCompleted(workerID: slice.id, state: state))
                return state

            case .failed(let message):
                state.status = .failed
                state.error = message
                state.currentAction = "Failed"
                state.logEntries.append("Failed: \(message)")
                continuation.yield(.workerFailed(workerID: slice.id, error: message, state: state))
                return state

            default:
                break
            }
        }

        if state.status == .running {
            state.status = .completed
            state.currentAction = "Completed"
            continuation.yield(.workerCompleted(workerID: slice.id, state: state))
        }
        return state
    }

    // MARK: - Plan Parsing, Disjoint Ownership Normalization & Targeted Revision Matching

    /// Parses an Orchestrator JSON response into a validated `SwarmPlan` with strictly disjoint `ownedFiles`.
    /// Falls back gracefully to a single worker slice when JSON is absent or unparseable.
    public static func parseSwarmPlan(
        from rawText: String,
        maxWorkers: Int = 3,
        fallbackPrompt: String
    ) -> SwarmPlan {
        let clampedMax = min(4, max(1, maxWorkers))
        if let jsonString = extractJSONObject(from: rawText),
           let data = jsonString.data(using: .utf8),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let summary = (root["summary"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let verifyCmd = ((root["verification_command"] as? String) ?? (root["verificationCommand"] as? String))?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let rawSlices = (root["slices"] as? [[String: Any]]) ?? (root["workers"] as? [[String: Any]]) ?? []

            var claimedPaths: [String] = []
            var builtSlices: [SwarmWorkerSlice] = []

            for (idx, item) in rawSlices.prefix(clampedMax).enumerated() {
                let rawID = (item["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let sliceID = (rawID?.isEmpty == false) ? rawID! : "worker-\(idx + 1)"
                let role = ((item["role"] as? String) ?? (item["title"] as? String) ?? "Worker \(idx + 1)")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let instructions = ((item["instructions"] as? String) ?? (item["brief"] as? String) ?? fallbackPrompt)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let rawOwned = (item["owned_files"] as? [String])
                    ?? (item["ownedFiles"] as? [String])
                    ?? []

                var disjointOwned: [String] = []
                for path in rawOwned {
                    let norm = normalizeRelativePath(path)
                    guard !norm.isEmpty, !norm.hasPrefix(".."), !norm.hasPrefix("/") else { continue }
                    let overlapsExisting = claimedPaths.contains { existing in
                        existing == norm
                            || norm.hasPrefix(existing + "/")
                            || existing.hasPrefix(norm + "/")
                    }
                    if !overlapsExisting {
                        claimedPaths.append(norm)
                        disjointOwned.append(norm)
                    }
                }

                builtSlices.append(SwarmWorkerSlice(
                    id: sliceID,
                    role: role.isEmpty ? "Worker \(idx + 1)" : role,
                    ownedFiles: disjointOwned,
                    instructions: instructions.isEmpty ? fallbackPrompt : instructions
                ))
            }

            if !builtSlices.isEmpty {
                return SwarmPlan(
                    summary: (summary?.isEmpty == false) ? summary! : "Parallel Swarm execution plan",
                    slices: builtSlices,
                    verificationCommand: (verifyCmd?.isEmpty == false) ? verifyCmd : nil
                )
            }
        }

        // Graceful fallback: 1 worker handles the entire task cleanly when decomposition isn't appropriate.
        return SwarmPlan(
            summary: "Single-slice Swarm fallback",
            slices: [
                SwarmWorkerSlice(
                    id: "worker-1",
                    role: "Full Implementation",
                    ownedFiles: [],
                    instructions: fallbackPrompt
                ),
            ],
            verificationCommand: nil
        )
    }

    /// Identifies which Swarm worker IDs are implicated by Orchestrator `REVISE` notes
    /// (matching explicit `worker-N` mentions, slice roles, or owned file paths).
    public static func parseAffectedWorkerIDs(from reviewNotes: String, slices: [SwarmWorkerSlice]) -> [String] {
        let lower = reviewNotes.lowercased()
        var matched: [String] = []

        for slice in slices {
            let idHit = lower.contains(slice.id.lowercased())
            let roleHit = slice.role.count >= 4 && lower.contains(slice.role.lowercased())
            let fileHit = slice.ownedFiles.contains { file in
                let trimmed = file.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard !trimmed.isEmpty else { return false }
                let base = URL(fileURLWithPath: trimmed).lastPathComponent
                return lower.contains(trimmed) || (base.count >= 4 && lower.contains(base))
            }
            if idHit || roleHit || fileHit {
                matched.append(slice.id)
            }
        }

        return matched.isEmpty ? slices.map(\.id) : matched
    }

    // MARK: - Internal Helpers

    private static func extractJSONObject(from text: String) -> String? {
        // 1. Prefer fenced ```json ... ``` blocks.
        if let fenceStart = text.range(of: "```json", options: .caseInsensitive)
            ?? text.range(of: "```") {
            let afterFence = text[fenceStart.upperBound...]
            if let fenceEnd = afterFence.range(of: "```") {
                let candidate = String(afterFence[..<fenceEnd.lowerBound])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if candidate.hasPrefix("{") && candidate.hasSuffix("}") {
                    return candidate
                }
            }
        }
        // 2. Fallback to outermost { ... } span.
        if let firstBrace = text.firstIndex(of: "{"),
           let lastBrace = text.lastIndex(of: "}"),
           firstBrace < lastBrace {
            return String(text[firstBrace...lastBrace])
        }
        return nil
    }

    private static func normalizeRelativePath(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while value.hasPrefix("./") {
            value = String(value.dropFirst(2))
        }
        while value.hasSuffix("/") && value.count > 1 {
            value = String(value.dropLast())
        }
        return value
    }

    private static func buildWrittenFilesDigest(
        at workspaceURL: URL,
        relativePaths: [String],
        maxChars: Int = 28_000
    ) -> String {
        var sections: [String] = []
        var used = 0
        for rel in relativePaths {
            let norm = normalizeRelativePath(rel)
            guard !norm.isEmpty else { continue }
            let fileURL = workspaceURL.appending(path: norm)
            guard let content = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }
            let perFileCap = max(1_500, min(7_000, maxChars - used))
            let clipped = content.count > perFileCap
                ? String(content.prefix(perFileCap)) + "\n… [truncated]"
                : content
            let block = "=== FILE: \(norm) (\(content.count) bytes) ===\n\(clipped)"
            sections.append(block)
            used += block.count
            if used >= maxChars { break }
        }
        return sections.isEmpty
            ? "(no git diff or readable written files — inspect workspace directly)"
            : sections.joined(separator: "\n\n")
    }

    private static func buildWorkspaceFileListing(at workspaceURL: URL) async -> String {
        let manager = WorkspaceManager()
        guard let nodes = try? await manager.scanFileTree(at: workspaceURL, maxDepth: 3, maxEntries: 150) else {
            return "(empty workspace)"
        }
        var lines: [String] = []
        func walk(_ list: [WorkspaceFileNode]) {
            for node in list {
                lines.append(node.isDirectory ? "\(node.relativePath)/" : node.relativePath)
                if let kids = node.children { walk(kids) }
            }
        }
        walk(nodes)
        return lines.isEmpty ? "(empty workspace)" : lines.prefix(150).joined(separator: "\n")
    }

    private static func toolCallCompactSummary(_ call: LocalToolCall) -> String {
        let args = call.decodedArguments()
        switch call.name {
        case "write_file", "edit_file", "read_file", "delete_file":
            return "\(call.name) \(args["path"] as? String ?? "")"
        case "run_command":
            return "$ \(String((args["command"] as? String ?? "").prefix(60)))"
        case "search_files":
            return "search \"\(args["pattern"] as? String ?? "")\""
        case "list_files":
            return "list_files \(args["path"] as? String ?? ".")"
        default:
            return call.name
        }
    }
}

import Foundation
import MaiaCore
import Observation
import SwiftUI

/// Main-actor observable store driving MaiaChat's Archon v2 Neuro-Symbolic Policy Kernel.
/// Purely event-driven (<50ms wakeup on approvals, failures, and completions — zero polling timers),
/// coordinating Tier 0 Symbolic Policies + Mechanical Verification, Tier 1 Fast Local Triage,
/// and Tier 2 Deep Multi-Route Steering across Local Engines, Subscription CLIs, Cloud APIs, and Colab.
@Observable @MainActor
final class ArchonStore {
    // Persisted Kernel v2 state surfaced reactively to SwiftUI
    var config = ArchonConfig()
    private(set) var trustMatrix = CapabilityTrustMatrix()
    private(set) var policies: [CompiledPolicyRule] = []
    private(set) var runtime = ArchonRuntimeState()
    private(set) var stats = ArchonCascadeStats()
    private(set) var receipts: [IncidentDecision] = []
    private(set) var pendingDecisions: [PendingHumanDecision] = []
    private(set) var commandMessages: [ArchonCommandMessage] = []

    // Live UI state
    private(set) var isRunning = false
    private(set) var streamingText = ""
    private(set) var activityStatus: String?
    private(set) var activeTier: DecisionTier?
    private(set) var activeRouteLabel: String?
    var error: String?
    var notice: String?
    var draft = ""
    var presentingSettings = false
    var activeTabRawValue: String = "Command"
    private(set) var watchedSessions: [WatchedSessionSnapshot] = []
    private(set) var unreadDigest: ArchonUnreadDigest = .empty

    @ObservationIgnored private let persistence: ArchonPersistenceStore
    @ObservationIgnored private let kernel: ArchonSupervisionKernel
    @ObservationIgnored private weak var boundApp: AppModel?
    @ObservationIgnored private var debounceTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var activeTask: Task<Void, Never>?
    @ObservationIgnored private var didBootstrap = false

    init(
        persistence: ArchonPersistenceStore = ArchonPersistenceStore(),
        client: LocalDirectClient = LocalDirectClient()
    ) {
        self.persistence = persistence
        self.kernel = ArchonSupervisionKernel(client: client)
    }

    // MARK: - Derived Properties

    var accentColor: Color {
        Color.fromHexString(config.accentHex, fallback: Theme.accent)
    }

    var openPendingDecisions: [PendingHumanDecision] {
        pendingDecisions.filter { $0.status == .pending }
    }

    var waitingApprovalCount: Int {
        watchedSessions.count { $0.status == .waitingApproval || $0.pendingApproval != nil }
    }

    var runningSessionsCount: Int {
        watchedSessions.count { $0.status == .running }
    }

    var enabledPoliciesCount: Int {
        policies.count { $0.enabled }
    }

    var portablePoliciesPathDisplay: String {
        "~/.maiachat/policies.json"
    }

    // MARK: - Lifecycle & Event-Driven Wiring (Zero Polling Timers)

    func configure(app: AppModel) {
        boundApp = app
        app.studioStore.onSessionNeedsArchonCheck = { [weak self] sessionID in
            Task { @MainActor [weak self] in
                self?.handleLifecycleSignal(sessionID: sessionID)
            }
        }

        guard !didBootstrap else { return }
        didBootstrap = true
        Task { [weak self] in
            guard let self else { return }
            let loaded = await self.persistence.load()
            self.applySnapshot(loaded)
            if let app = self.boundApp, app.studioStore.sessions.isEmpty {
                await app.studioStore.preloadSessionsForArchon()
            }
            self.refreshWatchedSessions()
        }
    }

    func refreshWatchedSessions() {
        guard let app = boundApp else { return }
        let next = app.studioStore.watchedSessionSnapshots(cloudApprovals: app.approvals)
        if watchedSessions != next {
            watchedSessions = next
        }
        recomputeUnreadDigest()
    }

    func markRead() {
        runtime.lastReadAt = Date()
        recomputeUnreadDigest()
        persist()
    }

    /// Pure, side-effect-free lookup safe to invoke during SwiftUI `body` evaluation.
    /// Never mutates `@Observable` properties so `WorkspaceStudioView` cannot enter a render feedback loop.
    func discoveryOffer(for session: LocalSession?) -> ArchonDiscoveryOffer? {
        guard let session, config.offerInlineDelegate else { return nil }
        let snap: WatchedSessionSnapshot?
        if let app = boundApp {
            snap = app.studioStore.watchedSessionSnapshot(for: session)
        } else {
            snap = watchedSessions.first(where: { $0.id == session.id })
        }
        guard let snap else { return nil }
        return SymbolicPolicyEvaluator.matchInlineOffer(
            for: snap,
            config: config,
            trustMatrix: trustMatrix,
            policies: policies
        )
    }

    /// Event-driven wakeup fired directly by Code Studio on approval request, failure, or run completion.
    private func handleLifecycleSignal(sessionID: String) {
        refreshWatchedSessions()
        guard config.mode != .paused, config.eventDrivenEnabled else { return }

        debounceTasks[sessionID]?.cancel()
        debounceTasks[sessionID] = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let self, !self.isRunning else { return }
            self.refreshWatchedSessions()
            guard let snap = self.watchedSessions.first(where: { $0.id == sessionID }) else { return }
            guard SymbolicPolicyEvaluator.isSessionInFocus(snap, config: self.config) else { return }

            let event: SupervisionEvent
            let fingerprint: String
            if let approval = snap.pendingApproval {
                event = .approvalRequested(sessionID: sessionID)
                fingerprint = "approval:\(approval.toolCallID):\(approval.toolName)"
            } else if snap.status == .failed {
                event = .sessionFailed(sessionID: sessionID, error: snap.lastError)
                fingerprint = "failed:\(snap.lastStoppedAt.timeIntervalSince1970):\(snap.lastError ?? "")"
            } else if snap.status == .completed || (snap.status == .idle && !snap.lastSenderIsArchon && Self.looksLikeCompletionClaim(snap.lastAssistantText)) {
                event = .sessionClaimedComplete(sessionID: sessionID)
                fingerprint = "complete:\(snap.lastStoppedAt.timeIntervalSince1970)"
            } else if snap.status == .idle || snap.status == .paused {
                event = .sessionStopped(sessionID: sessionID)
                fingerprint = "stopped:\(snap.lastStoppedAt.timeIntervalSince1970)"
            } else {
                return
            }

            // Deduplicate identical event deliveries so a single state transition never runs twice.
            if self.runtime.handledFingerprints[sessionID] == fingerprint { return }
            self.runtime.handledFingerprints[sessionID] = fingerprint
            self.persist()

            await self.dispatch(event, forceDirectExecution: false)
        }
    }

    private static func looksLikeCompletionClaim(_ text: String?) -> Bool {
        guard let text, !text.isEmpty else { return false }
        let lower = text.lowercased()
        let markers = ["all done", "completed", "finished implementing", "ready to review", "tests pass", "build succeeded", "everything is complete"]
        return markers.contains { lower.contains($0) }
    }

    // MARK: - User Actions: Inspect, Verify, Delegate, Direct Command

    func inspectFocusNow() {
        guard !isRunning else { return }
        refreshWatchedSessions()
        Task { [weak self] in
            await self?.dispatch(.manualInspectFocus, forceDirectExecution: false)
        }
    }

    func inspectSession(_ sessionID: String) {
        guard !isRunning else { return }
        refreshWatchedSessions()
        Task { [weak self] in
            await self?.dispatch(.manualInspect(sessionID: sessionID), forceDirectExecution: false)
        }
    }

    func verifyWorkspace(sessionID: String) {
        guard !isRunning else { return }
        refreshWatchedSessions()
        Task { [weak self] in
            await self?.dispatch(.manualVerifyWorkspace(sessionID: sessionID), forceDirectExecution: true)
        }
    }

    /// Explicit user click on Code Studio's inline "Delegate" button — runs directly across the 3-Tier Cascade.
    func delegateSession(_ sessionID: String, matchedRule: String? = nil) {
        guard !isRunning else { return }
        refreshWatchedSessions()
        guard let snap = watchedSessions.first(where: { $0.id == sessionID }) else { return }
        let event: SupervisionEvent
        if snap.pendingApproval != nil {
            event = .approvalRequested(sessionID: sessionID)
        } else if snap.status == .failed {
            event = .sessionFailed(sessionID: sessionID, error: snap.lastError)
        } else {
            event = .manualInspect(sessionID: sessionID)
        }
        if let matchedRule, !matchedRule.isEmpty {
            notice = "Delegated \(snap.title) (\(matchedRule))"
        }
        Task { [weak self] in
            await self?.dispatch(event, forceDirectExecution: true)
        }
    }

    func sendCommand(_ rawText: String? = nil) {
        let text = (rawText ?? draft).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isRunning else { return }
        if rawText == nil { draft = "" }
        error = nil
        commandMessages.append(ArchonCommandMessage(role: .user, content: text))
        if commandMessages.count > 60 {
            commandMessages = Array(commandMessages.suffix(60))
        }
        persist()

        let lower = text.lowercased()
        if lower == "pause" || lower == "pause archon" {
            setMode(.paused)
            commandMessages.append(ArchonCommandMessage(role: .kernel, content: "Archon Policy Kernel paused.", tier: .tier0Symbolic, routeLabel: "Symbolic Kernel"))
            persist()
            return
        }
        if lower == "enforce" || lower == "switch to enforced" || lower == "go enforced" {
            setMode(.enforced)
            commandMessages.append(ArchonCommandMessage(role: .kernel, content: "Archon switched to Enforced mode. Trusted capabilities and compiled policies will execute automatically.", tier: .tier0Symbolic, routeLabel: "Symbolic Kernel"))
            persist()
            return
        }

        Task { [weak self] in
            await self?.dispatch(.manualCommand(prompt: text), forceDirectExecution: true)
        }
    }

    func stopCurrentTurn() {
        activeTask?.cancel()
        activeTask = nil
        isRunning = false
        streamingText = ""
        activityStatus = nil
        activeTier = nil
    }

    // MARK: - Human Decision Cards (Approve Once / Approve & Compile Auto-Rule / Deny)

    func resolvePendingDecision(_ decisionID: String, approve: Bool, compileAutoRule: Bool = false) {
        guard let idx = pendingDecisions.firstIndex(where: { $0.id == decisionID }),
              pendingDecisions[idx].status == .pending,
              let app = boundApp else {
            return
        }

        let decision = pendingDecisions[idx]
        let bridge = LiveArchonHostBridge(app: app)
        let promoted = trustMatrix.recordDecision(for: decision.capability, approved: approve)

        if approve && compileAutoRule, let rule = decision.compilablePolicy {
            upsertCompiledPolicy(rule)
            pendingDecisions[idx].status = .approvedAndCompiled
            notice = "Approved & compiled Tier-0 auto-rule: \(rule.name)"
        } else if approve {
            pendingDecisions[idx].status = .approvedOnce
            notice = promoted
                ? "Approved — \(decision.capability.displayName) promoted to Autonomous in Trust Matrix."
                : "Approved once."
        } else {
            pendingDecisions[idx].status = .denied
            notice = "Denied action."
        }
        persist()

        Task { [weak self] in
            guard let self else { return }
            let t0 = Date()
            do {
                switch decision.action {
                case .approveTool(let toolCallID, let toolName, _, _):
                    try await bridge.resolvePendingApproval(
                        sessionID: decision.sessionID,
                        toolCallID: toolCallID,
                        approve: approve,
                        feedback: approve ? "Approved via Archon Command Center" : "Denied by user via Archon"
                    )
                    let receipt = IncidentDecision(
                        sessionID: decision.sessionID,
                        sessionTitle: decision.sessionTitle,
                        projectName: decision.projectName,
                        eventLabel: "Human Decision",
                        tier: .tier0Symbolic,
                        routeLabel: compileAutoRule ? "Compiled Policy" : "Human Confirmed",
                        capability: decision.capability,
                        outcome: approve ? .approvedTool : .deniedTool,
                        matchedPolicyID: compileAutoRule ? decision.compilablePolicy?.id : nil,
                        matchedPolicyName: compileAutoRule ? decision.compilablePolicy?.name : nil,
                        actionSummary: "\(approve ? "Approved" : "Denied") `\(toolName)`",
                        rationale: decision.rationale,
                        verification: decision.verification,
                        tokensUsed: 0,
                        estimatedTokensSaved: SymbolicPolicyEvaluator.estimatedTokensPerAvoidedLLMTurn,
                        latencyMs: max(1, Int(Date().timeIntervalSince(t0) * 1000))
                    )
                    self.recordLocalReceipt(receipt)

                case .sendSteering(let message):
                    if approve, !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        try await bridge.sendMessageToSession(
                            sessionID: decision.sessionID,
                            message: message,
                            archonAuthorLabel: "Archon · Confirmed"
                        )
                    }
                    let receipt = IncidentDecision(
                        sessionID: decision.sessionID,
                        sessionTitle: decision.sessionTitle,
                        projectName: decision.projectName,
                        eventLabel: "Human Decision",
                        tier: decision.proposedByTier,
                        routeLabel: decision.proposedRouteLabel,
                        capability: decision.capability,
                        outcome: approve ? .steeredSession : .noAction,
                        actionSummary: approve ? "Sent confirmed steering" : "Dismissed steering proposal",
                        rationale: decision.rationale,
                        verification: decision.verification,
                        latencyMs: max(1, Int(Date().timeIntervalSince(t0) * 1000))
                    )
                    self.recordLocalReceipt(receipt)

                case .retrySession(let guidance):
                    if approve {
                        try await bridge.retrySession(
                            sessionID: decision.sessionID,
                            guidance: guidance,
                            archonAuthorLabel: "Archon · Retry"
                        )
                    }
                    let receipt = IncidentDecision(
                        sessionID: decision.sessionID,
                        sessionTitle: decision.sessionTitle,
                        projectName: decision.projectName,
                        eventLabel: "Human Decision",
                        tier: .tier0Symbolic,
                        routeLabel: "Human Confirmed",
                        capability: decision.capability,
                        outcome: approve ? .retriedTransient : .noAction,
                        actionSummary: approve ? "Retried session" : "Skipped retry",
                        rationale: decision.rationale,
                        latencyMs: max(1, Int(Date().timeIntervalSince(t0) * 1000))
                    )
                    self.recordLocalReceipt(receipt)

                case .verifyAndNudge(let cmd):
                    if approve {
                        await self.dispatch(.manualVerifyWorkspace(sessionID: decision.sessionID), forceDirectExecution: true)
                    } else if let cmd {
                        self.notice = "Skipped verification for `\(cmd)`."
                    }
                }
            } catch {
                self.error = error.localizedDescription
            }
            self.refreshWatchedSessions()
            self.persist()
        }
    }

    // MARK: - Trust Matrix, Compiled Policies & Configuration

    func setMode(_ mode: ArchonKernelMode) {
        config.mode = mode
        persist()
    }

    func setCapabilityTrust(_ level: CapabilityTrustLevel, for capability: ArchonCapability) {
        trustMatrix.setLevel(level, for: capability)
        persist()
    }

    func upsertCompiledPolicy(_ rule: CompiledPolicyRule) {
        if let idx = policies.firstIndex(where: { $0.id == rule.id || ($0.name == rule.name && $0.scope == rule.scope) }) {
            policies[idx] = rule
        } else {
            policies.insert(rule, at: 0)
        }
        persist()
    }

    func addManualPolicy(
        name: String,
        scope: PolicyScope,
        trigger: PolicyTriggerKind,
        toolName: String,
        commandPrefix: String,
        pathPrefix: String,
        effect: PolicyEffect
    ) {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return }
        let matcher = PolicyMatcher(
            toolNames: toolName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? [] : [toolName.trimmingCharacters(in: .whitespacesAndNewlines)],
            commandPrefixes: commandPrefix.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? [] : [commandPrefix.trimmingCharacters(in: .whitespacesAndNewlines)],
            pathPrefixes: pathPrefix.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? [] : [pathPrefix.trimmingCharacters(in: .whitespacesAndNewlines)]
        )
        guard !matcher.isEmpty else {
            notice = "Provide at least one matcher (tool name, command prefix, or path prefix)."
            return
        }
        let rule = CompiledPolicyRule(
            name: trimmedName,
            scope: scope,
            trigger: trigger,
            matcher: matcher,
            verification: .workspaceScopeOnly,
            effect: effect
        )
        upsertCompiledPolicy(rule)
        notice = "Compiled Tier-0 policy: \(trimmedName)"
    }

    func togglePolicyEnabled(_ id: String) {
        guard let idx = policies.firstIndex(where: { $0.id == id }) else { return }
        policies[idx].enabled.toggle()
        persist()
    }

    func deletePolicy(_ id: String) {
        policies.removeAll { $0.id == id }
        persist()
    }

    func updateConfig(_ mutate: (inout ArchonConfig) -> Void) {
        mutate(&config)
        persist()
    }

    func resetCommandHistory() {
        commandMessages = []
        runtime.handledFingerprints = [:]
        runtime.sessionRetryCounts = [:]
        persist()
        notice = "Cleared Archon command history & retry counters (policies and Trust Matrix preserved)."
    }

    // MARK: - Internal Kernel Dispatch

    private func dispatch(_ event: SupervisionEvent, forceDirectExecution: Bool) async {
        guard !isRunning, let app = boundApp else { return }
        isRunning = true
        streamingText = ""
        activityStatus = "Tier 0 · Evaluating \(event.kindLabel)…"
        activeTier = .tier0Symbolic
        error = nil

        let bridge = LiveArchonHostBridge(app: app)
        let currentSnap = makeSnapshot()

        let task = Task { [weak self] in
            guard let self else { return }
            let outcome = await self.kernel.processEvent(
                event,
                snapshot: currentSnap,
                bridge: bridge,
                forceDirectExecution: forceDirectExecution,
                onEvent: { [weak self] streamEvent in
                    await MainActor.run {
                        self?.handleKernelStreamEvent(streamEvent)
                    }
                }
            )
            await MainActor.run {
                self.applySnapshot(outcome.snapshot)
                if let reply = outcome.reply {
                    self.commandMessages.append(reply)
                    if self.commandMessages.count > 60 {
                        self.commandMessages = Array(self.commandMessages.suffix(60))
                    }
                }
                if let err = outcome.error {
                    self.error = err
                }
                self.isRunning = false
                self.streamingText = ""
                self.activityStatus = nil
                self.activeTier = nil
                self.recomputeUnreadDigest()
                self.refreshWatchedSessions()
                self.persist()
            }
        }
        activeTask = task
        await task.value
        activeTask = nil
    }

    private func handleKernelStreamEvent(_ event: KernelStreamEvent) {
        switch event {
        case .stageChanged(let tier, let routeLabel, let status):
            activeTier = tier
            activeRouteLabel = routeLabel
            activityStatus = status
        case .streamingDelta(let delta):
            streamingText += delta
        case .receiptRecorded(let receipt):
            recordLocalReceipt(receipt)
        case .pendingDecisionQueued(let pending):
            if !pendingDecisions.contains(where: { $0.id == pending.id }) {
                pendingDecisions.insert(pending, at: 0)
            }
        case .commandCompleted, .failed:
            break
        }
    }

    private func recordLocalReceipt(_ receipt: IncidentDecision) {
        if !receipts.contains(where: { $0.id == receipt.id }) {
            receipts.insert(receipt, at: 0)
            if receipts.count > 400 {
                receipts = Array(receipts.prefix(400))
            }
            stats.record(receipt)
        }
        recomputeUnreadDigest()
        Task { [persistence] in
            await persistence.appendDecisionLedger(receipt)
        }
    }

    private func makeSnapshot() -> ArchonKernelSnapshot {
        ArchonKernelSnapshot(
            config: config,
            trustMatrix: trustMatrix,
            policies: policies,
            runtime: runtime,
            stats: stats,
            receipts: receipts,
            pendingDecisions: pendingDecisions,
            commandMessages: commandMessages
        )
    }

    private func applySnapshot(_ snap: ArchonKernelSnapshot) {
        config = snap.config
        trustMatrix = snap.trustMatrix
        policies = snap.policies
        runtime = snap.runtime
        stats = snap.stats
        receipts = snap.receipts
        pendingDecisions = snap.pendingDecisions
        commandMessages = snap.commandMessages
        recomputeUnreadDigest()
    }

    private func recomputeUnreadDigest() {
        let next = ArchonSupervisionKernel.computeUnreadDigest(
            receipts: receipts,
            lastReadAt: runtime.lastReadAt
        )
        if unreadDigest != next {
            unreadDigest = next
        }
    }

    private func persist() {
        let snap = makeSnapshot()
        Task { [persistence] in
            try? await persistence.save(snap)
        }
    }
}

/// Concrete `ArchonHostBridge` connecting `ArchonSupervisionKernel` to live `AppModel` / `WorkspaceStudioStore`.
/// Automatically resolves Local Engines (14 Apple Silicon runtimes), Subscription CLIs (Claude Code / Codex / OpenCode / Hermes),
/// Cloud APIs (OpenRouter / Anthropic / Gemini / MaiaChat Cloud Credits), Remote GPU, and Colab via `StudioRouteTarget`.
private struct LiveArchonHostBridge: ArchonHostBridge {
    let app: AppModel

    func snapshotWatchedSessions() async -> [WatchedSessionSnapshot] {
        await MainActor.run {
            app.studioStore.watchedSessionSnapshots(cloudApprovals: app.approvals)
        }
    }

    func resolveTier1Endpoint(preferred: ArchonRouteRef?) async -> (ref: ArchonRouteRef, config: LocalEndpointConfig)? {
        let orderedTargets: [(ArchonRouteRef, StudioRouteTarget)] = await MainActor.run {
            var list: [(ArchonRouteRef, StudioRouteTarget)] = []
            var seen: Set<String> = []

            func appendRef(_ ref: ArchonRouteRef) {
                guard seen.insert(ref.id).inserted else { return }
                if let target = StudioRouteTarget.fromPersisted(
                    endpointID: ref.endpointID,
                    provider: ref.provider,
                    modelID: ref.modelID,
                    label: ref.label
                ) {
                    list.append((ref, target))
                }
            }

            func appendTarget(_ target: StudioRouteTarget) {
                let c = target.persistedComponents
                let ref = ArchonRouteRef(endpointID: c.endpointID, provider: c.provider, modelID: c.modelID, label: c.label)
                if seen.insert(ref.id).inserted {
                    list.append((ref, target))
                }
            }

            if let preferred { appendRef(preferred) }
            if let fastSpecialist = app.studioStore.specialistRoute(for: .fastUtility) {
                appendTarget(fastSpecialist)
            }
            // Prefer an ALREADY-LOADED live local model for zero-cost, ultra-low-latency Tier-1 triage.
            // Never pick an unloaded model from an idle daemon (e.g. oMLX with 0 loaded models), which would
            // silently trigger a surprise cold-load of a huge weights file on top of the user's active model.
            for loaded in app.engineStore.liveEnginesWithLoadedChatModels {
                appendTarget(.localEngine(engineID: loaded.engine.id, modelID: loaded.modelID))
            }
            // Fall back to a connected Google Colab GPU chat runtime if available.
            if app.colabStore.isConnected {
                let modelID = app.colabStore.chatModels.first(where: \.ready)?.id
                    ?? app.colabStore.chatModels.first?.id
                    ?? app.colabStore.config.chatModelRepoID
                if !modelID.isEmpty {
                    let display = modelID.split(separator: "/").last.map(String.init) ?? modelID
                    appendTarget(.googleColab(modelID: modelID, displayName: display))
                }
            }
            if let primary = app.studioStore.primaryRoute {
                appendTarget(primary)
            }
            return list
        }

        for pair in orderedTargets {
            if let ep = try? await app.studioStore.resolveEndpoint(for: pair.1, app: app) {
                if case .googleColab = pair.1 {
                    await MainActor.run {
                        app.colabStore.recordActivity("Archon Tier-1 triage via \(pair.0.label)")
                    }
                }
                return (pair.0, ep)
            }
        }
        return nil
    }

    func resolveTier2Endpoints(
        primary: ArchonRouteRef?,
        fallbacks: [ArchonRouteRef]
    ) async -> [(ref: ArchonRouteRef, config: LocalEndpointConfig)] {
        let orderedTargets: [(ArchonRouteRef, StudioRouteTarget)] = await MainActor.run {
            var list: [(ArchonRouteRef, StudioRouteTarget)] = []
            var seen: Set<String> = []

            func appendRef(_ ref: ArchonRouteRef) {
                guard seen.insert(ref.id).inserted else { return }
                if let target = StudioRouteTarget.fromPersisted(
                    endpointID: ref.endpointID,
                    provider: ref.provider,
                    modelID: ref.modelID,
                    label: ref.label
                ) {
                    list.append((ref, target))
                }
            }

            if let primary { appendRef(primary) }
            for fb in fallbacks { appendRef(fb) }

            let liveColabTarget: StudioRouteTarget? = {
                guard app.colabStore.isConnected else { return nil }
                let modelID = app.colabStore.chatModels.first(where: \.ready)?.id
                    ?? app.colabStore.chatModels.first?.id
                    ?? app.colabStore.config.chatModelRepoID
                guard !modelID.isEmpty else { return nil }
                let display = modelID.split(separator: "/").last.map(String.init) ?? modelID
                return .googleColab(modelID: modelID, displayName: display)
            }()

            if list.isEmpty {
                let defaults: [StudioRouteTarget?] = [
                    app.studioStore.orchestratorRoute,
                    app.studioStore.primaryRoute,
                    liveColabTarget,
                    app.engineStore.liveEnginesWithLoadedChatModels.first.map {
                        .localEngine(engineID: $0.engine.id, modelID: $0.modelID)
                    },
                ]
                for case let target? in defaults {
                    let c = target.persistedComponents
                    let ref = ArchonRouteRef(endpointID: c.endpointID, provider: c.provider, modelID: c.modelID, label: c.label)
                    if seen.insert(ref.id).inserted {
                        list.append((ref, target))
                    }
                }
            } else if let liveColabTarget {
                let c = liveColabTarget.persistedComponents
                let ref = ArchonRouteRef(endpointID: c.endpointID, provider: c.provider, modelID: c.modelID, label: c.label)
                if seen.insert(ref.id).inserted {
                    list.append((ref, liveColabTarget))
                }
            }
            return list
        }

        var resolved: [(ArchonRouteRef, LocalEndpointConfig)] = []
        for pair in orderedTargets {
            if let ep = try? await app.studioStore.resolveEndpoint(for: pair.1, app: app) {
                if case .googleColab = pair.1 {
                    await MainActor.run {
                        app.colabStore.recordActivity("Archon Tier-2 steering via \(pair.0.label)")
                    }
                }
                resolved.append((pair.0, ep))
            }
        }
        return resolved
    }

    func sendMessageToSession(sessionID: String, message: String, archonAuthorLabel: String) async throws {
        try await app.studioStore.sendPromptToSession(
            sessionID: sessionID,
            prompt: message,
            authorLabel: archonAuthorLabel,
            app: app
        )
    }

    func retrySession(sessionID: String, guidance: String?, archonAuthorLabel: String) async throws {
        try await app.studioStore.retrySessionFromArchon(
            sessionID: sessionID,
            guidance: guidance,
            authorLabel: archonAuthorLabel,
            app: app
        )
    }

    func resolvePendingApproval(sessionID: String, toolCallID: String?, approve: Bool, feedback: String?) async throws {
        try await app.studioStore.resolveApprovalFromArchon(
            sessionID: sessionID,
            toolCallID: toolCallID,
            approve: approve,
            feedback: feedback,
            app: app
        )
    }
}

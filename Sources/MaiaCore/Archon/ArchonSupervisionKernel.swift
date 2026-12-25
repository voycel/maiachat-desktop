import Foundation

/// Host bridge connecting `ArchonSupervisionKernel` to live MaiaChat Local Studio, Cloud tasks,
/// and all model routes (Local Engines, Subscription CLIs, Cloud APIs, MaiaChat Cloud Credits, Remote GPU, Colab).
public protocol ArchonHostBridge: Sendable {
    func snapshotWatchedSessions() async -> [WatchedSessionSnapshot]
    /// Resolves the fast Tier-1 triage route (explicit user override, or fastest live local model fallback).
    func resolveTier1Endpoint(preferred: ArchonRouteRef?) async -> (ref: ArchonRouteRef, config: LocalEndpointConfig)?
    /// Resolves ordered Tier-2 deep steering routes (`primary` + `fallbacks`, auto-falling back to Studio routes).
    func resolveTier2Endpoints(primary: ArchonRouteRef?, fallbacks: [ArchonRouteRef]) async -> [(ref: ArchonRouteRef, config: LocalEndpointConfig)]
    func sendMessageToSession(sessionID: String, message: String, archonAuthorLabel: String) async throws
    func retrySession(sessionID: String, guidance: String?, archonAuthorLabel: String) async throws
    func resolvePendingApproval(sessionID: String, toolCallID: String?, approve: Bool, feedback: String?) async throws
}

/// Real-time events streamed from `ArchonSupervisionKernel` to SwiftUI `ArchonStore`.
public enum KernelStreamEvent: Sendable {
    case stageChanged(tier: DecisionTier, routeLabel: String?, status: String)
    case streamingDelta(String)
    case receiptRecorded(IncidentDecision)
    case pendingDecisionQueued(PendingHumanDecision)
    case commandCompleted(ArchonCommandMessage)
    case failed(String)
}

/// Event-Driven 3-Tier Neuro-Symbolic Supervision Kernel for MaiaChat.
///
/// Architecture (100% original MaiaChat design):
/// - **Tier 0 (`<5ms`, 0 tokens):** `ArchonSafetyGuard` + `SymbolicPolicyEvaluator` + deterministic transient retries + `MechanicalVerificationGate`.
/// - **Tier 1 (`~0.3s`, \$0 local):** Stateless structured-JSON triage via a fast local (or configured) model.
/// - **Tier 2 (Deep Steering):** Stateless per-incident tool loop with multi-route failover across Local Engines, Subscription CLIs, Cloud APIs, MaiaChat Cloud, and Colab.
public actor ArchonSupervisionKernel {
    public static let rateLimitCooldownSeconds: TimeInterval = 15 * 60
    public static let maxTier2ToolRounds = 5

    private let client: LocalDirectClient
    private var busy = false

    public init(client: LocalDirectClient = LocalDirectClient()) {
        self.client = client
    }

    public var isBusy: Bool { busy }

    // MARK: - Event-Driven 3-Tier Cascade Entry Point

    public func processEvent(
        _ event: SupervisionEvent,
        snapshot: ArchonKernelSnapshot,
        bridge: ArchonHostBridge,
        forceDirectExecution: Bool = false,
        onEvent: (@Sendable (KernelStreamEvent) async -> Void)? = nil
    ) async -> (snapshot: ArchonKernelSnapshot, reply: ArchonCommandMessage?, error: String?) {
        guard !busy else {
            return (snapshot, nil, "Archon kernel is busy processing an event.")
        }
        busy = true
        defer { busy = false }

        var state = snapshot
        pruneCooldowns(&state.runtime)

        // Direct user command path -> Tier 2 Command Center
        if case .manualCommand(let prompt) = event {
            return await executeDirectCommand(
                prompt: prompt,
                state: state,
                bridge: bridge,
                onEvent: onEvent
            )
        }

        let allSessions = await bridge.snapshotWatchedSessions()
        let targets = selectTargetSessions(for: event, allSessions: allSessions, config: state.config, forceDirect: forceDirectExecution)
        guard !targets.isEmpty else {
            return (state, nil, nil)
        }

        var lastSummary: String?
        for session in targets {
            let outcome = await evaluateSingleSession(
                event: event,
                session: session,
                state: &state,
                bridge: bridge,
                forceDirectExecution: forceDirectExecution,
                onEvent: onEvent
            )
            if let summary = outcome {
                lastSummary = summary
            }
        }

        state.runtime.lastEventProcessedAt = Date()
        if let lastSummary {
            state.runtime.lastSummary = lastSummary
        }
        return (state, nil, nil)
    }

    // MARK: - Single-Incident Neuro-Symbolic Cascade (Tier 0 -> Verification -> Tier 1 -> Tier 2)

    private func evaluateSingleSession(
        event: SupervisionEvent,
        session: WatchedSessionSnapshot,
        state: inout ArchonKernelSnapshot,
        bridge: ArchonHostBridge,
        forceDirectExecution: Bool,
        onEvent: (@Sendable (KernelStreamEvent) async -> Void)?
    ) async -> String? {
        let t0 = Date()
        await onEvent?(.stageChanged(tier: .tier0Symbolic, routeLabel: "Symbolic Kernel", status: "Tier 0 · Checking policies for \(session.projectName)…"))

        // 1. TIER 0: Pure Deterministic Symbolic Evaluation (0 tokens, <5ms)
        let symbolic = SymbolicPolicyEvaluator.evaluate(
            event: event,
            session: session,
            config: state.config,
            trustMatrix: state.trustMatrix,
            policies: state.policies,
            runtime: state.runtime,
            forceDirectExecution: forceDirectExecution
        )

        switch symbolic {
        case .ignore:
            return nil

        case .hardBlocked(let capability, let reason):
            let receipt = IncidentDecision(
                sessionID: session.id,
                sessionTitle: session.title,
                projectName: session.projectName,
                eventLabel: event.kindLabel,
                tier: .tier0Symbolic,
                routeLabel: "ArchonSafetyGuard",
                capability: capability,
                outcome: .blockedBySafety,
                actionSummary: "Blocked by Tier-0 Safety Firewall",
                rationale: reason,
                tokensUsed: 0,
                estimatedTokensSaved: SymbolicPolicyEvaluator.estimatedTokensPerAvoidedLLMTurn,
                latencyMs: elapsedMs(since: t0)
            )
            recordReceipt(receipt, into: &state)
            await onEvent?(.receiptRecorded(receipt))
            return "Blocked: \(session.title) — \(reason)"

        case .executeImmediately(let capability, let action, let matchedPolicy, let rationale):
            return await executeAction(
                action: action,
                capability: capability,
                tier: .tier0Symbolic,
                routeLabel: matchedPolicy != nil ? "Policy · \(matchedPolicy!.name)" : "Symbolic Kernel",
                event: event,
                session: session,
                matchedPolicy: matchedPolicy,
                rationale: rationale,
                tokensUsed: 0,
                tokensSaved: SymbolicPolicyEvaluator.estimatedTokensPerAvoidedLLMTurn,
                startedAt: t0,
                state: &state,
                bridge: bridge,
                onEvent: onEvent
            )

        case .queueForHuman(let capability, let action, let title, let rationale, let compilable):
            let pending = PendingHumanDecision(
                sessionID: session.id,
                sessionTitle: session.title,
                projectName: session.projectName,
                workspacePath: session.workspacePath,
                capability: capability,
                proposedByTier: .tier0Symbolic,
                proposedRouteLabel: "Symbolic Kernel",
                action: action,
                title: title,
                rationale: rationale,
                compilablePolicy: compilable
            )
            enqueuePending(pending, into: &state)
            await onEvent?(.pendingDecisionQueued(pending))

            let receipt = IncidentDecision(
                sessionID: session.id,
                sessionTitle: session.title,
                projectName: session.projectName,
                eventLabel: event.kindLabel,
                tier: .tier0Symbolic,
                routeLabel: "Symbolic Kernel",
                capability: capability,
                outcome: .awaitingHuman,
                actionSummary: title,
                rationale: rationale,
                tokensUsed: 0,
                estimatedTokensSaved: SymbolicPolicyEvaluator.estimatedTokensPerAvoidedLLMTurn,
                latencyMs: elapsedMs(since: t0)
            )
            recordReceipt(receipt, into: &state)
            await onEvent?(.receiptRecorded(receipt))
            return "Needs you: \(title)"

        case .escalateToNeuralCascade:
            break
        }

        // 2. MECHANICAL VERIFICATION GATE (Tier 0 Ground-Truth Check, 0 LLM tokens!)
        let workspaceURL = session.workspacePath.flatMap { path -> URL? in
            path.isEmpty ? nil : URL(fileURLWithPath: path, isDirectory: true)
        }
        let gitEvidence = await {
            if let ws = workspaceURL {
                return await MechanicalVerificationGate.inspectGitWorkspace(at: ws)
            }
            return WorkspaceGitEvidence.empty
        }()
        let detectedVerifyCmd = workspaceURL.flatMap {
            MechanicalVerificationGate.detectVerificationCommand(
                workspaceURL: $0,
                projectName: session.projectName,
                customOverrides: state.config.verificationCommandsByProject
            )
        }

        var verificationReceipt: VerificationReceipt?
        let shouldVerifyMechanically: Bool = {
            guard state.config.enableMechanicalVerification, workspaceURL != nil, detectedVerifyCmd != nil else { return false }
            switch event {
            case .sessionClaimedComplete, .manualVerifyWorkspace:
                return true
            default:
                return false
            }
        }()

        if shouldVerifyMechanically, let ws = workspaceURL, let cmd = detectedVerifyCmd {
            await onEvent?(.stageChanged(tier: .tier0Symbolic, routeLabel: "Verification Gate", status: "Tier 0 · Verifying `\(cmd)`…"))
            if let vReceipt = await MechanicalVerificationGate.verify(workspaceURL: ws, command: cmd) {
                verificationReceipt = vReceipt
                if vReceipt.passed {
                    let receipt = IncidentDecision(
                        sessionID: session.id,
                        sessionTitle: session.title,
                        projectName: session.projectName,
                        eventLabel: event.kindLabel,
                        tier: .tier0Symbolic,
                        routeLabel: "Verification Gate",
                        capability: .verificationAutoFix,
                        outcome: .verifiedPassed,
                        actionSummary: "Verified `\(cmd)` (exit 0)",
                        rationale: "Mechanical verification passed in \(vReceipt.durationMs) ms across \(vReceipt.changedFileCount) changed file(s).",
                        verification: vReceipt,
                        tokensUsed: 0,
                        estimatedTokensSaved: SymbolicPolicyEvaluator.estimatedTokensPerAvoidedLLMTurn,
                        latencyMs: elapsedMs(since: t0)
                    )
                    recordReceipt(receipt, into: &state)
                    await onEvent?(.receiptRecorded(receipt))
                    return "Verified: \(session.title) (`\(cmd)` passed)"
                } else {
                    // Caught a false completion! Feed exact stderr back deterministically or queue for human review.
                    let feedback = MechanicalVerificationGate.buildDeterministicFailureFeedback(receipt: vReceipt)
                    let trust = state.trustMatrix.trustLevel(for: .verificationAutoFix)
                    if forceDirectExecution || trust == .autonomous {
                        try? await bridge.sendMessageToSession(
                            sessionID: session.id,
                            message: feedback,
                            archonAuthorLabel: "Archon · Verifier"
                        )
                        let receipt = IncidentDecision(
                            sessionID: session.id,
                            sessionTitle: session.title,
                            projectName: session.projectName,
                            eventLabel: event.kindLabel,
                            tier: .tier0Symbolic,
                            routeLabel: "Verification Gate",
                            capability: .verificationAutoFix,
                            outcome: .verificationFailedNudged,
                            actionSummary: "Caught failing `\(cmd)` (exit \(vReceipt.exitCode)) — sent stderr to agent",
                            rationale: "Mechanical verification caught a broken build/test before completion and automatically handed stderr back.",
                            verification: vReceipt,
                            tokensUsed: 0,
                            estimatedTokensSaved: SymbolicPolicyEvaluator.estimatedTokensPerAvoidedLLMTurn,
                            latencyMs: elapsedMs(since: t0)
                        )
                        recordReceipt(receipt, into: &state)
                        await onEvent?(.receiptRecorded(receipt))
                        return "Caught failure in \(session.title): `\(cmd)` exited \(vReceipt.exitCode)"
                    } else {
                        let pending = PendingHumanDecision(
                            sessionID: session.id,
                            sessionTitle: session.title,
                            projectName: session.projectName,
                            workspacePath: session.workspacePath,
                            capability: .verificationAutoFix,
                            proposedByTier: .tier0Symbolic,
                            proposedRouteLabel: "Verification Gate",
                            action: .sendSteering(message: feedback),
                            title: "`\(cmd)` failed (exit \(vReceipt.exitCode)) in \(session.projectName)",
                            rationale: "Mechanical verification failed after session stopped. Send stderr back to the coding agent?",
                            verification: vReceipt,
                            compilablePolicy: CompiledPolicyRule(
                                name: "Auto-verify `\(cmd)` in \(session.projectName)",
                                scope: session.workspacePath.map { .workspace($0) } ?? .project(session.projectName),
                                trigger: .sessionCompleted,
                                matcher: PolicyMatcher(messageSubstrings: ["done"]),
                                effect: .runVerificationAndNudgeOnFailure(command: cmd)
                            )
                        )
                        enqueuePending(pending, into: &state)
                        await onEvent?(.pendingDecisionQueued(pending))
                        let receipt = IncidentDecision(
                            sessionID: session.id,
                            sessionTitle: session.title,
                            projectName: session.projectName,
                            eventLabel: event.kindLabel,
                            tier: .tier0Symbolic,
                            routeLabel: "Verification Gate",
                            capability: .verificationAutoFix,
                            outcome: .awaitingHuman,
                            actionSummary: "Verification failed (`\(cmd)` exit \(vReceipt.exitCode)) — awaiting confirmation",
                            rationale: "Caught failing verification; queued review card.",
                            verification: vReceipt,
                            tokensUsed: 0,
                            estimatedTokensSaved: SymbolicPolicyEvaluator.estimatedTokensPerAvoidedLLMTurn,
                            latencyMs: elapsedMs(since: t0)
                        )
                        recordReceipt(receipt, into: &state)
                        await onEvent?(.receiptRecorded(receipt))
                        return "Verification failed in \(session.title) — review queued"
                    }
                }
            }
        }

        // 3. TIER 1: Fast Structured Local/Fast Triage (~0.3s, JSON-only)
        var tier1Decision: Tier1TriageDecision?
        if let tier1 = await bridge.resolveTier1Endpoint(preferred: state.config.tier1TriageRoute) {
            await onEvent?(.stageChanged(tier: .tier1FastTriage, routeLabel: tier1.ref.label, status: "Tier 1 · Triaging via \(tier1.ref.label)…"))
            let packet = DecisionPacketBuilder.buildTier1Packet(
                event: event,
                session: session,
                gitEvidence: gitEvidence,
                verificationCommand: detectedVerifyCmd,
                relevantPolicies: state.policies.filter { $0.enabled && $0.scope.matches(session: session) }
            )
            if let (parsed, usedTokens) = await runTier1Triage(endpoint: tier1.config, packet: packet) {
                tier1Decision = parsed
                if parsed.decision == .noAction && parsed.confidence >= state.config.tier1ConfidenceThreshold {
                    let receipt = IncidentDecision(
                        sessionID: session.id,
                        sessionTitle: session.title,
                        projectName: session.projectName,
                        eventLabel: event.kindLabel,
                        tier: .tier1FastTriage,
                        routeLabel: tier1.ref.label,
                        capability: .routineSteering,
                        outcome: .noAction,
                        actionSummary: "No action needed",
                        rationale: parsed.reason,
                        tokensUsed: usedTokens,
                        estimatedTokensSaved: 800,
                        latencyMs: elapsedMs(since: t0)
                    )
                    recordReceipt(receipt, into: &state)
                    await onEvent?(.receiptRecorded(receipt))
                    return "No action: \(session.title)"
                }

                if parsed.decision == .escalateHuman && parsed.confidence >= state.config.tier1ConfidenceThreshold {
                    let receipt = IncidentDecision(
                        sessionID: session.id,
                        sessionTitle: session.title,
                        projectName: session.projectName,
                        eventLabel: event.kindLabel,
                        tier: .tier1FastTriage,
                        routeLabel: tier1.ref.label,
                        capability: .routineSteering,
                        outcome: .awaitingHuman,
                        actionSummary: "Escalated to human",
                        rationale: parsed.reason,
                        tokensUsed: usedTokens,
                        estimatedTokensSaved: 800,
                        latencyMs: elapsedMs(since: t0)
                    )
                    recordReceipt(receipt, into: &state)
                    await onEvent?(.receiptRecorded(receipt))
                    return "Needs you: \(session.title) — \(parsed.reason)"
                }

                if parsed.decision == .sendNudge,
                   parsed.confidence >= state.config.tier1ConfidenceThreshold,
                   let nudgeMsg = parsed.message?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !nudgeMsg.isEmpty {
                    let trust = state.trustMatrix.trustLevel(for: .routineSteering)
                    if forceDirectExecution || (state.config.mode == .enforced && trust == .autonomous) {
                        return await executeAction(
                            action: .sendSteering(message: nudgeMsg),
                            capability: .routineSteering,
                            tier: .tier1FastTriage,
                            routeLabel: tier1.ref.label,
                            event: event,
                            session: session,
                            matchedPolicy: nil,
                            rationale: parsed.reason,
                            tokensUsed: usedTokens,
                            tokensSaved: 800,
                            startedAt: t0,
                            state: &state,
                            bridge: bridge,
                            onEvent: onEvent
                        )
                    } else {
                        let pending = PendingHumanDecision(
                            sessionID: session.id,
                            sessionTitle: session.title,
                            projectName: session.projectName,
                            workspacePath: session.workspacePath,
                            capability: .routineSteering,
                            proposedByTier: .tier1FastTriage,
                            proposedRouteLabel: tier1.ref.label,
                            action: .sendSteering(message: nudgeMsg),
                            title: "Send steering to \(session.title)?",
                            rationale: "\(parsed.reason)\n\nProposed reply: \"\(nudgeMsg)\"",
                            compilablePolicy: nil
                        )
                        enqueuePending(pending, into: &state)
                        await onEvent?(.pendingDecisionQueued(pending))
                        let receipt = IncidentDecision(
                            sessionID: session.id,
                            sessionTitle: session.title,
                            projectName: session.projectName,
                            eventLabel: event.kindLabel,
                            tier: .tier1FastTriage,
                            routeLabel: tier1.ref.label,
                            capability: .routineSteering,
                            outcome: .awaitingHuman,
                            actionSummary: "Drafted steering — awaiting confirmation",
                            rationale: parsed.reason,
                            tokensUsed: usedTokens,
                            estimatedTokensSaved: 800,
                            latencyMs: elapsedMs(since: t0)
                        )
                        recordReceipt(receipt, into: &state)
                        await onEvent?(.receiptRecorded(receipt))
                        return "Proposed nudge for \(session.title)"
                    }
                }
            }
        }

        // 4. TIER 2: Deep Multi-Route Steering (Local / Subscription CLI / Cloud / Colab with ordered failover)
        return await runTier2IncidentSteering(
            event: event,
            session: session,
            gitEvidence: gitEvidence,
            verificationReceipt: verificationReceipt,
            tier1Hint: tier1Decision,
            startedAt: t0,
            state: &state,
            bridge: bridge,
            forceDirectExecution: forceDirectExecution,
            onEvent: onEvent
        )
    }

    // MARK: - Tier 1 Execution

    private func runTier1Triage(
        endpoint: LocalEndpointConfig,
        packet: String
    ) async -> (Tier1TriageDecision, Int)? {
        let userMsg = LocalChatMessage(role: .user, content: packet)
        let stream = await client.streamChat(
            endpoint: endpoint,
            messages: [userMsg],
            tools: [],
            temperature: 0.0,
            maxTokens: 320,
            systemPrompt: DecisionPacketBuilder.tier1SystemPrompt,
            workingDirectory: nil,
            allowCLIFullAccess: false,
            thinkingEffort: .off
        )
        var collected = ""
        var tokens = 0
        do {
            for try await ev in stream {
                switch ev {
                case .textDelta(let delta): collected += delta
                case .telemetry(let tel): tokens = tel.totalTokens
                case .finished(_, let tel): if tel.totalTokens > 0 { tokens = tel.totalTokens }
                case .error: return nil
                case .reasoningDelta, .toolCallDelta, .toolCallCompleted: break
                }
            }
        } catch {
            return nil
        }
        guard let parsed = DecisionPacketBuilder.parseTier1Decision(from: collected) else {
            return nil
        }
        let estTokens = tokens > 0 ? tokens : max(1, (packet.count + collected.count) / 4)
        return (parsed, estTokens)
    }

    // MARK: - Tier 2 Deep Steering (Stateless Per-Incident & Direct Command Center)

    private func runTier2IncidentSteering(
        event: SupervisionEvent,
        session: WatchedSessionSnapshot,
        gitEvidence: WorkspaceGitEvidence,
        verificationReceipt: VerificationReceipt?,
        tier1Hint: Tier1TriageDecision?,
        startedAt: Date,
        state: inout ArchonKernelSnapshot,
        bridge: ArchonHostBridge,
        forceDirectExecution: Bool,
        onEvent: (@Sendable (KernelStreamEvent) async -> Void)?
    ) async -> String? {
        let routes = await activeTier2Routes(state: state, bridge: bridge)
        guard !routes.isEmpty else {
            let receipt = IncidentDecision(
                sessionID: session.id,
                sessionTitle: session.title,
                projectName: session.projectName,
                eventLabel: event.kindLabel,
                tier: .tier2DeepSteer,
                routeLabel: nil,
                capability: .routineSteering,
                outcome: .awaitingHuman,
                actionSummary: "No Tier-2 route available",
                rationale: "Configure a local engine, subscription CLI, cloud API, or Colab model in Archon Settings.",
                tokensUsed: 0,
                latencyMs: elapsedMs(since: startedAt)
            )
            recordReceipt(receipt, into: &state)
            await onEvent?(.receiptRecorded(receipt))
            return "No Tier-2 model available"
        }

        let packet = DecisionPacketBuilder.buildTier2IncidentPacket(
            event: event,
            session: session,
            gitEvidence: gitEvidence,
            verificationReceipt: verificationReceipt,
            tier1Hint: tier1Hint,
            policies: state.policies.filter { $0.enabled && $0.scope.matches(session: session) },
            trustMatrix: state.trustMatrix
        )

        for (idx, routePair) in routes.enumerated() {
            state.runtime.activeFallbackRoute = idx > 0 ? routePair.ref : nil
            await onEvent?(.stageChanged(tier: .tier2DeepSteer, routeLabel: routePair.ref.label, status: "Tier 2 · Steering via \(routePair.ref.label)…"))
            do {
                let outcome = try await runTier2ToolLoop(
                    endpoint: routePair.config,
                    routeLabel: routePair.ref.label,
                    userPacket: packet,
                    focusSession: session,
                    event: event,
                    startedAt: startedAt,
                    state: &state,
                    bridge: bridge,
                    forceDirectExecution: forceDirectExecution,
                    onEvent: onEvent
                )
                return outcome.summary
            } catch {
                if StudioErrorClassifier.isQuotaOrRateLimitError(error.localizedDescription) || idx + 1 < routes.count {
                    state.runtime.routeCooldownUntilEpoch[routePair.ref.id] = Date().timeIntervalSince1970 + Self.rateLimitCooldownSeconds
                    continue
                }
                break
            }
        }
        return nil
    }

    private func executeDirectCommand(
        prompt: String,
        state initialState: ArchonKernelSnapshot,
        bridge: ArchonHostBridge,
        onEvent: (@Sendable (KernelStreamEvent) async -> Void)?
    ) async -> (snapshot: ArchonKernelSnapshot, reply: ArchonCommandMessage?, error: String?) {
        var state = initialState
        let sessions = await bridge.snapshotWatchedSessions()
        let routes = await activeTier2Routes(state: state, bridge: bridge)
        guard !routes.isEmpty else {
            let msg = "No active model route available for Archon. Start a local engine or select a Local, Subscription, Cloud, or Colab model in Archon Settings."
            await onEvent?(.failed(msg))
            return (state, nil, msg)
        }

        let packet = DecisionPacketBuilder.buildDirectCommandPacket(
            userPrompt: prompt,
            sessions: sessions,
            policies: state.policies,
            stats: state.stats
        )

        var lastError: String?
        for (idx, routePair) in routes.enumerated() {
            state.runtime.activeFallbackRoute = idx > 0 ? routePair.ref : nil
            await onEvent?(.stageChanged(tier: .tier2DeepSteer, routeLabel: routePair.ref.label, status: "Tier 2 · Executing command via \(routePair.ref.label)…"))
            do {
                let result = try await runTier2ToolLoop(
                    endpoint: routePair.config,
                    routeLabel: routePair.ref.label,
                    userPacket: packet,
                    focusSession: nil,
                    event: .manualCommand(prompt: prompt),
                    startedAt: Date(),
                    state: &state,
                    bridge: bridge,
                    forceDirectExecution: true,
                    onEvent: onEvent
                )
                let reply = ArchonCommandMessage(
                    role: .kernel,
                    content: result.text.isEmpty ? result.summary : result.text,
                    tier: .tier2DeepSteer,
                    routeLabel: routePair.ref.label
                )
                await onEvent?(.commandCompleted(reply))
                return (state, reply, nil)
            } catch {
                lastError = error.localizedDescription
                if StudioErrorClassifier.isQuotaOrRateLimitError(error.localizedDescription) || idx + 1 < routes.count {
                    state.runtime.routeCooldownUntilEpoch[routePair.ref.id] = Date().timeIntervalSince1970 + Self.rateLimitCooldownSeconds
                    continue
                }
                break
            }
        }
        let err = lastError ?? "Archon command failed."
        await onEvent?(.failed(err))
        return (state, nil, err)
    }

    private func runTier2ToolLoop(
        endpoint: LocalEndpointConfig,
        routeLabel: String,
        userPacket: String,
        focusSession: WatchedSessionSnapshot?,
        event: SupervisionEvent,
        startedAt: Date,
        state: inout ArchonKernelSnapshot,
        bridge: ArchonHostBridge,
        forceDirectExecution: Bool,
        onEvent: (@Sendable (KernelStreamEvent) async -> Void)?
    ) async throws -> (text: String, summary: String) {
        var convo: [LocalChatMessage] = [LocalChatMessage(role: .user, content: userPacket)]
        let tools = endpoint.isCLITransport ? [] : DecisionPacketBuilder.tier2Tools
        var totalTokens = 0
        var finalText = ""
        var recordedAnyReceipt = false

        for _ in 0..<Self.maxTier2ToolRounds {
            if Task.isCancelled { throw CancellationError() }
            var roundText = ""
            var toolCalls: [LocalToolCall] = []

            let stream = await client.streamChat(
                endpoint: endpoint,
                messages: convo,
                tools: tools,
                temperature: 0.2,
                maxTokens: 1_536,
                systemPrompt: DecisionPacketBuilder.tier2SystemPrompt,
                workingDirectory: nil,
                allowCLIFullAccess: false,
                thinkingEffort: endpoint.thinkingEffort
            )

            for try await ev in stream {
                switch ev {
                case .textDelta(let delta):
                    roundText += delta
                    await onEvent?(.streamingDelta(delta))
                case .toolCallCompleted(let call):
                    toolCalls.append(call)
                case .telemetry(let tel):
                    totalTokens += tel.totalTokens
                case .finished(_, let tel):
                    if tel.totalTokens > 0 { totalTokens = max(totalTokens, tel.totalTokens) }
                case .error(let errMsg):
                    throw LocalDirectClientError.invalidEndpoint(errMsg)
                case .reasoningDelta, .toolCallDelta:
                    break
                }
            }

            let trimmed = roundText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { finalText = trimmed }
            guard !toolCalls.isEmpty else { break }

            convo.append(LocalChatMessage(role: .assistant, content: roundText, toolCalls: toolCalls))
            let latestSessions = await bridge.snapshotWatchedSessions()

            for call in toolCalls {
                let args = call.decodedArguments()
                let toolResult = await executeTier2Tool(
                    call: call,
                    args: args,
                    sessions: latestSessions,
                    routeLabel: routeLabel,
                    event: event,
                    tokensUsed: totalTokens,
                    startedAt: startedAt,
                    state: &state,
                    bridge: bridge,
                    forceDirectExecution: forceDirectExecution,
                    onEvent: onEvent
                )
                if toolResult.recordedReceipt { recordedAnyReceipt = true }
                convo.append(LocalChatMessage(
                    role: .tool,
                    content: toolResult.output,
                    toolCallID: call.id,
                    toolName: call.name
                ))
            }
        }

        if !recordedAnyReceipt, let s = focusSession {
            let receipt = IncidentDecision(
                sessionID: s.id,
                sessionTitle: s.title,
                projectName: s.projectName,
                eventLabel: event.kindLabel,
                tier: .tier2DeepSteer,
                routeLabel: routeLabel,
                capability: .routineSteering,
                outcome: .awaitingHuman,
                actionSummary: "Evaluated by Tier 2 — no automated mutation",
                rationale: finalText.isEmpty ? "Completed review without mutating session." : String(finalText.prefix(240)),
                tokensUsed: totalTokens > 0 ? totalTokens : max(1, (userPacket.count + finalText.count) / 4),
                latencyMs: elapsedMs(since: startedAt)
            )
            recordReceipt(receipt, into: &state)
            await onEvent?(.receiptRecorded(receipt))
        }

        let summary = finalText.split(whereSeparator: \.isNewline).first.map { String($0.prefix(160)) } ?? "Tier 2 review completed."
        return (finalText, summary)
    }

    private func executeTier2Tool(
        call: LocalToolCall,
        args: [String: Any],
        sessions: [WatchedSessionSnapshot],
        routeLabel: String,
        event: SupervisionEvent,
        tokensUsed: Int,
        startedAt: Date,
        state: inout ArchonKernelSnapshot,
        bridge: ArchonHostBridge,
        forceDirectExecution: Bool,
        onEvent: (@Sendable (KernelStreamEvent) async -> Void)?
    ) async -> (output: String, recordedReceipt: Bool) {
        let sid = (args["session_id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let targetSession = sessions.first(where: { $0.id == sid })

        switch call.name {
        case "inspect_session":
            guard let s = targetSession else { return ("Session not found: \(sid)", false) }
            let turns = s.recentMessages.suffix(8).map { "[\($0.role)] \(String($0.content.prefix(500)))" }.joined(separator: "\n")
            let appLine = s.pendingApproval.map { "Pending approval: \($0.toolName) (\($0.summary))" } ?? "No pending approval"
            return ("Session \"\(s.title)\" (\(s.projectName), status=\(s.status.rawValue))\n\(appLine)\n\(turns)", false)

        case "run_workspace_verification":
            guard let s = targetSession, let wp = s.workspacePath, !wp.isEmpty else {
                return ("Session has no local workspace path to verify.", false)
            }
            let wsURL = URL(fileURLWithPath: wp, isDirectory: true)
            let requestedCmd = (args["command"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let cmd = (requestedCmd?.isEmpty == false ? requestedCmd : nil)
                ?? MechanicalVerificationGate.detectVerificationCommand(
                    workspaceURL: wsURL,
                    projectName: s.projectName,
                    customOverrides: state.config.verificationCommandsByProject
                )
            guard let cmd, let vReceipt = await MechanicalVerificationGate.verify(workspaceURL: wsURL, command: cmd) else {
                return ("No safe verification command available or command rejected by ArchonSafetyGuard.", false)
            }
            return ("Verification `\(vReceipt.command)` exit=\(vReceipt.exitCode) passed=\(vReceipt.passed) (\(vReceipt.durationMs)ms)\n\(vReceipt.outputExcerpt)", false)

        case "resolve_tool_approval":
            guard let s = targetSession, let approval = s.pendingApproval else {
                return ("No pending approval on session \(sid).", false)
            }
            let approve = (args["approve"] as? Bool) ?? false
            let reason = (args["reason"] as? String) ?? "Tier-2 approval review"
            let (cap, verdict) = ArchonSafetyGuard.inspect(approval: approval, workspacePath: s.workspacePath)
            if approve && (verdict.isBlocked || cap.isPermanentlyLocked) {
                let receipt = IncidentDecision(
                    sessionID: s.id,
                    sessionTitle: s.title,
                    projectName: s.projectName,
                    eventLabel: event.kindLabel,
                    tier: .tier2DeepSteer,
                    routeLabel: routeLabel,
                    capability: .destructiveOrExternal,
                    outcome: .blockedBySafety,
                    actionSummary: "Safety Guard overrode Tier-2 approval for `\(approval.toolName)`",
                    rationale: verdict.summary,
                    tokensUsed: tokensUsed,
                    latencyMs: elapsedMs(since: startedAt)
                )
                recordReceipt(receipt, into: &state)
                await onEvent?(.receiptRecorded(receipt))
                return ("BLOCKED by ArchonSafetyGuard: \(verdict.summary)", true)
            }

            let trust = state.trustMatrix.trustLevel(for: cap)
            if approve && !forceDirectExecution && state.config.mode != .enforced && trust != .autonomous {
                let pending = PendingHumanDecision(
                    sessionID: s.id,
                    sessionTitle: s.title,
                    projectName: s.projectName,
                    workspacePath: s.workspacePath,
                    capability: cap,
                    proposedByTier: .tier2DeepSteer,
                    proposedRouteLabel: routeLabel,
                    action: .approveTool(
                        toolCallID: approval.toolCallID,
                        toolName: approval.toolName,
                        summary: approval.summary,
                        argumentsJSON: approval.argumentsJSON
                    ),
                    title: "Approve `\(approval.toolName)` in \(s.projectName)?",
                    rationale: reason,
                    compilablePolicy: SymbolicPolicyEvaluator.compilePolicy(fromApproval: approval, session: s, capability: cap)
                )
                enqueuePending(pending, into: &state)
                await onEvent?(.pendingDecisionQueued(pending))
                return ("Queued approval review card for human confirmation (Supervised mode).", false)
            }

            do {
                try await bridge.resolvePendingApproval(sessionID: s.id, toolCallID: approval.toolCallID, approve: approve, feedback: reason)
                let receipt = IncidentDecision(
                    sessionID: s.id,
                    sessionTitle: s.title,
                    projectName: s.projectName,
                    eventLabel: event.kindLabel,
                    tier: .tier2DeepSteer,
                    routeLabel: routeLabel,
                    capability: cap,
                    outcome: approve ? .approvedTool : .deniedTool,
                    actionSummary: "\(approve ? "Approved" : "Denied") `\(approval.toolName)`",
                    rationale: reason,
                    tokensUsed: tokensUsed,
                    latencyMs: elapsedMs(since: startedAt)
                )
                recordReceipt(receipt, into: &state)
                await onEvent?(.receiptRecorded(receipt))
                return ("\(approve ? "Approved" : "Denied") `\(approval.toolName)` on \(s.title).", true)
            } catch {
                return ("Failed resolving approval: \(error.localizedDescription)", false)
            }

        case "send_session_steering":
            guard let s = targetSession else { return ("Session not found: \(sid)", false) }
            let message = (args["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let reason = (args["reason"] as? String) ?? "Tier-2 steering"
            guard !message.isEmpty else { return ("Steering message cannot be empty.", false) }

            let trust = state.trustMatrix.trustLevel(for: .routineSteering)
            if !forceDirectExecution && state.config.mode != .enforced && trust != .autonomous {
                let pending = PendingHumanDecision(
                    sessionID: s.id,
                    sessionTitle: s.title,
                    projectName: s.projectName,
                    workspacePath: s.workspacePath,
                    capability: .routineSteering,
                    proposedByTier: .tier2DeepSteer,
                    proposedRouteLabel: routeLabel,
                    action: .sendSteering(message: message),
                    title: "Send steering to \(s.title)?",
                    rationale: "\(reason)\n\nProposed reply: \"\(message)\""
                )
                enqueuePending(pending, into: &state)
                await onEvent?(.pendingDecisionQueued(pending))
                return ("Queued steering proposal for human review (Supervised mode).", false)
            }

            do {
                try await bridge.sendMessageToSession(sessionID: s.id, message: message, archonAuthorLabel: "Archon · Tier 2")
                let receipt = IncidentDecision(
                    sessionID: s.id,
                    sessionTitle: s.title,
                    projectName: s.projectName,
                    eventLabel: event.kindLabel,
                    tier: .tier2DeepSteer,
                    routeLabel: routeLabel,
                    capability: .routineSteering,
                    outcome: .steeredSession,
                    actionSummary: "Sent steering to \(s.title)",
                    rationale: reason,
                    tokensUsed: tokensUsed,
                    latencyMs: elapsedMs(since: startedAt)
                )
                recordReceipt(receipt, into: &state)
                await onEvent?(.receiptRecorded(receipt))
                return ("Sent steering message to \(s.title).", true)
            } catch {
                return ("Failed sending message: \(error.localizedDescription)", false)
            }

        case "retry_failed_session":
            guard let s = targetSession else { return ("Session not found: \(sid)", false) }
            let guidance = args["guidance"] as? String
            do {
                try await bridge.retrySession(sessionID: s.id, guidance: guidance, archonAuthorLabel: "Archon · Retry")
                state.runtime.sessionRetryCounts[s.id, default: 0] += 1
                let receipt = IncidentDecision(
                    sessionID: s.id,
                    sessionTitle: s.title,
                    projectName: s.projectName,
                    eventLabel: event.kindLabel,
                    tier: .tier2DeepSteer,
                    routeLabel: routeLabel,
                    capability: .transientErrorRecovery,
                    outcome: .retriedTransient,
                    actionSummary: "Retried failed session \(s.title)",
                    rationale: guidance ?? "Retried failed session.",
                    tokensUsed: tokensUsed,
                    latencyMs: elapsedMs(since: startedAt)
                )
                recordReceipt(receipt, into: &state)
                await onEvent?(.receiptRecorded(receipt))
                return ("Retried session \(s.title).", true)
            } catch {
                return ("Failed retrying session: \(error.localizedDescription)", false)
            }

        case "escalate_to_human":
            let s = targetSession
            let reason = (args["reason"] as? String) ?? "Requires human review"
            let receipt = IncidentDecision(
                sessionID: s?.id ?? sid,
                sessionTitle: s?.title ?? "Session",
                projectName: s?.projectName ?? "Workspace",
                eventLabel: event.kindLabel,
                tier: .tier2DeepSteer,
                routeLabel: routeLabel,
                capability: .routineSteering,
                outcome: .awaitingHuman,
                actionSummary: "Escalated to human",
                rationale: reason,
                tokensUsed: tokensUsed,
                latencyMs: elapsedMs(since: startedAt)
            )
            recordReceipt(receipt, into: &state)
            await onEvent?(.receiptRecorded(receipt))
            return ("Escalated to human.", true)

        default:
            return ("Unknown tool `\(call.name)`.", false)
        }
    }

    // MARK: - Shared Action Executor & Helpers

    private func executeAction(
        action: PendingActionPayload,
        capability: ArchonCapability,
        tier: DecisionTier,
        routeLabel: String,
        event: SupervisionEvent,
        session: WatchedSessionSnapshot,
        matchedPolicy: CompiledPolicyRule?,
        rationale: String,
        tokensUsed: Int,
        tokensSaved: Int,
        startedAt: Date,
        state: inout ArchonKernelSnapshot,
        bridge: ArchonHostBridge,
        onEvent: (@Sendable (KernelStreamEvent) async -> Void)?
    ) async -> String {
        if let polID = matchedPolicy?.id,
           let idx = state.policies.firstIndex(where: { $0.id == polID }) {
            state.policies[idx].hitCount += 1
            state.policies[idx].lastMatchedAt = Date()
        }

        do {
            let outcomeKind: IncidentOutcomeKind
            let summary: String
            switch action {
            case .approveTool(let toolCallID, let toolName, _, _):
                try await bridge.resolvePendingApproval(sessionID: session.id, toolCallID: toolCallID, approve: true, feedback: rationale)
                outcomeKind = .approvedTool
                summary = "Approved `\(toolName)`"

            case .sendSteering(let message):
                try await bridge.sendMessageToSession(sessionID: session.id, message: message, archonAuthorLabel: "Archon · Policy")
                outcomeKind = .steeredSession
                summary = "Sent steering to \(session.title)"

            case .retrySession(let guidance):
                try await bridge.retrySession(sessionID: session.id, guidance: guidance, archonAuthorLabel: "Archon · Auto-Retry")
                state.runtime.sessionRetryCounts[session.id, default: 0] += 1
                outcomeKind = .retriedTransient
                summary = "Auto-retried \(session.title)"

            case .verifyAndNudge(let cmd):
                if let wp = session.workspacePath, !wp.isEmpty {
                    let wsURL = URL(fileURLWithPath: wp, isDirectory: true)
                    let resolvedCmd = cmd ?? MechanicalVerificationGate.detectVerificationCommand(
                        workspaceURL: wsURL,
                        projectName: session.projectName,
                        customOverrides: state.config.verificationCommandsByProject
                    )
                    if let resolvedCmd, let v = await MechanicalVerificationGate.verify(workspaceURL: wsURL, command: resolvedCmd) {
                        if v.passed {
                            outcomeKind = .verifiedPassed
                            summary = "Verified `\(resolvedCmd)` (exit 0)"
                        } else {
                            let fb = MechanicalVerificationGate.buildDeterministicFailureFeedback(receipt: v)
                            try await bridge.sendMessageToSession(sessionID: session.id, message: fb, archonAuthorLabel: "Archon · Verifier")
                            outcomeKind = .verificationFailedNudged
                            summary = "Caught failing `\(resolvedCmd)` (exit \(v.exitCode))"
                        }
                        let receipt = IncidentDecision(
                            sessionID: session.id,
                            sessionTitle: session.title,
                            projectName: session.projectName,
                            eventLabel: event.kindLabel,
                            tier: tier,
                            routeLabel: routeLabel,
                            capability: capability,
                            outcome: outcomeKind,
                            matchedPolicyID: matchedPolicy?.id,
                            matchedPolicyName: matchedPolicy?.name,
                            actionSummary: summary,
                            rationale: rationale,
                            verification: v,
                            tokensUsed: tokensUsed,
                            estimatedTokensSaved: tokensSaved,
                            latencyMs: elapsedMs(since: startedAt)
                        )
                        recordReceipt(receipt, into: &state)
                        await onEvent?(.receiptRecorded(receipt))
                        return "\(outcomeKind.displayName): \(summary)"
                    }
                }
                outcomeKind = .noAction
                summary = "No verification command configured"
            }

            let receipt = IncidentDecision(
                sessionID: session.id,
                sessionTitle: session.title,
                projectName: session.projectName,
                eventLabel: event.kindLabel,
                tier: tier,
                routeLabel: routeLabel,
                capability: capability,
                outcome: outcomeKind,
                matchedPolicyID: matchedPolicy?.id,
                matchedPolicyName: matchedPolicy?.name,
                actionSummary: summary,
                rationale: rationale,
                tokensUsed: tokensUsed,
                estimatedTokensSaved: tokensSaved,
                latencyMs: elapsedMs(since: startedAt)
            )
            recordReceipt(receipt, into: &state)
            await onEvent?(.receiptRecorded(receipt))
            return "\(outcomeKind.displayName): \(summary)"
        } catch {
            let receipt = IncidentDecision(
                sessionID: session.id,
                sessionTitle: session.title,
                projectName: session.projectName,
                eventLabel: event.kindLabel,
                tier: tier,
                routeLabel: routeLabel,
                capability: capability,
                outcome: .awaitingHuman,
                matchedPolicyID: matchedPolicy?.id,
                matchedPolicyName: matchedPolicy?.name,
                actionSummary: "Action could not execute automatically",
                rationale: error.localizedDescription,
                tokensUsed: tokensUsed,
                latencyMs: elapsedMs(since: startedAt)
            )
            recordReceipt(receipt, into: &state)
            await onEvent?(.receiptRecorded(receipt))
            return "Escalated: \(error.localizedDescription)"
        }
    }

    private func selectTargetSessions(
        for event: SupervisionEvent,
        allSessions: [WatchedSessionSnapshot],
        config: ArchonConfig,
        forceDirect: Bool
    ) -> [WatchedSessionSnapshot] {
        switch event {
        case .approvalRequested(let sid),
             .sessionFailed(let sid, _),
             .sessionStopped(let sid),
             .sessionClaimedComplete(let sid),
             .manualInspect(let sid),
             .manualVerifyWorkspace(let sid):
            guard let match = allSessions.first(where: { $0.id == sid }) else { return [] }
            if !forceDirect && !SymbolicPolicyEvaluator.isSessionInFocus(match, config: config) {
                return []
            }
            return [match]

        case .manualInspectFocus:
            return allSessions
                .filter { $0.status != .running && SymbolicPolicyEvaluator.isSessionInFocus($0, config: config) }
                .sorted { lhs, rhs in
                    let lUrgent = lhs.pendingApproval != nil || lhs.status == .failed
                    let rUrgent = rhs.pendingApproval != nil || rhs.status == .failed
                    if lUrgent != rUrgent { return lUrgent }
                    return lhs.lastStoppedAt > rhs.lastStoppedAt
                }
                .prefix(8)
                .map { $0 }

        case .manualCommand:
            return []
        }
    }

    private func activeTier2Routes(
        state: ArchonKernelSnapshot,
        bridge: ArchonHostBridge
    ) async -> [(ref: ArchonRouteRef, config: LocalEndpointConfig)] {
        let nowTs = Date().timeIntervalSince1970
        let all = await bridge.resolveTier2Endpoints(
            primary: state.config.tier2PrimaryRoute,
            fallbacks: state.config.tier2FallbackRoutes
        )
        let cooled = all.filter { (state.runtime.routeCooldownUntilEpoch[$0.ref.id] ?? 0) <= nowTs }
        return cooled.isEmpty ? all : cooled
    }

    private func pruneCooldowns(_ runtime: inout ArchonRuntimeState) {
        let now = Date().timeIntervalSince1970
        runtime.routeCooldownUntilEpoch = runtime.routeCooldownUntilEpoch.filter { $0.value > now }
    }

    private func recordReceipt(_ receipt: IncidentDecision, into state: inout ArchonKernelSnapshot) {
        state.receipts.insert(receipt, at: 0)
        if state.receipts.count > 400 {
            state.receipts = Array(state.receipts.prefix(400))
        }
        state.stats.record(receipt)
    }

    private func enqueuePending(_ pending: PendingHumanDecision, into state: inout ArchonKernelSnapshot) {
        // Deduplicate pending cards for the same session + action title so rapid events never spam the UI.
        if state.pendingDecisions.contains(where: { $0.status == .pending && $0.sessionID == pending.sessionID && $0.title == pending.title }) {
            return
        }
        state.pendingDecisions.insert(pending, at: 0)
        if state.pendingDecisions.count > 100 {
            state.pendingDecisions = Array(state.pendingDecisions.prefix(100))
        }
    }

    private func elapsedMs(since start: Date) -> Int {
        max(1, Int(Date().timeIntervalSince(start) * 1000.0))
    }

    /// Computes the unread sidebar digest from immutable `IncidentDecision` receipts since `lastReadAt`.
    public static func computeUnreadDigest(receipts: [IncidentDecision], lastReadAt: Date?) -> ArchonUnreadDigest {
        let unread = receipts.filter { entry in
            guard entry.outcome.countsAsActed || entry.outcome.countsAsNeedsHuman else { return false }
            if let lastReadAt { return entry.timestamp > lastReadAt }
            return true
        }
        let acted = unread.count(where: { $0.outcome.countsAsActed })
        let needsYou = unread.count(where: { $0.outcome.countsAsNeedsHuman })
        return ArchonUnreadDigest(actedCount: acted, needsYouCount: needsYou, items: Array(unread.prefix(8)))
    }
}

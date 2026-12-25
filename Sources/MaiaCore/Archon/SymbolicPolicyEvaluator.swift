import Foundation

/// Outcome of pure Tier-0 symbolic evaluation (runs synchronously in <5ms with zero LLM tokens).
public enum SymbolicEvaluationResult: Sendable {
    /// Hard safety block (no policy or LLM may override).
    case hardBlocked(capability: ArchonCapability, reason: String)
    /// Matched a compiled user policy rule or autonomous Tier-0 built-in handler.
    case executeImmediately(
        capability: ArchonCapability,
        action: PendingActionPayload,
        matchedPolicy: CompiledPolicyRule?,
        rationale: String
    )
    /// Safe under `ArchonSafetyGuard`, but capability is `.askFirst` or `.alwaysAsk` (queues a human review card with 1-click policy compiler).
    case queueForHuman(
        capability: ArchonCapability,
        action: PendingActionPayload,
        title: String,
        rationale: String,
        compilablePolicy: CompiledPolicyRule?
    )
    /// Event cannot be decided purely symbolically; hand off to Tier 1 Fast Triage -> Tier 2 Deep Steering.
    case escalateToNeuralCascade(capability: ArchonCapability, reason: String)
    /// Nothing actionable on this session right now (0 tokens spent).
    case ignore(reason: String)
}

/// Pure, deterministic Tier-0 Neuro-Symbolic Policy Evaluator & Rule Compiler.
/// Evaluates `ArchonSafetyGuard`, user `CompiledPolicyRule`s, transient failure patterns,
/// and the Per-Capability `CapabilityTrustMatrix` with zero LLM calls.
public enum SymbolicPolicyEvaluator {
    public static let defaultMaxTransientRetries = 2
    public static let estimatedTokensPerAvoidedLLMTurn = 1_200

    private static let transientErrorMarkers: [String] = [
        "429", "rate limit", "too many requests", "timed out", "timeout",
        "econnreset", "connection reset", "connection refused", "network connection was lost",
        "502 bad gateway", "503 service unavailable", "504 gateway timeout",
        "overloaded", "temporarily unavailable", "stream closed unexpectedly",
        "unexpected eof", "broken pipe",
    ]

    /// Checks whether a session sits inside Archon's configured focus scope.
    public static func isSessionInFocus(_ session: WatchedSessionSnapshot, config: ArchonConfig) -> Bool {
        if config.isPinnedOnlyEffective && !session.pinned {
            return false
        }
        if let watchedPaths = config.effectiveWatchedProjectPaths {
            if watchedPaths.isEmpty { return false }
            let normalizedSet = Set(watchedPaths.map { URL(fileURLWithPath: $0).standardizedFileURL.path })
            let normalizedSessionPath = session.workspacePath.map { URL(fileURLWithPath: $0).standardizedFileURL.path } ?? ""
            if !normalizedSet.contains(normalizedSessionPath) && !watchedPaths.contains(session.projectName) {
                return false
            }
        }
        return true
    }

    /// Evaluates a live `SupervisionEvent` on a target `WatchedSessionSnapshot` deterministically at Tier 0.
    public static func evaluate(
        event: SupervisionEvent,
        session: WatchedSessionSnapshot,
        config: ArchonConfig,
        trustMatrix: CapabilityTrustMatrix,
        policies: [CompiledPolicyRule],
        runtime: ArchonRuntimeState,
        forceDirectExecution: Bool = false
    ) -> SymbolicEvaluationResult {
        switch event {
        case .approvalRequested:
            return evaluatePendingApproval(
                session: session,
                config: config,
                trustMatrix: trustMatrix,
                policies: policies,
                forceDirectExecution: forceDirectExecution
            )

        case .sessionFailed(_, let explicitError):
            let errText = explicitError ?? session.lastError ?? ""
            return evaluateFailure(
                session: session,
                errorText: errText,
                config: config,
                trustMatrix: trustMatrix,
                policies: policies,
                runtime: runtime,
                forceDirectExecution: forceDirectExecution
            )

        case .sessionClaimedComplete, .manualVerifyWorkspace:
            // Completion verification runs through `MechanicalVerificationGate` first; check if a policy overrides or gates it.
            if let matched = matchPolicy(
                trigger: .sessionCompleted,
                session: session,
                approval: nil,
                errorText: nil,
                policies: policies
            ) {
                return applyMatchedPolicy(
                    matched,
                    capability: .verificationAutoFix,
                    session: session,
                    config: config,
                    trustMatrix: trustMatrix,
                    forceDirectExecution: forceDirectExecution
                )
            }
            return .escalateToNeuralCascade(
                capability: .verificationAutoFix,
                reason: "Completion verification ready for mechanical repo check."
            )

        case .sessionStopped, .manualInspect, .manualInspectFocus:
            if session.pendingApproval != nil {
                return evaluatePendingApproval(
                    session: session,
                    config: config,
                    trustMatrix: trustMatrix,
                    policies: policies,
                    forceDirectExecution: forceDirectExecution
                )
            }
            if session.status == .failed, let err = session.lastError, !err.isEmpty {
                return evaluateFailure(
                    session: session,
                    errorText: err,
                    config: config,
                    trustMatrix: trustMatrix,
                    policies: policies,
                    runtime: runtime,
                    forceDirectExecution: forceDirectExecution
                )
            }
            if session.status == .running {
                return .ignore(reason: "Session is actively running.")
            }
            // Check compiled steering policies before invoking Tier 1 / Tier 2 LLM.
            if let matched = matchPolicy(
                trigger: .sessionStopped,
                session: session,
                approval: nil,
                errorText: nil,
                policies: policies
            ) {
                return applyMatchedPolicy(
                    matched,
                    capability: .routineSteering,
                    session: session,
                    config: config,
                    trustMatrix: trustMatrix,
                    forceDirectExecution: forceDirectExecution
                )
            }
            // Prevent infinite nudge ping-pong when Archon was the last sender and the agent stopped identically.
            if session.lastSenderIsArchon && !forceDirectExecution {
                return .ignore(reason: "Archon sent the last turn; leaving session for human review to avoid looping.")
            }
            let lastText = (session.lastAssistantText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !lastText.isEmpty else {
                return .ignore(reason: "Session has no assistant output to evaluate.")
            }
            return .escalateToNeuralCascade(
                capability: .routineSteering,
                reason: "Ambiguous stopped session requires Tier-1 structured triage."
            )

        case .manualCommand:
            return .escalateToNeuralCascade(capability: .routineSteering, reason: "Direct user command routed to Tier 2.")
        }
    }

    // MARK: - Pending Tool Approval Evaluation

    private static func evaluatePendingApproval(
        session: WatchedSessionSnapshot,
        config: ArchonConfig,
        trustMatrix: CapabilityTrustMatrix,
        policies: [CompiledPolicyRule],
        forceDirectExecution: Bool
    ) -> SymbolicEvaluationResult {
        guard let approval = session.pendingApproval else {
            return .ignore(reason: "No pending tool approval on session.")
        }

        // 1. Unconditional Tier-0 Hard Safety Guard FIRST. Nothing can ever bypass this.
        let (capability, verdict) = ArchonSafetyGuard.inspect(approval: approval, workspacePath: session.workspacePath)
        if verdict.isBlocked || capability.isPermanentlyLocked {
            return .hardBlocked(capability: .destructiveOrExternal, reason: verdict.summary)
        }

        let payload = PendingActionPayload.approveTool(
            toolCallID: approval.toolCallID,
            toolName: approval.toolName,
            summary: approval.summary,
            argumentsJSON: approval.argumentsJSON
        )

        // 2. Check compiled user policies (highest priority & most specific scope wins).
        if let matched = matchPolicy(
            trigger: .toolApproval,
            session: session,
            approval: approval,
            errorText: nil,
            policies: policies
        ) {
            return applyMatchedPolicy(
                matched,
                capability: capability,
                session: session,
                config: config,
                trustMatrix: trustMatrix,
                forceDirectExecution: forceDirectExecution
            )
        }

        // 3. Evaluate Per-Capability Trust Matrix.
        let trust = trustMatrix.trustLevel(for: capability)
        if forceDirectExecution || trust == .autonomous {
            return .executeImmediately(
                capability: capability,
                action: payload,
                matchedPolicy: nil,
                rationale: "\(verdict.summary) Auto-approved via Trust Matrix (\(capability.displayName): Autonomous)."
            )
        }

        // 4. Capability is `.askFirst` or `.alwaysAsk`: queue a structured human card with 1-click policy compilation (0 LLM tokens!).
        let compilable = trust == .askFirst
            ? compilePolicy(fromApproval: approval, session: session, capability: capability)
            : nil

        return .queueForHuman(
            capability: capability,
            action: payload,
            title: "Approve `\(approval.toolName)` in \(session.projectName)?",
            rationale: "\(verdict.summary) Trust Matrix for \(capability.displayName) is set to \(trust.displayName).",
            compilablePolicy: compilable
        )
    }

    // MARK: - Failure & Deterministic Transient Recovery

    private static func evaluateFailure(
        session: WatchedSessionSnapshot,
        errorText: String,
        config: ArchonConfig,
        trustMatrix: CapabilityTrustMatrix,
        policies: [CompiledPolicyRule],
        runtime: ArchonRuntimeState,
        forceDirectExecution: Bool
    ) -> SymbolicEvaluationResult {
        let trimmedErr = errorText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedErr.isEmpty else {
            return .ignore(reason: "No failure detail recorded.")
        }

        if let matched = matchPolicy(
            trigger: .sessionFailed,
            session: session,
            approval: nil,
            errorText: trimmedErr,
            policies: policies
        ) {
            return applyMatchedPolicy(
                matched,
                capability: .transientErrorRecovery,
                session: session,
                config: config,
                trustMatrix: trustMatrix,
                forceDirectExecution: forceDirectExecution
            )
        }

        let currentRetries = runtime.sessionRetryCounts[session.id] ?? 0
        if isTransientFailure(trimmedErr) {
            if currentRetries >= defaultMaxTransientRetries && !forceDirectExecution {
                return .queueForHuman(
                    capability: .transientErrorRecovery,
                    action: .retrySession(guidance: nil),
                    title: "Retry budget reached in \(session.projectName)",
                    rationale: "Session hit transient error `\(trimmedErr.prefix(100))` after \(currentRetries) automatic retries; escalating to you.",
                    compilablePolicy: nil
                )
            }
            let trust = trustMatrix.trustLevel(for: .transientErrorRecovery)
            if forceDirectExecution || trust == .autonomous {
                return .executeImmediately(
                    capability: .transientErrorRecovery,
                    action: .retrySession(guidance: "Resume cleanly from the interrupted step after the transient transport error."),
                    matchedPolicy: nil,
                    rationale: "Transient error detected (`\(trimmedErr.prefix(90))`); automatic retry \(currentRetries + 1)/\(defaultMaxTransientRetries)."
                )
            }
            return .queueForHuman(
                capability: .transientErrorRecovery,
                action: .retrySession(guidance: "Resume cleanly from the interrupted step after the transient transport error."),
                title: "Retry failed run in \(session.projectName)?",
                rationale: "Transient failure detected (`\(trimmedErr.prefix(90))`).",
                compilablePolicy: CompiledPolicyRule(
                    name: "Auto-retry transient failures in \(session.projectName)",
                    scope: .project(session.projectName),
                    trigger: .sessionFailed,
                    matcher: PolicyMatcher(errorSubstrings: [firstMatchedTransientMarker(in: trimmedErr) ?? "timeout"]),
                    effect: .retryWithBackoff(maxAttempts: 2, guidance: nil)
                )
            )
        }

        // Non-transient failure (e.g., compile error or logic crash): escalate to neural triage to diagnose or steer.
        return .escalateToNeuralCascade(
            capability: .routineSteering,
            reason: "Non-transient failure requires triage: \(trimmedErr.prefix(100))"
        )
    }

    public static func isTransientFailure(_ text: String) -> Bool {
        firstMatchedTransientMarker(in: text) != nil
    }

    private static func firstMatchedTransientMarker(in text: String) -> String? {
        let lower = text.lowercased()
        return transientErrorMarkers.first { lower.contains($0) }
    }

    // MARK: - Compiled Policy Matcher

    /// Finds the highest-priority, most-specific enabled `CompiledPolicyRule` matching the current event.
    public static func matchPolicy(
        trigger: PolicyTriggerKind,
        session: WatchedSessionSnapshot,
        approval: WatchedPendingApproval?,
        errorText: String?,
        policies: [CompiledPolicyRule]
    ) -> CompiledPolicyRule? {
        let ordered = policies
            .filter { $0.enabled && $0.trigger == trigger && $0.scope.matches(session: session) && !$0.matcher.isEmpty }
            .sorted { lhs, rhs in
                if lhs.scope.specificityRank != rhs.scope.specificityRank {
                    return lhs.scope.specificityRank > rhs.scope.specificityRank
                }
                if lhs.priority != rhs.priority {
                    return lhs.priority > rhs.priority
                }
                return lhs.createdAt > rhs.createdAt
            }

        for rule in ordered {
            if matches(rule.matcher, session: session, approval: approval, errorText: errorText) {
                return rule
            }
        }
        return nil
    }

    public static func matches(
        _ matcher: PolicyMatcher,
        session: WatchedSessionSnapshot,
        approval: WatchedPendingApproval?,
        errorText: String?
    ) -> Bool {
        if !matcher.toolNames.isEmpty {
            guard let tool = approval?.toolName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                  matcher.toolNames.contains(where: { $0.lowercased() == tool }) else {
                return false
            }
        }

        if !matcher.commandPrefixes.isEmpty {
            guard let approval else { return false }
            let cmd = ArchonSafetyGuard.extractCommand(from: approval.argumentsJSON, fallbackSummary: approval.summary)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            // Never match command-prefix policies if shell metacharacters try to smuggle extra commands.
            guard ArchonSafetyGuard.matchHardBlockedShell(cmd) == nil,
                  !cmd.contains("`"), !cmd.contains("$("), !cmd.contains("|"), !cmd.contains(">") else {
                return false
            }
            let lowerCmd = cmd.lowercased()
            let segments = lowerCmd
                .replacingOccurrences(of: "&&", with: "\n")
                .replacingOccurrences(of: ";", with: "\n")
                .split(separator: "\n")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            guard !segments.isEmpty else { return false }
            let allMatch = segments.allSatisfy { seg in
                if seg.hasPrefix("cd ") { return true }
                return matcher.commandPrefixes.contains { prefix in
                    let p = prefix.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                    return !p.isEmpty && (seg == p || seg.hasPrefix(p + " ") || seg.hasPrefix(p))
                }
            }
            if !allMatch { return false }
        }

        if !matcher.pathPrefixes.isEmpty {
            guard let approval,
                  let path = ArchonSafetyGuard.extractPath(from: approval.argumentsJSON) else {
                return false
            }
            guard !ArchonSafetyGuard.isSensitivePath(path) else { return false }
            let normalized = path.trimmingCharacters(in: .whitespacesAndNewlines)
            let matchedPath = matcher.pathPrefixes.contains { prefix in
                let p = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
                return !p.isEmpty && (normalized == p || normalized.hasPrefix(p))
            }
            if !matchedPath { return false }
        }

        if !matcher.errorSubstrings.isEmpty {
            let haystack = (errorText ?? session.lastError ?? "").lowercased()
            guard !haystack.isEmpty,
                  matcher.errorSubstrings.contains(where: { !$0.isEmpty && haystack.contains($0.lowercased()) }) else {
                return false
            }
        }

        if !matcher.messageSubstrings.isEmpty {
            let haystack = (session.lastAssistantText ?? "").lowercased()
            guard !haystack.isEmpty,
                  matcher.messageSubstrings.contains(where: { !$0.isEmpty && haystack.contains($0.lowercased()) }) else {
                return false
            }
        }

        return true
    }

    private static func applyMatchedPolicy(
        _ rule: CompiledPolicyRule,
        capability: ArchonCapability,
        session: WatchedSessionSnapshot,
        config: ArchonConfig,
        trustMatrix: CapabilityTrustMatrix,
        forceDirectExecution: Bool
    ) -> SymbolicEvaluationResult {
        switch rule.effect {
        case .allowTool(let note):
            guard let approval = session.pendingApproval else {
                return .ignore(reason: "Policy `\(rule.name)` matched without a pending approval.")
            }
            let payload = PendingActionPayload.approveTool(
                toolCallID: approval.toolCallID,
                toolName: approval.toolName,
                summary: approval.summary,
                argumentsJSON: approval.argumentsJSON
            )
            // Explicit compiled allow policies execute directly at Tier 0 (except in `.paused` mode).
            if forceDirectExecution || config.mode != .paused {
                let extra = note.map { " (\($0))" } ?? ""
                return .executeImmediately(
                    capability: capability,
                    action: payload,
                    matchedPolicy: rule,
                    rationale: "Matched compiled policy \"\(rule.name)\"\(extra)."
                )
            }
            return .queueForHuman(
                capability: capability,
                action: payload,
                title: "Approve via policy \"\(rule.name)\"?",
                rationale: "Kernel is paused; review before executing.",
                compilablePolicy: nil
            )

        case .denyTool(let reason):
            return .hardBlocked(capability: capability, reason: "Denied by policy \"\(rule.name)\": \(reason)")

        case .retryWithBackoff(_, let guidance):
            return .executeImmediately(
                capability: .transientErrorRecovery,
                action: .retrySession(guidance: guidance),
                matchedPolicy: rule,
                rationale: "Matched compiled retry policy \"\(rule.name)\"."
            )

        case .sendSteering(let message):
            return .executeImmediately(
                capability: .routineSteering,
                action: .sendSteering(message: message),
                matchedPolicy: rule,
                rationale: "Matched compiled steering policy \"\(rule.name)\"."
            )

        case .runVerificationAndNudgeOnFailure(let command):
            return .executeImmediately(
                capability: .verificationAutoFix,
                action: .verifyAndNudge(command: command),
                matchedPolicy: rule,
                rationale: "Matched compiled verification policy \"\(rule.name)\"."
            )

        case .escalateToHuman(let reason):
            let payload: PendingActionPayload
            if let approval = session.pendingApproval {
                payload = .approveTool(
                    toolCallID: approval.toolCallID,
                    toolName: approval.toolName,
                    summary: approval.summary,
                    argumentsJSON: approval.argumentsJSON
                )
            } else {
                payload = .sendSteering(message: "")
            }
            return .queueForHuman(
                capability: capability,
                action: payload,
                title: "Escalated by policy \"\(rule.name)\"",
                rationale: reason,
                compilablePolicy: nil
            )
        }
    }

    // MARK: - 1-Click Deterministic Rule Compiler

    /// Deterministically compiles a narrow, workspace-safe `CompiledPolicyRule` from an approved tool call.
    public static func compilePolicy(
        fromApproval approval: WatchedPendingApproval,
        session: WatchedSessionSnapshot,
        capability: ArchonCapability
    ) -> CompiledPolicyRule? {
        guard !capability.isPermanentlyLocked else { return nil }
        let tool = approval.toolName.trimmingCharacters(in: .whitespacesAndNewlines)
        let scope: PolicyScope = session.workspacePath.map { .workspace($0) } ?? .project(session.projectName)

        if capability == .buildAndTest {
            let cmd = ArchonSafetyGuard.extractCommand(from: approval.argumentsJSON, fallbackSummary: approval.summary)
            let tokens = cmd.split(whereSeparator: \.isWhitespace).prefix(2).map(String.init)
            let prefix = tokens.joined(separator: " ")
            guard !prefix.isEmpty, ArchonSafetyGuard.isSafeBuildOrTestCommand(prefix) else { return nil }
            return CompiledPolicyRule(
                name: "Allow `\(prefix)` in \(session.projectName)",
                scope: scope,
                trigger: .toolApproval,
                matcher: PolicyMatcher(toolNames: [tool], commandPrefixes: [prefix]),
                verification: .workspaceScopeOnly,
                effect: .allowTool(note: "Compiled from approved build/test command")
            )
        }

        if capability == .scopedFileEdits {
            let rawPath = ArchonSafetyGuard.extractPath(from: approval.argumentsJSON) ?? ""
            let dirPrefix: String = {
                guard !rawPath.isEmpty else { return "" }
                let parts = rawPath.split(separator: "/")
                if parts.count >= 2 { return parts.dropLast().joined(separator: "/") + "/" }
                return rawPath
            }()
            let matcher = PolicyMatcher(
                toolNames: [tool],
                pathPrefixes: dirPrefix.isEmpty ? [] : [dirPrefix]
            )
            return CompiledPolicyRule(
                name: dirPrefix.isEmpty
                    ? "Allow `\(tool)` edits in \(session.projectName)"
                    : "Allow `\(tool)` under `\(dirPrefix)`",
                scope: scope,
                trigger: .toolApproval,
                matcher: matcher,
                verification: .workspaceScopeOnly,
                effect: .allowTool(note: "Compiled from approved workspace edit")
            )
        }

        if capability == .readInspection {
            return CompiledPolicyRule(
                name: "Allow read-only `\(tool)`",
                scope: .global,
                trigger: .toolApproval,
                matcher: PolicyMatcher(toolNames: [tool]),
                effect: .allowTool(note: "Read-only inspection")
            )
        }

        return nil
    }

    // MARK: - Inline Code Studio Discovery Offer (Zero LLM Tokens)

    /// Surfaces a quiet "Archon can handle this · Delegate" banner in Code Studio when the Tier-0 symbolic engine
    /// recognizes a safe approval, transient failure, or matching compiled policy.
    public static func matchInlineOffer(
        for session: WatchedSessionSnapshot,
        config: ArchonConfig,
        trustMatrix: CapabilityTrustMatrix,
        policies: [CompiledPolicyRule]
    ) -> ArchonDiscoveryOffer? {
        guard config.offerInlineDelegate, session.status != .running else { return nil }

        if let approval = session.pendingApproval {
            let (cap, verdict) = ArchonSafetyGuard.inspect(approval: approval, workspacePath: session.workspacePath)
            guard !verdict.isBlocked, !cap.isPermanentlyLocked else { return nil }
            let matched = matchPolicy(trigger: .toolApproval, session: session, approval: approval, errorText: nil, policies: policies)
            return ArchonDiscoveryOffer(
                sessionID: session.id,
                matchedRuleTitle: matched?.name ?? cap.displayName,
                reason: verdict.summary,
                isPendingApproval: true,
                capability: cap
            )
        }

        if session.status == .failed, let err = session.lastError, isTransientFailure(err) {
            return ArchonDiscoveryOffer(
                sessionID: session.id,
                matchedRuleTitle: "Transient Error Recovery",
                reason: "Retry transient failure automatically via Tier 0.",
                isPendingApproval: false,
                capability: .transientErrorRecovery
            )
        }

        if let matched = matchPolicy(trigger: .sessionStopped, session: session, approval: nil, errorText: nil, policies: policies) {
            return ArchonDiscoveryOffer(
                sessionID: session.id,
                matchedRuleTitle: matched.name,
                reason: matched.effect.summary,
                isPendingApproval: false,
                capability: .routineSteering
            )
        }

        return nil
    }
}

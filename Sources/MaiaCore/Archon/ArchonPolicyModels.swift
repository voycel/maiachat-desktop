import Foundation

// MARK: - Operational Modes & Per-Capability Trust Matrix

/// Top-level operational mode for MaiaChat's Neuro-Symbolic Archon Policy Kernel.
public enum ArchonKernelMode: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    /// Kernel does not wake on session events; manual inspections and direct commands still work.
    case paused
    /// Event-driven supervision: Tier-0 rules execute only for `.autonomous` capabilities; `.askFirst` items queue approval cards with 1-click policy compilation.
    case supervised
    /// Policy-enforced command: executes all allowed compiled policies and `.autonomous` / promoted capabilities automatically while hard-locking destructive/external tools.
    case enforced

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .paused: "Paused"
        case .supervised: "Supervised"
        case .enforced: "Enforced"
        }
    }

    public var subtitle: String {
        switch self {
        case .paused: "Manual commands only — zero automatic actions"
        case .supervised: "Auto-handles trusted capabilities; queues review cards with 1-click rule compilation"
        case .enforced: "Runs full Tier-0 → Tier-1 → Tier-2 policy cascade across watched sessions"
        }
    }
}

/// Orthogonal supervision capability governed independently in the Per-Capability Trust Matrix.
/// Unlike a single global graduation counter, trust is earned and enforced per capability.
public enum ArchonCapability: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case readInspection
    case buildAndTest
    case scopedFileEdits
    case transientErrorRecovery
    case routineSteering
    case verificationAutoFix
    case destructiveOrExternal

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .readInspection: "Read-Only Inspection"
        case .buildAndTest: "Workspace Build & Tests"
        case .scopedFileEdits: "Scoped File Edits"
        case .transientErrorRecovery: "Transient Error Retries"
        case .routineSteering: "Routine Agent Steering"
        case .verificationAutoFix: "Mechanical Verification Auto-Fix"
        case .destructiveOrExternal: "Destructive / Deploy / Secrets / GUI"
        }
    }

    public var description: String {
        switch self {
        case .readInspection: "Reading files, listing folders, git status/diff, and workspace search."
        case .buildAndTest: "Running allowlisted local build, lint, typecheck, and unit test commands."
        case .scopedFileEdits: "Writing or editing non-sensitive files strictly inside the active workspace."
        case .transientErrorRecovery: "Deterministic retry on 429 rate limits, network resets, or stream timeouts."
        case .routineSteering: "Answering routine agent follow-ups and nudging stalled coding turns."
        case .verificationAutoFix: "Running mechanical build/test checks on completion claims and feeding back real stderr."
        case .destructiveOrExternal: "Deletes, force-push, sudo, deploys, credentials, and GUI computer control."
        }
    }

    public var isPermanentlyLocked: Bool {
        self == .destructiveOrExternal
    }
}

/// Trust level assigned to an individual capability in the Trust Matrix.
public enum CapabilityTrustLevel: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    /// Cannot be automated under any configuration.
    case hardLocked
    /// Always escalates to human approval (never auto-promotes).
    case alwaysAsk
    /// Queues a human decision card with 1-click "Approve & Compile Auto-Rule" (can optionally auto-promote after clean confirmations).
    case askFirst
    /// Executes immediately at Tier 0 (or after Tier 1/2 verification) with an immutable Decision Receipt.
    case autonomous

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .hardLocked: "Hard Locked"
        case .alwaysAsk: "Always Ask"
        case .askFirst: "Ask First"
        case .autonomous: "Autonomous"
        }
    }
}

/// Per-capability trust configuration and observed clean confirmation history.
public struct CapabilityTrustEntry: Codable, Hashable, Sendable {
    public var level: CapabilityTrustLevel
    public var cleanApprovals: Int
    public var denials: Int
    /// Optional per-capability auto-promotion threshold (nil = never auto-promote without explicit click).
    public var autoPromoteAfter: Int?

    public init(
        level: CapabilityTrustLevel,
        cleanApprovals: Int = 0,
        denials: Int = 0,
        autoPromoteAfter: Int? = nil
    ) {
        self.level = level
        self.cleanApprovals = max(0, cleanApprovals)
        self.denials = max(0, denials)
        self.autoPromoteAfter = autoPromoteAfter
    }
}

/// Complete Per-Capability Trust Matrix replacing coarse global learning counters.
public struct CapabilityTrustMatrix: Codable, Hashable, Sendable {
    public var entries: [ArchonCapability: CapabilityTrustEntry]

    public init(entries: [ArchonCapability: CapabilityTrustEntry]? = nil) {
        var resolved = Self.defaultEntries
        if let entries {
            for (cap, entry) in entries {
                if cap.isPermanentlyLocked {
                    resolved[cap] = CapabilityTrustEntry(level: .hardLocked)
                } else {
                    resolved[cap] = entry
                }
            }
        }
        self.entries = resolved
    }

    public static var defaultEntries: [ArchonCapability: CapabilityTrustEntry] {
        [
            .readInspection: CapabilityTrustEntry(level: .autonomous),
            .transientErrorRecovery: CapabilityTrustEntry(level: .autonomous),
            .buildAndTest: CapabilityTrustEntry(level: .askFirst, autoPromoteAfter: 5),
            .scopedFileEdits: CapabilityTrustEntry(level: .askFirst, autoPromoteAfter: nil),
            .routineSteering: CapabilityTrustEntry(level: .askFirst, autoPromoteAfter: nil),
            .verificationAutoFix: CapabilityTrustEntry(level: .askFirst, autoPromoteAfter: 3),
            .destructiveOrExternal: CapabilityTrustEntry(level: .hardLocked),
        ]
    }

    public func entry(for capability: ArchonCapability) -> CapabilityTrustEntry {
        if capability.isPermanentlyLocked {
            return CapabilityTrustEntry(level: .hardLocked)
        }
        return entries[capability] ?? Self.defaultEntries[capability] ?? CapabilityTrustEntry(level: .alwaysAsk)
    }

    public func trustLevel(for capability: ArchonCapability) -> CapabilityTrustLevel {
        entry(for: capability).level
    }

    public mutating func setLevel(_ level: CapabilityTrustLevel, for capability: ArchonCapability) {
        guard !capability.isPermanentlyLocked else {
            entries[capability] = CapabilityTrustEntry(level: .hardLocked)
            return
        }
        var current = entry(for: capability)
        current.level = level == .hardLocked ? .alwaysAsk : level
        entries[capability] = current
    }

    /// Records a human decision on a capability and returns `true` if that capability cleanly graduated to `.autonomous`.
    @discardableResult
    public mutating func recordDecision(for capability: ArchonCapability, approved: Bool) -> Bool {
        guard !capability.isPermanentlyLocked else { return false }
        var current = entry(for: capability)
        if approved {
            current.cleanApprovals += 1
            if current.level == .askFirst,
               let threshold = current.autoPromoteAfter,
               threshold > 0,
               current.cleanApprovals >= threshold {
                current.level = .autonomous
                entries[capability] = current
                return true
            }
        } else {
            current.denials += 1
        }
        entries[capability] = current
        return false
    }
}

// MARK: - Compiled Symbolic Policies (Portable JSON Schema)

public enum PolicyScope: Codable, Hashable, Sendable {
    case global
    case project(String)
    case workspace(String)
    case session(String)

    public var specificityRank: Int {
        switch self {
        case .session: 4
        case .workspace: 3
        case .project: 2
        case .global: 1
        }
    }

    public var displayLabel: String {
        switch self {
        case .global: "Global"
        case .project(let name): "Project · \(name)"
        case .workspace(let path): "Workspace · \(URL(fileURLWithPath: path).lastPathComponent)"
        case .session(let id): "Session · \(id.prefix(8))"
        }
    }

    public func matches(session: WatchedSessionSnapshot) -> Bool {
        switch self {
        case .global:
            return true
        case .project(let name):
            return session.projectName.caseInsensitiveCompare(name) == .orderedSame
        case .workspace(let path):
            guard let ws = session.workspacePath, !ws.isEmpty else { return false }
            let lhs = URL(fileURLWithPath: ws).standardizedFileURL.path
            let rhs = URL(fileURLWithPath: path).standardizedFileURL.path
            return lhs == rhs
        case .session(let id):
            return session.id == id
        }
    }
}

public enum PolicyTriggerKind: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case toolApproval
    case sessionFailed
    case sessionStopped
    case sessionCompleted

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .toolApproval: "Tool Approval"
        case .sessionFailed: "Session Failure"
        case .sessionStopped: "Idle / Question"
        case .sessionCompleted: "Completion Check"
        }
    }
}

/// Pure symbolic matcher evaluated deterministically in <5ms with zero LLM tokens.
public struct PolicyMatcher: Codable, Hashable, Sendable {
    public var toolNames: [String]
    public var commandPrefixes: [String]
    public var pathPrefixes: [String]
    public var errorSubstrings: [String]
    public var messageSubstrings: [String]

    public init(
        toolNames: [String] = [],
        commandPrefixes: [String] = [],
        pathPrefixes: [String] = [],
        errorSubstrings: [String] = [],
        messageSubstrings: [String] = []
    ) {
        self.toolNames = toolNames
        self.commandPrefixes = commandPrefixes
        self.pathPrefixes = pathPrefixes
        self.errorSubstrings = errorSubstrings
        self.messageSubstrings = messageSubstrings
    }

    public var isEmpty: Bool {
        toolNames.isEmpty && commandPrefixes.isEmpty && pathPrefixes.isEmpty
            && errorSubstrings.isEmpty && messageSubstrings.isEmpty
    }
}

/// Optional mechanical verification step required before or after applying a policy effect.
public enum VerificationRequirement: Codable, Hashable, Sendable {
    case none
    case workspaceScopeOnly
    case runCommand(String)
}

/// Action executed deterministically when a `CompiledPolicyRule` matches.
public enum PolicyEffect: Codable, Hashable, Sendable {
    case allowTool(note: String?)
    case denyTool(reason: String)
    case retryWithBackoff(maxAttempts: Int, guidance: String?)
    case sendSteering(message: String)
    case runVerificationAndNudgeOnFailure(command: String?)
    case escalateToHuman(reason: String)

    public var summary: String {
        switch self {
        case .allowTool(let note): note?.isEmpty == false ? "Allow tool (\(note!))" : "Allow tool automatically"
        case .denyTool(let reason): "Deny tool: \(reason)"
        case .retryWithBackoff(let max, _): "Auto-retry up to \(max)×"
        case .sendSteering(let msg): "Send steering: \(msg)"
        case .runVerificationAndNudgeOnFailure(let cmd):
            cmd.map { "Verify with `\($0)` and auto-nudge on failure" } ?? "Run repo verification and auto-nudge on failure"
        case .escalateToHuman(let reason): "Escalate to human: \(reason)"
        }
    }
}

/// A typed, version-controlled, machine-executable policy rule stored in `~/.maiachat/policies.json`.
public struct CompiledPolicyRule: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public var name: String
    public var enabled: Bool
    public var priority: Int
    public var scope: PolicyScope
    public var trigger: PolicyTriggerKind
    public var matcher: PolicyMatcher
    public var verification: VerificationRequirement
    public var effect: PolicyEffect
    public var hitCount: Int
    public var lastMatchedAt: Date?
    public let createdAt: Date

    public init(
        id: String = "pol_\(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8))",
        name: String,
        enabled: Bool = true,
        priority: Int = 100,
        scope: PolicyScope = .global,
        trigger: PolicyTriggerKind,
        matcher: PolicyMatcher,
        verification: VerificationRequirement = .none,
        effect: PolicyEffect,
        hitCount: Int = 0,
        lastMatchedAt: Date? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.enabled = enabled
        self.priority = priority
        self.scope = scope
        self.trigger = trigger
        self.matcher = matcher
        self.verification = verification
        self.effect = effect
        self.hitCount = hitCount
        self.lastMatchedAt = lastMatchedAt
        self.createdAt = createdAt
    }
}

/// Portable export document written to `~/.maiachat/policies.json` (shared across macOS Swift & Windows/Linux Tauri).
public struct PortablePolicyBundle: Codable, Sendable {
    public static let currentSchemaVersion = 1
    public var schemaVersion: Int
    public var updatedAt: Date
    public var trustMatrix: CapabilityTrustMatrix
    public var policies: [CompiledPolicyRule]

    public init(
        schemaVersion: Int = PortablePolicyBundle.currentSchemaVersion,
        updatedAt: Date = Date(),
        trustMatrix: CapabilityTrustMatrix = CapabilityTrustMatrix(),
        policies: [CompiledPolicyRule] = []
    ) {
        self.schemaVersion = schemaVersion
        self.updatedAt = updatedAt
        self.trustMatrix = trustMatrix
        self.policies = policies
    }
}

// MARK: - Supervision Events, 3-Tier Cascade & Decision Receipts

/// Typed lifecycle event consumed directly by `ArchonSupervisionKernel` (0ms event-driven wakeup).
public enum SupervisionEvent: Hashable, Sendable {
    case approvalRequested(sessionID: String)
    case sessionFailed(sessionID: String, error: String?)
    case sessionStopped(sessionID: String)
    case sessionClaimedComplete(sessionID: String)
    case manualInspect(sessionID: String)
    case manualInspectFocus
    case manualVerifyWorkspace(sessionID: String)
    case manualCommand(prompt: String)

    public var kindLabel: String {
        switch self {
        case .approvalRequested: "Approval Requested"
        case .sessionFailed: "Session Failed"
        case .sessionStopped: "Session Stopped"
        case .sessionClaimedComplete: "Completion Verification"
        case .manualInspect: "Manual Inspection"
        case .manualInspectFocus: "Focus Inspection"
        case .manualVerifyWorkspace: "Workspace Verification"
        case .manualCommand: "Direct Command"
        }
    }
}

/// Which tier of the Neuro-Symbolic Cascade resolved an incident.
public enum DecisionTier: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    /// Deterministic symbolic policy engine, safety firewall, transient retry, or mechanical build/test gate (0 LLM tokens).
    case tier0Symbolic
    /// Fast lightweight triage model (3B–35B local MLX/GGUF or fast API) emitting constrained JSON.
    case tier1FastTriage
    /// Deep steering model (heavy local, subscription CLI, cloud API, or Colab) with multi-route failover.
    case tier2DeepSteer

    public var id: String { rawValue }

    public var shortBadge: String {
        switch self {
        case .tier0Symbolic: "Tier 0 · Symbolic"
        case .tier1FastTriage: "Tier 1 · Fast Triage"
        case .tier2DeepSteer: "Tier 2 · Deep Steer"
        }
    }

    public var compactTag: String {
        switch self {
        case .tier0Symbolic: "T0 · 0 tok"
        case .tier1FastTriage: "T1 · Fast"
        case .tier2DeepSteer: "T2 · Deep"
        }
    }
}

/// Outcome category recorded on every immutable `IncidentDecision` receipt.
public enum IncidentOutcomeKind: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case approvedTool
    case deniedTool
    case retriedTransient
    case verifiedPassed
    case verificationFailedNudged
    case steeredSession
    case awaitingHuman
    case blockedBySafety
    case noAction

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .approvedTool: "Approved"
        case .deniedTool: "Denied"
        case .retriedTransient: "Retried"
        case .verifiedPassed: "Verified"
        case .verificationFailedNudged: "Caught Bug"
        case .steeredSession: "Steered"
        case .awaitingHuman: "Needs You"
        case .blockedBySafety: "Blocked"
        case .noAction: "No Action"
        }
    }

    public var countsAsActed: Bool {
        switch self {
        case .approvedTool, .deniedTool, .retriedTransient, .verifiedPassed, .verificationFailedNudged, .steeredSession:
            true
        case .awaitingHuman, .blockedBySafety, .noAction:
            false
        }
    }

    public var countsAsNeedsHuman: Bool {
        self == .awaitingHuman || self == .blockedBySafety
    }
}

/// Ground-truth mechanical verification evidence captured by `MechanicalVerificationGate`.
public struct VerificationReceipt: Codable, Hashable, Sendable {
    public let command: String
    public let exitCode: Int32
    public let passed: Bool
    public let changedFileCount: Int
    public let changedFilesPreview: [String]
    public let outputExcerpt: String
    public let durationMs: Int
    public let verifiedAt: Date

    public init(
        command: String,
        exitCode: Int32,
        passed: Bool,
        changedFileCount: Int,
        changedFilesPreview: [String],
        outputExcerpt: String,
        durationMs: Int,
        verifiedAt: Date = Date()
    ) {
        self.command = command
        self.exitCode = exitCode
        self.passed = passed
        self.changedFileCount = changedFileCount
        self.changedFilesPreview = changedFilesPreview
        self.outputExcerpt = outputExcerpt
        self.durationMs = max(0, durationMs)
        self.verifiedAt = verifiedAt
    }
}

/// Immutable audit receipt produced for every decision across Tier 0, Tier 1, and Tier 2.
public struct IncidentDecision: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let timestamp: Date
    public let sessionID: String
    public let sessionTitle: String
    public let projectName: String
    public let eventLabel: String
    public let tier: DecisionTier
    public let routeLabel: String?
    public let capability: ArchonCapability
    public let outcome: IncidentOutcomeKind
    public let matchedPolicyID: String?
    public let matchedPolicyName: String?
    public let actionSummary: String
    public let rationale: String
    public let verification: VerificationReceipt?
    public let tokensUsed: Int
    public let estimatedTokensSaved: Int
    public let latencyMs: Int

    public init(
        id: String = "rcpt_\(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(10))",
        timestamp: Date = Date(),
        sessionID: String,
        sessionTitle: String,
        projectName: String,
        eventLabel: String,
        tier: DecisionTier,
        routeLabel: String? = nil,
        capability: ArchonCapability,
        outcome: IncidentOutcomeKind,
        matchedPolicyID: String? = nil,
        matchedPolicyName: String? = nil,
        actionSummary: String,
        rationale: String,
        verification: VerificationReceipt? = nil,
        tokensUsed: Int = 0,
        estimatedTokensSaved: Int = 0,
        latencyMs: Int = 0
    ) {
        self.id = id
        self.timestamp = timestamp
        self.sessionID = sessionID
        self.sessionTitle = sessionTitle
        self.projectName = projectName
        self.eventLabel = eventLabel
        self.tier = tier
        self.routeLabel = routeLabel
        self.capability = capability
        self.outcome = outcome
        self.matchedPolicyID = matchedPolicyID
        self.matchedPolicyName = matchedPolicyName
        self.actionSummary = actionSummary
        self.rationale = rationale
        self.verification = verification
        self.tokensUsed = max(0, tokensUsed)
        self.estimatedTokensSaved = max(0, estimatedTokensSaved)
        self.latencyMs = max(0, latencyMs)
    }
}

/// Action queued for human review when a capability is `.askFirst` / `.alwaysAsk` or escalated by Tier 1/2.
public enum PendingActionPayload: Codable, Hashable, Sendable {
    case approveTool(toolCallID: String?, toolName: String, summary: String, argumentsJSON: String)
    case sendSteering(message: String)
    case retrySession(guidance: String?)
    case verifyAndNudge(command: String?)
}

public enum PendingDecisionStatus: String, Codable, Hashable, Sendable {
    case pending
    case approvedOnce
    case approvedAndCompiled
    case denied
    case expired
}

/// Interactive review card queued in Archon Command Center with 1-click "Approve & Compile Auto-Rule".
public struct PendingHumanDecision: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let createdAt: Date
    public let sessionID: String
    public let sessionTitle: String
    public let projectName: String
    public let workspacePath: String?
    public let capability: ArchonCapability
    public let proposedByTier: DecisionTier
    public let proposedRouteLabel: String?
    public let action: PendingActionPayload
    public let title: String
    public let rationale: String
    public let verification: VerificationReceipt?
    /// Ready-to-compile symbolic policy offered as a 1-click button on approval.
    public let compilablePolicy: CompiledPolicyRule?
    public var status: PendingDecisionStatus

    public init(
        id: String = "dec_\(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(10))",
        createdAt: Date = Date(),
        sessionID: String,
        sessionTitle: String,
        projectName: String,
        workspacePath: String? = nil,
        capability: ArchonCapability,
        proposedByTier: DecisionTier,
        proposedRouteLabel: String? = nil,
        action: PendingActionPayload,
        title: String,
        rationale: String,
        verification: VerificationReceipt? = nil,
        compilablePolicy: CompiledPolicyRule? = nil,
        status: PendingDecisionStatus = .pending
    ) {
        self.id = id
        self.createdAt = createdAt
        self.sessionID = sessionID
        self.sessionTitle = sessionTitle
        self.projectName = projectName
        self.workspacePath = workspacePath
        self.capability = capability
        self.proposedByTier = proposedByTier
        self.proposedRouteLabel = proposedRouteLabel
        self.action = action
        self.title = title
        self.rationale = rationale
        self.verification = verification
        self.compilablePolicy = compilablePolicy
        self.status = status
    }
}

/// Aggregate telemetry for the 3-Tier Neuro-Symbolic Cascade HUD.
public struct ArchonCascadeStats: Codable, Hashable, Sendable {
    public var tier0Decisions: Int
    public var tier1Decisions: Int
    public var tier2Decisions: Int
    public var totalTokensUsed: Int
    public var estimatedTokensSaved: Int
    public var verificationsPassed: Int
    public var falseCompletionsCaught: Int
    public var transientRetriesExecuted: Int

    public init(
        tier0Decisions: Int = 0,
        tier1Decisions: Int = 0,
        tier2Decisions: Int = 0,
        totalTokensUsed: Int = 0,
        estimatedTokensSaved: Int = 0,
        verificationsPassed: Int = 0,
        falseCompletionsCaught: Int = 0,
        transientRetriesExecuted: Int = 0
    ) {
        self.tier0Decisions = tier0Decisions
        self.tier1Decisions = tier1Decisions
        self.tier2Decisions = tier2Decisions
        self.totalTokensUsed = totalTokensUsed
        self.estimatedTokensSaved = estimatedTokensSaved
        self.verificationsPassed = verificationsPassed
        self.falseCompletionsCaught = falseCompletionsCaught
        self.transientRetriesExecuted = transientRetriesExecuted
    }

    public var totalDecisions: Int {
        tier0Decisions + tier1Decisions + tier2Decisions
    }

    public var tier0RatioPercent: Int {
        guard totalDecisions > 0 else { return 0 }
        return Int((Double(tier0Decisions) / Double(totalDecisions)) * 100.0)
    }

    public mutating func record(_ receipt: IncidentDecision) {
        switch receipt.tier {
        case .tier0Symbolic: tier0Decisions += 1
        case .tier1FastTriage: tier1Decisions += 1
        case .tier2DeepSteer: tier2Decisions += 1
        }
        totalTokensUsed += receipt.tokensUsed
        estimatedTokensSaved += receipt.estimatedTokensSaved
        if receipt.outcome == .verifiedPassed { verificationsPassed += 1 }
        if receipt.outcome == .verificationFailedNudged { falseCompletionsCaught += 1 }
        if receipt.outcome == .retriedTransient { transientRetriesExecuted += 1 }
    }
}

// MARK: - Command Center Transcript (Direct User Commands Only — Never Endless Auto-Polling Thread)

public enum ArchonCommandRole: String, Codable, Hashable, Sendable {
    case user
    case kernel
    case system
}

public struct ArchonCommandMessage: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let role: ArchonCommandRole
    public let content: String
    public let createdAt: Date
    public let tier: DecisionTier?
    public let routeLabel: String?

    public init(
        id: String = UUID().uuidString,
        role: ArchonCommandRole,
        content: String,
        createdAt: Date = Date(),
        tier: DecisionTier? = nil,
        routeLabel: String? = nil
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.createdAt = createdAt
        self.tier = tier
        self.routeLabel = routeLabel
    }
}

// MARK: - Route, Focus, Visual Identity & Configuration

/// Visual icon options for Archon in the sidebar and message bylines.
public enum ArchonIconStyle: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case crest
    case compass
    case shield
    case helm
    case prism

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .crest: "Archon Crest"
        case .compass: "Star Compass"
        case .shield: "Aegis Shield"
        case .helm: "Command Helm"
        case .prism: "Orbital Prism"
        }
    }
}

/// Which coding sessions Archon monitors on live lifecycle events.
public enum ArchonFocusPreset: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case allThreads
    case pinnedOnly
    case selectedProjects

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .allThreads: "All threads"
        case .pinnedOnly: "Pinned threads"
        case .selectedProjects: "Selected projects"
        }
    }
}

/// Serializable reference to ANY MaiaChat model route:
/// Local Engines (14 Apple Silicon runtimes), Subscription CLIs (Claude Code / Codex / OpenCode / Hermes),
/// Cloud APIs (OpenRouter / Anthropic / OpenAI / Gemini / MaiaChat Cloud Credits), Remote GPU, or Colab.
public struct ArchonRouteRef: Codable, Hashable, Identifiable, Sendable {
    public var id: String { "\(endpointID)::\(modelID)" }
    public var endpointID: String
    public var provider: String
    public var modelID: String
    public var label: String

    public init(endpointID: String, provider: String, modelID: String, label: String) {
        self.endpointID = endpointID
        self.provider = provider
        self.modelID = modelID
        self.label = label
    }
}

/// Complete persisted Archon Policy Kernel configuration.
public struct ArchonConfig: Codable, Hashable, Sendable {
    public static let maxFallbacks = 3
    public static let defaultAccentHex = "#5A7FD6"
    public static let calibratedAccentSwatches: [(name: String, hex: String)] = [
        ("Stellar Blue", "#5A7FD6"),
        ("Slate Violet", "#7C6CE0"),
        ("Astral Teal", "#2F9E8F"),
        ("Amber Signal", "#C9822B"),
        ("Crimson Core", "#C84B59"),
        ("Graphite Silver", "#7B8494"),
    ]

    public var mode: ArchonKernelMode
    public var eventDrivenEnabled: Bool
    public var enableMechanicalVerification: Bool
    public var focusPreset: ArchonFocusPreset
    public var watchedProjectPaths: [String]
    /// Fast Tier-1 triage model (defaults automatically to fastest live local model when nil).
    public var tier1TriageRoute: ArchonRouteRef?
    /// Primary Tier-2 deep steering model (Local, Subscription CLI, Cloud API, MaiaChat Cloud, or Colab).
    public var tier2PrimaryRoute: ArchonRouteRef?
    /// Ordered Tier-2 fallback routes used automatically on rate limits or transient outages.
    public var tier2FallbackRoutes: [ArchonRouteRef]
    /// Optional per-project mechanical verification command override (keyed by workspace path or project name).
    public var verificationCommandsByProject: [String: String]
    public var offerInlineDelegate: Bool
    public var iconStyle: ArchonIconStyle
    public var accentHex: String
    /// Minimum Tier-1 structured JSON confidence required to act without escalating to Tier 2.
    public var tier1ConfidenceThreshold: Double

    public init(
        mode: ArchonKernelMode = .supervised,
        eventDrivenEnabled: Bool = true,
        enableMechanicalVerification: Bool = true,
        focusPreset: ArchonFocusPreset = .allThreads,
        watchedProjectPaths: [String] = [],
        tier1TriageRoute: ArchonRouteRef? = nil,
        tier2PrimaryRoute: ArchonRouteRef? = nil,
        tier2FallbackRoutes: [ArchonRouteRef] = [],
        verificationCommandsByProject: [String: String] = [:],
        offerInlineDelegate: Bool = true,
        iconStyle: ArchonIconStyle = .crest,
        accentHex: String = ArchonConfig.defaultAccentHex,
        tier1ConfidenceThreshold: Double = 0.78
    ) {
        self.mode = mode
        self.eventDrivenEnabled = eventDrivenEnabled
        self.enableMechanicalVerification = enableMechanicalVerification
        self.focusPreset = focusPreset
        self.watchedProjectPaths = watchedProjectPaths
        self.tier1TriageRoute = tier1TriageRoute
        self.tier2PrimaryRoute = tier2PrimaryRoute
        self.tier2FallbackRoutes = Array(tier2FallbackRoutes.prefix(Self.maxFallbacks))
        self.verificationCommandsByProject = verificationCommandsByProject
        self.offerInlineDelegate = offerInlineDelegate
        self.iconStyle = iconStyle
        self.accentHex = accentHex
        self.tier1ConfidenceThreshold = min(0.99, max(0.50, tier1ConfidenceThreshold))
    }

    public var effectiveWatchedProjectPaths: [String]? {
        focusPreset == .selectedProjects ? watchedProjectPaths : nil
    }

    public var isPinnedOnlyEffective: Bool {
        focusPreset == .pinnedOnly
    }
}

/// Ephemeral runtime state persisted for clean restarts (retry budgets, cooldowns, read marker).
public struct ArchonRuntimeState: Codable, Hashable, Sendable {
    public var lastEventProcessedAt: Date?
    public var lastSummary: String?
    public var lastReadAt: Date?
    /// Per-route cooldown expiration epoch seconds after 429/rate-limit errors.
    public var routeCooldownUntilEpoch: [String: TimeInterval]
    /// Per-session transient retry counter (reset when a session transitions cleanly).
    public var sessionRetryCounts: [String: Int]
    /// Per-session last handled event fingerprint so duplicate UI callbacks never double-fire.
    public var handledFingerprints: [String: String]
    public var activeFallbackRoute: ArchonRouteRef?

    public init(
        lastEventProcessedAt: Date? = nil,
        lastSummary: String? = nil,
        lastReadAt: Date? = nil,
        routeCooldownUntilEpoch: [String: TimeInterval] = [:],
        sessionRetryCounts: [String: Int] = [:],
        handledFingerprints: [String: String] = [:],
        activeFallbackRoute: ArchonRouteRef? = nil
    ) {
        self.lastEventProcessedAt = lastEventProcessedAt
        self.lastSummary = lastSummary
        self.lastReadAt = lastReadAt
        self.routeCooldownUntilEpoch = routeCooldownUntilEpoch
        self.sessionRetryCounts = sessionRetryCounts
        self.handledFingerprints = handledFingerprints
        self.activeFallbackRoute = activeFallbackRoute
    }
}

// MARK: - Watched Session Snapshots & Sidebar Digest (Host Bridge Contracts)

public enum WatchedSessionStatus: String, Codable, Hashable, Sendable {
    case running
    case waitingApproval
    case idle
    case paused
    case failed
    case completed
}

public enum WatchedSessionSource: String, Codable, Hashable, Sendable {
    case localStudio
    case maiaCloud
}

public struct WatchedPendingApproval: Codable, Hashable, Sendable {
    public let toolCallID: String
    public let toolName: String
    public let summary: String
    public let argumentsJSON: String
    public let isMutating: Bool
    public let cloudApprovalID: String?

    public init(
        toolCallID: String,
        toolName: String,
        summary: String,
        argumentsJSON: String,
        isMutating: Bool,
        cloudApprovalID: String? = nil
    ) {
        self.toolCallID = toolCallID
        self.toolName = toolName
        self.summary = summary
        self.argumentsJSON = argumentsJSON
        self.isMutating = isMutating
        self.cloudApprovalID = cloudApprovalID
    }
}

public struct WatchedSessionMessageExcerpt: Codable, Hashable, Sendable {
    public let role: String
    public let authorLabel: String?
    public let content: String
    public let createdAt: Date

    public init(role: String, authorLabel: String? = nil, content: String, createdAt: Date = Date()) {
        self.role = role
        self.authorLabel = authorLabel
        self.content = content
        self.createdAt = createdAt
    }
}

public struct WatchedSessionSnapshot: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let projectName: String
    public let workspacePath: String?
    public let source: WatchedSessionSource
    public let status: WatchedSessionStatus
    public let pinned: Bool
    public let lastStoppedAt: Date
    public let updatedAt: Date
    public let lastError: String?
    public let lastSenderIsArchon: Bool
    public let modelLabel: String?
    public let pendingApproval: WatchedPendingApproval?
    public let recentMessages: [WatchedSessionMessageExcerpt]
    public let gitBranch: String?

    public init(
        id: String,
        title: String,
        projectName: String,
        workspacePath: String? = nil,
        source: WatchedSessionSource = .localStudio,
        status: WatchedSessionStatus,
        pinned: Bool = false,
        lastStoppedAt: Date = Date(),
        updatedAt: Date = Date(),
        lastError: String? = nil,
        lastSenderIsArchon: Bool = false,
        modelLabel: String? = nil,
        pendingApproval: WatchedPendingApproval? = nil,
        recentMessages: [WatchedSessionMessageExcerpt] = [],
        gitBranch: String? = nil
    ) {
        self.id = id
        self.title = title
        self.projectName = projectName
        self.workspacePath = workspacePath
        self.source = source
        self.status = status
        self.pinned = pinned
        self.lastStoppedAt = lastStoppedAt
        self.updatedAt = updatedAt
        self.lastError = lastError
        self.lastSenderIsArchon = lastSenderIsArchon
        self.modelLabel = modelLabel
        self.pendingApproval = pendingApproval
        self.recentMessages = recentMessages
        self.gitBranch = gitBranch
    }

    public var lastAssistantText: String? {
        recentMessages.last(where: { $0.role == "assistant" })?.content
    }
}

/// Inline suggestion banner shown in Code Studio when Archon's symbolic engine can handle the current block immediately.
public struct ArchonDiscoveryOffer: Equatable, Sendable {
    public let sessionID: String
    public let matchedRuleTitle: String
    public let reason: String
    public let isPendingApproval: Bool
    public let capability: ArchonCapability

    public init(
        sessionID: String,
        matchedRuleTitle: String,
        reason: String,
        isPendingApproval: Bool,
        capability: ArchonCapability = .routineSteering
    ) {
        self.sessionID = sessionID
        self.matchedRuleTitle = matchedRuleTitle
        self.reason = reason
        self.isPendingApproval = isPendingApproval
        self.capability = capability
    }
}

/// Unread activity digest surfaced as crisp vertical bars in the sidebar row.
public struct ArchonUnreadDigest: Equatable, Sendable {
    public let actedCount: Int
    public let needsYouCount: Int
    public let items: [IncidentDecision]

    public var totalCount: Int { actedCount + needsYouCount }

    public static let empty = ArchonUnreadDigest(actedCount: 0, needsYouCount: 0, items: [])
}

/// Top-level persisted bundle for Archon v2 Policy Kernel.
public struct ArchonKernelSnapshot: Codable, Sendable {
    public var schemaVersion: Int
    public var config: ArchonConfig
    public var trustMatrix: CapabilityTrustMatrix
    public var policies: [CompiledPolicyRule]
    public var runtime: ArchonRuntimeState
    public var stats: ArchonCascadeStats
    public var receipts: [IncidentDecision]
    public var pendingDecisions: [PendingHumanDecision]
    public var commandMessages: [ArchonCommandMessage]

    public init(
        schemaVersion: Int = 2,
        config: ArchonConfig = ArchonConfig(),
        trustMatrix: CapabilityTrustMatrix = CapabilityTrustMatrix(),
        policies: [CompiledPolicyRule] = [],
        runtime: ArchonRuntimeState = ArchonRuntimeState(),
        stats: ArchonCascadeStats = ArchonCascadeStats(),
        receipts: [IncidentDecision] = [],
        pendingDecisions: [PendingHumanDecision] = [],
        commandMessages: [ArchonCommandMessage] = []
    ) {
        self.schemaVersion = schemaVersion
        self.config = config
        self.trustMatrix = trustMatrix
        self.policies = policies
        self.runtime = runtime
        self.stats = stats
        self.receipts = receipts
        self.pendingDecisions = pendingDecisions
        self.commandMessages = commandMessages
    }
}

import Foundation

// MARK: - Operational Modes & Authority

/// Top-level 3-state operational mode for Archon.
public enum ArchonMode: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    /// Paused: periodic sweeps and instant approval watch are off. You can still chat with Archon manually.
    case off
    /// Dry-run learning mode: Archon inspects stopped/waiting sessions, drafts proposals, and learns from your approvals & corrections.
    case learning
    /// Autonomous command mode: Archon unblocks idle/failed sessions and handles safe workspace approvals on its own.
    case autonomous

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .off: "Paused"
        case .learning: "Learning"
        case .autonomous: "Autonomous"
        }
    }

    public var subtitle: String {
        switch self {
        case .off: "Does not wake automatically"
        case .learning: "Proposes actions first so you build trust"
        case .autonomous: "Unblocks sessions and handles safe approvals on its own"
        }
    }
}

/// Controls whether Archon is allowed to answer pending tool approval prompts in coding sessions.
public enum ArchonApprovalAuthority: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    /// Never approves or denies tool prompts; only sends messages or retries stopped threads.
    case neverApprove
    /// Evaluates workspace-scoped file edits and non-destructive build/test commands against rules and `ArchonSafetyGuard`.
    case safeWorkspace
    /// Approves all workspace-scoped file edits and build/test commands while still blocking destructive/external actions.
    case fullWorkspace

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .neverApprove: "Messages only"
        case .safeWorkspace: "Safe workspace approvals"
        case .fullWorkspace: "Full workspace autonomy"
        }
    }

    public var shortDescription: String {
        switch self {
        case .neverApprove:
            "Never answers permission prompts — only unblocks idle or failed sessions with messages."
        case .safeWorkspace:
            "Approves safe workspace edits & test/build commands matching your rules; escalates destructive or external actions."
        case .fullWorkspace:
            "Auto-approves non-destructive workspace tools in watched projects; still hard-blocks destructive, production, and secret actions."
        }
    }
}

/// Which coding sessions Archon watches during sweeps and approval watches.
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

/// Serializable reference to any MaiaChat model route (Local Engine, Subscription CLI, OpenRouter, Gemini API, or MaiaChat Cloud).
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

// MARK: - Lessons & Learning State

public enum ArchonLessonScope: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case general
    case project
    case session

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .general: "Always"
        case .project: "Project"
        case .session: "Thread"
        }
    }
}

public enum ArchonLessonSource: String, Codable, Hashable, Sendable {
    case taught
    case scan
    case autoMiniScan
    case starterPack
}

/// One learned workflow rule guiding how Archon unblocks or approves work on your behalf.
public struct ArchonLesson: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let createdAt: Date
    public var scope: ArchonLessonScope
    /// Project name (when `.project`), session ID (when `.session`), or `nil` (when `.general`).
    public var target: String?
    /// Exact user rule or concise headline (e.g. "Run swift test after fixing a bug").
    public var words: String
    /// One-sentence operational interpretation used by Archon.
    public var meaning: String
    public var disabled: Bool
    public var source: ArchonLessonSource

    public init(
        id: String = "rule_\(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8))",
        createdAt: Date = Date(),
        scope: ArchonLessonScope = .general,
        target: String? = nil,
        words: String,
        meaning: String = "",
        disabled: Bool = false,
        source: ArchonLessonSource = .taught
    ) {
        self.id = id
        self.createdAt = createdAt
        self.scope = scope
        self.target = target
        self.words = words
        self.meaning = meaning.isEmpty ? words : meaning
        self.disabled = disabled
        self.source = source
    }

    public var isAutoDiscovered: Bool {
        source == .autoMiniScan
    }

    public var contentHash: String {
        ArchonPromptBuilder.shortHash("\(scope.rawValue)\0\(target ?? "")\0\(words)\0\(meaning)")
    }
}

/// Tracks learning trust progress, graduation milestones, and active rules.
public struct ArchonLearnedState: Codable, Hashable, Sendable {
    public static let defaultGoal = 20
    public static let graduationMilestones: [Int] = [20, 10]
    public static let postScanMinKept = 8
    public static let postScanMinRatio = 0.70

    public var reviewed: Int
    public var approved: Int
    public var goal: Int
    public var lessons: [ArchonLesson]
    public var offeredMilestones: [Int]
    public var dismissedModeCards: [String]

    public init(
        reviewed: Int = 0,
        approved: Int = 0,
        goal: Int = ArchonLearnedState.defaultGoal,
        lessons: [ArchonLesson] = [],
        offeredMilestones: [Int] = [],
        dismissedModeCards: [String] = []
    ) {
        self.reviewed = max(0, reviewed)
        self.approved = max(0, approved)
        self.goal = max(1, goal)
        self.lessons = lessons
        self.offeredMilestones = offeredMilestones
        self.dismissedModeCards = dismissedModeCards
    }

    public var activeLessons: [ArchonLesson] {
        lessons.filter { !$0.disabled }
    }

    public var nextOfferableMilestone: Int? {
        guard reviewed < goal else { return nil }
        for milestone in Self.graduationMilestones where reviewed >= milestone {
            if !offeredMilestones.contains(milestone) {
                return milestone
            }
            break
        }
        return nil
    }

    public static func qualifiesForPostScanAutonomous(keptCount: Int, totalCount: Int) -> Bool {
        keptCount >= postScanMinKept && totalCount > 0 && (Double(keptCount) / Double(totalCount)) >= postScanMinRatio
    }
}

// MARK: - Configuration & Runtime State

/// Persisted Archon settings.
public struct ArchonConfig: Codable, Hashable, Sendable {
    public static let defaultIntervalMinutes = 15
    public static let maxFallbacks = 3
    public static let intervalPresets: [Int] = [2, 5, 10, 15, 30, 60, 120, 240]
    public static let defaultAccentHex = "#5A7FD6"
    public static let calibratedAccentSwatches: [(name: String, hex: String)] = [
        ("Stellar Blue", "#5A7FD6"),
        ("Slate Violet", "#7C6CE0"),
        ("Astral Teal", "#2F9E8F"),
        ("Amber Signal", "#C9822B"),
        ("Crimson Core", "#C84B59"),
        ("Graphite Silver", "#7B8494"),
    ]

    public var mode: ArchonMode
    public var intervalMinutes: Int
    public var approvalAuthority: ArchonApprovalAuthority
    /// When enabled, wakes Archon within seconds whenever a watched coding session hits a pending tool approval.
    public var instantApprovalWatch: Bool
    public var focusPreset: ArchonFocusPreset
    public var pinnedOnlyInCustom: Bool
    public var watchedProjectPaths: [String]
    public var primaryRoute: ArchonRouteRef?
    public var fallbackRoutes: [ArchonRouteRef]
    public var rolePrompt: String
    public var pingPrompt: String
    public var autoCompactEnabled: Bool
    public var autoCompactPercent: Int
    public var accentHex: String
    public var iconStyle: ArchonIconStyle
    public var offerInlineDelegate: Bool
    public var learningGoal: Int

    public init(
        mode: ArchonMode = .learning,
        intervalMinutes: Int = ArchonConfig.defaultIntervalMinutes,
        approvalAuthority: ArchonApprovalAuthority = .safeWorkspace,
        instantApprovalWatch: Bool = true,
        focusPreset: ArchonFocusPreset = .allThreads,
        pinnedOnlyInCustom: Bool = false,
        watchedProjectPaths: [String] = [],
        primaryRoute: ArchonRouteRef? = nil,
        fallbackRoutes: [ArchonRouteRef] = [],
        rolePrompt: String = ArchonPromptBuilder.defaultRolePrompt,
        pingPrompt: String = ArchonPromptBuilder.defaultPingPrompt,
        autoCompactEnabled: Bool = true,
        autoCompactPercent: Int = 50,
        accentHex: String = ArchonConfig.defaultAccentHex,
        iconStyle: ArchonIconStyle = .crest,
        offerInlineDelegate: Bool = true,
        learningGoal: Int = ArchonLearnedState.defaultGoal
    ) {
        self.mode = mode
        self.intervalMinutes = min(1440, max(1, intervalMinutes))
        self.approvalAuthority = approvalAuthority
        self.instantApprovalWatch = instantApprovalWatch
        self.focusPreset = focusPreset
        self.pinnedOnlyInCustom = pinnedOnlyInCustom
        self.watchedProjectPaths = watchedProjectPaths
        self.primaryRoute = primaryRoute
        self.fallbackRoutes = Array(fallbackRoutes.prefix(Self.maxFallbacks))
        self.rolePrompt = rolePrompt
        self.pingPrompt = pingPrompt
        self.autoCompactEnabled = autoCompactEnabled
        self.autoCompactPercent = min(95, max(30, autoCompactPercent))
        self.accentHex = accentHex
        self.iconStyle = iconStyle
        self.offerInlineDelegate = offerInlineDelegate
        self.learningGoal = min(50, max(5, learningGoal))
    }

    public var isPinnedOnlyEffective: Bool {
        switch focusPreset {
        case .allThreads: false
        case .pinnedOnly: true
        case .selectedProjects: pinnedOnlyInCustom
        }
    }

    public var effectiveWatchedProjectPaths: [String]? {
        focusPreset == .selectedProjects ? watchedProjectPaths : nil
    }

    public var paceLabel: String {
        if intervalMinutes < 10 { return "Aggressive" }
        if intervalMinutes <= 30 { return "Sweet spot" }
        return "Relaxed"
    }
}

/// Snapshot of what was last sent into Archon's thread so unchanged pings stay tiny and preserve prompt caching.
public struct ArchonSyncedPromptState: Codable, Hashable, Sendable {
    public var threadResetToken: String
    public var syncedAt: Date
    public var mode: ArchonMode
    public var approvalAuthority: ArchonApprovalAuthority
    public var focusKey: String
    public var promptHash: String
    public var lessonHashes: [String: String]
    public var pingsSinceSweep: Int
    public var sweepsSinceBaseline: Int
    public var sweepSessions: [String: TimeInterval]

    public init(
        threadResetToken: String,
        syncedAt: Date = Date(),
        mode: ArchonMode,
        approvalAuthority: ArchonApprovalAuthority,
        focusKey: String,
        promptHash: String,
        lessonHashes: [String: String],
        pingsSinceSweep: Int = 0,
        sweepsSinceBaseline: Int = 0,
        sweepSessions: [String: TimeInterval] = [:]
    ) {
        self.threadResetToken = threadResetToken
        self.syncedAt = syncedAt
        self.mode = mode
        self.approvalAuthority = approvalAuthority
        self.focusKey = focusKey
        self.promptHash = promptHash
        self.lessonHashes = lessonHashes
        self.pingsSinceSweep = pingsSinceSweep
        self.sweepsSinceBaseline = sweepsSinceBaseline
        self.sweepSessions = sweepSessions
    }
}

/// Persisted operational state across sweeps, cooldowns, and restarts.
public struct ArchonRuntimeState: Codable, Hashable, Sendable {
    public var threadResetToken: String
    /// Map of session ID -> Unix timestamp of `lastStoppedAt` when Archon last checked or acted on it.
    public var seen: [String: TimeInterval]
    public var nextSweepAt: Date?
    public var lastSweepAt: Date?
    public var lastSummary: String?
    public var lastReadAt: Date?
    public var activeFallbackRoute: ArchonRouteRef?
    /// Route ID -> cooldown expiration timestamp after rate-limit or switch error.
    public var limitedRouteCooldowns: [String: TimeInterval]
    public var syncedPrompt: ArchonSyncedPromptState?
    public var compactedUpToMessageID: String?
    public var compactionSummaryMarkdown: String?
    public var welcomed: Bool
    public var totalTurns: Int

    public init(
        threadResetToken: String = UUID().uuidString,
        seen: [String: TimeInterval] = [:],
        nextSweepAt: Date? = nil,
        lastSweepAt: Date? = nil,
        lastSummary: String? = nil,
        lastReadAt: Date? = nil,
        activeFallbackRoute: ArchonRouteRef? = nil,
        limitedRouteCooldowns: [String: TimeInterval] = [:],
        syncedPrompt: ArchonSyncedPromptState? = nil,
        compactedUpToMessageID: String? = nil,
        compactionSummaryMarkdown: String? = nil,
        welcomed: Bool = false,
        totalTurns: Int = 0
    ) {
        self.threadResetToken = threadResetToken
        self.seen = seen
        self.nextSweepAt = nextSweepAt
        self.lastSweepAt = lastSweepAt
        self.lastSummary = lastSummary
        self.lastReadAt = lastReadAt
        self.activeFallbackRoute = activeFallbackRoute
        self.limitedRouteCooldowns = limitedRouteCooldowns
        self.syncedPrompt = syncedPrompt
        self.compactedUpToMessageID = compactedUpToMessageID
        self.compactionSummaryMarkdown = compactionSummaryMarkdown
        self.welcomed = welcomed
        self.totalTurns = totalTurns
    }
}

// MARK: - Structured Activity Logs, Proposals, Scan Cards & Chat Messages

public enum ArchonLogKind: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case unblocked
    case approvedTool
    case deniedTool
    case retried
    case needsYou
    case finished
    case skipped
    case proposed
    case learned

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .unblocked: "Unblocked"
        case .approvedTool: "Approved"
        case .deniedTool: "Denied"
        case .retried: "Retried"
        case .needsYou: "Needs you"
        case .finished: "Finished"
        case .skipped: "Skipped"
        case .proposed: "Proposed"
        case .learned: "Learned"
        }
    }

    public var isAutonomousAction: Bool {
        switch self {
        case .unblocked, .approvedTool, .deniedTool, .retried: true
        case .needsYou, .finished, .skipped, .proposed, .learned: false
        }
    }
}

public enum ArchonLogMode: String, Codable, Hashable, Sendable {
    case autonomous
    case dryRun
}

public struct ArchonLogEntry: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let timestamp: Date
    public let kind: ArchonLogKind
    public let mode: ArchonLogMode
    public let sessionID: String
    public let sessionTitle: String
    public let projectName: String
    public let why: String
    public let sentMessage: String?
    public let toolSummary: String?
    public let matchedRule: String?

    public init(
        id: String = "alog_\(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(10))",
        timestamp: Date = Date(),
        kind: ArchonLogKind,
        mode: ArchonLogMode,
        sessionID: String,
        sessionTitle: String,
        projectName: String,
        why: String,
        sentMessage: String? = nil,
        toolSummary: String? = nil,
        matchedRule: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.kind = kind
        self.mode = mode
        self.sessionID = sessionID
        self.sessionTitle = sessionTitle
        self.projectName = projectName
        self.why = why
        self.sentMessage = sentMessage
        self.toolSummary = toolSummary
        self.matchedRule = matchedRule
    }
}

/// Unread autonomous activity digest rendered as subtle vertical bars + hover popover on the Archon sidebar row.
public struct ArchonUnreadDigest: Equatable, Sendable {
    public let actedCount: Int
    public let needsYouCount: Int
    public let sinceAt: Date?
    public let items: [ArchonLogEntry]

    public static let empty = ArchonUnreadDigest(actedCount: 0, needsYouCount: 0, sinceAt: nil, items: [])

    public var totalCount: Int { actedCount + needsYouCount }

    public var headline: String {
        if actedCount > 0 && needsYouCount > 0 {
            return "\(actedCount) acted · \(needsYouCount) left for you"
        }
        if actedCount > 0 {
            return "Acted on \(actedCount) \(actedCount == 1 ? "session" : "sessions")"
        }
        if needsYouCount > 0 {
            return "\(needsYouCount) left for you"
        }
        return "All clear"
    }
}

/// Interactive dry-run proposal emitted in Learning mode (or when confirmation is requested).
public struct ArchonProposal: Identifiable, Codable, Hashable, Sendable {
    public enum ActionKind: String, Codable, Hashable, Sendable {
        case sendMessage
        case retry
        case approveTool
        case denyTool
        case leaveForUser
    }

    public enum Status: String, Codable, Hashable, Sendable {
        case pending
        case approved
        case corrected
        case skipped
    }

    public let id: String
    public let createdAt: Date
    public let sessionID: String
    public let sessionTitle: String
    public let projectName: String
    public let actionKind: ActionKind
    public let observedSummary: String
    public let proposedMessage: String?
    public let toolCallID: String?
    public let toolName: String?
    public let toolSummary: String?
    public let reasoning: String
    public var status: Status
    public var resolvedAt: Date?
    public var userCorrection: String?

    public init(
        id: String = "prop_\(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(10))",
        createdAt: Date = Date(),
        sessionID: String,
        sessionTitle: String,
        projectName: String,
        actionKind: ActionKind,
        observedSummary: String,
        proposedMessage: String? = nil,
        toolCallID: String? = nil,
        toolName: String? = nil,
        toolSummary: String? = nil,
        reasoning: String,
        status: Status = .pending,
        resolvedAt: Date? = nil,
        userCorrection: String? = nil
    ) {
        self.id = id
        self.createdAt = createdAt
        self.sessionID = sessionID
        self.sessionTitle = sessionTitle
        self.projectName = projectName
        self.actionKind = actionKind
        self.observedSummary = observedSummary
        self.proposedMessage = proposedMessage
        self.toolCallID = toolCallID
        self.toolName = toolName
        self.toolSummary = toolSummary
        self.reasoning = reasoning
        self.status = status
        self.resolvedAt = resolvedAt
        self.userCorrection = userCorrection
    }
}

/// One candidate habit discovered during a thread history scan (or Starter Pack item).
public struct ArchonScanItem: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let scope: ArchonLessonScope
    public let target: String?
    public let lesson: String
    public let observation: String
    public let isStarterPack: Bool

    public init(
        id: String = "s_\(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(6))",
        scope: ArchonLessonScope = .general,
        target: String? = nil,
        lesson: String,
        observation: String,
        isStarterPack: Bool = false
    ) {
        self.id = id
        self.scope = scope
        self.target = target
        self.lesson = lesson
        self.observation = observation
        self.isStarterPack = isStarterPack
    }
}

/// Inline interactive card listing discovered habits from scanning recent threads.
public struct ArchonScanCard: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let createdAt: Date
    public let scannedSessions: Int
    public let items: [ArchonScanItem]
    public var savedAt: Date?
    public var keptItemIDs: [String]

    public init(
        id: String = "scan_\(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8))",
        createdAt: Date = Date(),
        scannedSessions: Int,
        items: [ArchonScanItem],
        savedAt: Date? = nil,
        keptItemIDs: [String] = []
    ) {
        self.id = id
        self.createdAt = createdAt
        self.scannedSessions = scannedSessions
        self.items = items
        self.savedAt = savedAt
        self.keptItemIDs = keptItemIDs
    }

    public var isSaved: Bool { savedAt != nil }
}

/// Rolling buffer of real human steering messages used for passive self-improving mini-scans.
public struct ArchonUpskillEntry: Codable, Hashable, Sendable {
    public let sessionID: String
    public let projectName: String
    public let sessionTitle: String
    public let text: String
    public let timestamp: Date

    public init(sessionID: String, projectName: String, sessionTitle: String, text: String, timestamp: Date = Date()) {
        self.sessionID = sessionID
        self.projectName = projectName
        self.sessionTitle = sessionTitle
        self.text = text
        self.timestamp = timestamp
    }
}

public struct ArchonUpskillState: Codable, Hashable, Sendable {
    public static let baseThreshold = 20
    public static let maxThreshold = 80
    public static let maxEmptyStreak = 5
    public static let maxBufferSize = 120

    public var entries: [ArchonUpskillEntry]
    /// Highest message count already observed per session ID so messages are never double-counted.
    public var seenMessageCounts: [String: Int]
    public var emptyStreak: Int

    public init(
        entries: [ArchonUpskillEntry] = [],
        seenMessageCounts: [String: Int] = [:],
        emptyStreak: Int = 0
    ) {
        self.entries = entries
        self.seenMessageCounts = seenMessageCounts
        self.emptyStreak = emptyStreak
    }

    public func adaptiveThreshold(activeLessonCount: Int) -> Int {
        let base = activeLessonCount >= 60 ? 40 : (activeLessonCount >= 25 ? 30 : Self.baseThreshold)
        guard emptyStreak >= 2 else { return base }
        let multiplier = emptyStreak == 2 ? 1.5 : 2.0
        return min(Self.maxThreshold, Int((Double(base) * multiplier).rounded()))
    }
}

/// Message in Archon's own persistent conversation thread.
public struct ArchonChatMessage: Identifiable, Codable, Hashable, Sendable {
    public enum Role: String, Codable, Hashable, Sendable {
        case user
        case archon
        case system
    }

    public let id: String
    public let role: Role
    public var content: String
    public let createdAt: Date
    public var authorLabel: String?
    public var referencedSessionID: String?
    public var proposalID: String?
    public var scanCardID: String?
    public var graduateMilestone: Int?
    public var telemetry: LocalStreamTelemetry?

    public init(
        id: String = UUID().uuidString,
        role: Role,
        content: String,
        createdAt: Date = Date(),
        authorLabel: String? = nil,
        referencedSessionID: String? = nil,
        proposalID: String? = nil,
        scanCardID: String? = nil,
        graduateMilestone: Int? = nil,
        telemetry: LocalStreamTelemetry? = nil
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.createdAt = createdAt
        self.authorLabel = authorLabel
        self.referencedSessionID = referencedSessionID
        self.proposalID = proposalID
        self.scanCardID = scanCardID
        self.graduateMilestone = graduateMilestone
        self.telemetry = telemetry
    }
}

// MARK: - Watched Session Snapshot (Unified across Local Studio & MaiaChat Cloud)

public enum WatchedSessionStatus: String, Codable, Hashable, Sendable {
    case running
    case waitingApproval
    case paused
    case failed
    case idle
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
        isMutating: Bool = true,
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

/// Normalized snapshot of any coding session (local or cloud) inspected by Archon.
public struct WatchedSessionSnapshot: Identifiable, Hashable, Sendable {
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
        lastStoppedAt: Date,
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

/// Quiet inline offer shown inside a Code Studio session when a saved rule or approval policy matches.
public struct ArchonDiscoveryOffer: Equatable, Sendable {
    public let sessionID: String
    public let matchedLessonTitle: String
    public let reason: String
    public let isPendingApproval: Bool

    public init(sessionID: String, matchedLessonTitle: String, reason: String, isPendingApproval: Bool) {
        self.sessionID = sessionID
        self.matchedLessonTitle = matchedLessonTitle
        self.reason = reason
        self.isPendingApproval = isPendingApproval
    }
}

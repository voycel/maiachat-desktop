import AppKit
import Foundation
import MaiaCore
import Observation
import SwiftUI

/// One inline tool step tracked during a local coding agent loop run.
struct StudioToolStep: Identifiable, Hashable {
    enum State: Hashable {
        case pendingApproval
        case running
        case completed
        case failed
        case denied
    }

    let id: String
    let name: String
    let argumentsJSON: String
    var output: String?
    var state: State
}

/// Active approval prompt surfaced inline before mutating file writes or shell commands run.
struct PendingToolApproval: Identifiable {
    var id: String { request.toolCallID }
    let request: AgentToolApprovalRequest
}

/// Per-session live runtime state enabling multiple local coding threads to execute concurrently
/// in the background while the user switches freely between projects or threads.
struct StudioSessionRuntime {
    var sessionID: String
    var isRunning: Bool = false
    var status: WatchedSessionStatus = .idle
    var currentIteration: Int = 0
    var currentMaxIterations: Int? = nil
    var currentRole: String? = nil
    var currentPhaseSummary: String? = nil
    var currentRouteLabel: String? = nil
    var runStatusNotice: String? = nil
    var pausedRunNotice: PausedRunNotice? = nil
    var streamingText: String = ""
    var streamingReasoning: String = ""
    var activeToolSteps: [StudioToolStep] = []
    var pendingApproval: PendingToolApproval? = nil
    var workspaceApprovedTools: Set<String> = []
    var verificationNote: String? = nil
    var escalationNote: String? = nil
    var error: String? = nil
    var isQuotaErrorBanner: Bool = false
    var lastSubmittedPrompt: String? = nil
    var messages: [LocalChatMessage] = []
    var lastStoppedAt: Date = Date()
    var workspacePath: String? = nil
    var routeTarget: StudioRouteTarget? = nil
}

enum ToolApprovalChoice {
    case allowOnce
    case allowInWorkspace
    case deny
}

/// Structured banner state surfaced in Code Studio whenever an agent loop pauses on a turn cap,
/// safety ceiling, doom-loop guard, or no-progress guard so the user can inspect and click Continue.
struct PausedRunNotice: Equatable {
    let reason: AgentLoopStopReason
    let summary: String
    let iterations: Int

    var headline: String {
        switch reason {
        case .fixedTurnLimitReached:
            "Paused at \(iterations)-turn limit"
        case .runawaySafetyCeilingReached:
            "Paused at \(iterations)-turn safety ceiling"
        case .doomLoopHalted:
            "Paused — repeated failing action at step \(iterations)"
        case .noProgressHalted:
            "Paused — no workspace progress at step \(iterations)"
        case .completedNormally:
            "Completed in \(iterations) steps"
        }
    }

    var shortNote: String {
        switch reason {
        case .fixedTurnLimitReached:
            "Completed \(iterations) steps. Click Continue to keep going, or switch to Until done."
        case .runawaySafetyCeilingReached:
            "Hit the safety ceiling to prevent an infinite loop. Review changes or click Continue."
        case .doomLoopHalted:
            "Stopped after repeating the same failing tool call 5 times. Inspect the blocker or click Continue."
        case .noProgressHalted:
            "Stopped after 10 turns without successful edits following a recovery nudge. Review or click Continue."
        case .completedNormally:
            summary
        }
    }
}

/// Right-side utility dock tabs in Code Studio.
enum StudioInspectorTab: String, CaseIterable, Identifiable {
    case files = "Files"
    case diff = "Diff"
    case preview = "Preview"
    case terminal = "Terminal"
    case runs = "Runs"
    case schedules = "Schedules"
    case computer = "Cloud"
    case logs = "Logs"

    var id: String { rawValue }

    var iconName: String {
        switch self {
        case .files: "folder"
        case .diff: "doc.badge.gearshape"
        case .preview: "globe"
        case .terminal: "terminal"
        case .runs: "clock.arrow.circlepath"
        case .schedules: "calendar.badge.clock"
        case .computer: "desktopcomputer"
        case .logs: "text.alignleft"
        }
    }

    static func fromPersisted(_ raw: String) -> StudioInspectorTab {
        if let exact = StudioInspectorTab(rawValue: raw) {
            return exact
        }
        switch raw.lowercased() {
        case "files": return .files
        case "diff": return .diff
        case "preview": return .preview
        case "terminal": return .terminal
        case "runs": return .runs
        case "schedules", "automations": return .schedules
        case "cloud", "cloud computer", "computer": return .computer
        case "logs", "engine logs": return .logs
        default: return .files
        }
    }
}

/// Top-level model source tabs in the unified Code Studio route picker.
enum StudioRouteCategory: String, CaseIterable, Identifiable {
    case localEngines = "Local Engines"
    case subscriptions = "Subscriptions"
    case googleColab = "Colab"
    case cloudProviders = "Cloud Providers"

    var id: String { rawValue }
}

/// Unified model route supporting all Local Engines, Mac CLI & Cloud Subscriptions,
/// Google Colab GPUs, and all Cloud Providers (standalone OpenRouter + MaiaChat Cloud catalog).
enum StudioRouteTarget: Codable, Hashable, Sendable {
    case localEngine(engineID: EngineID, modelID: String)
    case claudeCLISubscription(modelID: String, displayName: String)
    case codexCLISubscription(modelID: String, displayName: String)
    case geminiAPICLI(modelID: String, displayName: String)
    case googleColab(modelID: String, displayName: String)
    case maiaCloudSubscription(modelID: String, displayName: String)
    case standaloneOpenRouter(modelID: String, displayName: String)
    case maiaCloudProvider(providerKey: String, providerName: String, modelID: String, displayName: String)

    var category: StudioRouteCategory {
        switch self {
        case .localEngine:
            .localEngines
        case .claudeCLISubscription, .codexCLISubscription, .maiaCloudSubscription:
            .subscriptions
        case .googleColab:
            .googleColab
        case .standaloneOpenRouter, .maiaCloudProvider, .geminiAPICLI:
            .cloudProviders
        }
    }

    var isLocal: Bool {
        if case .localEngine = self { return true }
        return false
    }

    var providerLabel: String {
        switch self {
        case .localEngine(let engineID, _):
            EngineDescriptor.descriptor(for: engineID).displayName
        case .claudeCLISubscription:
            "Claude Code"
        case .codexCLISubscription:
            "OpenAI Codex"
        case .geminiAPICLI:
            "Gemini API"
        case .googleColab:
            "Google Colab"
        case .maiaCloudSubscription:
            "Cloud Subscription"
        case .standaloneOpenRouter:
            "OpenRouter"
        case .maiaCloudProvider(_, let providerName, _, _):
            providerName
        }
    }

    var modelDisplayName: String {
        switch self {
        case .localEngine(_, let modelID):
            modelID
        case .claudeCLISubscription(_, let displayName),
             .codexCLISubscription(_, let displayName),
             .geminiAPICLI(_, let displayName),
             .googleColab(_, let displayName),
             .maiaCloudSubscription(_, let displayName),
             .standaloneOpenRouter(_, let displayName),
             .maiaCloudProvider(_, _, _, let displayName):
            displayName
        }
    }

    var shortLabel: String {
        switch self {
        case .localEngine(let engineID, let modelID):
            "\(EngineDescriptor.descriptor(for: engineID).displayName) · \(modelID)"
        case .claudeCLISubscription(_, let displayName),
             .codexCLISubscription(_, let displayName),
             .maiaCloudSubscription(_, let displayName):
            displayName
        case .googleColab(_, let displayName):
            "Colab · \(displayName)"
        case .standaloneOpenRouter(_, let displayName):
            "OpenRouter · \(displayName)"
        case .geminiAPICLI(_, let displayName):
            "Gemini API · \(displayName)"
        case .maiaCloudProvider(_, let providerName, _, let displayName):
            "\(providerName) · \(displayName)"
        }
    }

    var iconName: String {
        switch self {
        case .localEngine:
            "cpu"
        case .claudeCLISubscription, .codexCLISubscription:
            "terminal"
        case .googleColab:
            "cloud.bolt"
        case .maiaCloudSubscription:
            "person.badge.key"
        case .standaloneOpenRouter:
            "network"
        case .geminiAPICLI:
            "sparkles"
        case .maiaCloudProvider(let key, _, _, _):
            StudioProviderPresentation.iconName(for: key)
        }
    }

    /// Structured persistence tuple used by `StudioPersistedSettings`.
    var persistedComponents: (endpointID: String, provider: String, modelID: String, label: String) {
        switch self {
        case .localEngine(let engineID, let modelID):
            ("local:\(engineID.rawValue)", engineID.rawValue, modelID, shortLabel)
        case .claudeCLISubscription(let modelID, let displayName):
            ("claude-cli", "claude-cli", modelID, displayName)
        case .codexCLISubscription(let modelID, let displayName):
            ("codex-cli", "codex-cli", modelID, displayName)
        case .geminiAPICLI(let modelID, let displayName):
            ("gemini-api-cli", "gemini-api-cli", modelID, displayName)
        case .googleColab(let modelID, let displayName):
            ("google-colab", "google-colab", modelID, displayName)
        case .maiaCloudSubscription(let modelID, let displayName):
            ("maia-cloud-sub", "maia-cloud-sub", modelID, displayName)
        case .standaloneOpenRouter(let modelID, let displayName):
            ("openrouter", "openrouter", modelID, displayName)
        case .maiaCloudProvider(let providerKey, let providerName, let modelID, let displayName):
            ("maia-cloud:\(providerKey)", providerName, modelID, displayName)
        }
    }

    static func fromPersisted(
        endpointID: String?,
        provider: String?,
        modelID: String?,
        label: String?
    ) -> StudioRouteTarget? {
        guard let endpointID, !endpointID.isEmpty else { return nil }
        let resolvedModelID = modelID ?? ""
        if endpointID.hasPrefix("local:") {
            let rawEngine = String(endpointID.dropFirst("local:".count))
            guard let engineID = EngineID(rawValue: rawEngine), !resolvedModelID.isEmpty else { return nil }
            return .localEngine(engineID: engineID, modelID: resolvedModelID)
        }
        switch endpointID {
        case "claude-cli":
            let m = resolvedModelID.isEmpty ? "opus" : resolvedModelID
            let defaultLabel: String = switch m {
            case "opus": "Claude Code · Opus 5.5"
            case "fable": "Claude Code · Fable 5.2"
            case "sonnet": "Claude Code · Sonnet 5.5"
            case "haiku": "Claude Code · Haiku 5.5"
            default: "Claude Code · \(m)"
            }
            return .claudeCLISubscription(modelID: m, displayName: label ?? defaultLabel)
        case "codex-cli":
            return .codexCLISubscription(modelID: resolvedModelID, displayName: label ?? "OpenAI Codex")
        case "gemini-api-cli":
            let m = resolvedModelID.isEmpty ? "gemini-4-neon" : resolvedModelID
            return .geminiAPICLI(modelID: m, displayName: label ?? m)
        case "google-colab":
            guard !resolvedModelID.isEmpty else { return nil }
            return .googleColab(modelID: resolvedModelID, displayName: label ?? resolvedModelID)
        case "maia-cloud-sub":
            guard !resolvedModelID.isEmpty else { return nil }
            return .maiaCloudSubscription(modelID: resolvedModelID, displayName: label ?? resolvedModelID)
        case "openrouter":
            guard !resolvedModelID.isEmpty else { return nil }
            return .standaloneOpenRouter(modelID: resolvedModelID, displayName: label ?? resolvedModelID)
        default:
            if endpointID.hasPrefix("maia-cloud:") {
                let key = String(endpointID.dropFirst("maia-cloud:".count))
                guard !resolvedModelID.isEmpty else { return nil }
                let provName = provider ?? StudioProviderPresentation.displayName(for: key, fallback: key)
                return .maiaCloudProvider(
                    providerKey: key,
                    providerName: provName,
                    modelID: resolvedModelID,
                    displayName: label ?? resolvedModelID
                )
            }
            return nil
        }
    }
}

/// Canonical SF Symbol icons and display names for Cloud Providers (Studio Graphite, zero emojis).
enum StudioProviderPresentation {
    static func iconName(for providerKey: String) -> String {
        switch providerKey.lowercased() {
        case "maiachat-cloud": "cloud.bolt"
        case "openrouter": "network"
        case "anthropic": "square.stack.3d.up"
        case "openai": "cube"
        case "google", "gemini": "globe"
        case "xai", "grok": "bolt.horizontal"
        case "deepseek": "waveform.path"
        case "ollama-cloud": "cloud"
        case "minimax": "hexagon"
        case "perplexity": "magnifyingglass.circle"
        default: "server.rack"
        }
    }

    static func displayName(for providerKey: String, fallback: String) -> String {
        switch providerKey.lowercased() {
        case "maiachat-cloud": "MaiaChat Cloud Credits"
        case "openrouter": "OpenRouter"
        case "anthropic": "Anthropic"
        case "openai": "OpenAI"
        case "google", "gemini": "Google Gemini"
        case "xai", "grok": "xAI Grok"
        case "deepseek": "DeepSeek"
        case "ollama-cloud": "Ollama Cloud"
        case "minimax": "MiniMax"
        case "perplexity": "Perplexity"
        default: fallback
        }
    }

    static let providerPriority: [String] = [
        "MaiaChat Cloud Credits",
        "OpenRouter",
        "Anthropic",
        "OpenAI",
        "Google Gemini",
        "xAI Grok",
        "DeepSeek",
        "Ollama Cloud",
        "MiniMax",
        "Perplexity",
    ]
}

/// Main-actor observable store driving the 3-pane Code Studio:
/// local workspace & git worktrees, offline persistent sessions, unified multi-provider routing,
/// approval policies (`Ask every time | Auto | Full Access`), dual-role Orchestrator + Coder loops,
/// streaming terminal, and live telemetry.
@Observable @MainActor
final class WorkspaceStudioStore {
    // Workspace & Git
    private(set) var workspaceURL: URL? {
        didSet { persistStudioSettings() }
    }
    private(set) var recentWorkspaces: [WorkspaceBookmark] = []
    private(set) var workspaceBranches: [String: String] = [:]
    private(set) var fileTree: [WorkspaceFileNode] = []
    private(set) var gitStatus = GitStatusSnapshot(isGitRepository: false)
    private(set) var diffText = ""
    private(set) var diffSummary = GitDiffSummary(filesChanged: 0, insertions: 0, deletions: 0)
    var diffStaged = false
    var diffPathFilter: String?

    // Execution target & MaiaChat Cloud Projects / Autonomous Tasks
    var executionTarget: StudioExecutionTarget = .thisMac
    private(set) var cloudProjects: [CloudProjectBookmark] = []
    private(set) var activeCloudProjectID: String?
    private(set) var cloudTasks: [CloudAutonomousTask] = []
    private(set) var activeCloudTaskKey: String?
    private(set) var activeCloudStep: Int = 0
    private(set) var activeCloudMaxSteps: Int = 30
    private(set) var cloudFiles: [CloudFileInfo] = []
    private(set) var cloudTaskStatusText: String?
    private(set) var cloudHandoffSummary: String?
    private(set) var activeCloudTaskIsRemoteRunning = false

    // File preview
    private(set) var selectedFileRelativePath: String?
    private(set) var selectedFileContent: String?
    private(set) var selectedFileError: String?
    private(set) var selectedFileLanguage: String?

    // Offline local threads
    var sessions: [LocalSession] = []
    var activeSessionID: String?
    var isCodeStudioVisible = false
    var messages: [LocalChatMessage] = []
    var draft = ""

    // Unified Routing, Mode, Approval Policy & Hybrid Orchestrator configuration
    var primaryRoute: StudioRouteTarget? {
        didSet {
            if primaryRoute != oldValue {
                serverReportedContextCap = nil
                persistStudioSettings()
            }
        }
    }
    var selectedEngineID: EngineID? {
        didSet {
            if selectedEngineID != oldValue {
                serverReportedContextCap = nil
                persistStudioSettings()
            }
        }
    }
    var selectedModelID: String? {
        didSet {
            if selectedModelID != oldValue {
                serverReportedContextCap = nil
                persistStudioSettings()
            }
        }
    }
    var preferAnthropicDialect = false
    var mode: CodingAgentMode = .agent
    var approvalPolicy: AgentApprovalPolicy = .askEveryTime
    var turnLimit: AgentTurnLimit = .untilDone {
        didSet { persistStudioSettings() }
    }
    var maxIterations: Int {
        get { turnLimit.fixedLimit ?? AgentTurnLimit.defaultRunawaySafetyCeiling }
        set { turnLimit = AgentTurnLimit(maxTurns: newValue) }
    }
    var maxReviewRounds: Int = 3 {
        didSet { persistStudioSettings() }
    }
    var verificationCommand = "" {
        didSet { persistStudioSettings() }
    }
    var autoApproveReadOnly = true {
        didSet { persistStudioSettings() }
    }
    var localThinkingEffort: LocalThinkingEffort = .auto {
        didSet { persistStudioSettings() }
    }
    var showReasoning: Bool = false {
        didSet { persistStudioSettings() }
    }

    var executionMode: HybridExecutionMode = .single {
        didSet {
            persistStudioSettings()
        }
    }
    var orchestratorRoute: StudioRouteTarget? {
        didSet { persistStudioSettings() }
    }
    var fallbackOrchestratorRoute: StudioRouteTarget? {
        didSet { persistStudioSettings() }
    }
    var escalationRoute: StudioRouteTarget?
    var useCloudForPlanning = false
    var escalateOnVerificationFailure = true
    var claudeCLIEffort: String = ClaudeEffortLevel.high.rawValue {
        didSet {
            let normalized = ClaudeEffortLevel.normalized(claudeCLIEffort) ?? ClaudeEffortLevel.high.rawValue
            if claudeCLIEffort != normalized {
                claudeCLIEffort = normalized
                return
            }
            preferencesDefaults.set(normalized, forKey: Self.claudeCLIEffortDefaultsKey)
            persistStudioSettings()
        }
    }

    // Pillar A: Hermes-Style Multi-Turn Session Compaction state & settings
    var autoCompactThreshold: Double = 0.80 {
        didSet {
            let clamped = StudioPersistedSettings.clampAutoCompactThreshold(autoCompactThreshold)
            if clamped != autoCompactThreshold {
                autoCompactThreshold = clamped
                return
            }
            persistStudioSettings()
        }
    }
    private(set) var isCompacting = false
    private(set) var activeCompactionResult: CompactionResult?
    private(set) var compactionHistory: [CompactionResult] = []
    private(set) var compactedUpToMessageID: String?

    // Pillar B: Native Local & Cloud Multi-Agent Swarm Mode state & settings
    var swarmWorkerCount: Int = 3 {
        didSet {
            let clamped = min(4, max(2, swarmWorkerCount))
            if clamped != swarmWorkerCount {
                swarmWorkerCount = clamped
                return
            }
            persistStudioSettings()
        }
    }
    /// Optional per-worker route override keyed by 0-based worker slot index (`0..<swarmWorkerCount`).
    /// Missing/nil slots share `primaryRoute` (whether local engine or cloud provider).
    var swarmWorkerOverrides: [Int: StudioRouteTarget] = [:] {
        didSet { persistStudioSettings() }
    }
    var swarmEnforceFileOwnership: Bool = true {
        didSet { persistStudioSettings() }
    }
    var swarmAdaptiveConcurrency: Bool = true {
        didSet { persistStudioSettings() }
    }
    private(set) var activeSwarmPlan: SwarmPlan?
    private(set) var swarmWorkers: [SwarmWorkerState] = []
    private(set) var swarmReviewNote: String?
    private(set) var swarmAdaptiveActiveLimit: Int?
    private(set) var swarmAdaptiveReason: String?
    var selectedSwarmWorkerID: String?

    var liveSwarmAggregateTPS: Double {
        let running = swarmWorkers.filter { $0.status == .running }
        let source = running.isEmpty ? swarmWorkers : running
        return source.compactMap(\.decodeTPS).filter { $0 > 0 }.reduce(0, +)
    }

    // AppKit and SwiftUI both follow the same display. Only the underlying preferences go to disk.
    var presentation = StudioAppearance() {
        didSet {
            if oldValue.display.mode != presentation.display.mode {
                NSApp?.appearance = presentation.display.mode.nsAppearance
            }
            if oldValue.saved != presentation.saved { persistStudioSettings() }
        }
    }
    var uiFontScale: Double {
        get { presentation.display.scale }
        set { presentation.display.scale = StudioPersistedSettings.clampUIFontScale(newValue) }
    }
    var codeFontSize: Double {
        get { presentation.display.codeSize }
        set { presentation.display.codeSize = StudioPersistedSettings.clampCodeFontSize(newValue) }
    }
    var codeFontFamily: String {
        get { presentation.display.codeFamily }
        set {
            let family = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            presentation.display.codeFamily = family.isEmpty ? "SF Mono" : family
        }
    }
    var themePreset: StudioThemePreset {
        get { presentation.display.theme }
        set { presentation.display.theme = newValue }
    }
    var accentPreset: StudioAccentPreset {
        get { presentation.display.accent }
        set { presentation.display.accent = newValue }
    }

    var activePalette: StudioThemePalette {
        StudioThemePalette.resolve(theme: themePreset, accent: accentPreset, recording: presentation.recordingMode)
    }

    func uiFont(_ base: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: (base * CGFloat(uiFontScale)).rounded(), weight: weight)
    }

    func uiMonospacedFont(_ base: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: (base * CGFloat(uiFontScale)).rounded(), weight: weight, design: .monospaced)
    }

    func codeFont(sizeDelta: CGFloat = 0, weight: Font.Weight = .regular) -> Font {
        let size = max(10, CGFloat(codeFontSize) + sizeDelta)
        return StudioFontCatalog.codeFont(family: codeFontFamily, size: size, weight: weight)
    }

    func applyDisplayPreset(_ preset: StudioDisplayPreset) {
        uiFontScale = preset.uiFontScale
        codeFontSize = preset.codeFontSize
        if let theme = preset.recommendedThemePreset {
            themePreset = theme
        }
        notice = "Applied \(preset.displayName) display preset"
    }

    func zoomIn() {
        uiFontScale = StudioPersistedSettings.clampUIFontScale(uiFontScale + 0.05)
        codeFontSize = StudioPersistedSettings.clampCodeFontSize(codeFontSize + 1.0)
    }

    func zoomOut() {
        uiFontScale = StudioPersistedSettings.clampUIFontScale(uiFontScale - 0.05)
        codeFontSize = StudioPersistedSettings.clampCodeFontSize(codeFontSize - 1.0)
    }

    func resetZoom() {
        uiFontScale = 1.00
        codeFontSize = 13.0
    }

    // Multi-session concurrent coding runtimes & Archon integration hooks
    var sessionRuntimes: [String: StudioSessionRuntime] = [:]
    @ObservationIgnored var sessionTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored var sessionApprovalContinuations: [String: CheckedContinuation<Bool, Never>] = [:]
    @ObservationIgnored var onSessionNeedsArchonCheck: ((String) -> Void)?
    @ObservationIgnored var onHumanPromptSent: ((String, String, String, String) -> Void)?

    /// All local session IDs currently running a coding agent loop (foreground or background).
    var runningSessionIDs: Set<String> {
        var ids = Set(sessionRuntimes.values.filter(\.isRunning).map(\.sessionID))
        if isRunning, let activeID = activeSessionID, executionTarget == .thisMac {
            ids.insert(activeID)
        }
        return ids
    }

    /// All local session IDs currently paused on a pending tool approval prompt.
    var waitingApprovalSessionIDs: Set<String> {
        var ids = Set(sessionRuntimes.values.filter { $0.pendingApproval != nil }.map(\.sessionID))
        if pendingApproval != nil, let activeID = activeSessionID {
            ids.insert(activeID)
        }
        return ids
    }

    /// Number of concurrently active local coding sessions (foreground + background).
    var concurrentActiveCount: Int { runningSessionIDs.count }

    // Live Agent Loop streaming, run metrics & approval state
    var isRunning = false
    var currentIteration = 0
    var currentMaxIterations: Int? = nil
    var currentRole: String?
    var currentPhaseSummary: String?
    var currentRouteLabel: String?
    var runStatusNotice: String?
    var pausedRunNotice: PausedRunNotice?
    var streamingText = ""
    var streamingReasoning = ""
    var liveTelemetry: LocalStreamTelemetry?
    var liveContextTokens: Int = 0
    var activeContextLimitTokens: Int?
    var liveCacheHitRate: Double?
    var liveDecodeTPS: Double?
    var currentRunMetrics: StudioRunMetrics?
    var runHistory: [StudioRunMetrics] = []
    var activeToolSteps: [StudioToolStep] = []
    var pendingApproval: PendingToolApproval?
    var workspaceApprovedTools: Set<String> = []
    var verificationNote: String?
    var escalationNote: String?
    var isQuotaErrorBanner = false
    var lastSubmittedPrompt: String?

    // Right Utility Dock, Preview & Terminal
    var rightInspectorVisible: Bool = true {
        didSet { persistStudioSettings() }
    }
    var rightInspectorWidth: Double = 460 {
        didSet {
            let clamped = min(720, max(260, rightInspectorWidth))
            if clamped != rightInspectorWidth {
                rightInspectorWidth = clamped
                return
            }
            persistStudioSettings()
        }
    }
    var inspectorTab: StudioInspectorTab = .files {
        didSet { persistStudioSettings() }
    }
    private(set) var detectedPreviewURL: URL?
    var previewURLString: String = ""
    private(set) var selected3DModelURL: URL?
    private(set) var model3DReloadToken = UUID()
    private(set) var workspace3DModels: [URL] = []
    var preferWebPreviewOver3D: Bool = false
    private(set) var terminalLines: [String] = []
    var terminalCommand = ""
    private(set) var terminalRunning = false
    var selectedLogEngineID: EngineID?

    var notice: String?
    var error: String?

    // 4-Role Multi-Model Specialist Roster & Portable Tool Installers
    var specialistRosterEnabled: Bool = false {
        didSet { persistStudioSettings() }
    }
    var specialistExclusiveGPUSlot: Bool = false {
        didSet { persistStudioSettings() }
    }
    var specialistRoutes: [SpecialistRole: StudioRouteTarget] = [:] {
        didSet { persistStudioSettings() }
    }
    var computerControlScope: ComputerControlScope = .browserOnly {
        didSet {
            ComputerUseSafetyGuard.shared.scope = computerControlScope
            persistStudioSettings()
        }
    }
    var computerUseEnabled: Bool = UserDefaults.standard.bool(forKey: "com.maiachat.mac.studio.computerUseEnabled") {
        didSet {
            preferencesDefaults.set(computerUseEnabled, forKey: "com.maiachat.mac.studio.computerUseEnabled")
        }
    }
    private(set) var computerUsePanicked: Bool = ComputerUseSafetyGuard.shared.isPanicked
    private(set) var isWarmingRoster = false
    private(set) var omlxPoolStatus: LocalModelPoolStatus?
    private(set) var lastRosterWarmReport: RosterWarmupReport?
    private(set) var rosterStatusMessage: String?
    private(set) var scultaToolStatus: OptionalToolInstallStatus = LocalEngineController.inspectOptionalTool(.sculta3D)
    private(set) var dexterToolStatus: OptionalToolInstallStatus = LocalEngineController.inspectOptionalTool(.dexterComputerUse)
    private(set) var nocaToolStatus: OptionalToolInstallStatus = LocalEngineController.inspectOptionalTool(.nocaComputerUse)
    private(set) var installingTool: OptionalToolKind?
    private(set) var toolInstallLog: String?

    // Scheduled Tasks / Local Automations
    private(set) var scheduledTasks: [ScheduledTask] = []
    private(set) var runningScheduledTaskIDs: Set<UUID> = []

    private static let claudeCLIEffortDefaultsKey = "com.maiachat.mac.claudeCLIEffort"

    @ObservationIgnored private var preferencesDefaults: UserDefaults = .standard
    @ObservationIgnored private var settingsStore = StudioPersistedSettingsStore()
    @ObservationIgnored private let scheduledTaskStore = ScheduledTaskStore()
    @ObservationIgnored private var scheduledTaskScheduler: ScheduledTaskScheduler?
    @ObservationIgnored private weak var schedulerBoundApp: AppModel?
    @ObservationIgnored private var isRestoringSettings = false
    @ObservationIgnored private var restoredLastWorkspacePath: String?
    @ObservationIgnored private var serverReportedContextCap: Int?
    @ObservationIgnored private(set) var workspaceManager = WorkspaceManager()
    @ObservationIgnored let directClient = LocalDirectClient()
    @ObservationIgnored let agentRunner: LocalAgentLoopRunner
    @ObservationIgnored let sessionCompactor: SessionCompactor
    @ObservationIgnored let swarmRunner: StudioSwarmRunner
    @ObservationIgnored private(set) var sessionStore = LocalSessionStore()
    @ObservationIgnored var runTask: Task<Void, Never>?
    @ObservationIgnored private var cloudPollTask: Task<Void, Never>?
    @ObservationIgnored private var terminalTask: Task<Void, Never>?
    @ObservationIgnored private var workspaceRefreshTask: Task<Void, Never>?
    @ObservationIgnored private var needsFollowUpWorkspaceRefresh = false
    @ObservationIgnored private var activeRunWorkspaceURL: URL?
    @ObservationIgnored private var pendingToolCallsByID: [String: (call: LocalToolCall, role: String, modelLabel: String)] = [:]
    @ObservationIgnored private var approvalContinuation: CheckedContinuation<Bool, Never>?
    @ObservationIgnored private var didBootstrap = false

    init() {
        self.agentRunner = LocalAgentLoopRunner(client: directClient)
        self.sessionCompactor = SessionCompactor(client: directClient)
        self.swarmRunner = StudioSwarmRunner(client: directClient)
        restorePersistedSettings()
        self.scheduledTasks = scheduledTaskStore.load()
    }

    // MARK: - Scheduled Tasks / Automations

    func configureScheduler(app: AppModel) {
        schedulerBoundApp = app
        if scheduledTaskScheduler != nil {
            return
        }

        let scheduler = ScheduledTaskScheduler(
            store: scheduledTaskStore,
            onTasksUpdated: { [weak self] updatedTasks in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.scheduledTasks = updatedTasks
                    self.runningScheduledTaskIDs = Set(
                        updatedTasks.filter { $0.lastStatus == .running }.map(\.id)
                    )
                }
            },
            executor: { [weak self] task in
                guard let self else {
                    return ScheduledTaskExecutionResult(
                        succeeded: false,
                        summary: "Studio closed before scheduled task could run",
                        errorMessage: "Studio store is no longer available"
                    )
                }
                return try await self.executeScheduledTask(task)
            }
        )
        scheduledTaskScheduler = scheduler

        Task {
            let loaded = await scheduler.allTasks()
            await MainActor.run {
                self.scheduledTasks = loaded
            }
            await scheduler.start()
        }
    }

    func saveScheduledTask(_ task: ScheduledTask) {
        if let scheduler = scheduledTaskScheduler {
            Task {
                _ = await scheduler.upsert(task)
            }
        } else {
            if let idx = scheduledTasks.firstIndex(where: { $0.id == task.id }) {
                scheduledTasks[idx] = task
            } else {
                scheduledTasks.insert(task, at: 0)
            }
            try? scheduledTaskStore.save(scheduledTasks)
        }
    }

    func deleteScheduledTask(id: UUID) {
        if let scheduler = scheduledTaskScheduler {
            Task {
                _ = await scheduler.delete(id: id)
            }
        } else {
            scheduledTasks.removeAll { $0.id == id }
            try? scheduledTaskStore.save(scheduledTasks)
        }
    }

    func setScheduledTaskEnabled(id: UUID, isEnabled: Bool) {
        if let scheduler = scheduledTaskScheduler {
            Task {
                _ = await scheduler.setEnabled(id: id, isEnabled: isEnabled)
            }
        } else if let idx = scheduledTasks.firstIndex(where: { $0.id == id }) {
            scheduledTasks[idx].isEnabled = isEnabled
            scheduledTasks[idx].nextRunAt = isEnabled ? scheduledTasks[idx].schedule.nextFireDate(after: Date()) : nil
            try? scheduledTaskStore.save(scheduledTasks)
        }
    }

    func runScheduledTaskNow(id: UUID, app: AppModel) {
        configureScheduler(app: app)
        guard let scheduler = scheduledTaskScheduler else { return }
        runningScheduledTaskIDs.insert(id)
        Task {
            _ = await scheduler.runNow(taskID: id)
            await MainActor.run {
                self.runningScheduledTaskIDs.remove(id)
            }
        }
    }

    func addEbayStarterScheduledTask() {
        let workspace = workspaceURL?.path ?? ""
        let template = ScheduledTask.ebayGPUDealTemplate(workspacePath: workspace)
        saveScheduledTask(template)
    }

    private(set) var scheduledLocalRuns = 0
    /// Number of active `generate_image` / `generate_video` tool calls currently executing on behalf of Code Studio.
    /// While `> 0`, Code Studio's own LLM turn is paused waiting for Media Studio, so `MediaJobQueue` admits
    /// the render without self-deadlocking while still enforcing Apple Silicon unified memory budgets.
    private(set) var activeMediaToolCount = 0

    func beginMediaToolExecution() {
        activeMediaToolCount += 1
    }

    func endMediaToolExecution() {
        activeMediaToolCount = max(0, activeMediaToolCount - 1)
    }

    /// Ensures Media Studio has completed its initial local/remote scan and constructs the live
    /// capability snapshot + tool execution handler injected into every Code Studio agent loop.
    func prepareMediaStudioBridge(app: AppModel) async -> (summary: MediaStudioCapabilitySummary, handler: MediaStudioToolHandler) {
        let media = app.mediaStore
        await media.ensureScannedForTools()
        let baseURLProvider: @MainActor () -> String? = { [weak app] in
            guard let server = app?.localAPI, server.listening else { return nil }
            return server.binding?.baseURL
        }
        let summary = media.capabilitySummary(localAPIBaseURL: baseURLProvider())
        let handler = media.makeStudioToolHandler(studio: self, localAPIBaseURL: baseURLProvider)
        return (summary, handler)
    }

    private func executeScheduledTask(_ task: ScheduledTask) async throws -> ScheduledTaskExecutionResult {
        guard let app = schedulerBoundApp else {
            return ScheduledTaskExecutionResult(
                succeeded: false,
                summary: "App session unavailable",
                errorMessage: "Open MaiaChat Studio to run local scheduled tasks."
            )
        }

        guard let activePrimaryTarget = resolvedPrimaryTarget(engineStore: app.engineStore) else {
            return ScheduledTaskExecutionResult(
                succeeded: false,
                summary: "No active model route",
                errorMessage: "Start a local engine or select a cloud model route before running scheduled tasks."
            )
        }

        if activePrimaryTarget.isLocal {
            guard !UnifiedMemoryCoordinator.shared.rendering else {
                return ScheduledTaskExecutionResult(succeeded: false, summary: "Local memory in use",
                                                    errorMessage: UnifiedMemoryCoordinator.busyMessage)
            }
            scheduledLocalRuns += 1
        }
        defer { if activePrimaryTarget.isLocal { scheduledLocalRuns -= 1 } }

        let endpoint = try await resolveEndpoint(for: activePrimaryTarget, app: app)
        let workspace: URL = {
            let trimmed = task.workspacePath.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, FileManager.default.fileExists(atPath: trimmed) {
                return URL(fileURLWithPath: trimmed, isDirectory: true)
            }
            if let active = workspaceURL {
                return active
            }
            return FileManager.default.homeDirectoryForCurrentUser
        }()

        let mediaBridge = await prepareMediaStudioBridge(app: app)
        let pluginCaps = app.pluginManager.activeCapabilities(workspaceURL: workspace)

        let config = AgentLoopConfiguration(
            mode: .agent,
            workspaceURL: workspace,
            routing: HybridRoutingConfig(primaryLocal: endpoint),
            turnLimit: .untilDone,
            autoApproveReadOnlyTools: true,
            approvalPolicy: .autoWorkspace,
            localThinkingEffort: localThinkingEffort,
            activeContextLimitTokens: activeContextLimitTokens,
            computerControlScope: computerControlScope,
            mediaStudioCapabilities: mediaBridge.summary,
            pluginCapabilities: pluginCaps.isEmpty ? nil : pluginCaps
        )

        let allowComputer = task.allowComputerControl
        let runner = LocalAgentLoopRunner(client: directClient)
        let stream = await runner.run(
            prompt: task.prompt,
            history: [],
            configuration: config,
            approveTool: { request in
                if request.toolName.hasPrefix("computer_") {
                    guard allowComputer else { return false }
                    if ComputerUseSafetyGuard.shared.isPanicked { return false }
                    if ComputerUseSafetyGuard.shared.requiresConfirmation(instruction: request.summary) {
                        return false
                    }
                    return true
                }
                return !request.isMutating
            },
            mediaToolHandler: mediaBridge.handler
        )

        var finalText = ""
        var failureMessage: String?
        for await event in stream {
            switch event {
            case .completed(let text, _, _, _):
                finalText = text.trimmingCharacters(in: .whitespacesAndNewlines)
            case .failed(let message):
                failureMessage = message
            default:
                break
            }
        }

        if let failureMessage, !failureMessage.isEmpty {
            return ScheduledTaskExecutionResult(
                succeeded: false,
                summary: "Scheduled run failed",
                errorMessage: failureMessage
            )
        }

        let compactSummary = finalText
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first(where: { !$0.isEmpty }) ?? "Completed"
        let clipped = compactSummary.count > 180
            ? String(compactSummary.prefix(177)) + "…"
            : compactSummary

        return ScheduledTaskExecutionResult(
            succeeded: true,
            summary: clipped
        )
    }

    private func restorePersistedSettings() {
        isRestoringSettings = true
        defer { isRestoringSettings = false }

        let settings = settingsStore.load()
        let legacy = preferencesDefaults.string(forKey: "appAppearance").flatMap(AppAppearance.init(rawValue:))
        presentation = StudioAppearance(settings: settings ?? .init(), legacy: legacy ?? .system)
        if legacy != nil {
            // A non-system Studio preset already won in the previous version.
            var migrated = settings ?? StudioPersistedSettings()
            migrated.themePreset = themePreset
            settingsStore.save(migrated)
            if settingsStore.load()?.themePreset == themePreset {
                preferencesDefaults.removeObject(forKey: "appAppearance")
            }
        }

        if let saved = settings {
            restoredLastWorkspacePath = saved.lastWorkspacePath
            selectedEngineID = saved.selectedLocalEngineID
            selectedModelID = saved.selectedLocalModelID
            if let engineID = saved.selectedLocalEngineID,
               let modelID = saved.selectedLocalModelID,
               !modelID.isEmpty {
                primaryRoute = .localEngine(engineID: engineID, modelID: modelID)
                selectedLogEngineID = engineID
            }
            executionMode = saved.executionMode.hybridExecutionMode
            orchestratorRoute = StudioRouteTarget.fromPersisted(
                endpointID: saved.orchestratorEndpointID,
                provider: saved.orchestratorProvider,
                modelID: saved.orchestratorModelID,
                label: saved.orchestratorLabel
            )
            fallbackOrchestratorRoute = StudioRouteTarget.fromPersisted(
                endpointID: saved.fallbackOrchestratorEndpointID,
                provider: saved.fallbackOrchestratorProvider,
                modelID: saved.fallbackOrchestratorModelID,
                label: saved.fallbackOrchestratorLabel
            )
            claudeCLIEffort = saved.orchestratorEffort
            localThinkingEffort = saved.localThinkingEffort
            showReasoning = saved.showReasoning
            verificationCommand = saved.verificationCommand
            turnLimit = saved.turnLimit
            maxReviewRounds = saved.maxReviewRounds
            autoApproveReadOnly = saved.autoApproveReadOnly
            rightInspectorVisible = saved.rightInspectorVisible
            inspectorTab = StudioInspectorTab.fromPersisted(saved.selectedRightInspectorTab)
            rightInspectorWidth = saved.rightInspectorWidth
            autoCompactThreshold = saved.autoCompactThreshold
            swarmWorkerCount = saved.swarmWorkerCount
            swarmEnforceFileOwnership = saved.swarmEnforceFileOwnership
            swarmAdaptiveConcurrency = saved.swarmAdaptiveConcurrency
            specialistRosterEnabled = saved.specialistRoster.enabled
            specialistExclusiveGPUSlot = saved.specialistRoster.exclusiveGPUSlot
            computerControlScope = saved.computerControlScope
            ComputerUseSafetyGuard.shared.scope = saved.computerControlScope
            var restoredRoster: [SpecialistRole: StudioRouteTarget] = [:]
            for role in SpecialistRole.allCases {
                if let slot = saved.specialistRoster[role],
                   let target = StudioRouteTarget.fromPersisted(
                    endpointID: slot.endpointID,
                    provider: slot.provider,
                    modelID: slot.modelID,
                    label: slot.label
                   ) {
                    restoredRoster[role] = target
                }
            }
            specialistRoutes = restoredRoster
            var restoredOverrides: [Int: StudioRouteTarget] = [:]
            for (idx, raw) in saved.swarmWorkerEndpointIDs.enumerated() where !raw.isEmpty {
                if let data = raw.data(using: .utf8),
                   let decoded = try? JSONDecoder().decode(StudioRouteTarget.self, from: data) {
                    restoredOverrides[idx] = decoded
                }
            }
            swarmWorkerOverrides = restoredOverrides
        } else if let legacyEffort = preferencesDefaults.string(forKey: Self.claudeCLIEffortDefaultsKey),
                  let valid = ClaudeEffortLevel.normalized(legacyEffort) {
            claudeCLIEffort = valid
        }
    }

    func persistStudioSettings() {
        guard !isRestoringSettings else { return }
        let localEngine: EngineID?
        let localModel: String?
        if case .localEngine(let engineID, let modelID) = primaryRoute {
            localEngine = engineID
            localModel = modelID
        } else {
            localEngine = selectedEngineID
            localModel = selectedModelID
        }
        let orch = orchestratorRoute?.persistedComponents
        let fallback = fallbackOrchestratorRoute?.persistedComponents
        var serializedWorkerOverrides: [String] = []
        if !swarmWorkerOverrides.isEmpty {
            let maxSlot = max(swarmWorkerCount, (swarmWorkerOverrides.keys.max() ?? 0) + 1)
            serializedWorkerOverrides = (0..<maxSlot).map { idx in
                guard let route = swarmWorkerOverrides[idx],
                      let data = try? JSONEncoder().encode(route),
                      let json = String(data: data, encoding: .utf8) else {
                    return ""
                }
                return json
            }
            while serializedWorkerOverrides.last == "" {
                serializedWorkerOverrides.removeLast()
            }
        }
        let snapshot = StudioPersistedSettings(
            lastWorkspacePath: workspaceURL?.path ?? restoredLastWorkspacePath,
            selectedLocalEngineID: localEngine,
            selectedLocalModelID: localModel,
            executionMode: StudioPersistedExecutionMode(from: executionMode),
            orchestratorEndpointID: orch?.endpointID,
            orchestratorProvider: orch?.provider,
            orchestratorModelID: orch?.modelID,
            orchestratorLabel: orch?.label,
            orchestratorEffort: claudeCLIEffort,
            fallbackOrchestratorEndpointID: fallback?.endpointID,
            fallbackOrchestratorProvider: fallback?.provider,
            fallbackOrchestratorModelID: fallback?.modelID,
            fallbackOrchestratorLabel: fallback?.label,
            localThinkingEffort: localThinkingEffort,
            showReasoning: showReasoning,
            verificationCommand: verificationCommand,
            maxCoderIterations: turnLimit.fixedLimit ?? 32,
            turnLimit: turnLimit,
            maxReviewRounds: maxReviewRounds,
            autoApproveReadOnly: autoApproveReadOnly,
            rightInspectorVisible: rightInspectorVisible,
            selectedRightInspectorTab: inspectorTab.rawValue,
            rightInspectorWidth: rightInspectorWidth,
            autoCompactThreshold: autoCompactThreshold,
            swarmWorkerCount: swarmWorkerCount,
            swarmWorkerEndpointIDs: serializedWorkerOverrides,
            swarmEnforceFileOwnership: swarmEnforceFileOwnership,
            swarmAdaptiveConcurrency: swarmAdaptiveConcurrency,
            uiFontScale: presentation.saved.scale,
            codeFontSize: presentation.saved.codeSize,
            codeFontFamily: presentation.saved.codeFamily,
            themePreset: presentation.saved.theme,
            accentPreset: presentation.saved.accent,
            specialistRoster: specialistRosterConfig,
            computerControlScope: computerControlScope
        )
        settingsStore.save(snapshot)
    }

    func setComputerUseMode(enabled: Bool, scope: ComputerControlScope? = nil, app: AppModel) {
        if let scope {
            computerControlScope = scope
        }
        computerUseEnabled = enabled
        if enabled {
            if app.nocaStore.clusterStatus.controllersInstalled {
                notice = "Computer Use enabled (\(computerControlScope.displayName)) — ensuring NOCA controllers are running."
                Task {
                    if !app.nocaStore.clusterStatus.isComputerRunning {
                        await app.nocaStore.startControllers()
                    }
                }
            } else {
                notice = "Computer Use enabled (\(computerControlScope.displayName)). Open Computer Use in the sidebar to grant macOS permissions and install NVIDIA NOCA."
            }
        } else {
            notice = "Computer Use disabled for this session."
        }
    }

    func toggleComputerUseInStudio(app: AppModel) {
        setComputerUseMode(enabled: !computerUseEnabled, scope: nil, app: app)
    }

    func triggerComputerUsePanicStop(reason: String = "User triggered Panic-Stop (⌃⌥⎋)") {
        ComputerUseSafetyGuard.shared.triggerPanicStop(reason: reason)
        computerUsePanicked = true
        notice = "Computer-Use Panic-Stop triggered — all mouse/keyboard automation halted."
    }

    func resetComputerUsePanicStop() {
        ComputerUseSafetyGuard.shared.resetPanicStop()
        computerUsePanicked = false
        notice = "Computer-Use Panic-Stop cleared."
    }

    var specialistRosterConfig: SpecialistRosterConfig {
        var config = SpecialistRosterConfig(
            enabled: specialistRosterEnabled,
            exclusiveGPUSlot: specialistExclusiveGPUSlot
        )
        for role in SpecialistRole.allCases {
            if let route = specialistRoutes[role] {
                let comp = route.persistedComponents
                config[role] = SpecialistSlotConfig(
                    endpointID: comp.endpointID,
                    provider: comp.provider,
                    modelID: comp.modelID,
                    label: comp.label,
                    pinResident: route.isLocal
                )
            }
        }
        return config
    }

    var specialistAssignedCount: Int {
        specialistRoutes.count
    }

    var rosterToolbarLabel: String {
        if let pool = omlxPoolStatus, pool.isReachable, pool.loadedCount > 0 {
            let gb = String(format: "%.1f GB", pool.memoryUsedGB)
            if specialistAssignedCount > 0 {
                return "Roster \(specialistAssignedCount)/4 · \(pool.loadedCount) loaded (\(gb))"
            }
            return "\(pool.loadedCount) loaded · \(gb)"
        }
        if specialistAssignedCount > 0 {
            return "Roster \(specialistAssignedCount)/4"
        }
        return "Roster"
    }

    var rosterHasLiveModels: Bool {
        (omlxPoolStatus?.isReachable == true) && ((omlxPoolStatus?.loadedCount ?? 0) > 0)
    }

    func specialistRoute(for role: SpecialistRole) -> StudioRouteTarget? {
        specialistRoutes[role]
    }

    func setSpecialistRoute(_ target: StudioRouteTarget?, for role: SpecialistRole) {
        if let target {
            specialistRoutes[role] = target
            if !specialistRosterEnabled {
                specialistRosterEnabled = true
            }
        } else {
            specialistRoutes.removeValue(forKey: role)
        }
    }

    func refreshOptionalToolStatuses() {
        scultaToolStatus = LocalEngineController.inspectOptionalTool(.sculta3D)
        dexterToolStatus = LocalEngineController.inspectOptionalTool(.dexterComputerUse)
        nocaToolStatus = LocalEngineController.inspectOptionalTool(.nocaComputerUse)
    }

    func refreshOMLXPoolStatus(engineStore: LocalEngineStore) async {
        let status = await engineStore.controller.inspectPoolStatus()
        omlxPoolStatus = status
        refreshOptionalToolStatuses()
    }

    func warmSpecialistRoster(engineStore: LocalEngineStore) async {
        guard !isWarmingRoster else { return }
        guard !UnifiedMemoryCoordinator.shared.rendering else {
            error = UnifiedMemoryCoordinator.busyMessage
            return
        }
        isWarmingRoster = true
        rosterStatusMessage = "Warming specialist models…"
        defer { isWarmingRoster = false }

        let report = await engineStore.controller.warmRoster(specialistRosterConfig)
        lastRosterWarmReport = report
        omlxPoolStatus = report.poolStatus
        rosterStatusMessage = report.summaryLine
        notice = report.summaryLine
        await engineStore.rescan(includeExternalVolumes: false)
    }

    func installOptionalTool(_ tool: OptionalToolKind, engineStore: LocalEngineStore) async {
        guard installingTool == nil else { return }
        installingTool = tool
        toolInstallLog = "Installing \(tool.displayName)…"
        defer {
            installingTool = nil
            refreshOptionalToolStatuses()
        }

        let stream = await engineStore.controller.installOptionalTool(tool)
        var lastLine = ""
        for await line in stream {
            lastLine = line
            toolInstallLog = line
        }
        refreshOptionalToolStatuses()
        if !lastLine.isEmpty {
            notice = lastLine
        }
    }

    func setSwarmWorkerOverride(_ target: StudioRouteTarget?, forSlot slot: Int) {
        if let target {
            swarmWorkerOverrides[slot] = target
        } else {
            swarmWorkerOverrides.removeValue(forKey: slot)
        }
    }

    /// Isolates `WorkspaceManager` UserDefaults and session storage during automated QA/Tour runs
    /// so scratch repos and tour cloud projects never pollute real user defaults or sessions.
    func useIsolatedWorkspaceManager(defaultsSuiteName: String) {
        preferencesDefaults = UserDefaults(suiteName: defaultsSuiteName) ?? .standard
        settingsStore = StudioPersistedSettingsStore(suiteName: defaultsSuiteName)
        workspaceManager = WorkspaceManager(defaultsSuiteName: defaultsSuiteName)
        let tourSessionsURL = FileManager.default.temporaryDirectory
            .appending(path: "maiachat-tour-sessions-\(ProcessInfo.processInfo.processIdentifier).json")
        try? FileManager.default.removeItem(at: tourSessionsURL)
        sessionStore = LocalSessionStore(fileURL: tourSessionsURL)
    }

    var activeSession: LocalSession? {
        sessions.first { $0.id == activeSessionID }
    }

    var activeCloudProject: CloudProjectBookmark? {
        cloudProjects.first { $0.id == activeCloudProjectID }
    }

    var activeWorkspaceName: String {
        if executionTarget == .maiaCloud {
            return activeCloudProject?.name ?? "MaiaChat Cloud"
        }
        return workspaceURL?.lastPathComponent ?? "No project"
    }

    var sidebarBranchBadge: String? {
        if executionTarget == .maiaCloud {
            return activeCloudProject?.workspaceSlug ?? "cloud"
        }
        guard workspaceURL != nil else { return nil }
        if let branch = gitStatus.branch, !branch.isEmpty {
            return branch
        }
        return workspaceURL?.lastPathComponent
    }

    /// True when the active cloud run is either streaming locally or still running remotely on MaiaChat Cloud.
    var isCloudRunActive: Bool {
        executionTarget == .maiaCloud && (isRunning || activeCloudTaskIsRemoteRunning)
    }

    /// True when the composer should steer an actively running cloud task instead of starting a new one.
    var canSteerActiveCloudTask: Bool {
        executionTarget == .maiaCloud && activeCloudTaskKey != nil && (isRunning || activeCloudTaskIsRemoteRunning)
    }

    /// Returns the live step badge `(step, maxSteps)` if a cloud task is actively running for `project`.
    func activeCloudRunProgress(for project: CloudProjectBookmark) -> (step: Int, maxSteps: Int)? {
        if executionTarget == .maiaCloud,
           activeCloudProjectID == project.id,
           isRunning || activeCloudTaskIsRemoteRunning {
            return (max(1, activeCloudStep), max(1, activeCloudMaxSteps))
        }
        if let task = activeCloudTask(for: project) {
            return (max(1, task.currentStep ?? 1), max(1, task.maxSteps ?? 30))
        }
        return nil
    }

    /// Finds an active server `CloudAutonomousTask` associated with a saved `CloudProjectBookmark`.
    func activeCloudTask(for project: CloudProjectBookmark) -> CloudAutonomousTask? {
        let projectTaskKeys = Set(
            sessions
                .filter { $0.cloudProjectID == project.id }
                .compactMap(\.cloudTaskKey)
        )
        return cloudTasks.first { task in
            guard task.isActive else { return false }
            if let lastKey = project.lastTaskKey, !lastKey.isEmpty, task.taskKey == lastKey {
                return true
            }
            if !task.taskKey.isEmpty, projectTaskKeys.contains(task.taskKey) {
                return true
            }
            if let convID = project.conversationId, !convID.isEmpty, task.conversationId == convID {
                return true
            }
            return false
        }
    }

    // MARK: - Bootstrap & Workspace Selection

    /// Loads recent user projects (both local folders and MaiaChat Cloud bookmarks) and resolves local git branch badges.
    func loadRecentWorkspaces() async {
        let bookmarks = await workspaceManager.recentWorkspaces()
        recentWorkspaces = bookmarks
        cloudProjects = await workspaceManager.cloudProjects()
        let manager = workspaceManager
        var branches = workspaceBranches
        await withTaskGroup(of: (String, String?).self) { group in
            for bm in bookmarks {
                group.addTask {
                    let status = await manager.gitStatus(at: bm.url)
                    return (bm.path, status.branch)
                }
            }
            for await (path, branch) in group {
                if let branch, !branch.isEmpty {
                    branches[path] = branch
                } else {
                    branches.removeValue(forKey: path)
                }
            }
        }
        workspaceBranches = branches
    }

    private func loadVisibleSessions() async -> [LocalSession] {
        let all = await sessionStore.loadAll()
        return all.filter { session in
            guard let path = session.workspacePath, !path.isEmpty else { return true }
            return !WorkspaceManager.isInternalAgentDirectory(path)
        }
    }

    func bootstrap(engineStore: LocalEngineStore) async {
        guard !didBootstrap else {
            if executionTarget == .thisMac {
                syncDefaultEngineSelection(from: engineStore)
            }
            return
        }
        didBootstrap = true
        if executionTarget == .thisMac {
            syncDefaultEngineSelection(from: engineStore)
        }
        await loadRecentWorkspaces()
        sessions = await loadVisibleSessions()

        if executionTarget == .maiaCloud {
            return
        }

        if workspaceURL == nil,
           let savedPath = restoredLastWorkspacePath,
           !savedPath.isEmpty,
           !WorkspaceManager.isInternalAgentDirectory(savedPath),
           FileManager.default.fileExists(atPath: savedPath) {
            await openWorkspace(URL(fileURLWithPath: savedPath, isDirectory: true))
        } else if workspaceURL == nil,
                  let first = recentWorkspaces.first,
                  FileManager.default.fileExists(atPath: first.path) {
            await openWorkspace(first.url)
        } else if let currentURL = workspaceURL {
            if let matching = sessions.first(where: { $0.workspacePath == currentURL.path && $0.executionTarget != .maiaCloud }) {
                selectSession(matching, syncWorkspace: false)
            } else {
                await createNewSession(engineStore: engineStore)
            }
        } else if let firstSession = sessions.first(where: { $0.executionTarget != .maiaCloud }) ?? sessions.first {
            selectSession(firstSession, syncWorkspace: true)
        } else {
            await createNewSession(engineStore: engineStore)
        }

        syncDefaultEngineSelection(from: engineStore)
    }

    func syncDefaultEngineSelection(from engineStore: LocalEngineStore) {
        let live = engineStore.liveEngines

        // If user explicitly picked a non-local route (Subscription or Cloud Provider), keep it intact.
        if let currentRoute = primaryRoute, !currentRoute.isLocal {
            if selectedLogEngineID == nil {
                selectedLogEngineID = live.first?.id
            }
            syncActiveContextLimit(from: engineStore)
            return
        }

        if let currentID = selectedEngineID {
            if let status = live.first(where: { $0.id == currentID }) {
                let chatModels = availableChatModels(for: status)
                let allModels = availableModels(for: status)
                let chosen = selectedModelID ?? ""
                let catalogOnly = LocalEngineStore.usesServerCatalogOnly(currentID)

                // Repair stale/mismatched routes on empty catalog-backed daemons (e.g. Ollama with
                // 0 installed models previously paired with a raw GGUF filename like Agnes-3.1-Pro).
                if catalogOnly && allModels.isEmpty {
                    if !chosen.isEmpty,
                       let diskMatch = engineStore.models.first(where: {
                           $0.id.caseInsensitiveCompare(chosen) == .orderedSame
                               || $0.name.caseInsensitiveCompare(chosen) == .orderedSame
                       }),
                       let nativeEngine = diskMatch.preferredEngineID,
                       nativeEngine != currentID {
                        selectedEngineID = nativeEngine
                        selectedModelID = diskMatch.id
                        primaryRoute = .localEngine(engineID: nativeEngine, modelID: diskMatch.id)
                        if selectedLogEngineID == nil { selectedLogEngineID = nativeEngine }
                        syncActiveContextLimit(from: engineStore)
                        return
                    }
                    // Otherwise fall through to pick a live engine that actually has models.
                } else {
                    if chosen.isEmpty || MediaFamily.identify(chosen) != .unknown
                        || (!allModels.isEmpty && !allModels.contains(chosen))
                        || (allModels.isEmpty && !chatModels.isEmpty && !LocalEngineStore.isChatCapableModelID(chosen)) {
                        let resolved = LocalEngineController.preferredChatModelID(for: status)
                            ?? chatModels.first
                            ?? allModels.first
                        selectedModelID = resolved
                        primaryRoute = resolved.map { .localEngine(engineID: currentID, modelID: $0) }
                    } else if primaryRoute == nil {
                        primaryRoute = .localEngine(engineID: currentID, modelID: chosen)
                    }
                    if selectedLogEngineID == nil { selectedLogEngineID = currentID }
                    syncActiveContextLimit(from: engineStore)
                    return
                }
            }

            // Preserve a restored/explicitly selected local engine + model during progressive engine scans
            // (or while the user's saved engine is stopped) instead of silently clobbering it.
            if let chosen = selectedModelID, !chosen.isEmpty, MediaFamily.identify(chosen) == .unknown,
               live.first(where: { $0.id == currentID }) == nil {
                if primaryRoute == nil {
                    primaryRoute = .localEngine(engineID: currentID, modelID: chosen)
                }
                if selectedLogEngineID == nil { selectedLogEngineID = currentID }
                syncActiveContextLimit(from: engineStore)
                return
            }
        }

        let preferred = live.first(where: { $0.loadedModelIDs.contains(where: LocalEngineStore.isChatCapableModelID) })
            ?? live.first(where: { $0.availableModelIDs.contains(where: LocalEngineStore.isChatCapableModelID) })
            ?? live.first(where: { engineStore.resolvedDefaultModelID(for: $0) != nil })
        if let preferred,
           let modelID = LocalEngineController.preferredChatModelID(for: preferred)
            ?? availableChatModels(for: preferred).first
            ?? availableModels(for: preferred).first
            ?? engineStore.resolvedDefaultModelID(for: preferred) {
            selectedEngineID = preferred.id
            selectedModelID = modelID
            primaryRoute = .localEngine(engineID: preferred.id, modelID: modelID)
            if selectedLogEngineID == nil { selectedLogEngineID = preferred.id }
        }
        syncActiveContextLimit(from: engineStore)
    }

    /// Resolves the active model's actual loaded server context window (preferred) or `config.json` native context,
    /// respecting any tighter cap reported by the server in the current session.
    func syncActiveContextLimit(from engineStore: LocalEngineStore) {
        let localPair: (engineID: EngineID, modelID: String)? = {
            if case .localEngine(let engineID, let modelID) = primaryRoute {
                return (engineID, modelID)
            }
            if primaryRoute == nil, let engineID = selectedEngineID, let modelID = selectedModelID, !modelID.isEmpty {
                return (engineID, modelID)
            }
            return nil
        }()

        guard let pair = localPair else {
            activeContextLimitTokens = serverReportedContextCap
            return
        }

        var detected: Int?
        if let status = engineStore.status(for: pair.engineID) {
            detected = status.loadedContextLength(for: pair.modelID)
        }
        if detected == nil {
            let needle = pair.modelID.lowercased()
            let suffixNeedle = "/" + needle
            if let entry = engineStore.models.first(where: { model in
                let lowerID = model.id.lowercased()
                let lowerName = model.name.lowercased()
                return lowerID == needle
                    || lowerName == needle
                    || needle.hasSuffix("/" + lowerID)
                    || lowerID.hasSuffix(suffixNeedle)
            }) {
                detected = entry.loadedContextLength ?? entry.contextLength
            }
        }

        if let runtimeCap = serverReportedContextCap, runtimeCap > 0 {
            if let detected, detected > 0 {
                activeContextLimitTokens = min(detected, runtimeCap)
            } else {
                activeContextLimitTokens = runtimeCap
            }
        } else {
            activeContextLimitTokens = detected
        }
    }

    func availableModels(for status: EngineStatus) -> [String] {
        var ordered: [String] = []
        for id in status.loadedModelIDs where !ordered.contains(id) { ordered.append(id) }
        for id in status.availableModelIDs where !ordered.contains(id) { ordered.append(id) }
        return ordered.filter { MediaFamily.identify($0) == .unknown }
    }

    func availableChatModels(for status: EngineStatus) -> [String] {
        availableModels(for: status).filter(LocalEngineStore.isChatCapableModelID)
    }

    func selectRoute(_ target: StudioRouteTarget) {
        primaryRoute = target
        if case .localEngine(let engineID, let modelID) = target {
            selectedEngineID = engineID
            selectedModelID = modelID
            selectedLogEngineID = engineID
        }
        persistActiveSessionMetadata()
    }

    func selectEngineAndModel(engineID: EngineID, modelID: String?) {
        selectedEngineID = engineID
        selectedModelID = modelID
        selectedLogEngineID = engineID
        if let modelID, !modelID.isEmpty {
            primaryRoute = .localEngine(engineID: engineID, modelID: modelID)
        } else {
            primaryRoute = nil
        }
        persistActiveSessionMetadata()
    }

    func pickWorkspaceFolder(onOpened: ((URL) -> Void)? = nil) {
        let initial: URL
        if let current = workspaceURL, !WorkspaceManager.isInternalAgentDirectory(current.path) {
            initial = current.deletingLastPathComponent()
        } else {
            initial = WorkspaceManager.defaultProjectsParentURL
        }
        PanelPresenter.open(
            title: "Open Workspace Folder",
            prompt: "Open Folder",
            initialDirectory: initial,
            canChooseFiles: false,
            canChooseDirectories: true,
            allowsMultipleSelection: false,
            canCreateDirectories: true
        ) { [weak self] standardized in
            guard let self else { return }
            Task {
                await self.openWorkspace(standardized)
                onOpened?(standardized)
            }
        }
    }

    @discardableResult
    func createNewProject(
        name: String,
        parentDirectory: URL = WorkspaceManager.defaultProjectsParentURL,
        initializeGit: Bool = true,
        engineStore: LocalEngineStore
    ) async throws -> URL {
        let projectURL = try await workspaceManager.createNewProject(
            name: name,
            parentDirectory: parentDirectory,
            initializeGit: initializeGit
        )
        await openWorkspace(projectURL, syncSession: false)
        await createNewSession(engineStore: engineStore)
        notice = "Created project \(projectURL.lastPathComponent)"
        return projectURL
    }

    func removeWorkspace(_ url: URL) async {
        let standardized = url.standardizedFileURL.path
        await workspaceManager.removeWorkspace(url)
        workspaceBranches.removeValue(forKey: standardized)
        recentWorkspaces = await workspaceManager.recentWorkspaces()
        if workspaceURL?.standardizedFileURL.path == standardized {
            workspaceURL = nil
            fileTree = []
            gitStatus = GitStatusSnapshot(isGitRepository: false)
            diffText = ""
            diffSummary = GitDiffSummary(filesChanged: 0, insertions: 0, deletions: 0)
            closeFilePreview()
        }
    }

    func openWorkspace(_ url: URL, syncSession: Bool = true) async {
        let standardized = url.standardizedFileURL
        workspaceRefreshTask?.cancel()
        workspaceRefreshTask = nil
        needsFollowUpWorkspaceRefresh = false
        if executionTarget == .maiaCloud {
            detachCloudStreamListener()
            executionTarget = .thisMac
        }
        workspaceURL = standardized
        workspaceApprovedTools = []
        selectedFileRelativePath = nil
        selectedFileContent = nil
        selectedFileError = nil
        selectedFileLanguage = nil
        selected3DModelURL = nil
        workspace3DModels = []
        preferWebPreviewOver3D = false
        diffPathFilter = nil
        if syncSession {
            currentRunMetrics = nil
        }
        _ = await workspaceManager.addWorkspace(standardized)
        await loadRecentWorkspaces()
        if syncSession {
            sessions = await loadVisibleSessions()
            if activeSession?.workspacePath != standardized.path || activeSession?.executionTarget == .maiaCloud {
                if let matching = sessions.first(where: { $0.workspacePath == standardized.path && $0.executionTarget != .maiaCloud }) {
                    selectSession(matching, syncWorkspace: false)
                } else {
                    await createNewSession()
                }
            }
        } else {
            persistActiveSessionMetadata()
        }
        await refreshWorkspace()
        refreshRunHistory()
    }

    func refreshRunHistory() {
        guard let root = workspaceURL else {
            runHistory = []
            return
        }
        runHistory = StudioRunMetrics.loadRunHistory(from: root)
    }

    func inspectForPreviewURL(_ text: String) {
        guard let url = StudioPreviewURLDetector.detectLocalURL(in: text) else { return }
        detectedPreviewURL = url
        previewURLString = url.absoluteString
    }

    static func is3DModelPath(_ path: String) -> Bool {
        let lower = path.lowercased()
        return lower.hasSuffix(".glb") || lower.hasSuffix(".gltf") || lower.hasSuffix(".obj")
    }

    func open3DModel(at url: URL, focusPreviewTab: Bool = true) {
        let standardized = url.standardizedFileURL
        selected3DModelURL = standardized
        model3DReloadToken = UUID()
        preferWebPreviewOver3D = false
        if !workspace3DModels.contains(where: { $0.path == standardized.path }) {
            workspace3DModels.append(standardized)
            workspace3DModels.sort { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        }
        if focusPreviewTab {
            rightInspectorVisible = true
            inspectorTab = .preview
        }
    }

    func inspectFor3DModelOutput(_ text: String) {
        guard let root = workspaceURL else { return }
        let patterns = [
            #"EXPORTED_GLB:\s*([^\s\r\n]+)"#,
            #"EXPORTED_OBJ:\s*([^\s\r\n]+)"#,
            #"([A-Za-z0-9_./-]+\.glb)\b"#,
            #"([A-Za-z0-9_./-]+\.obj)\b"#,
        ]
        let nsRange = NSRange(text.startIndex..., in: text)
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            let matches = regex.matches(in: text, range: nsRange)
            for match in matches.reversed() {
                guard match.numberOfRanges >= 2,
                      let range = Range(match.range(at: 1), in: text) else { continue }
                let raw = String(text[range]).trimmingCharacters(in: CharacterSet(charactersIn: "\"'(),;"))
                if let resolved = LocalAgentLoopRunner.resolveSafePath(raw, within: root),
                   FileManager.default.fileExists(atPath: resolved.path) {
                    open3DModel(at: resolved, focusPreviewTab: true)
                    return
                }
            }
        }
    }

    private func collectWorkspace3DModels(from nodes: [WorkspaceFileNode]) -> [URL] {
        var found: [URL] = []
        for node in nodes {
            if node.isDirectory {
                if let children = node.children {
                    found.append(contentsOf: collectWorkspace3DModels(from: children))
                }
            } else if Self.is3DModelPath(node.relativePath) {
                found.append(URL(fileURLWithPath: node.fullPath).standardizedFileURL)
            }
        }
        return found.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    func setPreviewURL(_ rawString: String) {
        var trimmed = rawString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if !trimmed.contains("://") {
            trimmed = "http://" + trimmed
        }
        if let url = URL(string: trimmed) {
            detectedPreviewURL = url
            previewURLString = url.absoluteString
        }
    }

    func refreshWorkspace() async {
        guard let root = workspaceURL else { return }
        async let treeTask: [WorkspaceFileNode] = (try? await workspaceManager.scanFileTree(at: root, maxDepth: 4, maxEntries: 1500)) ?? []
        async let gitTask = workspaceManager.gitStatus(at: root)
        fileTree = await treeTask
        workspace3DModels = collectWorkspace3DModels(from: fileTree)
        if let active3D = selected3DModelURL, !FileManager.default.fileExists(atPath: active3D.path) {
            selected3DModelURL = workspace3DModels.first
        } else if selected3DModelURL == nil, let preferred = workspace3DModels.first(where: { $0.pathExtension.lowercased() == "glb" }) ?? workspace3DModels.first {
            selected3DModelURL = preferred
        }
        gitStatus = await gitTask
        if let branch = gitStatus.branch, !branch.isEmpty {
            workspaceBranches[root.path] = branch
        } else {
            workspaceBranches.removeValue(forKey: root.path)
        }
        await refreshDiff()
        if executionTarget == .thisMac, let openPath = selectedFileRelativePath {
            let target = root.appending(path: openPath)
            if let refreshed = try? await workspaceManager.readFile(at: target, maxBytes: 256_000) {
                selectedFileContent = refreshed
                selectedFileError = nil
            }
        }
        runHistory = StudioRunMetrics.loadRunHistory(from: root)
    }

    func refreshDiff() async {
        guard let root = workspaceURL, gitStatus.isGitRepository else {
            diffText = ""
            diffSummary = GitDiffSummary(filesChanged: 0, insertions: 0, deletions: 0)
            return
        }
        do {
            let text = try await workspaceManager.gitDiff(at: root, staged: diffStaged, path: diffPathFilter)
            diffText = text
            diffSummary = GitOutputParser.parseDiffSummary(text)
        } catch {
            diffText = ""
            diffSummary = GitDiffSummary(filesChanged: 0, insertions: 0, deletions: 0)
        }
    }

    func previewFile(relativePath: String) async {
        guard let root = workspaceURL else { return }
        let target = root.appending(path: relativePath)
        if Self.is3DModelPath(relativePath) {
            selectedFileRelativePath = nil
            selectedFileContent = nil
            selectedFileError = nil
            selectedFileLanguage = nil
            open3DModel(at: target, focusPreviewTab: true)
            return
        }
        selectedFileRelativePath = relativePath
        selectedFileLanguage = nil
        selectedFileError = nil
        do {
            selectedFileContent = try await workspaceManager.readFile(at: target, maxBytes: 256_000)
        } catch {
            selectedFileContent = nil
            selectedFileError = error.localizedDescription
        }
    }

    func previewCloudFile(_ file: CloudFileInfo) {
        let displayPath = file.path.isEmpty ? file.name : file.path
        selectedFileRelativePath = displayPath
        selectedFileLanguage = file.language
        if let content = file.content {
            selectedFileContent = content
            selectedFileError = nil
        } else {
            selectedFileContent = nil
            selectedFileError = "No inline content preview was streamed for \(file.name). Open Cloud Computer to inspect this file on the server."
        }
    }

    func closeFilePreview() {
        selectedFileRelativePath = nil
        selectedFileContent = nil
        selectedFileError = nil
        selectedFileLanguage = nil
    }

    func focusDiff(forPath path: String?) async {
        diffPathFilter = path
        inspectorTab = .diff
        await refreshDiff()
    }

    func createWorktree(branch: String, destinationURL: URL, baseRef: String?) async throws {
        guard let root = workspaceURL else {
            throw WorkspaceError.directoryNotFound("Open a git repository first.")
        }
        let created = try await workspaceManager.createWorktree(
            at: root,
            branch: branch,
            path: destinationURL,
            baseRef: baseRef?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true ? nil : baseRef
        )
        notice = "Created worktree \(created.displayName)"
        await openWorkspace(URL(fileURLWithPath: created.path, isDirectory: true))
    }

    // MARK: - MaiaChat Cloud Projects, Autonomous Execution, Steering & Handoff

    @discardableResult
    func createCloudProject(name: String, gitRepoURL: String?) async -> CloudProjectBookmark {
        let bookmark = await workspaceManager.createCloudProject(name: name, gitRepoURL: gitRepoURL)
        cloudProjects = await workspaceManager.cloudProjects()
        activeCloudProjectID = bookmark.id
        executionTarget = .maiaCloud
        notice = "Created cloud project \(bookmark.name)"
        return bookmark
    }

    func openCloudProject(
        _ project: CloudProjectBookmark,
        api: APIClient?,
        catalog: ModelCatalog
    ) async {
        if executionTarget == .thisMac && isRunning {
            stopRun()
        } else if executionTarget == .maiaCloud && isRunning && activeCloudProjectID != project.id {
            detachCloudStreamListener()
        }
        cloudPollTask?.cancel()
        cloudPollTask = nil

        var updated = project
        updated.lastOpenedAt = Date()
        cloudProjects = await workspaceManager.upsertCloudProject(updated)
        executionTarget = .maiaCloud
        activeCloudProjectID = updated.id
        closeFilePreview()
        error = nil
        activeToolSteps = []
        currentRole = nil
        currentPhaseSummary = nil
        activeCloudTaskKey = updated.lastTaskKey
        activeCloudTaskIsRemoteRunning = false
        cloudTaskStatusText = nil

        ensureCloudModelRoute(from: catalog)

        sessions = await loadVisibleSessions()
        if let matching = sessions.first(where: { $0.cloudProjectID == updated.id }) {
            activeSessionID = matching.id
            messages = matching.messages
            mode = matching.mode
            if let key = matching.cloudTaskKey, !key.isEmpty {
                activeCloudTaskKey = key
            }
        } else {
            let resolvedModel = resolveCloudModelID(catalog: catalog)
            let session = LocalSession(
                title: "\(updated.name) · Cloud",
                modelID: resolvedModel,
                mode: mode,
                executionTarget: .maiaCloud,
                cloudProjectID: updated.id,
                cloudTaskKey: updated.lastTaskKey
            )
            try? await sessionStore.upsert(session)
            sessions = await loadVisibleSessions()
            activeSessionID = session.id
            messages = []
        }

        if let api, api.signedIn {
            await refreshCloudTasks(api: api)
            if let liveTask = activeCloudTask(for: updated) {
                activeCloudTaskKey = liveTask.taskKey
                activeCloudStep = liveTask.currentStep ?? max(1, activeCloudStep)
                activeCloudMaxSteps = liveTask.maxSteps ?? activeCloudMaxSteps
                cloudTaskStatusText = liveTask.progressSummary ?? "Running on \(api.serverLabel)"
                activeCloudTaskIsRemoteRunning = !isRunning
                if activeCloudTaskIsRemoteRunning {
                    startCloudTaskPolling(taskKey: liveTask.taskKey, api: api)
                }
            }
        }
    }

    func createNewCloudSession(
        for project: CloudProjectBookmark,
        api: APIClient?,
        catalog: ModelCatalog
    ) async {
        if executionTarget == .thisMac && isRunning {
            stopRun()
        } else if isRunning {
            detachCloudStreamListener()
        }
        cloudPollTask?.cancel()
        cloudPollTask = nil

        var updated = project
        updated.lastOpenedAt = Date()
        cloudProjects = await workspaceManager.upsertCloudProject(updated)
        executionTarget = .maiaCloud
        activeCloudProjectID = updated.id
        closeFilePreview()
        ensureCloudModelRoute(from: catalog)

        let session = LocalSession(
            title: "\(updated.name) · New Cloud Run",
            modelID: resolveCloudModelID(catalog: catalog),
            mode: mode,
            executionTarget: .maiaCloud,
            cloudProjectID: updated.id,
            cloudTaskKey: nil
        )
        try? await sessionStore.upsert(session)
        sessions = await loadVisibleSessions()
        activeSessionID = session.id
        messages = []
        activeToolSteps = []
        cloudFiles = []
        activeCloudTaskKey = nil
        activeCloudTaskIsRemoteRunning = false
        activeCloudStep = 0
        activeCloudMaxSteps = 30
        cloudTaskStatusText = nil
        error = nil

        if let api, api.signedIn {
            await refreshCloudTasks(api: api)
        }
    }

    func removeCloudProject(id: String) async {
        await workspaceManager.removeCloudProject(id: id)
        cloudProjects = await workspaceManager.cloudProjects()
        if activeCloudProjectID == id {
            if let next = cloudProjects.first {
                activeCloudProjectID = next.id
            } else {
                activeCloudProjectID = nil
                activeCloudTaskKey = nil
                activeCloudTaskIsRemoteRunning = false
                cloudTaskStatusText = nil
                cloudFiles = []
            }
        }
    }

    func refreshCloudTasks(api: APIClient, reportError: Bool = false) async {
        guard api.signedIn else { return }
        do {
            let fetched = try await api.listAutonomousTasks(limit: 25)
            cloudTasks = fetched
            if let currentKey = activeCloudTaskKey,
               let matching = fetched.first(where: { $0.taskKey == currentKey }) {
                activeCloudStep = matching.currentStep ?? activeCloudStep
                activeCloudMaxSteps = matching.maxSteps ?? activeCloudMaxSteps
                if !isRunning {
                    activeCloudTaskIsRemoteRunning = matching.isActive
                }
                if let summary = matching.progressSummary, !summary.isEmpty {
                    cloudTaskStatusText = summary
                }
            }
        } catch {
            if reportError {
                self.error = (error as? APIError)?.message ?? error.localizedDescription
            }
        }
    }

    func selectCloudTask(_ task: CloudAutonomousTask, api: APIClient? = nil) {
        if isRunning && activeCloudTaskKey != task.taskKey {
            detachCloudStreamListener()
        }
        cloudPollTask?.cancel()
        cloudPollTask = nil

        executionTarget = .maiaCloud
        activeCloudTaskKey = task.taskKey
        activeCloudStep = task.currentStep ?? 0
        activeCloudMaxSteps = task.maxSteps ?? 30
        cloudTaskStatusText = task.progressSummary ?? Self.cloudStatusDisplayName(for: task.status)
        activeCloudTaskIsRemoteRunning = task.isActive && !isRunning
        error = nil

        // Match an existing cloud project if one owns this taskKey or conversationId.
        if let matchedProject = cloudProjects.first(where: { project in
            (project.lastTaskKey != nil && project.lastTaskKey == task.taskKey)
                || (project.conversationId != nil && project.conversationId == task.conversationId)
        }) {
            activeCloudProjectID = matchedProject.id
        }

        let summaryBlock = buildCloudTaskInspectionText(task)
        let author = "MaiaChat Cloud · \(task.modelId ?? "Autonomous Agent")"

        if let existing = sessions.first(where: { $0.cloudTaskKey == task.taskKey && !$0.messages.isEmpty }) {
            activeSessionID = existing.id
            var loaded = existing.messages
            if let final = task.finalOutput?.trimmingCharacters(in: .whitespacesAndNewlines),
               !final.isEmpty,
               !loaded.contains(where: { $0.role == .assistant && $0.content.contains(final) }) {
                loaded.append(LocalChatMessage(role: .assistant, content: final, authorLabel: author))
            } else if let err = task.errorMessage?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !err.isEmpty,
                      !loaded.contains(where: { $0.content.contains(err) }) {
                loaded.append(LocalChatMessage(role: .assistant, content: "**Cloud task error:** \(err)", authorLabel: author))
            }
            messages = loaded
        } else {
            let promptText = task.initialPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
            var rebuilt: [LocalChatMessage] = []
            rebuilt.append(LocalChatMessage(
                role: .user,
                content: promptText.isEmpty ? task.displayTitle : promptText
            ))
            rebuilt.append(LocalChatMessage(
                role: .assistant,
                content: summaryBlock,
                authorLabel: author
            ))
            messages = rebuilt
        }

        if let api, api.signedIn, activeCloudTaskIsRemoteRunning {
            startCloudTaskPolling(taskKey: task.taskKey, api: api)
        }
    }

    func setExecutionTarget(_ target: StudioExecutionTarget, app: AppModel) {
        if target == .maiaCloud {
            if !app.signedIn {
                notice = "Sign in to MaiaChat Cloud to run agents 24/7 even when your Mac is off"
                app.presentingSignIn = true
                return
            }
            if executionTarget == .thisMac && isRunning {
                stopRun()
            }
            executionTarget = .maiaCloud
            ensureCloudModelRoute(from: app.catalog)

            Task { [weak self] in
                guard let self else { return }
                let targetProject: CloudProjectBookmark
                if let active = self.activeCloudProject {
                    targetProject = active
                } else if let localName = self.workspaceURL?.lastPathComponent,
                          let matched = self.cloudProjects.first(where: {
                              $0.workspaceSlug == CloudProjectBookmark.sanitizeWorkspaceSlug(from: localName)
                          }) {
                    targetProject = matched
                } else if let first = self.cloudProjects.first {
                    targetProject = first
                } else {
                    let seedName = self.workspaceURL?.lastPathComponent ?? "Cloud Project"
                    targetProject = await self.createCloudProject(name: seedName, gitRepoURL: nil)
                }
                await self.openCloudProject(targetProject, api: app.api, catalog: app.catalog)
            }
        } else {
            if executionTarget == .maiaCloud {
                detachCloudStreamListener()
                cloudPollTask?.cancel()
                cloudPollTask = nil
                activeCloudTaskIsRemoteRunning = false
            }
            executionTarget = .thisMac
            syncDefaultEngineSelection(from: app.engineStore)
            Task { [weak self] in
                guard let self else { return }
                self.sessions = await self.loadVisibleSessions()
                if let url = self.workspaceURL {
                    if let matching = self.sessions.first(where: { $0.workspacePath == url.path && $0.executionTarget != .maiaCloud }) {
                        self.selectSession(matching, syncWorkspace: false)
                    } else {
                        await self.createNewSession(engineStore: app.engineStore)
                    }
                }
            }
        }
    }

    func handoffLocalProjectToCloud(app: AppModel) async {
        guard app.signedIn else {
            notice = "Sign in to MaiaChat Cloud to hand off this local project"
            app.presentingSignIn = true
            return
        }
        guard let root = workspaceURL else {
            notice = "Open a local project folder before handing off to MaiaChat Cloud"
            return
        }

        let projectName = root.lastPathComponent
        let branch = gitStatus.branch ?? "no git branch"
        let modifiedFiles = gitStatus.files
        let currentMessages = messages
        var rawDiff = diffText
        if rawDiff.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && gitStatus.isGitRepository {
            rawDiff = (try? await workspaceManager.gitDiff(at: root, staged: false, path: nil)) ?? ""
        }
        let remoteURL = Self.detectGitOriginURL(at: root)

        var parts: [String] = []
        parts.append("Local Project Handoff: \(projectName)")
        parts.append("Git Branch: \(branch)")
        if let remoteURL {
            parts.append("Git Remote: \(remoteURL)")
        }

        if !modifiedFiles.isEmpty {
            let fileLines = modifiedFiles.prefix(30).map { file in
                "- [\(file.kind.rawValue)] \(file.path)"
            }.joined(separator: "\n")
            parts.append("Modified Files (\(modifiedFiles.count)):\n\(fileLines)")
        } else {
            parts.append("Modified Files: working tree clean")
        }

        let recentTurns = currentMessages
            .filter { $0.role == .user || $0.role == .assistant }
            .suffix(6)
            .compactMap { msg -> String? in
                let compact = msg.content
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: "\n", with: " ")
                guard !compact.isEmpty else { return nil }
                let clipped = compact.count > 240 ? String(compact.prefix(239)) + "…" : compact
                let label = msg.role == .user ? "User" : "Assistant"
                return "- \(label): \(clipped)"
            }
        if !recentTurns.isEmpty {
            parts.append("Recent Conversation:\n\(recentTurns.joined(separator: "\n"))")
        }

        var summary = parts.joined(separator: "\n\n")
        let trimmedDiff = rawDiff.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedDiff.isEmpty {
            let budget = max(0, 3_500 - summary.count - 24)
            if budget > 120 {
                let excerpt = trimmedDiff.count > budget
                    ? String(trimmedDiff.prefix(budget - 1)) + "…"
                    : trimmedDiff
                summary += "\n\nDiff Excerpt:\n\(excerpt)"
            }
        }
        if summary.count > 3_500 {
            summary = String(summary.prefix(3_499)) + "…"
        }

        let cloudProject = await createCloudProject(name: projectName, gitRepoURL: remoteURL)
        await openCloudProject(cloudProject, api: app.api, catalog: app.catalog)
        executionTarget = .maiaCloud
        cloudHandoffSummary = summary
        if draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            draft = "Continue working on \(projectName) using the attached local handoff context (branch `\(branch)`). Review the current changes and finish the next steps."
        }
        notice = "Packaged \(projectName) for MaiaChat Cloud — review and send to launch"
        app.pendingSelection = .cloudProject(cloudProject.id)
    }

    func clearCloudHandoff() {
        cloudHandoffSummary = nil
    }

    func clearCloudRuntimeState() {
        cloudPollTask?.cancel()
        cloudPollTask = nil
        if executionTarget == .maiaCloud {
            detachCloudStreamListener()
        }
        cloudTasks = []
        activeCloudTaskKey = nil
        activeCloudTaskIsRemoteRunning = false
        cloudTaskStatusText = nil
        cloudFiles = []
    }

    func sendCloudPrompt(api: APIClient, catalog: ModelCatalog) {
        let prompt = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }
        guard api.signedIn else {
            error = "Sign in to MaiaChat Cloud to run autonomous cloud tasks."
            return
        }

        // If a cloud task is ALREADY running (live stream or remote active), steer it live.
        if let activeKey = activeCloudTaskKey, isRunning || activeCloudTaskIsRemoteRunning {
            draft = ""
            error = nil
            messages.append(LocalChatMessage(
                role: .user,
                content: prompt,
                authorLabel: "Steered cloud agent"
            ))
            persistMessagesAndTitle(fromFirstPrompt: prompt)
            Task { [weak self] in
                guard let self else { return }
                do {
                    try await api.steerAutonomousTask(taskKey: activeKey, message: prompt)
                    self.notice = "Steered cloud agent"
                    self.cloudTaskStatusText = "Steering queued"
                } catch {
                    self.error = "Could not steer cloud agent: \((error as? APIError)?.message ?? error.localizedDescription)"
                }
            }
            return
        }

        guard let modelID = resolveCloudModelID(catalog: catalog) else {
            error = "No cloud model is available on your MaiaChat Cloud account. Configure an API key or subscription in Settings."
            return
        }

        let resolvedDisplayName = catalog.usable.first(where: { $0.id == modelID })?.displayName
            ?? primaryRoute?.modelDisplayName
            ?? modelID
        let runtimeMode = approvalPolicy == .fullAccess ? "full-access" : "supervised"
        let maxSteps = max(1, min(200, activeCloudMaxSteps > 0 ? activeCloudMaxSteps : 30))
        let isFirstRunInThread = messages.isEmpty || activeCloudProject?.lastTaskKey == nil
        let repoURL = activeCloudProject?.gitRepoURL?.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectivePrompt: String
        if isFirstRunInThread, let repoURL, !repoURL.isEmpty {
            effectivePrompt = "Git repository: \(repoURL)\n\n\(prompt)"
        } else {
            effectivePrompt = prompt
        }
        let handoffToSend = cloudHandoffSummary
        let projectSlug = activeCloudProject?.workspaceSlug
        let existingConversationID = activeCloudProject?.conversationId

        draft = ""
        error = nil
        verificationNote = nil
        escalationNote = nil
        streamingText = ""
        streamingReasoning = ""
        activeToolSteps = []
        activeCloudStep = 1
        activeCloudMaxSteps = maxSteps
        currentIteration = 1
        currentMaxIterations = maxSteps
        currentRole = "Cloud Agent"
        currentPhaseSummary = "Starting autonomous run on \(api.serverLabel)…"
        currentRouteLabel = "\(api.serverLabel) · \(resolvedDisplayName)"
        cloudTaskStatusText = "Starting on \(api.serverLabel)…"
        activeCloudTaskIsRemoteRunning = false
        isRunning = true

        messages.append(LocalChatMessage(role: .user, content: prompt))
        persistMessagesAndTitle(fromFirstPrompt: prompt)

        cloudPollTask?.cancel()
        cloudPollTask = nil
        runTask?.cancel()
        runTask = Task { [weak self] in
            guard let self else { return }
            let activeProject: CloudProjectBookmark
            if let existing = self.activeCloudProject {
                activeProject = existing
            } else {
                activeProject = await self.createCloudProject(name: "Cloud Project", gitRepoURL: nil)
            }

            if self.activeSession == nil {
                let session = LocalSession(
                    title: "\(activeProject.name) · Cloud",
                    modelID: modelID,
                    mode: self.mode,
                    executionTarget: .maiaCloud,
                    cloudProjectID: activeProject.id,
                    messages: self.messages
                )
                try? await self.sessionStore.upsert(session)
                self.sessions = await self.loadVisibleSessions()
                self.activeSessionID = session.id
            }

            let request = StartCloudAutonomousTaskRequest(
                prompt: effectivePrompt,
                modelId: modelID,
                projectWorkspace: projectSlug ?? activeProject.workspaceSlug,
                conversationId: existingConversationID,
                runtimeMode: runtimeMode,
                maxSteps: maxSteps,
                handoffSummary: handoffToSend
            )

            do {
                let bytes = try await api.startAutonomousTaskStream(request)
                self.cloudHandoffSummary = nil
                self.cloudTaskStatusText = "Running on \(api.serverLabel)"
                self.currentPhaseSummary = "Workspace cloud://\(activeProject.workspaceSlug)"

                for try await line in bytes.lines {
                    if Task.isCancelled { break }
                    guard let event = CloudAutonomousStreamParser.parseLine(line) else { continue }
                    await self.handleCloudStreamEvent(
                        event,
                        modelDisplayName: resolvedDisplayName,
                        serverLabel: api.serverLabel,
                        api: api
                    )
                }

                if !self.streamingText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let trailing = self.streamingText
                    self.messages.append(LocalChatMessage(
                        role: .assistant,
                        content: trailing,
                        authorLabel: "MaiaChat Cloud · \(resolvedDisplayName)"
                    ))
                    self.streamingText = ""
                }
            } catch is CancellationError {
                // Detached or stopped by user — leave state intact.
            } catch {
                self.error = (error as? APIError)?.message ?? error.localizedDescription
                self.cloudTaskStatusText = "Failed"
                if !self.streamingText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    self.messages.append(LocalChatMessage(
                        role: .assistant,
                        content: self.streamingText,
                        authorLabel: "MaiaChat Cloud · \(resolvedDisplayName)"
                    ))
                    self.streamingText = ""
                }
            }

            self.isRunning = false
            self.currentRole = nil
            self.currentPhaseSummary = nil
            self.persistActiveSessionMetadata()
            await self.refreshCloudTasks(api: api)
        }
    }

    func stopCloudRun(api: APIClient) {
        let keyToAbort = activeCloudTaskKey
        cloudPollTask?.cancel()
        cloudPollTask = nil
        runTask?.cancel()
        runTask = nil

        if !streamingText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            messages.append(LocalChatMessage(
                role: .assistant,
                content: streamingText,
                authorLabel: currentRouteLabel ?? "MaiaChat Cloud"
            ))
            streamingText = ""
        }
        isRunning = false
        activeCloudTaskIsRemoteRunning = false
        currentRole = nil
        currentPhaseSummary = nil
        cloudTaskStatusText = "Stopping…"
        persistActiveSessionMetadata()

        guard let key = keyToAbort, !key.isEmpty, api.signedIn else {
            cloudTaskStatusText = "Stopped"
            return
        }

        Task { [weak self] in
            guard let self else { return }
            do {
                try await api.abortAutonomousTask(taskKey: key)
                self.cloudTaskStatusText = "Stopped"
                self.notice = "Stopped cloud run"
            } catch {
                self.error = "Could not stop cloud task: \((error as? APIError)?.message ?? error.localizedDescription)"
            }
            await self.refreshCloudTasks(api: api)
        }
    }

    private func handleCloudStreamEvent(
        _ event: CloudAutonomousStreamEvent,
        modelDisplayName: String,
        serverLabel: String,
        api: APIClient
    ) async {
        let author = "MaiaChat Cloud · \(modelDisplayName)"

        if !event.taskKey.isEmpty, activeCloudTaskKey != event.taskKey {
            activeCloudTaskKey = event.taskKey
            await persistCloudBookmarkLink(taskKey: event.taskKey, conversationId: event.conversationId)
            persistActiveSessionMetadata()
        } else if let convID = event.conversationId, !convID.isEmpty {
            await persistCloudBookmarkLink(taskKey: activeCloudTaskKey, conversationId: convID)
        }

        if let step = event.step, step > 0 {
            activeCloudStep = step
            currentIteration = step
        }
        if let max = event.maxSteps, max > 0 {
            activeCloudMaxSteps = max
            currentMaxIterations = max
        }

        switch event.kind {
        case .initialized:
            cloudTaskStatusText = "Running on \(serverLabel)"
            if let ws = event.projectWorkspace, !ws.isEmpty {
                currentPhaseSummary = "Workspace cloud://\(ws)"
            }
            Task { [weak self] in
                await self?.refreshCloudTasks(api: api)
            }

        case .stepStart:
            cloudTaskStatusText = "Step \(max(1, activeCloudStep))/\(activeCloudMaxSteps)"

        case .textDelta:
            if let delta = event.delta {
                streamingText += delta
            }

        case .textComplete:
            let completed = (event.content?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                ? event.content!
                : streamingText
            if !completed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if messages.last?.role != .assistant || messages.last?.content != completed {
                    messages.append(LocalChatMessage(role: .assistant, content: completed, authorLabel: author))
                }
            }
            streamingText = ""
            persistActiveSessionMetadata()

        case .toolCall:
            let id = event.toolCallId ?? UUID().uuidString
            let name = event.toolName ?? "tool"
            if !activeToolSteps.contains(where: { $0.id == id }) {
                activeToolSteps.append(StudioToolStep(
                    id: id,
                    name: name,
                    argumentsJSON: event.argsSummary ?? "",
                    output: nil,
                    state: .running
                ))
            }
            cloudTaskStatusText = "Running \(name)…"

        case .toolResult:
            let output = event.resultSummary ?? event.error
            let failed = event.error != nil
            if let id = event.toolCallId, let idx = activeToolSteps.firstIndex(where: { $0.id == id }) {
                activeToolSteps[idx].output = output
                activeToolSteps[idx].state = failed ? .failed : .completed
            } else if let name = event.toolName,
                      let idx = activeToolSteps.lastIndex(where: { $0.name == name && $0.state == .running }) {
                activeToolSteps[idx].output = output
                activeToolSteps[idx].state = failed ? .failed : .completed
            }

        case .fileCreated:
            if let file = event.file {
                upsertCloudFile(file)
                cloudTaskStatusText = "Created \(file.name)"
            }

        case .fileModified:
            if let file = event.file {
                upsertCloudFile(file)
                cloudTaskStatusText = "Modified \(file.name)"
            }

        case .fileRead:
            if let file = event.file, file.content != nil {
                upsertCloudFile(file)
            }

        case .commandExecuted:
            let cmd = event.command ?? "shell"
            let exitCode = event.exitCode ?? 0
            let combinedOutput = [event.stdout, event.stderr]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: "\n")
            let outputSummary = combinedOutput.isEmpty
                ? "Exit code \(exitCode)"
                : "Exit \(exitCode)\n\(combinedOutput)"
            activeToolSteps.append(StudioToolStep(
                id: event.toolCallId ?? UUID().uuidString,
                name: "shell",
                argumentsJSON: cmd,
                output: outputSummary,
                state: exitCode == 0 ? .completed : .failed
            ))
            cloudTaskStatusText = "Ran command (exit \(exitCode))"

        case .progress:
            if let summary = event.summary, !summary.isEmpty {
                cloudTaskStatusText = summary
                currentPhaseSummary = summary
            }

        case .steerReceived:
            cloudTaskStatusText = "Steering applied"
            if let steer = event.steerMessage ?? event.summary, !steer.isEmpty {
                currentPhaseSummary = "Steered: \(steer)"
            }

        case .complete:
            for file in event.filesCreated { upsertCloudFile(file) }
            for file in event.filesModified { upsertCloudFile(file) }
            if let total = event.totalSteps, total > 0 {
                activeCloudStep = total
                currentIteration = total
            }
            let finalBody: String? = {
                if let finalOut = event.finalOutput, !finalOut.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return finalOut
                }
                if !streamingText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return streamingText
                }
                return nil
            }()
            if let finalBody, messages.last?.role != .assistant || messages.last?.content != finalBody {
                messages.append(LocalChatMessage(role: .assistant, content: finalBody, authorLabel: author))
            }
            streamingText = ""
            cloudTaskStatusText = "Completed in \(activeCloudStep) \(activeCloudStep == 1 ? "step" : "steps")"

        case .error:
            let msg = event.error ?? "Cloud autonomous task failed."
            error = msg
            cloudTaskStatusText = "Failed"
            if !streamingText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                messages.append(LocalChatMessage(role: .assistant, content: streamingText, authorLabel: author))
                streamingText = ""
            }

        case .aborted:
            cloudTaskStatusText = "Stopped"
            notice = "Cloud run stopped"
            if !streamingText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                messages.append(LocalChatMessage(role: .assistant, content: streamingText, authorLabel: author))
                streamingText = ""
            }

        case .timeout:
            error = event.error ?? "Cloud autonomous task timed out."
            cloudTaskStatusText = "Timed out"
            if !streamingText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                messages.append(LocalChatMessage(role: .assistant, content: streamingText, authorLabel: author))
                streamingText = ""
            }

        case nil:
            break
        }
    }

    private func upsertCloudFile(_ file: CloudFileInfo) {
        if let idx = cloudFiles.firstIndex(where: { $0.id == file.id }) {
            let existing = cloudFiles[idx]
            cloudFiles[idx] = CloudFileInfo(
                path: file.path.isEmpty ? existing.path : file.path,
                resolvedPath: file.resolvedPath ?? existing.resolvedPath,
                name: file.name.isEmpty ? existing.name : file.name,
                size: file.size ?? existing.size,
                content: file.content ?? existing.content,
                language: file.language ?? existing.language,
                isNew: file.isNew ?? existing.isNew
            )
        } else {
            cloudFiles.insert(file, at: 0)
        }
    }

    private func persistCloudBookmarkLink(taskKey: String?, conversationId: String?) async {
        guard var project = activeCloudProject else { return }
        var changed = false
        if let taskKey, !taskKey.isEmpty, project.lastTaskKey != taskKey {
            project.lastTaskKey = taskKey
            changed = true
        }
        if let conversationId, !conversationId.isEmpty, project.conversationId != conversationId {
            project.conversationId = conversationId
            changed = true
        }
        guard changed else { return }
        project.lastOpenedAt = Date()
        cloudProjects = await workspaceManager.upsertCloudProject(project)
    }

    private func startCloudTaskPolling(taskKey: String, api: APIClient) {
        cloudPollTask?.cancel()
        cloudPollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled, let self, self.activeCloudTaskKey == taskKey, !self.isRunning else { return }
                do {
                    let latest = try await api.getAutonomousTask(taskKey: taskKey)
                    self.activeCloudStep = latest.currentStep ?? self.activeCloudStep
                    self.activeCloudMaxSteps = latest.maxSteps ?? self.activeCloudMaxSteps
                    if let summary = latest.progressSummary, !summary.isEmpty {
                        self.cloudTaskStatusText = summary
                    }
                    self.activeCloudTaskIsRemoteRunning = latest.isActive
                    if let idx = self.cloudTasks.firstIndex(where: { $0.taskKey == taskKey }) {
                        self.cloudTasks[idx] = latest
                    }
                    if !latest.isActive {
                        if let final = latest.finalOutput?.trimmingCharacters(in: .whitespacesAndNewlines),
                           !final.isEmpty,
                           !self.messages.contains(where: { $0.role == .assistant && $0.content.contains(final) }) {
                            self.messages.append(LocalChatMessage(
                                role: .assistant,
                                content: final,
                                authorLabel: "MaiaChat Cloud · \(latest.modelId ?? "Autonomous Agent")"
                            ))
                            self.persistActiveSessionMetadata()
                        } else if let err = latest.errorMessage, !err.isEmpty {
                            self.error = err
                        }
                        self.cloudTaskStatusText = Self.cloudStatusDisplayName(for: latest.status)
                        return
                    }
                } catch {
                    // Transient network error — keep polling until cancelled.
                }
            }
        }
    }

    private func detachCloudStreamListener() {
        runTask?.cancel()
        runTask = nil
        if isRunning {
            if !streamingText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                messages.append(LocalChatMessage(
                    role: .assistant,
                    content: streamingText,
                    authorLabel: currentRouteLabel ?? "MaiaChat Cloud"
                ))
            }
            streamingText = ""
            streamingReasoning = ""
            currentRole = nil
            currentPhaseSummary = nil
            isRunning = false
            persistActiveSessionMetadata()
        }
    }

    private func ensureCloudModelRoute(from catalog: ModelCatalog) {
        if let current = primaryRoute, isCloudExecutableRoute(current, catalog: catalog) {
            return
        }
        guard let preferred = bestCloudCatalogModel(from: catalog) else { return }
        if catalog.isSubscriptionModel(preferred) {
            primaryRoute = .maiaCloudSubscription(modelID: preferred.id, displayName: preferred.displayName)
        } else {
            let rawKey = preferred.providerKey.isEmpty ? "cloud" : preferred.providerKey
            let displayProvider = StudioProviderPresentation.displayName(for: rawKey, fallback: preferred.providerDisplayName)
            primaryRoute = .maiaCloudProvider(
                providerKey: rawKey,
                providerName: displayProvider,
                modelID: preferred.id,
                displayName: preferred.displayName
            )
        }
    }

    private func isCloudExecutableRoute(_ route: StudioRouteTarget, catalog: ModelCatalog) -> Bool {
        switch route {
        case .maiaCloudProvider, .maiaCloudSubscription:
            return true
        case .standaloneOpenRouter(let modelID, _):
            return catalog.usable.contains(where: { $0.id == modelID || $0.id == "openrouter/\(modelID)" })
        case .localEngine, .claudeCLISubscription, .codexCLISubscription, .geminiAPICLI, .googleColab:
            return false
        }
    }

    private func resolveCloudModelID(catalog: ModelCatalog) -> String? {
        if let route = primaryRoute {
            switch route {
            case .maiaCloudProvider(_, _, let modelID, _), .maiaCloudSubscription(let modelID, _):
                if !modelID.isEmpty { return modelID }
            case .standaloneOpenRouter(let modelID, _):
                if let match = catalog.usable.first(where: { $0.id == "openrouter/\(modelID)" || $0.id == modelID }) {
                    return match.id
                }
            case .localEngine, .claudeCLISubscription, .codexCLISubscription, .geminiAPICLI, .googleColab:
                break
            }
        }
        return bestCloudCatalogModel(from: catalog)?.id
    }

    private func bestCloudCatalogModel(from catalog: ModelCatalog) -> ModelCatalog.Model? {
        if let def = catalog.defaultModel, !catalog.isLocalModel(def) {
            return def
        }
        return catalog.usable.first(where: { !catalog.isLocalModel($0) })
    }

    private func buildCloudTaskInspectionText(_ task: CloudAutonomousTask) -> String {
        var sections: [String] = []
        let stepText = "Step \(task.currentStep ?? 0)/\(task.maxSteps ?? 30)"
        var meta = ["Status: **\(Self.cloudStatusDisplayName(for: task.status))**", stepText]
        if let calls = task.toolCallsCount, calls > 0 {
            meta.append("\(calls) tool \(calls == 1 ? "call" : "calls")")
        }
        if let tokens = task.totalTokensUsed, tokens > 0 {
            meta.append("\(tokens) tokens")
        }
        sections.append(meta.joined(separator: " · "))

        if let summary = task.progressSummary?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
            sections.append(summary)
        }
        if let finalOutput = task.finalOutput?.trimmingCharacters(in: .whitespacesAndNewlines), !finalOutput.isEmpty {
            sections.append(finalOutput)
        }
        if let err = task.errorMessage?.trimmingCharacters(in: .whitespacesAndNewlines), !err.isEmpty {
            sections.append("**Error:** \(err)")
        }
        if task.isActive {
            sections.append("This task is actively running on MaiaChat Cloud. Use the composer below to steer it live, or click Stop to abort.")
        }
        return sections.joined(separator: "\n\n")
    }

    private static func cloudStatusDisplayName(for status: String) -> String {
        switch status.lowercased() {
        case "running": "Running"
        case "pending": "Pending"
        case "paused": "Paused"
        case "completed", "complete": "Completed"
        case "failed", "error": "Failed"
        case "aborted", "cancelled": "Stopped"
        case "timeout": "Timed out"
        default: status.capitalized
        }
    }

    private static func detectGitOriginURL(at rootURL: URL) -> String? {
        let configURL = rootURL.appending(path: ".git/config")
        guard let raw = try? String(contentsOf: configURL, encoding: .utf8) else { return nil }
        var inOrigin = false
        for rawLine in raw.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("[") {
                inOrigin = line == "[remote \"origin\"]"
                continue
            }
            if inOrigin, line.lowercased().hasPrefix("url") {
                let parts = line.split(separator: "=", maxSplits: 1)
                if parts.count == 2 {
                    let urlStr = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
                    if urlStr.hasPrefix("https://") || urlStr.hasPrefix("http://") {
                        return urlStr
                    }
                    if urlStr.hasPrefix("git@github.com:") {
                        let slug = String(urlStr.dropFirst("git@github.com:".count))
                            .replacingOccurrences(of: ".git", with: "")
                        return "https://github.com/\(slug)"
                    }
                }
            }
        }
        return nil
    }

    // MARK: - Sessions

    func createNewSession(
        engineStore: LocalEngineStore? = nil,
        mode overrideMode: CodingAgentMode? = nil,
        customTitle: String? = nil,
        detachWorkspace: Bool = false
    ) async {
        if !detachWorkspace && executionTarget == .maiaCloud, let project = activeCloudProject {
            await createNewCloudSession(for: project, api: nil, catalog: ModelCatalog())
            return
        }
        snapshotActiveRuntimeToBackground()
        let chosenMode = overrideMode ?? mode
        let chosenWorkspace = detachWorkspace ? nil : workspaceURL?.path
        let defaultTitle: String = {
            if let customTitle, !customTitle.isEmpty { return customTitle }
            if chosenMode == .chat { return "New Chat" }
            return workspaceURL.map { "\($0.lastPathComponent) · New Thread" } ?? "New Coding Thread"
        }()
        let routeComp = primaryRoute?.persistedComponents
        let session = LocalSession(
            title: defaultTitle,
            engineID: selectedEngineID ?? engineStore?.liveEngines.first?.id,
            modelID: selectedModelID,
            mode: chosenMode,
            workspacePath: chosenWorkspace,
            executionTarget: .thisMac,
            routeEndpointID: routeComp?.endpointID,
            routeProvider: routeComp?.provider,
            routeLabel: routeComp?.label
        )
        try? await sessionStore.upsert(session)
        sessions = await loadVisibleSessions()
        selectSession(session, syncWorkspace: false)
    }

    func createNewChatSession(engineStore: LocalEngineStore? = nil) async {
        await createNewSession(
            engineStore: engineStore,
            mode: .chat,
            customTitle: "New Chat",
            detachWorkspace: true
        )
    }

    func createNewCodeSession(engineStore: LocalEngineStore? = nil) async {
        let codeMode: CodingAgentMode = (mode == .chat) ? .agent : mode
        await createNewSession(
            engineStore: engineStore,
            mode: codeMode,
            customTitle: nil,
            detachWorkspace: false
        )
    }

    func selectSession(_ session: LocalSession, syncWorkspace: Bool = true) {
        if executionTarget == .maiaCloud {
            detachCloudStreamListener()
            cloudPollTask?.cancel()
            cloudPollTask = nil
            activeCloudTaskIsRemoteRunning = false
        } else {
            // Preserve any currently running local coding session in the background instead of killing it.
            snapshotActiveRuntimeToBackground()
        }
        activeSessionID = session.id
        markSessionRead(session.id)
        if let liveRuntime = sessionRuntimes[session.id], session.executionTarget != .maiaCloud {
            restoreForeground(from: liveRuntime, fallbackMessages: session.messages)
        } else {
            messages = session.messages
            isRunning = false
            pausedRunNotice = nil
            runStatusNotice = nil
            activeToolSteps = []
            pendingApproval = nil
            streamingText = ""
            streamingReasoning = ""
            currentIteration = 0
            currentMaxIterations = nil
            currentRole = nil
            currentPhaseSummary = nil
            currentRouteLabel = nil
            verificationNote = nil
            escalationNote = nil
            error = session.lastError
            isQuotaErrorBanner = false
        }
        if session.executionTarget == .maiaCloud {
            executionTarget = .maiaCloud
            if let projectID = session.cloudProjectID {
                activeCloudProjectID = projectID
            }
            activeCloudTaskKey = session.cloudTaskKey
        } else {
            executionTarget = .thisMac
            if primaryRoute == nil {
                if let savedRoute = StudioRouteTarget.fromPersisted(
                    endpointID: session.routeEndpointID,
                    provider: session.routeProvider,
                    modelID: session.modelID,
                    label: session.routeLabel
                ) {
                    primaryRoute = savedRoute
                }
                if let engineID = session.engineID { selectedEngineID = engineID }
                if let modelID = session.modelID { selectedModelID = modelID }
                if primaryRoute == nil, let engineID = session.engineID, let modelID = session.modelID {
                    primaryRoute = .localEngine(engineID: engineID, modelID: modelID)
                }
            }
        }
        mode = session.mode
        liveTelemetry = messages.last(where: { $0.telemetry != nil })?.telemetry
        liveContextTokens = 0
        liveCacheHitRate = nil
        liveDecodeTPS = nil
        serverReportedContextCap = nil
        if let lastTelemetry = liveTelemetry {
            updateLiveTelemetryMetrics(from: lastTelemetry)
        }
        currentRunMetrics = nil
        activeCompactionResult = nil
        compactionHistory = []
        compactedUpToMessageID = nil
        activeSwarmPlan = nil
        swarmWorkers = []
        swarmReviewNote = nil
        swarmAdaptiveActiveLimit = nil
        swarmAdaptiveReason = nil
        selectedSwarmWorkerID = nil
        if syncWorkspace,
           session.executionTarget != .maiaCloud,
           let path = session.workspacePath,
           workspaceURL?.path != path,
           !WorkspaceManager.isInternalAgentDirectory(path),
           FileManager.default.fileExists(atPath: path) {
            Task { await openWorkspace(URL(fileURLWithPath: path, isDirectory: true), syncSession: false) }
        }
    }

    func deleteSession(_ session: LocalSession) async {
        stopSessionRun(sessionID: session.id)
        sessionRuntimes.removeValue(forKey: session.id)
        if activeSessionID == session.id, executionTarget == .maiaCloud {
            detachCloudStreamListener()
        }
        try? await sessionStore.deleteSession(id: session.id)
        sessions = await loadVisibleSessions()
        if activeSessionID == session.id {
            if executionTarget == .maiaCloud, let cloudID = activeCloudProjectID {
                if let next = sessions.first(where: { $0.cloudProjectID == cloudID }) {
                    selectSession(next, syncWorkspace: false)
                } else if let project = activeCloudProject {
                    await createNewCloudSession(for: project, api: nil, catalog: ModelCatalog())
                }
            } else if let next = sessions.first(where: { $0.workspacePath == workspaceURL?.path && $0.executionTarget != .maiaCloud }) ?? sessions.first {
                selectSession(next)
            } else {
                await createNewSession()
            }
        }
    }

    private func persistActiveSessionMetadata() {
        guard var current = activeSession else { return }
        current.executionTarget = executionTarget
        if executionTarget == .maiaCloud {
            current.cloudProjectID = activeCloudProjectID
            current.cloudTaskKey = activeCloudTaskKey
            current.workspacePath = nil
        } else {
            current.engineID = selectedEngineID
            current.modelID = selectedModelID
            current.workspacePath = workspaceURL?.path
            current.cloudProjectID = nil
            current.cloudTaskKey = nil
        }
        current.mode = mode
        current.messages = messages
        Task {
            try? await sessionStore.upsert(current)
            sessions = await loadVisibleSessions()
        }
    }

    // MARK: - Multi-Provider Endpoint Resolution & Agent Loop Execution

    func resolveEndpoint(for target: StudioRouteTarget, app: AppModel) async throws -> LocalEndpointConfig {
        switch target {
        case .localEngine(let engineID, let modelID):
            let engine = app.engineStore.status(for: engineID)
            return try DesktopInferenceService.localEndpoint(
                engine: engine, id: engineID, modelID: modelID,
                fallback: engine.map { app.engineStore.defaultModelID(for: $0) } ?? "default",
                preferAnthropic: preferAnthropicDialect, thinking: localThinkingEffort
            )

        case .claudeCLISubscription(let modelID, let displayName):
            guard let execPath = LocalEngineController.resolveCLIExecutable(.claude) else {
                throw LocalDirectClientError.cliNotInstalled("Claude Code CLI (`claude`) was not found on this Mac.")
            }
            return LocalEndpointConfig.claudeCLI(
                modelID: modelID,
                label: displayName,
                executableURL: URL(fileURLWithPath: execPath),
                effort: claudeCLIEffort
            )

        case .codexCLISubscription(let modelID, let displayName):
            guard let execPath = LocalEngineController.resolveCLIExecutable(.codex) else {
                throw LocalDirectClientError.cliNotInstalled("OpenAI Codex CLI (`codex`) was not found on this Mac.")
            }
            return LocalEndpointConfig.codexCLI(
                modelID: modelID,
                label: displayName,
                executableURL: URL(fileURLWithPath: execPath)
            )

        case .geminiAPICLI(let modelID, let displayName):
            guard let execPath = LocalDirectClient.resolveGeminiAPICLIExecutable() else {
                throw LocalDirectClientError.cliNotInstalled("Google `gemini-api` CLI was not found in ~/.local/bin or PATH.")
            }
            return LocalEndpointConfig.geminiAPICLI(
                modelID: modelID,
                label: "Gemini API · \(displayName)",
                executableURL: URL(fileURLWithPath: execPath),
                effort: claudeCLIEffort
            )

        case .googleColab(let modelID, let displayName):
            return try app.colabStore.localEndpointConfig(forModelID: modelID, displayName: displayName)

        case .maiaCloudSubscription(let modelID, let displayName):
            guard app.signedIn else {
                throw LocalDirectClientError.invalidEndpoint("Sign in to MaiaChat Cloud to run Cloud Subscription models.")
            }
            let studioKey = await app.ensureStudioExternalAPIKey()
            return LocalEndpointConfig.maiaCloud(
                baseURL: app.api.baseURL,
                modelID: modelID,
                apiKey: studioKey,
                session: app.api.session,
                label: displayName
            )

        case .standaloneOpenRouter(let modelID, let displayName):
            let keyStore = OpenRouterKeyStore()
            let resolvedKey: String?
            switch keyStore.loadDetailed(allowInteraction: false) {
            case .found(let key):
                resolvedKey = key
            case .interactionRequired:
                // Explicit user Send: allow macOS Keychain ACL unlock cleanly.
                if case .found(let unlocked) = keyStore.loadDetailed(allowInteraction: true) {
                    resolvedKey = unlocked
                    app.refreshStandaloneOpenRouterKeyStatus()
                } else {
                    app.refreshStandaloneOpenRouterKeyStatus()
                    throw LocalDirectClientError.invalidEndpoint("OpenRouter key is locked in Keychain. Unlock it in Settings › API Keys or approve macOS Keychain access.")
                }
            case .notFound:
                resolvedKey = nil
            }
            return try DesktopInferenceService.openRouterEndpoint(
                modelID: modelID, key: resolvedKey, label: displayName, effort: claudeCLIEffort
            )

        case .maiaCloudProvider(_, let providerName, let modelID, let displayName):
            guard app.signedIn else {
                throw LocalDirectClientError.invalidEndpoint("Sign in to MaiaChat Cloud to run \(providerName) models.")
            }
            let studioKey = await app.ensureStudioExternalAPIKey()
            return LocalEndpointConfig.maiaCloud(
                baseURL: app.api.baseURL,
                modelID: modelID,
                apiKey: studioKey,
                session: app.api.session,
                label: "\(providerName) · \(displayName)"
            )
        }
    }

    /// Runs 3-stage Hermes-style session compaction using the fastest local endpoint (or active fallback)
    /// while preserving the full scrollable user transcript in `messages`.
    @discardableResult
    func compactSession(app: AppModel, focusInstructions: String? = nil) async -> CompactionResult? {
        guard !isCompacting, !messages.isEmpty else { return nil }
        guard !UnifiedMemoryCoordinator.shared.rendering else {
            error = UnifiedMemoryCoordinator.busyMessage
            return nil
        }
        isCompacting = true
        defer { isCompacting = false }

        // Resolve the preferred $0 local endpoint first (for fast free compaction with thinking=off),
        // falling back to active primary/orchestrator endpoint or deterministic fallback if none live.
        let compactEndpoint: LocalEndpointConfig? = await {
            if let primary = resolvedPrimaryTarget(engineStore: app.engineStore), primary.isLocal,
               let resolved = try? await resolveEndpoint(for: primary, app: app) {
                return resolved
            }
            if let loaded = app.engineStore.liveEnginesWithLoadedChatModels.first {
                return LocalEndpointConfig(
                    engine: loaded.engine,
                    modelID: loaded.modelID,
                    preferAnthropicDialect: false,
                    thinkingEffort: .off
                )
            }
            if let primary = resolvedPrimaryTarget(engineStore: app.engineStore),
               let resolved = try? await resolveEndpoint(for: primary, app: app) {
                return resolved
            }
            if let orch = orchestratorRoute,
               let resolved = try? await resolveEndpoint(for: orch, app: app) {
                return resolved
            }
            return nil
        }()

        // Build input window starting from any prior rolling checkpoint so multi-hour sessions re-compact cleanly.
        let inputWindow = SessionCompactor.buildEffectiveHistory(
            allMessages: messages,
            compactedUpToMessageID: compactedUpToMessageID,
            summaryMarkdown: activeCompactionResult?.summaryMarkdown
        )

        let result = await sessionCompactor.compact(
            messages: inputWindow,
            priorSummary: activeCompactionResult?.summaryMarkdown,
            endpoint: compactEndpoint,
            protectRecentMessages: 6,
            contextLimitTokens: activeContextLimitTokens,
            focusInstructions: focusInstructions
        )

        activeCompactionResult = result
        compactionHistory.append(result)
        if let boundary = result.compactedUpToMessageID {
            compactedUpToMessageID = boundary
        }
        liveContextTokens = result.afterTokensEstimate
        let beforeStr = Self.compactTokenLabel(result.beforeTokensEstimate)
        let afterStr = Self.compactTokenLabel(result.afterTokensEstimate)
        notice = "Session compacted · \(beforeStr) → \(afterStr) tokens"
        return result
    }

    private func shouldAutoCompactBeforeSend() -> Bool {
        guard autoCompactThreshold > 0,
              let limit = activeContextLimitTokens,
              limit > 0,
              messages.count >= 6 else {
            return false
        }
        let triggerTokens = Int(Double(limit) * autoCompactThreshold)
        return liveContextTokens >= triggerTokens
    }

    private static func compactTokenLabel(_ count: Int) -> String {
        if count >= 1_000_000 {
            return String(format: "%.1fM", Double(count) / 1_000_000.0)
        }
        if count >= 1_000 {
            return String(format: "%.0fK", Double(count) / 1_000.0)
        }
        return "\(count)"
    }

    func send(app: AppModel) {
        let prompt = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }

        // Intercept `/compact` and `/compact <optional focus instructions>` directly in the composer.
        let compactCmd = SessionCompactor.parseCompactSlashCommand(prompt)
        if compactCmd.isCompact {
            guard !isRunning && !isCompacting else { return }
            draft = ""
            error = nil
            Task { [weak self] in
                guard let self else { return }
                await self.compactSession(app: app, focusInstructions: compactCmd.focus)
            }
            return
        }

        if executionTarget == .maiaCloud {
            sendCloudPrompt(api: app.api, catalog: app.catalog)
            return
        }

        guard !isRunning && !isCompacting else { return }

        guard let activePrimaryTarget = resolvedPrimaryTarget(engineStore: app.engineStore) else {
            error = "Choose a Local Engine, Subscription, or Cloud Provider model before sending."
            return
        }

        if UnifiedMemoryCoordinator.shared.rendering,
           activePrimaryTarget.isLocal || orchestratorRoute?.isLocal == true || executionMode == .swarm {
            error = UnifiedMemoryCoordinator.busyMessage
            return
        }

        if (executionMode == .orchestratorAndWorker || executionMode == .swarm) && mode == .agent && orchestratorRoute == nil {
            let modeTitle = executionMode == .swarm ? "Swarm" : "Orchestrator + Coder"
            error = "Choose an Orchestrator model in Agent Loop Settings before running \(modeTitle) mode."
            return
        }

        let rootURL = workspaceURL ?? WorkspaceManager.defaultProjectsParentURL
        let expandedSlash = app.pluginManager.expandSlashCommand(prompt, workspaceURL: workspaceURL)
        let effectivePrompt = expandedSlash?.expandedPrompt ?? prompt
        lastSubmittedPrompt = prompt
        syncActiveContextLimit(from: app.engineStore)
        draft = ""
        error = nil
        isQuotaErrorBanner = false
        verificationNote = nil
        escalationNote = nil
        runStatusNotice = expandedSlash.map { "Running plugin command \($0.command.trigger) (\($0.command.pluginID))" }
        pausedRunNotice = nil
        streamingText = ""
        streamingReasoning = ""
        activeToolSteps = []
        pendingToolCallsByID = [:]
        currentIteration = 1
        currentMaxIterations = turnLimit.fixedLimit
        let isSwarmRun = executionMode == .swarm && mode == .agent
        let isDualRoleRun = executionMode == .orchestratorAndWorker && mode == .agent
        let usesOrchestrator = isDualRoleRun || isSwarmRun
        if isSwarmRun {
            activeSwarmPlan = nil
            swarmWorkers = []
            swarmReviewNote = nil
            swarmAdaptiveActiveLimit = nil
            swarmAdaptiveReason = nil
            selectedSwarmWorkerID = nil
        }
        currentRole = usesOrchestrator ? "Orchestrator" : nil
        currentPhaseSummary = isSwarmRun
            ? "Preparing \(swarmWorkerCount)-worker Swarm run"
            : (isDualRoleRun ? "Preparing dual-role Orchestrator + Coder run" : nil)
        currentRouteLabel = activePrimaryTarget.shortLabel
        isRunning = true

        let activeOrchRoute = usesOrchestrator ? orchestratorRoute : nil
        let isOrchSubscriptionCLI: Bool = {
            switch activeOrchRoute {
            case .claudeCLISubscription, .codexCLISubscription: return true
            default: return false
            }
        }()
        let firstPromptLine = prompt.split(whereSeparator: \.isNewline).first.map(String.init) ?? prompt
        let promptPreview = firstPromptLine.count > 140
            ? String(firstPromptLine.prefix(139)) + "…"
            : firstPromptLine
        activeRunWorkspaceURL = workspaceURL
        currentRunMetrics = StudioRunMetrics(
            executionMode: executionMode,
            workspacePath: workspaceURL?.path,
            promptPreview: promptPreview,
            orchestratorLabel: activeOrchRoute?.shortLabel,
            orchestratorIsSubscriptionCLI: isOrchSubscriptionCLI,
            coderLabel: activePrimaryTarget.shortLabel,
            coderIsLocal: activePrimaryTarget.isLocal
        )

        let historySnapshotBeforeUser = messages
        let userMessage = LocalChatMessage(role: .user, content: prompt)
        messages.append(userMessage)
        persistMessagesAndTitle(fromFirstPrompt: prompt)

        let targetSessionID = activeSessionID ?? UUID().uuidString
        let targetWorkspaceName = workspaceURL?.lastPathComponent ?? "Workspace"
        let targetSessionTitle = activeSession?.title ?? promptPreview
        onHumanPromptSent?(targetSessionID, targetWorkspaceName, targetSessionTitle, prompt)

        var runtime = sessionRuntimes[targetSessionID] ?? StudioSessionRuntime(sessionID: targetSessionID)
        runtime.isRunning = true
        runtime.status = .running
        runtime.currentIteration = 1
        runtime.currentMaxIterations = turnLimit.fixedLimit
        runtime.currentRole = currentRole
        runtime.currentPhaseSummary = currentPhaseSummary
        runtime.currentRouteLabel = currentRouteLabel
        runtime.runStatusNotice = nil
        runtime.pausedRunNotice = nil
        runtime.streamingText = ""
        runtime.streamingReasoning = ""
        runtime.activeToolSteps = []
        runtime.pendingApproval = nil
        runtime.workspaceApprovedTools = workspaceApprovedTools
        runtime.verificationNote = nil
        runtime.escalationNote = nil
        runtime.error = nil
        runtime.isQuotaErrorBanner = false
        runtime.lastSubmittedPrompt = prompt
        runtime.messages = messages
        runtime.workspacePath = rootURL.path
        runtime.routeTarget = activePrimaryTarget
        sessionRuntimes[targetSessionID] = runtime

        sessionTasks[targetSessionID]?.cancel()
        let capturedMode = self.mode
        let capturedTurnLimit = self.turnLimit
        let capturedVerify = self.verificationCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        let capturedAutoApproveReadOnly = self.autoApproveReadOnly
        let capturedApprovalPolicy = self.approvalPolicy
        let capturedThinking = self.localThinkingEffort
        let capturedContextLimit = self.activeContextLimitTokens
        let capturedComputerScope = self.computerControlScope
        let capturedComputerUseEnabled = self.computerUseEnabled
        let capturedExecutionMode = self.executionMode
        let capturedMaxReviewRounds = self.maxReviewRounds
        let capturedOrchRoute = self.orchestratorRoute
        let capturedEscRoute = self.escalationRoute
        let capturedEscOnVerify = self.escalateOnVerificationFailure
        let capturedUseCloudPlan = self.useCloudForPlanning

        let launchedTask = Task { [weak self] in
            guard let self else { return }
            do {
                // Auto-trigger Hermes-style session compaction if live context occupancy reached threshold.
                if self.activeSessionID == targetSessionID, self.shouldAutoCompactBeforeSend() {
                    self.currentPhaseSummary = "Auto-compacting session context…"
                    let priorCount = historySnapshotBeforeUser.count
                    if priorCount >= 6 {
                        _ = await self.compactSession(app: app)
                    }
                }

                let effectiveHistory = SessionCompactor.buildEffectiveHistory(
                    allMessages: historySnapshotBeforeUser,
                    compactedUpToMessageID: self.activeSessionID == targetSessionID ? self.compactedUpToMessageID : nil,
                    summaryMarkdown: self.activeSessionID == targetSessionID ? self.activeCompactionResult?.summaryMarkdown : nil
                )

                let mediaBridge = await self.prepareMediaStudioBridge(app: app)

                if isSwarmRun, let orchTarget = capturedOrchRoute {
                    let orchEndpoint = try await self.resolveEndpoint(for: orchTarget, app: app)
                    let defaultWorkerEndpoint = try await self.resolveEndpoint(for: activePrimaryTarget, app: app)
                    let defaultSpec = SwarmWorkerEndpointSpec(
                        endpoint: defaultWorkerEndpoint,
                        label: activePrimaryTarget.shortLabel,
                        isLocal: activePrimaryTarget.isLocal
                    )

                    var resolvedOverrides: [Int: SwarmWorkerEndpointSpec] = [:]
                    for (slot, overrideRoute) in self.swarmWorkerOverrides where slot >= 0 && slot < self.swarmWorkerCount {
                        if let resolved = try? await self.resolveEndpoint(for: overrideRoute, app: app) {
                            resolvedOverrides[slot] = SwarmWorkerEndpointSpec(
                                endpoint: resolved,
                                label: overrideRoute.shortLabel,
                                isLocal: overrideRoute.isLocal
                            )
                        }
                    }

                    let swarmConfig = SwarmConfiguration(
                        workspaceURL: rootURL,
                        orchestrator: orchEndpoint,
                        orchestratorLabel: orchTarget.shortLabel,
                        defaultWorker: defaultSpec,
                        perWorkerOverrides: resolvedOverrides,
                        workerCount: self.swarmWorkerCount,
                        workerTurnLimit: capturedTurnLimit,
                        maxReviewRounds: capturedMaxReviewRounds,
                        verificationCommand: capturedVerify.isEmpty ? nil : capturedVerify,
                        approvalPolicy: capturedApprovalPolicy,
                        autoApproveReadOnlyTools: capturedAutoApproveReadOnly,
                        localThinkingEffort: capturedThinking,
                        activeContextLimitTokens: capturedContextLimit,
                        enforceFileOwnership: self.swarmEnforceFileOwnership,
                        adaptiveConcurrency: self.swarmAdaptiveConcurrency,
                        mediaStudioCapabilities: mediaBridge.summary
                    )

                    let swarmStream = await self.swarmRunner.run(
                        prompt: prompt,
                        history: effectiveHistory,
                        configuration: swarmConfig,
                        approveTool: { [weak self] request in
                            guard let self else { return false }
                            return await self.requestToolApproval(request, forSessionID: targetSessionID)
                        },
                        mediaToolHandler: mediaBridge.handler
                    )

                    for await event in swarmStream {
                        if Task.isCancelled { break }
                        self.handleSwarmEvent(event)
                        if self.activeSessionID == targetSessionID {
                            self.sessionRuntimes[targetSessionID]?.messages = self.messages
                        }
                    }
                } else {
                    let coderEndpoint = try await self.resolveEndpoint(for: activePrimaryTarget, app: app)

                    var orchestratorEndpoint: LocalEndpointConfig?
                    if capturedExecutionMode == .orchestratorAndWorker, let orchTarget = capturedOrchRoute {
                        orchestratorEndpoint = try await self.resolveEndpoint(for: orchTarget, app: app)
                    }

                    var escalationEndpoint: LocalEndpointConfig?
                    if capturedExecutionMode == .escalationFallback, let escTarget = capturedEscRoute {
                        escalationEndpoint = try await self.resolveEndpoint(for: escTarget, app: app)
                    }

                    let routing = HybridRoutingConfig(
                        primaryLocal: coderEndpoint,
                        escalationCloud: escalationEndpoint,
                        escalateOnVerificationFailure: capturedEscOnVerify,
                        useCloudForPlanning: capturedExecutionMode == .escalationFallback && capturedUseCloudPlan,
                        executionMode: capturedExecutionMode,
                        orchestrator: orchestratorEndpoint,
                        maxReviewRounds: capturedMaxReviewRounds
                    )

                    let pluginCaps = app.pluginManager.activeCapabilities(workspaceURL: rootURL)
                    let config = AgentLoopConfiguration(
                        mode: capturedMode,
                        workspaceURL: rootURL,
                        routing: routing,
                        turnLimit: capturedTurnLimit,
                        verificationCommand: capturedVerify.isEmpty ? nil : capturedVerify,
                        autoApproveReadOnlyTools: capturedAutoApproveReadOnly,
                        approvalPolicy: capturedApprovalPolicy,
                        localThinkingEffort: capturedThinking,
                        activeContextLimitTokens: capturedContextLimit,
                        computerControlScope: capturedComputerScope,
                        computerUseEnabled: capturedComputerUseEnabled,
                        mediaStudioCapabilities: mediaBridge.summary,
                        pluginCapabilities: pluginCaps.isEmpty ? nil : pluginCaps
                    )

                    let loopRunner = LocalAgentLoopRunner(client: self.directClient)
                    let stream = await loopRunner.run(
                        prompt: effectivePrompt,
                        history: effectiveHistory,
                        configuration: config,
                        approveTool: { [weak self] request in
                            guard let self else { return false }
                            return await self.requestToolApproval(request, forSessionID: targetSessionID)
                        },
                        mediaToolHandler: mediaBridge.handler
                    )

                    for await event in stream {
                        if Task.isCancelled { break }
                        self.handleAgentEvent(event, forSessionID: targetSessionID)
                    }
                    if case .maiaCloudProvider(let key, _, _, _) = activePrimaryTarget, key == "maiachat-cloud" {
                        await app.loadCloudCredits()
                    }
                }
            } catch {
                self.recordRunError(error.localizedDescription, forSessionID: targetSessionID)
            }

            self.finishSessionRun(
                sessionID: targetSessionID,
                workspaceURL: rootURL,
                archonSentLast: false
            )
            await self.refreshWorkspace()
            if activePrimaryTarget.isLocal {
                Task { await app.engineStore.refreshLiveEngines() }
            }
        }
        sessionTasks[targetSessionID] = launchedTask
        runTask = launchedTask
    }

    private func handleSwarmEvent(_ event: SwarmEvent) {
        switch event {
        case .phaseChanged(let role, let summary):
            currentRole = role
            currentPhaseSummary = summary
            if role == "Orchestrator", let orch = orchestratorRoute {
                currentRouteLabel = "Orchestrator · \(orch.shortLabel)"
            } else if role == "Swarm" {
                currentRouteLabel = "Swarm (\(swarmWorkers.count) workers)"
            }

        case .planReady(let plan, let workers):
            activeSwarmPlan = plan
            swarmWorkers = workers

        case .orchestratorTurnCompleted(let msg):
            if !msg.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               !messages.contains(where: { $0.id == msg.id }) {
                messages.append(msg)
            }
            if let telemetry = msg.telemetry {
                liveTelemetry = telemetry
                currentRunMetrics?.recordTurn(
                    role: .orchestrator,
                    modelLabel: orchestratorRoute?.shortLabel ?? telemetry.modelID ?? "Orchestrator",
                    isLocal: telemetry.engineID != nil,
                    telemetry: telemetry
                )
                updateLiveTelemetryMetrics(from: telemetry)
            }

        case .workerStarted(let workerID, _):
            if let idx = swarmWorkers.firstIndex(where: { $0.id == workerID }) {
                swarmWorkers[idx].status = .running
                swarmWorkers[idx].currentAction = "Working…"
            }

        case .workerToolCall(let workerID, let toolName, let summary, let isError):
            if let idx = swarmWorkers.firstIndex(where: { $0.id == workerID }) {
                swarmWorkers[idx].currentAction = summary
                swarmWorkers[idx].logEntries.append(isError ? "✕ \(toolName): \(summary)" : "→ \(summary)")
                if swarmWorkers[idx].logEntries.count > 120 {
                    swarmWorkers[idx].logEntries.removeFirst(swarmWorkers[idx].logEntries.count - 120)
                }
            }
            if toolName == "run_command" || toolName == "sculta_3d" {
                inspectForPreviewURL(summary)
                inspectFor3DModelOutput(summary)
                scheduleMidRunWorkspaceRefresh()
            }

        case .workerFileWritten(let workerID, let path, let action, let modelLabel):
            if let idx = swarmWorkers.firstIndex(where: { $0.id == workerID }) {
                if !swarmWorkers[idx].filesWritten.contains(path) {
                    swarmWorkers[idx].filesWritten.append(path)
                }
                swarmWorkers[idx].logEntries.append("✓ \(action) \(path)")
            }
            currentRunMetrics?.recordFileAttribution(
                path: path,
                action: action,
                authorRole: workerID,
                modelLabel: modelLabel,
                workerID: workerID
            )
            scheduleMidRunWorkspaceRefresh()

        case .workerTurnStats(let workerID, let turns, let promptTokens, let outputTokens, let decodeTPS, let telemetry):
            if let idx = swarmWorkers.firstIndex(where: { $0.id == workerID }) {
                swarmWorkers[idx].turns = turns
                swarmWorkers[idx].promptTokens = promptTokens
                swarmWorkers[idx].outputTokens = outputTokens
                if let decodeTPS, decodeTPS > 0 {
                    swarmWorkers[idx].decodeTPS = decodeTPS
                }
            }
            if let telemetry {
                liveTelemetry = telemetry
                let worker = swarmWorkers.first(where: { $0.id == workerID })
                currentRunMetrics?.recordTurn(
                    role: .coder,
                    modelLabel: worker?.modelLabel ?? telemetry.modelID ?? workerID,
                    isLocal: worker?.isLocal ?? (telemetry.engineID != nil),
                    telemetry: telemetry,
                    workerID: workerID
                )
                updateLiveTelemetryMetrics(from: telemetry)
            }
            let agg = liveSwarmAggregateTPS
            if agg > 0 {
                liveDecodeTPS = agg
            }

        case .workerCompleted(let workerID, let state):
            if let idx = swarmWorkers.firstIndex(where: { $0.id == workerID }) {
                swarmWorkers[idx] = state
            }
            scheduleMidRunWorkspaceRefresh()

        case .workerFailed(let workerID, let errMsg, let state):
            if let idx = swarmWorkers.firstIndex(where: { $0.id == workerID }) {
                swarmWorkers[idx] = state
            }
            if StudioErrorClassifier.isQuotaOrRateLimitError(errMsg) {
                recordRunError("\(workerID): \(errMsg)")
            }

        case .concurrencyLimitChanged(let activeLimit, let maxWorkers, let reason):
            swarmAdaptiveActiveLimit = activeLimit < maxWorkers ? activeLimit : nil
            swarmAdaptiveReason = activeLimit < maxWorkers ? reason : nil
            currentPhaseSummary = reason

        case .workerWaitStateChanged(let workerID, let waiting, let activeLimit, let maxWorkers):
            if let idx = swarmWorkers.firstIndex(where: { $0.id == workerID }),
               swarmWorkers[idx].status == .running || swarmWorkers[idx].status == .queued {
                if waiting {
                    swarmWorkers[idx].status = .queued
                    swarmWorkers[idx].currentAction = "Queued (Adaptive \(activeLimit)/\(maxWorkers))"
                } else {
                    swarmWorkers[idx].status = .running
                    if swarmWorkers[idx].currentAction.hasPrefix("Queued (Adaptive") {
                        swarmWorkers[idx].currentAction = "Running (Adaptive \(activeLimit)/\(maxWorkers))…"
                    }
                }
            }

        case .verificationStarted(let command):
            verificationNote = "Running verification: \(command)"

        case .verificationCompleted(let command, let exitCode, let output):
            verificationNote = exitCode == 0
                ? "Verified (\(command) exited 0)"
                : "Verification failed (\(command) exited \(exitCode))"
            inspectForPreviewURL(output)

        case .reviewCompleted(let round, let approved, let notes, let affected):
            if approved {
                swarmReviewNote = "Round \(round): APPROVED"
            } else {
                let targetList = affected.isEmpty ? "all workers" : affected.joined(separator: ", ")
                swarmReviewNote = "Round \(round): REVISE (\(targetList)) — \(String(notes.prefix(160)))"
            }

        case .completed(let summary, let workers):
            swarmWorkers = workers
            let trimmed = summary.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, messages.last?.content != trimmed {
                messages.append(LocalChatMessage(
                    role: .assistant,
                    content: trimmed,
                    authorLabel: "Orchestrator · \(orchestratorRoute?.shortLabel ?? "Swarm")"
                ))
            }
            currentRole = nil
            currentPhaseSummary = nil
            isRunning = false

        case .failed(let message):
            recordRunError(message)
            currentRole = nil
            currentPhaseSummary = nil
            isRunning = false
        }
    }

    func clearError() {
        error = nil
        isQuotaErrorBanner = false
    }

    func clearPausedRunNotice() {
        pausedRunNotice = nil
    }

    /// Resumes a run that paused on a fixed turn limit, safety ceiling, or doom-loop / no-progress guard.
    func continuePausedRun(app: AppModel, switchToUntilDone: Bool = false) {
        guard !isRunning && !isCompacting else { return }
        if switchToUntilDone {
            turnLimit = .untilDone
        }
        let reason = pausedRunNotice?.reason
        pausedRunNotice = nil
        let continuationPrompt: String = switch reason {
        case .doomLoopHalted, .noProgressHalted:
            "Continue from where you paused. Inspect the previous error or current workspace files, try a different approach to resolve any blocker, and finish the remaining work cleanly."
        default:
            "Continue from where you paused and complete the remaining work. Verify your changes and summarize once everything is finished."
        }
        draft = continuationPrompt
        send(app: app)
    }

    private func recordRunError(_ message: String) {
        error = message
        isQuotaErrorBanner = StudioErrorClassifier.isQuotaOrRateLimitError(message)
    }

    /// Swaps the active orchestrator (or primary model in Single mode) to `fallbackOrchestratorRoute`
    /// and immediately resumes the interrupted prompt in 1 click.
    @discardableResult
    func switchToFallbackOrchestratorAndContinue(app: AppModel) -> Bool {
        guard !isRunning, let fallback = fallbackOrchestratorRoute else { return false }

        if executionMode == .orchestratorAndWorker || executionMode == .swarm {
            orchestratorRoute = fallback
        } else {
            selectRoute(fallback)
        }

        clearError()
        notice = "Switched to \(fallback.shortLabel) — continuing run"

        let resumePrompt: String = {
            if let lastPrompt = lastSubmittedPrompt, !lastPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if messages.last?.role == .user && messages.last?.content == lastPrompt {
                    messages.removeLast()
                }
                return lastPrompt
            }
            if let lastUser = messages.last(where: { $0.role == .user }) {
                if messages.last?.id == lastUser.id {
                    messages.removeLast()
                }
                return lastUser.content
            }
            return "Continue the interrupted task from the current workspace state."
        }()

        draft = resumePrompt
        send(app: app)
        return true
    }

    private func resolvedPrimaryTarget(engineStore: LocalEngineStore) -> StudioRouteTarget? {
        if let primaryRoute {
            return primaryRoute
        }
        if let engineID = selectedEngineID,
           let status = engineStore.status(for: engineID),
           status.isLive,
           let resolvedModel = (selectedModelID?.isEmpty == false ? selectedModelID : nil)
            ?? engineStore.resolvedDefaultModelID(for: status) {
            return .localEngine(engineID: engineID, modelID: resolvedModel)
        }
        if let loaded = engineStore.liveEnginesWithLoadedChatModels.first {
            return .localEngine(engineID: loaded.engine.id, modelID: loaded.modelID)
        }
        if let live = engineStore.liveEngines.first(where: { engineStore.resolvedDefaultModelID(for: $0) != nil }),
           let modelID = engineStore.resolvedDefaultModelID(for: live) {
            return .localEngine(engineID: live.id, modelID: modelID)
        }
        return nil
    }

    func stopRun() {
        if let activeID = activeSessionID {
            stopSessionRun(sessionID: activeID)
        } else {
            resolvePendingApprovalIfNeeded(false)
            pendingApproval = nil
            runTask?.cancel()
            runTask = nil
            isRunning = false
        }
        workspaceRefreshTask?.cancel()
        workspaceRefreshTask = nil
        needsFollowUpWorkspaceRefresh = false
    }

    func resolveApproval(_ choice: ToolApprovalChoice) {
        guard let activeID = activeSessionID else { return }
        resolveApproval(choice, forSessionID: activeID)
    }

    func resolveApproval(_ choice: ToolApprovalChoice, forSessionID sessionID: String) {
        let current = sessionRuntimes[sessionID]?.pendingApproval
            ?? (activeSessionID == sessionID ? pendingApproval : nil)
        guard let current else { return }
        switch choice {
        case .allowOnce:
            updateToolStep(id: current.request.toolCallID, state: .running, forSessionID: sessionID)
            sessionRuntimes[sessionID]?.pendingApproval = nil
            sessionRuntimes[sessionID]?.status = .running
            if activeSessionID == sessionID { pendingApproval = nil }
            resolvePendingApprovalIfNeeded(true, forSessionID: sessionID)
        case .allowInWorkspace:
            sessionRuntimes[sessionID]?.workspaceApprovedTools.insert(current.request.toolName)
            if activeSessionID == sessionID {
                workspaceApprovedTools.insert(current.request.toolName)
                pendingApproval = nil
            }
            updateToolStep(id: current.request.toolCallID, state: .running, forSessionID: sessionID)
            sessionRuntimes[sessionID]?.pendingApproval = nil
            sessionRuntimes[sessionID]?.status = .running
            resolvePendingApprovalIfNeeded(true, forSessionID: sessionID)
        case .deny:
            updateToolStep(id: current.request.toolCallID, state: .denied, forSessionID: sessionID)
            sessionRuntimes[sessionID]?.pendingApproval = nil
            sessionRuntimes[sessionID]?.status = .running
            if activeSessionID == sessionID { pendingApproval = nil }
            resolvePendingApprovalIfNeeded(false, forSessionID: sessionID)
        }
    }

    func requestToolApproval(_ request: AgentToolApprovalRequest, forSessionID sessionID: String? = nil) async -> Bool {
        let sid = sessionID ?? activeSessionID ?? ""
        if workspaceApprovedTools.contains(request.toolName)
            || sessionRuntimes[sid]?.workspaceApprovedTools.contains(request.toolName) == true {
            return true
        }
        updateToolStep(id: request.toolCallID, state: .pendingApproval, forSessionID: sid)
        let pending = PendingToolApproval(request: request)
        sessionRuntimes[sid]?.pendingApproval = pending
        sessionRuntimes[sid]?.status = .waitingApproval
        sessionRuntimes[sid]?.lastStoppedAt = Date()
        if activeSessionID == sid {
            pendingApproval = pending
        }
        if !sid.isEmpty && (activeSessionID != sid || !isCodeStudioVisible) {
            markSessionUnread(sid)
        }
        // Notify Archon immediately so Instant Approval Watch evaluates safe workspace tools without waiting for the timer.
        onSessionNeedsArchonCheck?(sid)
        return await withCheckedContinuation { continuation in
            if !sid.isEmpty {
                self.sessionApprovalContinuations[sid] = continuation
            } else {
                self.approvalContinuation = continuation
            }
        }
    }

    func resolvePendingApprovalIfNeeded(_ approved: Bool, forSessionID sessionID: String? = nil) {
        if let sid = sessionID, let cont = sessionApprovalContinuations.removeValue(forKey: sid) {
            cont.resume(returning: approved)
            return
        }
        if let continuation = approvalContinuation {
            approvalContinuation = nil
            continuation.resume(returning: approved)
        }
    }

    private func updateSessionRuntime(_ sessionID: String, _ mutate: (inout StudioSessionRuntime) -> Void) {
        guard !sessionID.isEmpty, var runtime = sessionRuntimes[sessionID] else { return }
        mutate(&runtime)
        sessionRuntimes[sessionID] = runtime
    }

    func handleAgentEvent(_ event: AgentLoopEvent, forSessionID sessionID: String? = nil) {
        let sid = sessionID ?? activeSessionID ?? ""
        let isForeground = sid.isEmpty || sid == activeSessionID
        if !sid.isEmpty && sessionRuntimes[sid] == nil {
            sessionRuntimes[sid] = StudioSessionRuntime(sessionID: sid)
        }

        switch event {
        case .iterationStarted(let iteration, let maxIters, let routeLabel):
            updateSessionRuntime(sid) { rt in
                rt.currentIteration = iteration
                rt.currentMaxIterations = maxIters
                rt.currentRouteLabel = routeLabel
                rt.streamingText = ""
                rt.streamingReasoning = ""
            }
            if isForeground {
                currentIteration = iteration
                currentMaxIterations = maxIters
                currentRouteLabel = routeLabel
                streamingText = ""
                streamingReasoning = ""
            }

        case .rolePhaseChanged(let role, let routeLabel, let summary):
            updateSessionRuntime(sid) { rt in
                rt.currentRole = role
                rt.currentRouteLabel = "\(role) · \(routeLabel)"
                rt.currentPhaseSummary = summary
                rt.streamingText = ""
                rt.streamingReasoning = ""
            }
            if isForeground {
                currentRole = role
                currentRouteLabel = "\(role) · \(routeLabel)"
                currentPhaseSummary = summary
                streamingText = ""
                streamingReasoning = ""
            }

        case .runNotice(let text):
            updateSessionRuntime(sid) { $0.runStatusNotice = text }
            if isForeground { runStatusNotice = text }

        case .paused(let reason, let summary, let iterations):
            let notice = PausedRunNotice(reason: reason, summary: summary, iterations: iterations)
            updateSessionRuntime(sid) { rt in
                rt.pausedRunNotice = notice
                rt.status = .paused
                rt.lastStoppedAt = Date()
            }
            if isForeground { pausedRunNotice = notice }

        case .assistantTurnCompleted(let assistantMessage):
            let hasVisible = !assistantMessage.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !(assistantMessage.reasoning ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !(assistantMessage.toolCalls ?? []).isEmpty
            if hasVisible {
                if sessionRuntimes[sid]?.messages.contains(where: { $0.id == assistantMessage.id }) == false {
                    sessionRuntimes[sid]?.messages.append(assistantMessage)
                }
                if isForeground && !messages.contains(where: { $0.id == assistantMessage.id }) {
                    messages.append(assistantMessage)
                }
            }
            if isForeground, let telemetry = assistantMessage.telemetry {
                liveTelemetry = telemetry
                if var metrics = currentRunMetrics {
                    let (role, modelLabel, isLocalTurn) = classifyTurnAuthor(
                        assistantMessage.authorLabel,
                        telemetry: telemetry,
                        metrics: metrics
                    )
                    metrics.recordTurn(
                        role: role,
                        modelLabel: modelLabel,
                        isLocal: isLocalTurn,
                        telemetry: telemetry
                    )
                    currentRunMetrics = metrics
                }
                updateLiveTelemetryMetrics(from: telemetry)
            }
            updateSessionRuntime(sid) { rt in
                rt.streamingText = ""
                rt.streamingReasoning = ""
            }
            if isForeground {
                streamingText = ""
                streamingReasoning = ""
            }

        case .stream(let streamEvent):
            switch streamEvent {
            case .textDelta(let delta):
                sessionRuntimes[sid]?.streamingText += delta
                if isForeground { streamingText += delta }
            case .reasoningDelta(let delta):
                sessionRuntimes[sid]?.streamingReasoning += delta
                if isForeground { streamingReasoning += delta }
            case .telemetry(let telemetry):
                if isForeground {
                    liveTelemetry = telemetry
                    updateLiveTelemetryMetrics(from: telemetry)
                }
            case .finished(_, let telemetry):
                if isForeground {
                    liveTelemetry = telemetry
                    updateLiveTelemetryMetrics(from: telemetry)
                }
            case .error(let msg):
                recordRunError(msg, forSessionID: sid)
            case .toolCallDelta, .toolCallCompleted:
                break
            }

        case .contextLimitUpdated(let limit):
            if isForeground, limit > 0 {
                serverReportedContextCap = limit
                if let current = activeContextLimitTokens, current > 0 {
                    activeContextLimitTokens = min(current, limit)
                } else {
                    activeContextLimitTokens = limit
                }
            }

        case .toolRequested(let call):
            let step = StudioToolStep(
                id: call.id,
                name: call.name,
                argumentsJSON: call.argumentsJSON,
                output: nil,
                state: .running
            )
            if sessionRuntimes[sid]?.activeToolSteps.contains(where: { $0.id == call.id }) == false {
                sessionRuntimes[sid]?.activeToolSteps.append(step)
            }
            if isForeground && !activeToolSteps.contains(where: { $0.id == call.id }) {
                activeToolSteps.append(step)
            }
            let attributionAuthor = currentToolAttributionAuthor()
            pendingToolCallsByID[call.id] = (
                call: call,
                role: attributionAuthor.role,
                modelLabel: attributionAuthor.modelLabel
            )

        case .toolCompleted(let id, let name, let output, let isError):
            if let idx = sessionRuntimes[sid]?.activeToolSteps.firstIndex(where: { $0.id == id }) {
                sessionRuntimes[sid]?.activeToolSteps[idx].output = output
                if sessionRuntimes[sid]?.activeToolSteps[idx].state != .denied {
                    sessionRuntimes[sid]?.activeToolSteps[idx].state = isError ? .failed : .completed
                }
            }
            if isForeground, let idx = activeToolSteps.firstIndex(where: { $0.id == id }) {
                activeToolSteps[idx].output = output
                if activeToolSteps[idx].state != .denied {
                    activeToolSteps[idx].state = isError ? .failed : .completed
                }
            }
            let pendingCall = pendingToolCallsByID.removeValue(forKey: id)
            if isForeground && (name == "run_command" || name == "sculta_3d") {
                inspectForPreviewURL(output)
                inspectFor3DModelOutput(output)
            }
            if !isError {
                if isForeground,
                   (name == "write_file" || name == "edit_file"
                    || name == MediaStudioToolBridge.generateImageToolName
                    || name == MediaStudioToolBridge.generateVideoToolName),
                   let entry = pendingCall,
                   let path = entry.call.decodedArguments()["path"] as? String {
                    currentRunMetrics?.recordFileAttribution(
                        path: path,
                        action: name,
                        authorRole: entry.role,
                        modelLabel: entry.modelLabel
                    )
                }
                if isForeground && (name == "write_file" || name == "edit_file" || name == "run_command" || name == "sculta_3d"
                                    || name == MediaStudioToolBridge.generateImageToolName
                                    || name == MediaStudioToolBridge.generateVideoToolName) {
                    scheduleMidRunWorkspaceRefresh()
                }
            }

        case .verificationStarted(let command):
            let note = "Running verification: \(command)"
            updateSessionRuntime(sid) { $0.verificationNote = note }
            if isForeground { verificationNote = note }

        case .verificationCompleted(let command, let exitCode, _):
            let note = exitCode == 0
                ? "Verified (\(command) exited 0)"
                : "Verification failed (\(command) exited \(exitCode))"
            updateSessionRuntime(sid) { $0.verificationNote = note }
            if isForeground { verificationNote = note }

        case .escalated(let reason, _):
            updateSessionRuntime(sid) { $0.escalationNote = reason }
            if isForeground { escalationNote = reason }

        case .completed(_, _, let fullMessages, let telemetry):
            updateSessionRuntime(sid) { rt in
                rt.messages = fullMessages
                rt.streamingText = ""
                rt.streamingReasoning = ""
                rt.currentRole = nil
                rt.currentPhaseSummary = nil
                rt.runStatusNotice = nil
                rt.isRunning = false
                rt.status = rt.pausedRunNotice != nil ? .paused : .idle
                rt.lastStoppedAt = Date()
            }
            if isForeground {
                if let telemetry {
                    liveTelemetry = telemetry
                    updateLiveTelemetryMetrics(from: telemetry)
                }
                messages = fullMessages
                streamingText = ""
                streamingReasoning = ""
                currentRole = nil
                currentPhaseSummary = nil
                runStatusNotice = nil
                isRunning = false
            }

        case .failed(let message):
            recordRunError(message, forSessionID: sid)
            let trailing = sessionRuntimes[sid]?.streamingText ?? (isForeground ? streamingText : "")
            let trailingReasoning = sessionRuntimes[sid]?.streamingReasoning ?? (isForeground ? streamingReasoning : "")
            let partial: LocalChatMessage? = trailing.isEmpty ? nil : LocalChatMessage(
                role: .assistant,
                content: trailing,
                reasoning: trailingReasoning.isEmpty ? nil : trailingReasoning,
                authorLabel: sessionRuntimes[sid]?.currentRouteLabel ?? currentRouteLabel,
                telemetry: isForeground ? liveTelemetry : nil
            )
            updateSessionRuntime(sid) { rt in
                if let partial {
                    rt.messages.append(partial)
                }
                rt.streamingText = ""
                rt.streamingReasoning = ""
                rt.currentRole = nil
                rt.currentPhaseSummary = nil
                rt.runStatusNotice = nil
                rt.isRunning = false
                rt.status = .failed
                rt.lastStoppedAt = Date()
            }
            if isForeground {
                if let partial {
                    messages.append(partial)
                }
                streamingText = ""
                streamingReasoning = ""
                currentRole = nil
                currentPhaseSummary = nil
                runStatusNotice = nil
                isRunning = false
            }
        }
    }

    private func updateLiveTelemetryMetrics(from telemetry: LocalStreamTelemetry) {
        let prompt = telemetry.promptTokens
        let cached = telemetry.cachedTokens ?? 0
        let cacheCreation = telemetry.cacheCreationTokens ?? 0
        let output = telemetry.completionTokens
        let isLocal = telemetry.engineID != nil

        let totalInput = isLocal
            ? max(prompt, cached)
            : (prompt + cached + cacheCreation)
        if totalInput > 0 || output > 0 {
            liveContextTokens = totalInput + output
        }

        if cached > 0 && totalInput > 0 {
            liveCacheHitRate = min(1.0, max(0.0, Double(cached) / Double(totalInput)))
        } else if let overall = currentRunMetrics?.summary.overallCacheHitRate {
            liveCacheHitRate = overall
        }

        if let tps = telemetry.decodeTokensPerSecond, tps > 0 {
            liveDecodeTPS = tps
        }
    }

    private func updateToolStep(id: String, state: StudioToolStep.State) {
        if let idx = activeToolSteps.firstIndex(where: { $0.id == id }) {
            activeToolSteps[idx].state = state
        }
    }

    private func classifyTurnAuthor(
        _ authorLabel: String?,
        telemetry: LocalStreamTelemetry,
        metrics: StudioRunMetrics
    ) -> (role: StudioRunRole, modelLabel: String, isLocal: Bool) {
        if let author = authorLabel, !author.isEmpty {
            if author.hasPrefix("Orchestrator · ") {
                let model = String(author.dropFirst("Orchestrator · ".count))
                return (.orchestrator, model, telemetry.engineID != nil)
            }
            if author == "Orchestrator" {
                return (.orchestrator, metrics.orchestratorLabel ?? telemetry.modelID ?? "Orchestrator", telemetry.engineID != nil)
            }
            if author.hasPrefix("Coder · ") {
                let model = String(author.dropFirst("Coder · ".count))
                return (.coder, model, telemetry.engineID != nil)
            }
            if author == "Coder" {
                return (.coder, metrics.coderLabel, telemetry.engineID != nil)
            }
            let role: StudioRunRole = metrics.executionMode == .orchestratorAndWorker ? .coder : .single
            return (role, author, telemetry.engineID != nil)
        }
        if currentRole == "Orchestrator" {
            return (.orchestrator, metrics.orchestratorLabel ?? telemetry.modelID ?? "Orchestrator", telemetry.engineID != nil)
        }
        let role: StudioRunRole = metrics.executionMode == .orchestratorAndWorker ? .coder : .single
        return (role, metrics.coderLabel, telemetry.engineID != nil)
    }

    private func currentToolAttributionAuthor() -> (role: String, modelLabel: String) {
        if currentRole == "Orchestrator" {
            return (
                StudioRunRole.orchestrator.rawValue,
                currentRunMetrics?.orchestratorLabel ?? currentRouteLabel ?? "Orchestrator"
            )
        }
        if currentRole == "Coder" || currentRunMetrics?.executionMode == .orchestratorAndWorker {
            return (
                StudioRunRole.coder.rawValue,
                currentRunMetrics?.coderLabel ?? currentRouteLabel ?? "Coder"
            )
        }
        return (
            StudioRunRole.single.rawValue,
            currentRunMetrics?.coderLabel ?? currentRouteLabel ?? "Model"
        )
    }

    /// Immediately refreshes the local file explorer & git diff mid-run while coalescing rapid bursts.
    private func scheduleMidRunWorkspaceRefresh() {
        guard workspaceURL != nil else { return }
        if workspaceRefreshTask != nil {
            needsFollowUpWorkspaceRefresh = true
            return
        }
        workspaceRefreshTask = Task { [weak self] in
            guard let self else { return }
            repeat {
                self.needsFollowUpWorkspaceRefresh = false
                await self.refreshWorkspace()
                if self.needsFollowUpWorkspaceRefresh {
                    try? await Task.sleep(for: .milliseconds(150))
                }
            } while self.needsFollowUpWorkspaceRefresh && !Task.isCancelled
            self.workspaceRefreshTask = nil
        }
    }

    private func finalizeAndExportRunMetrics() {
        guard var metrics = currentRunMetrics, metrics.hasMetrics else { return }
        if metrics.finishedAt == nil {
            metrics.finishedAt = Date()
            currentRunMetrics = metrics
        }
        if let dir = activeRunWorkspaceURL ?? workspaceURL {
            _ = try? metrics.writeLedger(to: dir)
            runHistory = StudioRunMetrics.loadRunHistory(from: dir)
        }
    }

    private func persistMessagesAndTitle(fromFirstPrompt prompt: String) {
        guard var session = activeSession else { return }
        session.messages = messages
        if session.title == "New Local Chat"
            || session.title == "New Coding Thread"
            || session.title.hasSuffix(" · New Thread")
            || session.title.hasSuffix(" · Cloud")
            || session.title.hasSuffix(" · New Cloud Run") {
            let firstLine = prompt.split(whereSeparator: \.isNewline).first.map(String.init) ?? prompt
            let trimmed = firstLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                session.title = trimmed.count > 44 ? String(trimmed.prefix(43)) + "…" : trimmed
            }
        }
        session.executionTarget = executionTarget
        if executionTarget == .maiaCloud {
            session.cloudProjectID = activeCloudProjectID
            session.cloudTaskKey = activeCloudTaskKey
            session.workspacePath = nil
        } else {
            session.engineID = selectedEngineID
            session.modelID = selectedModelID
            session.workspacePath = workspaceURL?.path
            session.cloudProjectID = nil
            session.cloudTaskKey = nil
        }
        session.mode = mode
        Task {
            try? await sessionStore.upsert(session)
            sessions = await loadVisibleSessions()
        }
    }

    // MARK: - Embedded Terminal

    func runTerminalCommand(_ customCommand: String? = nil) {
        let cmd = (customCommand ?? terminalCommand).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty else { return }
        if customCommand == nil { terminalCommand = "" }
        let dir = workspaceURL ?? WorkspaceManager.defaultProjectsParentURL

        terminalTask?.cancel()
        terminalLines.append("$ \(cmd)")
        if terminalLines.count > 600 { terminalLines.removeFirst(terminalLines.count - 600) }
        terminalRunning = true
        inspectorTab = .terminal

        terminalTask = Task { [weak self] in
            guard let self else { return }
            do {
                let stream = await self.workspaceManager.runCommand(cmd, in: dir)
                for try await line in stream {
                    if Task.isCancelled { break }
                    let cleaned = LocalEngineScanner.stripANSI(line)
                    self.terminalLines.append(cleaned)
                    self.inspectForPreviewURL(cleaned)
                    if self.terminalLines.count > 600 {
                        self.terminalLines.removeFirst(self.terminalLines.count - 600)
                    }
                }
            } catch {
                self.terminalLines.append("[\(error.localizedDescription)]")
            }
            self.terminalRunning = false
            await self.refreshWorkspace()
        }
    }

    func stopTerminalCommand() {
        terminalTask?.cancel()
        terminalTask = nil
        terminalRunning = false
        terminalLines.append("[stopped]")
    }

    func clearTerminal() {
        terminalLines = []
    }
}

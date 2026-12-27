import Foundation

/// Curated Code Studio theme presets (VS Code–inspired, calm studio craft).
public enum StudioThemePreset: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case system
    case studioGraphite
    case lightPaper
    case midnightInk
    case nord
    case solarizedDark
    case highContrast4K

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .system: "System"
        case .studioGraphite: "Studio Graphite"
        case .lightPaper: "Light Paper"
        case .midnightInk: "Midnight Ink"
        case .nord: "Nord"
        case .solarizedDark: "Solarized Dark"
        case .highContrast4K: "High Contrast 4K"
        }
    }

    public var shortDescription: String {
        switch self {
        case .system: "Matches macOS Light or Dark appearance"
        case .studioGraphite: "Neutral dark charcoal calibrated for focus"
        case .lightPaper: "Crisp daylight surfaces with quiet hairlines"
        case .midnightInk: "Deep slate navy surfaces with soft ink"
        case .nord: "Cool arctic slate palette with frost syntax"
        case .solarizedDark: "Classic low-glare teal-slate contrast"
        case .highContrast4K: "Maximum legibility for 4K screen recording"
        }
    }

    /// Returns `true` for dark themes, `false` for light themes, and `nil` for System auto.
    public var prefersDarkAppearance: Bool? {
        switch self {
        case .system: nil
        case .lightPaper: false
        case .studioGraphite, .midnightInk, .nord, .solarizedDark, .highContrast4K: true
        }
    }
}

/// Curated accent swatches calibrated for readability without neon glare.
public enum StudioAccentPreset: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case `default`
    case vermilion
    case steelBlue
    case emerald
    case amber
    case slate

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .default: "Maia Blue"
        case .vermilion: "Vermilion"
        case .steelBlue: "Steel Blue"
        case .emerald: "Emerald"
        case .amber: "Amber"
        case .slate: "Slate"
        }
    }
}

/// One-click typography & recording display presets.
public enum StudioDisplayPreset: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case default100
    case recording4K
    case compact90
    case comfortable115
    case large140
    case highContrast4K

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .default100: "Default (100%)"
        case .recording4K: "4K type (125%)"
        case .compact90: "Compact (90%)"
        case .comfortable115: "Comfortable (115%)"
        case .large140: "Large (140%)"
        case .highContrast4K: "High Contrast 4K"
        }
    }

    public var uiFontScale: Double {
        switch self {
        case .default100: 1.00
        case .recording4K: 1.25
        case .compact90: 0.90
        case .comfortable115: 1.15
        case .large140: 1.40
        case .highContrast4K: 1.25
        }
    }

    public var codeFontSize: Double {
        switch self {
        case .default100: 13.0
        case .recording4K: 15.5
        case .compact90: 12.0
        case .comfortable115: 14.5
        case .large140: 17.0
        case .highContrast4K: 16.0
        }
    }

    public var recommendedThemePreset: StudioThemePreset? {
        switch self {
        case .highContrast4K: .highContrast4K
        default: nil
        }
    }
}

/// Persisted execution-mode identifier for Code Studio (reserving `.swarm` for Phase 2 multi-agent swarm mode).
public enum StudioPersistedExecutionMode: String, Codable, Hashable, Sendable {
    case single
    case autoEscalate
    case orchestratorCoder
    case swarm

    public init(from mode: HybridExecutionMode) {
        switch mode {
        case .single: self = .single
        case .escalationFallback: self = .autoEscalate
        case .orchestratorAndWorker: self = .orchestratorCoder
        case .swarm: self = .swarm
        }
    }

    public var hybridExecutionMode: HybridExecutionMode {
        switch self {
        case .single: .single
        case .autoEscalate: .escalationFallback
        case .orchestratorCoder: .orchestratorAndWorker
        case .swarm: .swarm
        }
    }
}

/// Semantic specialist roles in MaiaChat's 4-role Multi-Model Specialist Roster.
public enum SpecialistRole: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case planner
    case coder
    case computerOperator
    case fastUtility

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .planner: "Planner"
        case .coder: "Coder"
        case .computerOperator: "Computer Operator"
        case .fastUtility: "Fast Utility / Embeddings"
        }
    }

    public var shortLabel: String {
        switch self {
        case .planner: "Planner"
        case .coder: "Coder"
        case .computerOperator: "Computer"
        case .fastUtility: "Utility"
        }
    }

    public var subtitle: String {
        switch self {
        case .planner: "Plans, reviews & decomposes tasks"
        case .coder: "Writes code, refactors & runs tests"
        case .computerOperator: "Local GUI control (Dexter-1 / VLM)"
        case .fastUtility: "Compaction, titles & embeddings"
        }
    }

    public var iconName: String {
        switch self {
        case .planner: "brain.head.profile"
        case .coder: "chevron.left.forwardslash.chevron.right"
        case .computerOperator: "cursorarrow.click.2"
        case .fastUtility: "bolt.fill"
        }
    }
}

/// Persisted route assignment for one role in `SpecialistRosterConfig`.
public struct SpecialistSlotConfig: Codable, Hashable, Sendable {
    public var endpointID: String
    public var provider: String
    public var modelID: String
    public var label: String
    public var pinResident: Bool

    public init(
        endpointID: String,
        provider: String,
        modelID: String,
        label: String,
        pinResident: Bool = true
    ) {
        self.endpointID = endpointID
        self.provider = provider
        self.modelID = modelID
        self.label = label
        self.pinResident = pinResident
    }

    /// Convenience initializer for a local Apple Silicon engine slot.
    public static func local(
        engineID: EngineID,
        modelID: String,
        label: String? = nil,
        pinResident: Bool = true
    ) -> SpecialistSlotConfig {
        let resolvedLabel = label ?? "\(EngineDescriptor.descriptor(for: engineID).displayName) · \(modelID)"
        return SpecialistSlotConfig(
            endpointID: "local:\(engineID.rawValue)",
            provider: engineID.rawValue,
            modelID: modelID,
            label: resolvedLabel,
            pinResident: pinResident
        )
    }

    /// Returns the local `EngineID` when this slot targets a local engine (`endpointID == "local:<engine>"`).
    public var localEngineID: EngineID? {
        guard endpointID.hasPrefix("local:") else { return nil }
        let raw = String(endpointID.dropFirst("local:".count))
        return EngineID(rawValue: raw)
    }

    public var isLocal: Bool {
        localEngineID != nil
    }

    private enum CodingKeys: String, CodingKey {
        case endpointID
        case provider
        case modelID
        case label
        case pinResident
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.endpointID = try c.decode(String.self, forKey: .endpointID)
        self.provider = try c.decodeIfPresent(String.self, forKey: .provider) ?? ""
        self.modelID = try c.decodeIfPresent(String.self, forKey: .modelID) ?? ""
        self.label = try c.decodeIfPresent(String.self, forKey: .label) ?? self.modelID
        self.pinResident = try c.decodeIfPresent(Bool.self, forKey: .pinResident) ?? true
    }
}

/// 4-role Multi-Model Specialist Roster configuration persisted in `StudioPersistedSettings`.
/// Defaults `exclusiveGPUSlot = false` so 2–4 models remain co-resident in `oMLX` on high-RAM Apple Silicon Macs.
public struct SpecialistRosterConfig: Codable, Hashable, Sendable {
    public var enabled: Bool
    /// When `false` (default), warming the roster loads specialist models without evicting competing GPU slots.
    public var exclusiveGPUSlot: Bool
    /// Soft combined memory budget guardrail in GiB (default 180 GiB).
    public var maxCombinedMemoryGB: Double
    public var planner: SpecialistSlotConfig?
    public var coder: SpecialistSlotConfig?
    public var computerOperator: SpecialistSlotConfig?
    public var fastUtility: SpecialistSlotConfig?

    public init(
        enabled: Bool = false,
        exclusiveGPUSlot: Bool = false,
        maxCombinedMemoryGB: Double = 180.0,
        planner: SpecialistSlotConfig? = nil,
        coder: SpecialistSlotConfig? = nil,
        computerOperator: SpecialistSlotConfig? = nil,
        fastUtility: SpecialistSlotConfig? = nil
    ) {
        self.enabled = enabled
        self.exclusiveGPUSlot = exclusiveGPUSlot
        self.maxCombinedMemoryGB = max(8.0, maxCombinedMemoryGB)
        self.planner = planner
        self.coder = coder
        self.computerOperator = computerOperator
        self.fastUtility = fastUtility
    }

    public subscript(role: SpecialistRole) -> SpecialistSlotConfig? {
        get {
            switch role {
            case .planner: planner
            case .coder: coder
            case .computerOperator: computerOperator
            case .fastUtility: fastUtility
            }
        }
        set {
            switch role {
            case .planner: planner = newValue
            case .coder: coder = newValue
            case .computerOperator: computerOperator = newValue
            case .fastUtility: fastUtility = newValue
            }
        }
    }

    public var assignedRoles: [SpecialistRole] {
        SpecialistRole.allCases.filter { self[$0] != nil }
    }

    public var assignedCount: Int {
        assignedRoles.count
    }

    public var allSlots: [(role: SpecialistRole, slot: SpecialistSlotConfig)] {
        SpecialistRole.allCases.compactMap { role in
            guard let slot = self[role] else { return nil }
            return (role, slot)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case enabled
        case exclusiveGPUSlot
        case maxCombinedMemoryGB
        case planner
        case coder
        case computerOperator
        case fastUtility
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        self.exclusiveGPUSlot = try c.decodeIfPresent(Bool.self, forKey: .exclusiveGPUSlot) ?? false
        let rawMaxGB = try c.decodeIfPresent(Double.self, forKey: .maxCombinedMemoryGB) ?? 180.0
        self.maxCombinedMemoryGB = max(8.0, rawMaxGB)
        self.planner = try c.decodeIfPresent(SpecialistSlotConfig.self, forKey: .planner)
        self.coder = try c.decodeIfPresent(SpecialistSlotConfig.self, forKey: .coder)
        self.computerOperator = try c.decodeIfPresent(SpecialistSlotConfig.self, forKey: .computerOperator)
        self.fastUtility = try c.decodeIfPresent(SpecialistSlotConfig.self, forKey: .fastUtility)
    }
}

/// Complete, Codable snapshot of Code Studio session settings persisted across app restarts.
public struct StudioPersistedSettings: Codable, Hashable, Sendable {
    public var lastWorkspacePath: String?
    public var selectedLocalEngineID: EngineID?
    public var selectedLocalModelID: String?
    public var executionMode: StudioPersistedExecutionMode
    public var orchestratorEndpointID: String?
    public var orchestratorProvider: String?
    public var orchestratorModelID: String?
    public var orchestratorLabel: String?
    public var orchestratorEffort: String
    public var fallbackOrchestratorEndpointID: String?
    public var fallbackOrchestratorProvider: String?
    public var fallbackOrchestratorModelID: String?
    public var fallbackOrchestratorLabel: String?
    public var localThinkingEffort: LocalThinkingEffort
    /// When true, expands model reasoning blocks across live streaming and completed Code Studio turns.
    public var showReasoning: Bool
    public var verificationCommand: String
    public var maxCoderIterations: Int
    /// Turn-limit policy for local agent & swarm worker runs (defaults to `.untilDone`).
    public var turnLimit: AgentTurnLimit
    public var maxReviewRounds: Int
    public var autoApproveReadOnly: Bool
    public var rightInspectorVisible: Bool
    public var selectedRightInspectorTab: String
    public var rightInspectorWidth: Double
    /// Context occupancy fraction at which automatic Hermes-style session compaction triggers (0.0 = Off, default 0.80).
    public var autoCompactThreshold: Double
    /// Number of parallel Swarm workers (2...4, default 3).
    public var swarmWorkerCount: Int
    /// Optional serialized per-worker endpoint specs; empty means all workers share the active coder endpoint.
    public var swarmWorkerEndpointIDs: [String]
    /// When true, enforces disjoint file ownership (`allowedWritePaths`) per parallel Swarm worker.
    public var swarmEnforceFileOwnership: Bool
    /// When true, monitors local worker speed & context and dynamically steps Swarm concurrency down (`4 → 2 → 1`) on KV slowdown.
    public var swarmAdaptiveConcurrency: Bool
    /// UI typography scale multiplier (`0.85...1.50`, default `1.00`).
    public var uiFontScale: Double
    /// Monospace code, diff, and terminal font size in points (`11.0...22.0`, default `13.0`).
    public var codeFontSize: Double
    /// Monospace font family name (default `"SF Mono"`).
    public var codeFontFamily: String
    /// Active Code Studio theme preset.
    public var themePreset: StudioThemePreset
    /// Active curated accent preset.
    public var accentPreset: StudioAccentPreset
    /// 4-role Multi-Model Specialist Roster configuration (co-resident by default).
    public var specialistRoster: SpecialistRosterConfig
    /// App allowlist scope for local Computer-Use (`Dexter-1` + `MacKeyboardBridge`).
    public var computerControlScope: ComputerControlScope

    public init(
        lastWorkspacePath: String? = nil,
        selectedLocalEngineID: EngineID? = nil,
        selectedLocalModelID: String? = nil,
        executionMode: StudioPersistedExecutionMode = .single,
        orchestratorEndpointID: String? = nil,
        orchestratorProvider: String? = nil,
        orchestratorModelID: String? = nil,
        orchestratorLabel: String? = nil,
        orchestratorEffort: String = ClaudeEffortLevel.high.rawValue,
        fallbackOrchestratorEndpointID: String? = nil,
        fallbackOrchestratorProvider: String? = nil,
        fallbackOrchestratorModelID: String? = nil,
        fallbackOrchestratorLabel: String? = nil,
        localThinkingEffort: LocalThinkingEffort = .auto,
        showReasoning: Bool = false,
        verificationCommand: String = "",
        maxCoderIterations: Int = 8,
        turnLimit: AgentTurnLimit = .untilDone,
        maxReviewRounds: Int = 3,
        autoApproveReadOnly: Bool = true,
        rightInspectorVisible: Bool = true,
        selectedRightInspectorTab: String = "Files",
        rightInspectorWidth: Double = 420,
        autoCompactThreshold: Double = 0.80,
        swarmWorkerCount: Int = 3,
        swarmWorkerEndpointIDs: [String] = [],
        swarmEnforceFileOwnership: Bool = true,
        swarmAdaptiveConcurrency: Bool = true,
        uiFontScale: Double = 1.00,
        codeFontSize: Double = 13.0,
        codeFontFamily: String = "SF Mono",
        themePreset: StudioThemePreset = .system,
        accentPreset: StudioAccentPreset = .default,
        specialistRoster: SpecialistRosterConfig = SpecialistRosterConfig(),
        computerControlScope: ComputerControlScope = .browserOnly
    ) {
        self.lastWorkspacePath = lastWorkspacePath
        self.selectedLocalEngineID = selectedLocalEngineID
        self.selectedLocalModelID = selectedLocalModelID
        self.executionMode = executionMode
        self.orchestratorEndpointID = orchestratorEndpointID
        self.orchestratorProvider = orchestratorProvider
        self.orchestratorModelID = orchestratorModelID
        self.orchestratorLabel = orchestratorLabel
        self.orchestratorEffort = ClaudeEffortLevel.normalized(orchestratorEffort) ?? ClaudeEffortLevel.high.rawValue
        self.fallbackOrchestratorEndpointID = fallbackOrchestratorEndpointID
        self.fallbackOrchestratorProvider = fallbackOrchestratorProvider
        self.fallbackOrchestratorModelID = fallbackOrchestratorModelID
        self.fallbackOrchestratorLabel = fallbackOrchestratorLabel
        self.localThinkingEffort = localThinkingEffort
        self.showReasoning = showReasoning
        self.verificationCommand = verificationCommand
        self.maxCoderIterations = min(60, max(1, maxCoderIterations))
        self.turnLimit = turnLimit
        self.maxReviewRounds = min(6, max(1, maxReviewRounds))
        self.autoApproveReadOnly = autoApproveReadOnly
        self.rightInspectorVisible = rightInspectorVisible
        self.selectedRightInspectorTab = selectedRightInspectorTab
        self.rightInspectorWidth = min(720, max(260, rightInspectorWidth))
        self.autoCompactThreshold = Self.clampAutoCompactThreshold(autoCompactThreshold)
        self.swarmWorkerCount = min(4, max(2, swarmWorkerCount))
        self.swarmWorkerEndpointIDs = swarmWorkerEndpointIDs
        self.swarmEnforceFileOwnership = swarmEnforceFileOwnership
        self.swarmAdaptiveConcurrency = swarmAdaptiveConcurrency
        self.uiFontScale = Self.clampUIFontScale(uiFontScale)
        self.codeFontSize = Self.clampCodeFontSize(codeFontSize)
        let trimmedFamily = codeFontFamily.trimmingCharacters(in: .whitespacesAndNewlines)
        self.codeFontFamily = trimmedFamily.isEmpty ? "SF Mono" : trimmedFamily
        self.themePreset = themePreset
        self.accentPreset = accentPreset
        self.specialistRoster = specialistRoster
        self.computerControlScope = computerControlScope
    }

    public static func clampAutoCompactThreshold(_ value: Double) -> Double {
        if value <= 0 { return 0.0 }
        return min(0.95, max(0.50, value))
    }

    public static func clampUIFontScale(_ value: Double) -> Double {
        let clamped = min(1.50, max(0.85, value))
        return (clamped * 100.0).rounded() / 100.0
    }

    public static func clampCodeFontSize(_ value: Double) -> Double {
        let clamped = min(22.0, max(11.0, value))
        return (clamped * 2.0).rounded() / 2.0
    }

    public mutating func applyDisplayPreset(_ preset: StudioDisplayPreset) {
        uiFontScale = Self.clampUIFontScale(preset.uiFontScale)
        codeFontSize = Self.clampCodeFontSize(preset.codeFontSize)
        if let recommendedTheme = preset.recommendedThemePreset {
            themePreset = recommendedTheme
        }
    }

    public mutating func bumpZoom(steps: Int) {
        let delta = Double(steps)
        uiFontScale = Self.clampUIFontScale(uiFontScale + (delta * 0.05))
        codeFontSize = Self.clampCodeFontSize(codeFontSize + (delta * 1.0))
    }

    public mutating func resetZoom() {
        uiFontScale = 1.00
        codeFontSize = 13.0
    }

    private enum CodingKeys: String, CodingKey {
        case lastWorkspacePath
        case selectedLocalEngineID
        case selectedLocalModelID
        case executionMode
        case orchestratorEndpointID
        case orchestratorProvider
        case orchestratorModelID
        case orchestratorLabel
        case orchestratorEffort
        case fallbackOrchestratorEndpointID
        case fallbackOrchestratorProvider
        case fallbackOrchestratorModelID
        case fallbackOrchestratorLabel
        case localThinkingEffort
        case showReasoning
        case verificationCommand
        case maxCoderIterations
        case turnLimit
        case maxReviewRounds
        case autoApproveReadOnly
        case rightInspectorVisible
        case selectedRightInspectorTab
        case rightInspectorWidth
        case autoCompactThreshold
        case swarmWorkerCount
        case swarmWorkerEndpointIDs
        case swarmEnforceFileOwnership
        case swarmAdaptiveConcurrency
        case uiFontScale
        case codeFontSize
        case codeFontFamily
        case themePreset
        case accentPreset
        case specialistRoster
        case computerControlScope
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.lastWorkspacePath = try c.decodeIfPresent(String.self, forKey: .lastWorkspacePath)
        self.selectedLocalEngineID = try c.decodeIfPresent(EngineID.self, forKey: .selectedLocalEngineID)
        self.selectedLocalModelID = try c.decodeIfPresent(String.self, forKey: .selectedLocalModelID)
        self.executionMode = try c.decodeIfPresent(StudioPersistedExecutionMode.self, forKey: .executionMode) ?? .single
        self.orchestratorEndpointID = try c.decodeIfPresent(String.self, forKey: .orchestratorEndpointID)
        self.orchestratorProvider = try c.decodeIfPresent(String.self, forKey: .orchestratorProvider)
        self.orchestratorModelID = try c.decodeIfPresent(String.self, forKey: .orchestratorModelID)
        self.orchestratorLabel = try c.decodeIfPresent(String.self, forKey: .orchestratorLabel)
        let rawEffort = try c.decodeIfPresent(String.self, forKey: .orchestratorEffort)
        self.orchestratorEffort = ClaudeEffortLevel.normalized(rawEffort) ?? ClaudeEffortLevel.high.rawValue
        self.fallbackOrchestratorEndpointID = try c.decodeIfPresent(String.self, forKey: .fallbackOrchestratorEndpointID)
        self.fallbackOrchestratorProvider = try c.decodeIfPresent(String.self, forKey: .fallbackOrchestratorProvider)
        self.fallbackOrchestratorModelID = try c.decodeIfPresent(String.self, forKey: .fallbackOrchestratorModelID)
        self.fallbackOrchestratorLabel = try c.decodeIfPresent(String.self, forKey: .fallbackOrchestratorLabel)
        self.localThinkingEffort = try c.decodeIfPresent(LocalThinkingEffort.self, forKey: .localThinkingEffort) ?? .auto
        self.showReasoning = try c.decodeIfPresent(Bool.self, forKey: .showReasoning) ?? false
        self.verificationCommand = try c.decodeIfPresent(String.self, forKey: .verificationCommand) ?? ""
        let rawIters = try c.decodeIfPresent(Int.self, forKey: .maxCoderIterations) ?? 8
        self.maxCoderIterations = min(60, max(1, rawIters))
        self.turnLimit = try c.decodeIfPresent(AgentTurnLimit.self, forKey: .turnLimit) ?? .untilDone
        let rawRounds = try c.decodeIfPresent(Int.self, forKey: .maxReviewRounds) ?? 3
        self.maxReviewRounds = min(6, max(1, rawRounds))
        self.autoApproveReadOnly = try c.decodeIfPresent(Bool.self, forKey: .autoApproveReadOnly) ?? true
        self.rightInspectorVisible = try c.decodeIfPresent(Bool.self, forKey: .rightInspectorVisible) ?? true
        self.selectedRightInspectorTab = try c.decodeIfPresent(String.self, forKey: .selectedRightInspectorTab) ?? "Files"
        let rawWidth = try c.decodeIfPresent(Double.self, forKey: .rightInspectorWidth) ?? 420
        self.rightInspectorWidth = min(720, max(260, rawWidth))
        let rawThreshold = try c.decodeIfPresent(Double.self, forKey: .autoCompactThreshold) ?? 0.80
        self.autoCompactThreshold = Self.clampAutoCompactThreshold(rawThreshold)
        let rawWorkers = try c.decodeIfPresent(Int.self, forKey: .swarmWorkerCount) ?? 3
        self.swarmWorkerCount = min(4, max(2, rawWorkers))
        self.swarmWorkerEndpointIDs = try c.decodeIfPresent([String].self, forKey: .swarmWorkerEndpointIDs) ?? []
        self.swarmEnforceFileOwnership = try c.decodeIfPresent(Bool.self, forKey: .swarmEnforceFileOwnership) ?? true
        self.swarmAdaptiveConcurrency = try c.decodeIfPresent(Bool.self, forKey: .swarmAdaptiveConcurrency) ?? true
        let rawScale = try c.decodeIfPresent(Double.self, forKey: .uiFontScale) ?? 1.00
        self.uiFontScale = Self.clampUIFontScale(rawScale)
        let rawCodeSize = try c.decodeIfPresent(Double.self, forKey: .codeFontSize) ?? 13.0
        self.codeFontSize = Self.clampCodeFontSize(rawCodeSize)
        let rawFamily = (try c.decodeIfPresent(String.self, forKey: .codeFontFamily) ?? "SF Mono")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.codeFontFamily = rawFamily.isEmpty ? "SF Mono" : rawFamily
        self.themePreset = try c.decodeIfPresent(StudioThemePreset.self, forKey: .themePreset) ?? .system
        self.accentPreset = try c.decodeIfPresent(StudioAccentPreset.self, forKey: .accentPreset) ?? .default
        self.specialistRoster = try c.decodeIfPresent(SpecialistRosterConfig.self, forKey: .specialistRoster) ?? SpecialistRosterConfig()
        self.computerControlScope = try c.decodeIfPresent(ComputerControlScope.self, forKey: .computerControlScope) ?? .browserOnly
    }
}

/// JSON-backed `UserDefaults` persistence store for `StudioPersistedSettings`.
public struct StudioPersistedSettingsStore: Sendable {
    public static let defaultKey = "com.maiachat.mac.studioPersistedSettings.v1"

    public let suiteName: String?
    public let key: String

    public init(suiteName: String? = nil, key: String = StudioPersistedSettingsStore.defaultKey) {
        self.suiteName = suiteName
        self.key = key
    }

    private func defaults() -> UserDefaults {
        if let suiteName, let suite = UserDefaults(suiteName: suiteName) {
            return suite
        }
        return .standard
    }

    public func load() -> StudioPersistedSettings? {
        guard let data = defaults().data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(StudioPersistedSettings.self, from: data)
    }

    public func save(_ settings: StudioPersistedSettings) {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        defaults().set(data, forKey: key)
    }

    public func clear() {
        defaults().removeObject(forKey: key)
    }
}

/// Classifies orchestrator/provider quota & rate-limit failures for 1-click fallback recovery.
public enum StudioErrorClassifier {
    public static func isQuotaOrRateLimitError(_ message: String) -> Bool {
        let lower = message.lowercased()
        let markers = [
            "5-hour limit",
            "5 hour limit",
            "hit your limit",
            "out of usage credits",
            "usage limit",
            "usage credits",
            "rate limit",
            "rate_limit",
            "http 429",
            "status 429",
            "error 429",
            " 429",
            "quota",
            "insufficient_quota",
            "credit balance",
            "too many requests",
            "resets at",
        ]
        return markers.contains(where: { lower.contains($0) })
    }
}

/// Extracts local dev-server URLs (`http://127.0.0.1:<port>`, `http://localhost:<port>`, `http://0.0.0.0:<port>`)
/// from agent tool output or terminal logs for the built-in `WKWebView` Preview tab.
public enum StudioPreviewURLDetector {
    private static let pattern = #"https?://(?:127\.0\.0\.1|localhost|0\.0\.0\.0):(\d{2,5})(?:/[^\s"'<>)\]]*)?"#

    public static func detectLocalURL(in text: String) -> URL? {
        guard !text.isEmpty,
              let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let nsRange = NSRange(text.startIndex..., in: text)
        let matches = regex.matches(in: text, range: nsRange)
        // Prefer the last matching URL in a log chunk (most recently started server).
        for match in matches.reversed() {
            guard let fullRange = Range(match.range, in: text),
                  let portRange = Range(match.range(at: 1), in: text),
                  let port = Int(text[portRange]),
                  (1...65_535).contains(port) else {
                continue
            }
            var raw = String(text[fullRange])
                .trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?"))
            raw = raw.replacingOccurrences(of: "://0.0.0.0:", with: "://127.0.0.1:")
            if let url = URL(string: raw) {
                return url
            }
        }
        return nil
    }
}

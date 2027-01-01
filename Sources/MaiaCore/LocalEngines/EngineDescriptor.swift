import Foundation

/// Canonical identifier for every Apple Silicon local AI engine supported by MaiaChat.
public enum EngineID: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case omlx
    case mlxServe = "mlx-serve"
    case splash
    case dankattn
    case sushi
    case strata
    case qwegn
    case tensorfold
    case unsloth
    case ollama
    case lmstudio
    case rapidMlx = "rapid-mlx"
    case magnitude
    case llamaCpp = "llama-cpp"

    public var id: String { rawValue }
}

/// Wire protocol or CLI transport spoken by a local engine, subscription CLI, or cloud endpoint.
public enum EngineAPIDialect: String, Codable, Hashable, CaseIterable, Sendable {
    case openAI
    case anthropic
    case ollama
    case claudeCLI
    case codexCLI
    case geminiAPICLI
    case maiaCloudChat

    /// Verbose alias matching OpenAI `/v1/chat/completions` dialect.
    public static let openAIChatCompletions: EngineAPIDialect = .openAI
    /// Verbose alias matching Anthropic `/v1/messages` dialect.
    public static let anthropicMessages: EngineAPIDialect = .anthropic
}

/// Alias exposing `EngineAPIDialect` under the endpoint-transport name for multi-provider callers.
public typealias LocalEndpointDialect = EngineAPIDialect

/// Hardware acceleration, speculative decoding, and runtime lifecycle capabilities of an engine.
public struct EngineCapabilities: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public static let dflash2      = EngineCapabilities(rawValue: 1 << 0)
    public static let mtp          = EngineCapabilities(rawValue: 1 << 1)
    public static let burstEdit    = EngineCapabilities(rawValue: 1 << 2)
    public static let loopedT2     = EngineCapabilities(rawValue: 1 << 3)
    public static let metal4       = EngineCapabilities(rawValue: 1 << 4)
    public static let anePrefill   = EngineCapabilities(rawValue: 1 << 5)
    public static let ssdKv        = EngineCapabilities(rawValue: 1 << 6)
    public static let anthropicAPI = EngineCapabilities(rawValue: 1 << 7)
    public static let claudeLaunch = EngineCapabilities(rawValue: 1 << 8)
    public static let parentPid    = EngineCapabilities(rawValue: 1 << 9)

    /// Human-readable short labels for UI capability pills.
    public var labels: [String] {
        var result: [String] = []
        if contains(.dflash2) { result.append("DFlash2") }
        if contains(.mtp) { result.append("MTP") }
        if contains(.burstEdit) { result.append("Burst Edit") }
        if contains(.loopedT2) { result.append("Looped T=2") }
        if contains(.metal4) { result.append("Metal 4") }
        if contains(.anePrefill) { result.append("ANE Prefill") }
        if contains(.ssdKv) { result.append("SSD KV") }
        if contains(.anthropicAPI) { result.append("Anthropic API") }
        if contains(.claudeLaunch) { result.append("Claude Launch") }
        if contains(.parentPid) { result.append("Parent PID") }
        return result
    }
}

/// Upstream release metadata source used by `EngineUpdateChecker`.
public enum EngineUpdateSource: Codable, Hashable, Sendable {
    case githubRelease(owner: String, repo: String, includePrereleases: Bool)
    case strataFeed(url: URL)
    case homebrewFormula(tapFormula: String, githubOwner: String?, githubRepo: String?)
    case qwegnLocalState(stateFile: String, githubOwner: String, githubRepo: String)
    case cliCheck(arguments: [String], githubOwner: String?, githubRepo: String?)
    case manual(websiteURL: URL)
}

/// Static declarative specification of a local Apple Silicon inference engine.
public struct EngineDescriptor: Identifiable, Hashable, Codable, Sendable {
    public let id: EngineID
    public let displayName: String
    public let tagline: String
    public let binaryCandidates: [String]
    public let appBundlePath: String?
    public let versionArguments: [String]
    public let defaultPort: Int
    public let managedPort: Int
    public let apiDialect: EngineAPIDialect
    public let healthPath: String
    public let modelsPath: String
    public let capabilities: EngineCapabilities
    public let updateSource: EngineUpdateSource
    public let updateCommand: String
    public let websiteURL: URL
    public let repoURL: URL?
    public let installCommand: String?
    public let webUIPath: String?

    public init(
        id: EngineID,
        displayName: String,
        tagline: String,
        binaryCandidates: [String],
        appBundlePath: String? = nil,
        versionArguments: [String] = ["--version"],
        defaultPort: Int,
        managedPort: Int,
        apiDialect: EngineAPIDialect,
        healthPath: String,
        modelsPath: String,
        capabilities: EngineCapabilities,
        updateSource: EngineUpdateSource,
        updateCommand: String,
        websiteURL: URL,
        repoURL: URL? = nil,
        installCommand: String? = nil,
        webUIPath: String? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.tagline = tagline
        self.binaryCandidates = binaryCandidates
        self.appBundlePath = appBundlePath
        self.versionArguments = versionArguments
        self.defaultPort = defaultPort
        self.managedPort = managedPort
        self.apiDialect = apiDialect
        self.healthPath = healthPath
        self.modelsPath = modelsPath
        self.capabilities = capabilities
        self.updateSource = updateSource
        self.updateCommand = updateCommand
        self.websiteURL = websiteURL
        self.repoURL = repoURL
        self.installCommand = installCommand
        self.webUIPath = webUIPath
    }

    /// Returns the optimal Apple Silicon speed/speculative-decoding preset for this engine and optional model.
    public func bestSpeedOptions(
        for model: LocalModelEntry? = nil,
        availableModels: [LocalModelEntry] = []
    ) -> AccelerationOptions {
        let modelLower = (model?.name ?? "").lowercased()
        let isLoopedModel = modelLower.contains("inkling") || modelLower.contains("loop")
        let matchingDraftPath = Self.findMatchingDraftPath(for: model, engineID: id, in: availableModels)

        switch id {
        case .omlx:
            // oMLX DFlash2 and MTP are mutually exclusive; pick DFlash2 when a draft pack exists, else MTP + Burst Edit.
            let useDFlash = matchingDraftPath != nil
            return AccelerationOptions(
                dflash2: useDFlash,
                draftModelPath: matchingDraftPath,
                mtp: !useDFlash,
                burstEdit: true,
                loopedT2: false,
                contextLength: AccelerationOptions.maxAvailableContext,
                anePrefill: true,
                kvQuant: .auto,
                exclusiveGPUSlot: true
            )

        case .mlxServe:
            let isDeepSeekV4 = modelLower.contains("deepseek-v4") || modelLower.contains("deepseek_v4") || modelLower.contains("dsv4")
            let useDFlash = !isDeepSeekV4 && matchingDraftPath != nil
            return AccelerationOptions(
                dflash2: useDFlash,
                draftModelPath: useDFlash ? matchingDraftPath : nil,
                mtp: true,
                burstEdit: false,
                loopedT2: false,
                contextLength: AccelerationOptions.maxAvailableContext,
                anePrefill: false,
                kvQuant: isDeepSeekV4 ? .fp16 : .auto,
                exclusiveGPUSlot: true
            )

        case .splash:
            let useDFlash = matchingDraftPath != nil
            return AccelerationOptions(
                dflash2: useDFlash,
                draftModelPath: matchingDraftPath,
                mtp: !useDFlash,
                burstEdit: true,
                loopedT2: isLoopedModel,
                contextLength: AccelerationOptions.maxAvailableContext,
                anePrefill: true,
                kvQuant: .auto,
                exclusiveGPUSlot: true
            )

        case .dankattn:
            let useDFlash = matchingDraftPath != nil
            return AccelerationOptions(
                dflash2: useDFlash,
                draftModelPath: matchingDraftPath,
                mtp: true,
                burstEdit: true,
                loopedT2: isLoopedModel,
                contextLength: AccelerationOptions.maxAvailableContext,
                anePrefill: false,
                kvQuant: .auto,
                exclusiveGPUSlot: true
            )

        case .sushi:
            let useDFlash = matchingDraftPath != nil
            return AccelerationOptions(
                dflash2: useDFlash,
                draftModelPath: matchingDraftPath,
                mtp: !useDFlash,
                burstEdit: true,
                loopedT2: isLoopedModel,
                contextLength: AccelerationOptions.maxAvailableContext,
                anePrefill: false,
                kvQuant: .auto,
                exclusiveGPUSlot: true
            )

        case .qwegn:
            let useDFlash = matchingDraftPath != nil
            return AccelerationOptions(
                dflash2: useDFlash,
                draftModelPath: matchingDraftPath,
                mtp: !useDFlash,
                burstEdit: true,
                loopedT2: isLoopedModel,
                contextLength: AccelerationOptions.maxAvailableContext,
                anePrefill: false,
                kvQuant: .q4,
                exclusiveGPUSlot: true
            )

        case .rapidMlx:
            return AccelerationOptions(
                dflash2: matchingDraftPath != nil,
                draftModelPath: matchingDraftPath,
                mtp: true,
                burstEdit: false,
                loopedT2: false,
                contextLength: AccelerationOptions.maxAvailableContext,
                anePrefill: false,
                kvQuant: .turboQuant,
                exclusiveGPUSlot: true
            )

        case .strata, .tensorfold:
            return AccelerationOptions(
                dflash2: matchingDraftPath != nil,
                draftModelPath: matchingDraftPath,
                mtp: true,
                burstEdit: false,
                loopedT2: false,
                contextLength: AccelerationOptions.maxAvailableContext,
                anePrefill: false,
                kvQuant: .auto,
                exclusiveGPUSlot: true
            )

        case .llamaCpp:
            let isHybridMLA = modelLower.contains("hy4") || modelLower.contains("hunyuan") || modelLower.contains("deepseek-v4")
            let isAgnesPLE = modelLower.contains("agnes")
            return AccelerationOptions(
                dflash2: false,
                mtp: true,
                burstEdit: false,
                loopedT2: false,
                contextLength: isAgnesPLE ? 131_072 : (isHybridMLA ? 65_536 : AccelerationOptions.maxAvailableContext),
                anePrefill: false,
                kvQuant: (isHybridMLA || isAgnesPLE) ? .auto : .q8,
                exclusiveGPUSlot: true
            )

        case .unsloth, .ollama, .lmstudio, .magnitude:
            return AccelerationOptions(
                dflash2: false,
                mtp: capabilities.contains(.mtp),
                burstEdit: false,
                loopedT2: false,
                contextLength: AccelerationOptions.maxAvailableContext,
                anePrefill: false,
                kvQuant: .auto,
                exclusiveGPUSlot: true
            )
        }
    }

    private static func findMatchingDraftPath(
        for model: LocalModelEntry?,
        engineID: EngineID,
        in candidates: [LocalModelEntry]
    ) -> String? {
        let drafts = candidates.filter { $0.isDraftModel && $0.compatibleEngines.contains(engineID) }
        guard !drafts.isEmpty else { return nil }
        guard let model else { return drafts.first?.path }
        let lower = model.name.lowercased()
        if lower.contains("qwen4") {
            if let match = drafts.first(where: { $0.name.lowercased().contains("qwen4") }) { return match.path }
        }
        if lower.contains("inkling") {
            if let match = drafts.first(where: { $0.name.lowercased().contains("inkling") || $0.name.lowercased().contains("dspark") }) { return match.path }
        }
        if lower.contains("qwen3") {
            if let match = drafts.first(where: { $0.name.lowercased().contains("qwen3") }) { return match.path }
        }
        return nil
    }

    /// Expands leading `~` against the provided home directory.
    public func resolvedBinaryCandidates(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) -> [String] {
        let home = homeDirectory.path
        return binaryCandidates.map { candidate in
            if candidate.hasPrefix("~/") {
                return home + "/" + candidate.dropFirst(2)
            }
            return candidate
        }
    }

    /// Complete catalog of all 14 Apple Silicon engines supported by MaiaChat.
    public static let all: [EngineDescriptor] = [
        EngineDescriptor(
            id: .omlx,
            displayName: "oMLX",
            tagline: "MLX server with NAX tiles, DFlash2, MTP, Burst Edit & SSD-paged KV cache",
            binaryCandidates: ["~/.omlx/bin/omlx", "/opt/homebrew/bin/omlx", "/usr/local/bin/omlx"],
            appBundlePath: "/Applications/oMLX.app",
            defaultPort: 8000,
            managedPort: 8000,
            apiDialect: .openAI,
            healthPath: "/health",
            modelsPath: "/v1/models",
            capabilities: [.dflash2, .mtp, .burstEdit, .metal4, .anePrefill, .ssdKv, .anthropicAPI, .claudeLaunch],
            updateSource: .githubRelease(owner: "jundot", repo: "omlx", includePrereleases: true),
            updateCommand: "Auto-update oMLX.app from jundot/omlx GitHub Releases",
            websiteURL: URL(string: "https://github.com/jundot/omlx")!,
            repoURL: URL(string: "https://github.com/jundot/omlx")!,
            installCommand: "open https://github.com/jundot/omlx/releases/latest",
            webUIPath: "/"
        ),
        EngineDescriptor(
            id: .mlxServe,
            displayName: "MLX-Serve",
            tagline: "Native Zig/MLX & llama.cpp server with DSpark, SSD Engram, Anthropic API & Claude launch",
            binaryCandidates: ["/opt/homebrew/bin/mlx-serve", "/usr/local/bin/mlx-serve", "~/.local/bin/mlx-serve"],
            appBundlePath: "/Applications/MLX-Serve.app",
            defaultPort: 11234,
            managedPort: 11234,
            apiDialect: .openAI,
            healthPath: "/health",
            modelsPath: "/v1/models",
            capabilities: [.dflash2, .mtp, .metal4, .ssdKv, .anthropicAPI, .claudeLaunch],
            updateSource: .githubRelease(owner: "ddalcu", repo: "mlx-serve", includePrereleases: false),
            updateCommand: "brew upgrade ddalcu/mlx-serve/mlx-serve",
            websiteURL: URL(string: "https://github.com/ddalcu/mlx-serve")!,
            repoURL: URL(string: "https://github.com/ddalcu/mlx-serve")!,
            installCommand: "brew tap ddalcu/mlx-serve https://github.com/ddalcu/mlx-serve && brew install ddalcu/mlx-serve/mlx-serve",
            webUIPath: "/"
        ),
        EngineDescriptor(
            id: .splash,
            displayName: "Splash",
            tagline: "M5 8-bit activations, ANE prefill, DFlash2 & first-class Looped T=2/T=3",
            binaryCandidates: ["/opt/homebrew/bin/splash", "/usr/local/bin/splash"],
            appBundlePath: nil,
            defaultPort: 8000,
            managedPort: 8001,
            apiDialect: .openAI,
            healthPath: "/health",
            modelsPath: "/v1/models",
            capabilities: [.dflash2, .mtp, .burstEdit, .loopedT2, .metal4, .anePrefill, .ssdKv, .anthropicAPI, .claudeLaunch],
            updateSource: .homebrewFormula(tapFormula: "incoai/tap/splash", githubOwner: "incoai", githubRepo: "splash"),
            updateCommand: "brew upgrade incoai/tap/splash",
            websiteURL: URL(string: "https://github.com/incoai/splash")!,
            repoURL: URL(string: "https://github.com/incoai/splash")!,
            installCommand: "brew install incoai/tap/splash"
        ),
        EngineDescriptor(
            id: .dankattn,
            displayName: "DankAttn",
            tagline: "Hand-written Metal 4 kernels, 1M context QSA, DFlash2 & Burst Edit v2 router",
            binaryCandidates: ["~/.local/bin/dankattn", "/opt/homebrew/bin/dankattn"],
            appBundlePath: nil,
            defaultPort: 8340,
            managedPort: 8340,
            apiDialect: .openAI,
            healthPath: "/health",
            modelsPath: "/v1/models",
            capabilities: [.dflash2, .mtp, .burstEdit, .loopedT2, .metal4, .ssdKv, .anthropicAPI],
            updateSource: .githubRelease(owner: "Dankpaws", repo: "DankAttn", includePrereleases: true),
            updateCommand: "dankattn update all",
            websiteURL: URL(string: "https://github.com/Dankpaws/DankAttn")!,
            repoURL: URL(string: "https://github.com/Dankpaws/DankAttn")!,
            installCommand: "git clone https://github.com/Dankpaws/DankAttn.git ~/DankAttn && cd ~/DankAttn && ./install.sh"
        ),
        EngineDescriptor(
            id: .sushi,
            displayName: "Sushi",
            tagline: "M5 NAX Cooler engine with STQ/EXL3 packs, DFlash2, MTP, Looped T=2 & parent-pid",
            binaryCandidates: ["/opt/homebrew/bin/sushi", "/usr/local/bin/sushi"],
            appBundlePath: nil,
            defaultPort: 12345,
            managedPort: 12345,
            apiDialect: .openAI,
            healthPath: "/health",
            modelsPath: "/v1/models",
            capabilities: [.dflash2, .mtp, .burstEdit, .loopedT2, .metal4, .ssdKv, .anthropicAPI, .claudeLaunch, .parentPid],
            updateSource: .homebrewFormula(tapFormula: "beamivalice/tap/sushi", githubOwner: "beamivalice", githubRepo: "sushi"),
            updateCommand: "brew upgrade beamivalice/tap/sushi",
            websiteURL: URL(string: "https://github.com/beamivalice/sushi")!,
            repoURL: URL(string: "https://github.com/beamivalice/sushi")!,
            installCommand: "brew install beamivalice/tap/sushi"
        ),
        EngineDescriptor(
            id: .strata,
            displayName: "Strata",
            tagline: "Ultra-low-bit IQ2/IQ3 Metal runtime with DFlash2 drafting & harness connect",
            binaryCandidates: ["~/.local/bin/strata", "~/.local/share/strata/terminal/current/bin/strata"],
            appBundlePath: "/Applications/Strata.app",
            defaultPort: 8080,
            managedPort: 8081,
            apiDialect: .openAI,
            healthPath: "/health",
            modelsPath: "/v1/models",
            capabilities: [.dflash2, .mtp, .metal4, .anthropicAPI, .claudeLaunch],
            updateSource: .strataFeed(url: URL(string: "https://github.com/Niko1221/Strata/releases/latest/download/strata-feed.json")!),
            updateCommand: "strata update --app --yes",
            websiteURL: URL(string: "https://github.com/Niko1221/Strata")!,
            repoURL: URL(string: "https://github.com/Niko1221/Strata")!,
            installCommand: "open https://github.com/Niko1221/Strata/releases/latest"
        ),
        EngineDescriptor(
            id: .qwegn,
            displayName: "Qwegn",
            tagline: "From-scratch Swift 6 + Metal 4 engine with NAX prefill, DFlash2 & Looped mHC",
            binaryCandidates: ["~/.local/bin/qwg", "/opt/homebrew/bin/qwg"],
            appBundlePath: nil,
            defaultPort: 8080,
            managedPort: 8083,
            apiDialect: .openAI,
            healthPath: "/health",
            modelsPath: "/v1/models",
            capabilities: [.dflash2, .mtp, .burstEdit, .loopedT2, .metal4, .anthropicAPI, .parentPid],
            updateSource: .qwegnLocalState(stateFile: "~/.qwg/update-state.json", githubOwner: "qwegnai", githubRepo: "qwegn"),
            updateCommand: "qwg update",
            websiteURL: URL(string: "https://github.com/qwegnai/qwegn")!,
            repoURL: URL(string: "https://github.com/qwegnai/qwegn")!,
            installCommand: "open https://github.com/qwegnai/qwegn/releases/latest",
            webUIPath: "/ui"
        ),
        EngineDescriptor(
            id: .tensorfold,
            displayName: "TensorFold",
            tagline: "Native Zig/Metal engine with 25+ quant formats, DFlash2 & codebase graph memory",
            binaryCandidates: ["~/.local/bin/tensorfold", "/opt/homebrew/bin/tensorfold"],
            appBundlePath: nil,
            defaultPort: 8080,
            managedPort: 8082,
            apiDialect: .openAI,
            healthPath: "/health",
            modelsPath: "/v1/models",
            capabilities: [.dflash2, .mtp, .metal4, .anthropicAPI],
            updateSource: .githubRelease(owner: "ashhart", repo: "TensorFold", includePrereleases: false),
            updateCommand: "Auto-update TensorFold from ashhart/TensorFold GitHub Releases",
            websiteURL: URL(string: "https://github.com/ashhart/TensorFold")!,
            repoURL: URL(string: "https://github.com/ashhart/TensorFold")!,
            installCommand: "open https://github.com/ashhart/TensorFold/releases/latest"
        ),
        EngineDescriptor(
            id: .unsloth,
            displayName: "Unsloth Studio",
            tagline: "Local inference, training, GGUF/LoRA export & MCP Studio backend",
            binaryCandidates: ["~/.local/bin/unsloth", "~/.unsloth/studio/unsloth_studio/bin/unsloth"],
            appBundlePath: "/Applications/Unsloth.app",
            defaultPort: 8888,
            managedPort: 8888,
            apiDialect: .openAI,
            healthPath: "/api/health",
            modelsPath: "/v1/models",
            capabilities: [.mtp, .metal4, .anthropicAPI, .claudeLaunch],
            updateSource: .githubRelease(owner: "unslothai", repo: "unsloth", includePrereleases: false),
            updateCommand: "unsloth studio update",
            websiteURL: URL(string: "https://github.com/unslothai/unsloth")!,
            repoURL: URL(string: "https://github.com/unslothai/unsloth")!,
            installCommand: "open https://github.com/unslothai/unsloth/releases/latest",
            webUIPath: "/"
        ),
        EngineDescriptor(
            id: .ollama,
            displayName: "Ollama",
            tagline: "Local model daemon with OpenAI, Anthropic & native /api endpoints",
            binaryCandidates: ["/usr/local/bin/ollama", "/opt/homebrew/bin/ollama"],
            appBundlePath: "/Applications/Ollama.app",
            defaultPort: 11434,
            managedPort: 11434,
            apiDialect: .ollama,
            healthPath: "/api/tags",
            modelsPath: "/api/tags",
            capabilities: [.metal4, .anthropicAPI],
            updateSource: .githubRelease(owner: "ollama", repo: "ollama", includePrereleases: false),
            updateCommand: "Auto-update Ollama (Homebrew or Ollama.app)",
            websiteURL: URL(string: "https://ollama.com")!,
            repoURL: URL(string: "https://github.com/ollama/ollama")!,
            installCommand: "brew install --cask ollama"
        ),
        EngineDescriptor(
            id: .lmstudio,
            displayName: "LM Studio",
            tagline: "Desktop MLX & llama.cpp runtime with LM Link remote peer routing",
            binaryCandidates: ["~/.lmstudio/bin/lms", "/usr/local/bin/lms"],
            appBundlePath: "/Applications/LM Studio.app",
            versionArguments: ["version"],
            defaultPort: 1234,
            managedPort: 1234,
            apiDialect: .openAI,
            healthPath: "/v1/models",
            modelsPath: "/v1/models",
            capabilities: [.dflash2, .metal4, .anthropicAPI],
            updateSource: .manual(websiteURL: URL(string: "https://lmstudio.ai")!),
            updateCommand: "lms runtime update",
            websiteURL: URL(string: "https://lmstudio.ai")!,
            repoURL: URL(string: "https://github.com/lmstudio-ai/lms")!,
            installCommand: "brew install --cask lm-studio"
        ),
        EngineDescriptor(
            id: .rapidMlx,
            displayName: "Rapid-MLX",
            tagline: "Continuous-batching vllm-mlx server with TurboQuant KV & disk streaming",
            binaryCandidates: ["/opt/homebrew/bin/vllm-mlx", "/usr/local/bin/vllm-mlx"],
            appBundlePath: nil,
            defaultPort: 8000,
            managedPort: 8004,
            apiDialect: .openAI,
            healthPath: "/health",
            modelsPath: "/v1/models",
            capabilities: [.dflash2, .mtp, .metal4, .ssdKv, .anthropicAPI],
            updateSource: .githubRelease(owner: "raullenchai", repo: "Rapid-MLX", includePrereleases: false),
            updateCommand: "brew upgrade rapid-mlx",
            websiteURL: URL(string: "https://github.com/raullenchai/Rapid-MLX")!,
            repoURL: URL(string: "https://github.com/raullenchai/Rapid-MLX")!,
            installCommand: "brew install rapid-mlx"
        ),
        EngineDescriptor(
            id: .magnitude,
            displayName: "Magnitude",
            tagline: "Headless local inference daemon & harness connection router",
            binaryCandidates: ["~/.magnitude/cli/current/magnitude", "~/.local/bin/magnitude", "/opt/homebrew/bin/magnitude"],
            appBundlePath: nil,
            defaultPort: 10100,
            managedPort: 10100,
            apiDialect: .openAI,
            healthPath: "/health",
            modelsPath: "/v1/models",
            capabilities: [.metal4],
            updateSource: .cliCheck(arguments: ["update", "check"], githubOwner: "magnitudedev", githubRepo: "magnitude"),
            updateCommand: "magnitude update install",
            websiteURL: URL(string: "https://magnitude.run")!,
            repoURL: URL(string: "https://github.com/magnitudedev/magnitude")!,
            installCommand: "open https://magnitude.run",
            webUIPath: "/"
        ),
        EngineDescriptor(
            id: .llamaCpp,
            displayName: "llama.cpp",
            tagline: "Direct Metal GGUF server with OpenAI & Anthropic /v1/messages support",
            binaryCandidates: ["~/.local/bin/llama-server", "/opt/homebrew/bin/llama-server", "/usr/local/bin/llama-server"],
            appBundlePath: nil,
            defaultPort: 8080,
            managedPort: 8084,
            apiDialect: .openAI,
            healthPath: "/health",
            modelsPath: "/v1/models",
            capabilities: [.mtp, .metal4, .anthropicAPI],
            updateSource: .githubRelease(owner: "ggml-org", repo: "llama.cpp", includePrereleases: false),
            updateCommand: "brew upgrade llama.cpp",
            websiteURL: URL(string: "https://github.com/ggml-org/llama.cpp")!,
            repoURL: URL(string: "https://github.com/ggml-org/llama.cpp")!,
            installCommand: "brew install llama.cpp",
            webUIPath: "/"
        ),
    ]

    private static let byID: [EngineID: EngineDescriptor] = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    public static func descriptor(for id: EngineID) -> EngineDescriptor {
        byID[id]!
    }

    public static func descriptor(forRawID rawID: String) -> EngineDescriptor? {
        let normalized = rawID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let exact = EngineID(rawValue: normalized) {
            return byID[exact]
        }
        switch normalized {
        case "mlxserve", "mlx_serve": return byID[.mlxServe]
        case "vllm-mlx", "rapidmlx", "rapid_mlx": return byID[.rapidMlx]
        case "llama.cpp", "llama-server", "llamacpp", "llama_cpp": return byID[.llamaCpp]
        case "qwg": return byID[.qwegn]
        case "unsloth-studio": return byID[.unsloth]
        case "lm-studio", "lms": return byID[.lmstudio]
        default: return nil
        }
    }
}

/// On-disk serialization format of a discovered local model.
public enum LocalModelFormat: String, Codable, Hashable, CaseIterable, Sendable {
    case mlx = "MLX"
    case gguf = "GGUF"
    case stq = "STQ"
    case hf = "HF"
    case ollama = "Ollama"
    case dankattn = "DankAttn"
    case unknown = "Other"
}

/// Physical storage tier where a local model resides.
public enum ModelStorageLocation: String, Codable, Hashable, CaseIterable, Sendable {
    case internalSSD = "Internal SSD"
    case externalM2HDD = "External Drive"
    case engineManaged = "Engine API"
}

/// A local AI model discovered in `~/AI-Models/`, an external models directory (`MAIACHAT_EXTERNAL_MODELS_DIR` / `/Volumes/...`), or a live engine API.
public struct LocalModelEntry: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let name: String
    public let path: String
    public let sizeBytes: Int64
    public let format: LocalModelFormat
    public let storageLocation: ModelStorageLocation
    public let quantization: String?
    public let compatibleEngines: [EngineID]
    public let isLoaded: Bool
    public let activeEngineID: EngineID?
    /// Native max context length parsed from `config.json` (`max_position_embeddings`, etc.).
    public let contextLength: Int?
    /// Actual server-loaded context window reported by a live engine (`/v1/models`, `/v1/models/status`, or Ollama `/api/show`).
    public let loadedContextLength: Int?
    public let isDraftModel: Bool

    public init(
        id: String,
        name: String,
        path: String,
        sizeBytes: Int64,
        format: LocalModelFormat,
        storageLocation: ModelStorageLocation,
        quantization: String? = nil,
        compatibleEngines: [EngineID],
        isLoaded: Bool = false,
        activeEngineID: EngineID? = nil,
        contextLength: Int? = nil,
        loadedContextLength: Int? = nil,
        isDraftModel: Bool = false
    ) {
        self.id = id
        self.name = name
        self.path = path
        self.sizeBytes = sizeBytes
        self.format = format
        self.storageLocation = storageLocation
        self.quantization = quantization
        self.compatibleEngines = compatibleEngines
        self.isLoaded = isLoaded
        self.activeEngineID = activeEngineID
        self.contextLength = contextLength
        self.loadedContextLength = loadedContextLength
        self.isDraftModel = isDraftModel
    }

    /// Returns false for embedding, reranker, audio/speech, projector, or draft-only models.
    public var isChatCapable: Bool {
        !isDraftModel && Self.isChatCapableModelID(name) && Self.isChatCapableModelID(id)
    }

    public static func isChatCapableModelID(_ raw: String) -> Bool {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty, MediaFamily.identify(lower) == .unknown else { return false }
        let nonChatTokens = [
            "embed", "rerank", "bge-", "bge_", "e5-", "whisper", "tts",
            "kokoro", "piper", "bark", "parakeet", "mmproj", "dflash", "dspark", "dfly", "draft", "eagle", "engram", "stable-diffusion",
        ]
        return !nonChatTokens.contains(where: { lower.contains($0) })
    }

    /// Preferred engine to load this model when the user clicks 1-click Load.
    public var preferredEngineID: EngineID? {
        activeEngineID ?? compatibleEngines.first
    }

    /// Human-readable size label such as "45.2 GB" or "754 MB".
    public var formattedSize: String {
        guard sizeBytes > 0 else { return "—" }
        let gb = Double(sizeBytes) / 1_073_741_824.0
        if gb >= 1.0 {
            return String(format: "%.1f GB", gb)
        }
        let mb = Double(sizeBytes) / 1_048_576.0
        return String(format: "%.0f MB", max(1.0, mb))
    }

    public func withRuntimeState(
        isLoaded: Bool,
        activeEngineID: EngineID?,
        contextLength: Int? = nil,
        loadedContextLength: Int? = nil
    ) -> LocalModelEntry {
        LocalModelEntry(
            id: id,
            name: name,
            path: path,
            sizeBytes: sizeBytes,
            format: format,
            storageLocation: storageLocation,
            quantization: quantization,
            compatibleEngines: compatibleEngines,
            isLoaded: isLoaded,
            activeEngineID: activeEngineID,
            contextLength: contextLength ?? self.contextLength,
            loadedContextLength: loadedContextLength ?? self.loadedContextLength,
            isDraftModel: isDraftModel
        )
    }

    /// Formats a token context window compactly (e.g. `1_048_576` -> `"1M"`, `262_144` -> `"256K"`).
    public static func formatContextLength(_ tokens: Int) -> String {
        if tokens >= 1_048_576, tokens % 1_048_576 == 0 {
            return "\(tokens / 1_048_576)M"
        }
        if tokens >= 1_000_000 {
            let m = Double(tokens) / 1_048_576.0
            return m == floor(m) ? "\(Int(m))M" : String(format: "%.1fM", m)
        }
        if tokens >= 1024 {
            return "\(Int((Double(tokens) / 1024.0).rounded()))K"
        }
        return "\(tokens)"
    }
}

/// KV-cache quantization mode passed to local Apple Silicon engines that support it.
public enum KVQuantization: String, Codable, Hashable, CaseIterable, Identifiable, Sendable {
    case auto = "auto"
    case fp16 = "fp16"
    case q8 = "q8"
    case q4 = "q4"
    case turboQuant = "turboquant"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .auto: return "Auto"
        case .fp16: return "FP16"
        case .q8: return "Q8"
        case .q4: return "Q4"
        case .turboQuant: return "TurboQuant"
        }
    }
}

/// Engine launch & model-load acceleration toggles for Apple Silicon speculative decoding and memory management.
public struct AccelerationOptions: Codable, Hashable, Sendable {
    /// Sentinel value (`0`) meaning "use each model's maximum available context window".
    public static let maxAvailableContext = 0

    public var dflash2: Bool
    public var draftModelPath: String?
    public var mtp: Bool
    public var burstEdit: Bool
    public var loopedT2: Bool
    public var loopAdapterPath: String?
    /// Optional explicit Per-Layer Embedding / Engram GGUF shard path passed to `llama-server --ple`.
    /// When `nil`, `llama.cpp` automatically attaches any matching sibling `*Engram*.gguf` / `*PLE*.gguf` shard.
    public var pleShardPath: String?
    /// Explicit token context override, or `0` (`maxAvailableContext`) to use the model's max available context.
    public var contextLength: Int
    public var anePrefill: Bool
    public var kvQuant: KVQuantization
    public var exclusiveGPUSlot: Bool

    public init(
        dflash2: Bool = false,
        draftModelPath: String? = nil,
        mtp: Bool = true,
        burstEdit: Bool = false,
        loopedT2: Bool = false,
        loopAdapterPath: String? = nil,
        pleShardPath: String? = nil,
        contextLength: Int = AccelerationOptions.maxAvailableContext,
        anePrefill: Bool = true,
        kvQuant: KVQuantization = .auto,
        exclusiveGPUSlot: Bool = true
    ) {
        self.dflash2 = dflash2
        self.draftModelPath = draftModelPath
        self.mtp = mtp
        self.burstEdit = burstEdit
        self.loopedT2 = loopedT2
        self.loopAdapterPath = loopAdapterPath
        self.pleShardPath = pleShardPath
        self.contextLength = contextLength
        self.anePrefill = anePrefill
        self.kvQuant = kvQuant
        self.exclusiveGPUSlot = exclusiveGPUSlot
    }

    /// Resolves the effective context window in tokens for `model` on `engine`:
    /// explicit override when `contextLength > 0`, otherwise `model.contextLength` (e.g. `1_048_576` for Qwen4)
    /// or `262_144` when unknown.
    public func resolvedContextLength(for model: LocalModelEntry?, engine: EngineID) -> Int {
        _ = engine
        if contextLength > 0 { return contextLength }
        if let modelMax = model?.contextLength, modelMax > 0 { return modelMax }
        return 262_144
    }

    /// Explicit context flag value for CLI/API launch when either overridden (`contextLength > 0`)
    /// or discovered from the model's `config.json` (`model.contextLength`). Returns `nil` when `0` and unknown
    /// so engines automatically use their native maximum context.
    public func explicitContextLengthFlag(for model: LocalModelEntry?) -> Int? {
        if contextLength > 0 { return contextLength }
        if let modelMax = model?.contextLength, modelMax > 0 { return modelMax }
        return nil
    }

    public static let balanced = AccelerationOptions()

    public static let maxSpeed = AccelerationOptions(
        dflash2: true,
        mtp: true,
        burstEdit: true,
        loopedT2: false,
        contextLength: AccelerationOptions.maxAvailableContext,
        anePrefill: true,
        kvQuant: .q8,
        exclusiveGPUSlot: true
    )

    public static let maxContext = AccelerationOptions(
        dflash2: false,
        mtp: true,
        burstEdit: false,
        loopedT2: false,
        contextLength: AccelerationOptions.maxAvailableContext,
        anePrefill: true,
        kvQuant: .q4,
        exclusiveGPUSlot: true
    )

    public static let loopedReasoning = AccelerationOptions(
        dflash2: false,
        mtp: true,
        burstEdit: false,
        loopedT2: true,
        contextLength: AccelerationOptions.maxAvailableContext,
        anePrefill: true,
        kvQuant: .auto,
        exclusiveGPUSlot: true
    )
}

/// Live runtime state of a local engine.
public enum EngineRuntimeState: String, Codable, Hashable, Sendable {
    case notInstalled
    case idle
    case starting
    case running
    case stopping
    case error
}

/// Live throughput & memory telemetry reported directly by an engine (oMLX `/api/status`, Sushi `/metrics.json`, etc.).
public struct EngineMetricsSnapshot: Codable, Hashable, Sendable {
    public let avgGenerationTPS: Double?
    public let avgPrefillTPS: Double?
    public let memoryUsedBytes: Int64?
    public let memoryCeilingBytes: Int64?
    public let activeRequests: Int?
    public let cacheEfficiency: Double?
    public let uptimeSeconds: Double?

    public init(
        avgGenerationTPS: Double? = nil,
        avgPrefillTPS: Double? = nil,
        memoryUsedBytes: Int64? = nil,
        memoryCeilingBytes: Int64? = nil,
        activeRequests: Int? = nil,
        cacheEfficiency: Double? = nil,
        uptimeSeconds: Double? = nil
    ) {
        self.avgGenerationTPS = avgGenerationTPS
        self.avgPrefillTPS = avgPrefillTPS
        self.memoryUsedBytes = memoryUsedBytes
        self.memoryCeilingBytes = memoryCeilingBytes
        self.activeRequests = activeRequests
        self.cacheEfficiency = cacheEfficiency
        self.uptimeSeconds = uptimeSeconds
    }
}

/// Combined installation, version, port, auth, and live runtime state for one local engine.
public struct EngineStatus: Identifiable, Hashable, Codable, Sendable {
    public var id: EngineID { descriptor.id }
    public let descriptor: EngineDescriptor
    public let isInstalled: Bool
    public let resolvedBinaryPath: String?
    public let installedVersion: String?
    public let state: EngineRuntimeState
    public let activePort: Int?
    public let isManagedProcess: Bool
    public let requiresAuth: Bool
    public let hasResolvedAuthToken: Bool
    public let loadedModelIDs: [String]
    /// Models currently warming/loading into memory (e.g. oMLX `is_loading: true`).
    public let loadingModelIDs: [String]
    /// Per-model resident unified-memory footprint in bytes when reported by the engine (oMLX `actual_size`, Ollama `size_vram`).
    public let loadedModelMemoryBytes: [String: Int64]
    public let availableModelIDs: [String]
    /// Actual server-loaded context window per model ID (parsed from `/v1/models`, `/v1/models/status`, or Ollama `/api/show`).
    public let modelContextLengths: [String: Int]
    public let metrics: EngineMetricsSnapshot?
    public let lastError: String?

    public init(
        descriptor: EngineDescriptor,
        isInstalled: Bool,
        resolvedBinaryPath: String? = nil,
        installedVersion: String? = nil,
        state: EngineRuntimeState,
        activePort: Int? = nil,
        isManagedProcess: Bool = false,
        requiresAuth: Bool = false,
        hasResolvedAuthToken: Bool = false,
        loadedModelIDs: [String] = [],
        loadingModelIDs: [String] = [],
        loadedModelMemoryBytes: [String: Int64] = [:],
        availableModelIDs: [String] = [],
        modelContextLengths: [String: Int] = [:],
        metrics: EngineMetricsSnapshot? = nil,
        lastError: String? = nil
    ) {
        self.descriptor = descriptor
        self.isInstalled = isInstalled
        self.resolvedBinaryPath = resolvedBinaryPath
        self.installedVersion = installedVersion
        self.state = state
        self.activePort = activePort
        self.isManagedProcess = isManagedProcess
        self.requiresAuth = requiresAuth
        self.hasResolvedAuthToken = hasResolvedAuthToken
        self.loadedModelIDs = loadedModelIDs
        self.loadingModelIDs = loadingModelIDs
        self.loadedModelMemoryBytes = loadedModelMemoryBytes
        self.availableModelIDs = availableModelIDs
        self.modelContextLengths = modelContextLengths
        self.metrics = metrics
        self.lastError = lastError
    }

    private enum CodingKeys: String, CodingKey {
        case descriptor
        case isInstalled
        case resolvedBinaryPath
        case installedVersion
        case state
        case activePort
        case isManagedProcess
        case requiresAuth
        case hasResolvedAuthToken
        case loadedModelIDs
        case loadingModelIDs
        case loadedModelMemoryBytes
        case availableModelIDs
        case modelContextLengths
        case metrics
        case lastError
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.descriptor = try c.decode(EngineDescriptor.self, forKey: .descriptor)
        self.isInstalled = try c.decode(Bool.self, forKey: .isInstalled)
        self.resolvedBinaryPath = try c.decodeIfPresent(String.self, forKey: .resolvedBinaryPath)
        self.installedVersion = try c.decodeIfPresent(String.self, forKey: .installedVersion)
        self.state = try c.decode(EngineRuntimeState.self, forKey: .state)
        self.activePort = try c.decodeIfPresent(Int.self, forKey: .activePort)
        self.isManagedProcess = try c.decodeIfPresent(Bool.self, forKey: .isManagedProcess) ?? false
        self.requiresAuth = try c.decodeIfPresent(Bool.self, forKey: .requiresAuth) ?? false
        self.hasResolvedAuthToken = try c.decodeIfPresent(Bool.self, forKey: .hasResolvedAuthToken) ?? false
        self.loadedModelIDs = try c.decodeIfPresent([String].self, forKey: .loadedModelIDs) ?? []
        self.loadingModelIDs = try c.decodeIfPresent([String].self, forKey: .loadingModelIDs) ?? []
        self.loadedModelMemoryBytes = try c.decodeIfPresent([String: Int64].self, forKey: .loadedModelMemoryBytes) ?? [:]
        self.availableModelIDs = try c.decodeIfPresent([String].self, forKey: .availableModelIDs) ?? []
        self.modelContextLengths = try c.decodeIfPresent([String: Int].self, forKey: .modelContextLengths) ?? [:]
        self.metrics = try c.decodeIfPresent(EngineMetricsSnapshot.self, forKey: .metrics)
        self.lastError = try c.decodeIfPresent(String.self, forKey: .lastError)
    }

    public func loadedMemoryBytes(for modelID: String) -> Int64? {
        if let exact = loadedModelMemoryBytes[modelID], exact > 0 { return exact }
        if let match = loadedModelMemoryBytes.first(where: { $0.key.caseInsensitiveCompare(modelID) == .orderedSame }),
           match.value > 0 {
            return match.value
        }
        return nil
    }

    public func loadedContextLength(for modelID: String) -> Int? {
        if let exact = modelContextLengths[modelID], exact > 0 { return exact }
        if let match = modelContextLengths.first(where: { $0.key.caseInsensitiveCompare(modelID) == .orderedSame }),
           match.value > 0 {
            return match.value
        }
        return nil
    }

    public var isLive: Bool { state == .running }

    public var effectivePort: Int { activePort ?? descriptor.managedPort }

    public var baseURL: URL {
        URL(string: "http://127.0.0.1:\(effectivePort)")!
    }

    public var webUIURL: URL? {
        guard let path = descriptor.webUIPath else { return nil }
        return URL(string: "http://127.0.0.1:\(effectivePort)\(path)")
    }
}

/// External coding CLIs that MaiaChat can launch with 1-click env bridging to any active local engine.
public enum ExternalCodingCLI: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case claude
    case codex
    case opencode
    case agy
    case hermes

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .claude: return "Claude Code"
        case .codex: return "Codex CLI"
        case .opencode: return "OpenCode"
        case .agy: return "Antigravity CLI"
        case .hermes: return "Hermes"
        }
    }

    public var binaryName: String { rawValue }

    public var preferredDialect: EngineAPIDialect {
        switch self {
        case .claude: return .anthropic
        case .codex, .opencode, .agy, .hermes: return .openAI
        }
    }

    public var binaryCandidates: [String] {
        [
            "~/.local/bin/\(rawValue)",
            "~/.local/node/bin/\(rawValue)",
            "/opt/homebrew/bin/\(rawValue)",
            "/usr/local/bin/\(rawValue)",
            "~/.bun/bin/\(rawValue)",
            "~/.npm-global/bin/\(rawValue)",
            "~/.cargo/bin/\(rawValue)",
            "~/.nvm/current/bin/\(rawValue)",
        ]
    }
}

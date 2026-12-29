import Foundation

/// One line emitted by a managed local engine process or updater.
public struct EngineLogEntry: Identifiable, Hashable, Sendable {
    public enum StreamKind: String, Hashable, Sendable {
        case stdout
        case stderr
        case system
    }

    public let id: UUID
    public let engineID: EngineID
    public let timestamp: Date
    public let stream: StreamKind
    public let line: String

    public init(
        id: UUID = UUID(),
        engineID: EngineID,
        timestamp: Date = Date(),
        stream: StreamKind,
        line: String
    ) {
        self.id = id
        self.engineID = engineID
        self.timestamp = timestamp
        self.stream = stream
        self.line = line
    }
}

/// Resolved executable, CLI arguments, environment, and port for launching an engine.
public struct EngineLaunchCommand: Hashable, Sendable {
    public let executable: String
    public let arguments: [String]
    public let environment: [String: String]
    public let port: Int
    public let isDaemonCommand: Bool

    public init(
        executable: String,
        arguments: [String],
        environment: [String: String] = [:],
        port: Int,
        isDaemonCommand: Bool = false
    ) {
        self.executable = executable
        self.arguments = arguments
        self.environment = environment
        self.port = port
        self.isDaemonCommand = isDaemonCommand
    }

    /// Shell-escaped preview suitable for logs or copy-to-clipboard.
    public var shellDescription: String {
        ([executable] + arguments).map(Self.shellQuote).joined(separator: " ")
    }

    static func shellQuote(_ value: String) -> String {
        guard value.contains(where: { $0.isWhitespace || "\"'$\\`&|;()<>".contains($0) }) else {
            return value
        }
        return "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

/// Resolved environment & command for launching an external coding CLI against a local engine.
public struct CLILaunchConfiguration: Hashable, Sendable {
    public let cli: ExternalCodingCLI
    public let workspaceURL: URL
    public let executablePath: String?
    public let environment: [String: String]
    public let shellCommand: String

    public init(
        cli: ExternalCodingCLI,
        workspaceURL: URL,
        executablePath: String?,
        environment: [String: String],
        shellCommand: String
    ) {
        self.cli = cli
        self.workspaceURL = workspaceURL
        self.executablePath = executablePath
        self.environment = environment
        self.shellCommand = shellCommand
    }
}

/// Optional standalone companion tools that MaiaChat installs cleanly into `~/.maiachat/tools/`.
public enum OptionalToolKind: String, CaseIterable, Identifiable, Sendable {
    case sculta3D = "sculta"
    case dexterComputerUse = "dexter"
    case nocaComputerUse = "noca"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .sculta3D: "Sculta 3D"
        case .dexterComputerUse: "Dexter Computer Use"
        case .nocaComputerUse: "NVIDIA NOCA"
        }
    }

    public var tagline: String {
        switch self {
        case .sculta3D: "Headless 3D modeling & GLB/OBJ renders"
        case .dexterComputerUse: "Local MLX pointer VLA (Dexter-1 0.8B)"
        case .nocaComputerUse: "Native macOS & Chromium computer agent (Apache-2.0)"
        }
    }

    public var installButtonTitle: String {
        switch self {
        case .sculta3D: "Install Sculta 3D"
        case .dexterComputerUse: "Install Dexter Computer Use"
        case .nocaComputerUse: "Install NOCA"
        }
    }
}

/// Live detection & 1-click installer metadata for an optional `~/.maiachat/tools/` runtime.
public struct OptionalToolInstallStatus: Hashable, Sendable {
    public let tool: OptionalToolKind
    public let isInstalled: Bool
    public let executablePath: String?
    public let installDirectory: URL
    public let prerequisitesMet: Bool
    public let prerequisiteNote: String?
    public let installCommand: String

    public init(
        tool: OptionalToolKind,
        isInstalled: Bool,
        executablePath: String?,
        installDirectory: URL,
        prerequisitesMet: Bool,
        prerequisiteNote: String?,
        installCommand: String
    ) {
        self.tool = tool
        self.isInstalled = isInstalled
        self.executablePath = executablePath
        self.installDirectory = installDirectory
        self.prerequisitesMet = prerequisitesMet
        self.prerequisiteNote = prerequisiteNote
        self.installCommand = installCommand
    }
}

/// Per-slot outcome produced by `LocalEngineController.warmRoster(_:)`.
public struct RosterSlotWarmResult: Hashable, Sendable {
    public enum Outcome: Hashable, Sendable {
        case alreadyLoaded
        case loaded
        case skippedCloud
        case engineUnavailable(String)
        case failed(String)
    }

    public let role: SpecialistRole
    public let engineID: EngineID?
    public let modelID: String
    public let outcome: Outcome

    public init(
        role: SpecialistRole,
        engineID: EngineID?,
        modelID: String,
        outcome: Outcome
    ) {
        self.role = role
        self.engineID = engineID
        self.modelID = modelID
        self.outcome = outcome
    }
}

/// Summary report returned by `LocalEngineController.warmRoster(_:)`.
public struct RosterWarmupReport: Hashable, Sendable {
    public let results: [RosterSlotWarmResult]
    public let poolStatus: LocalModelPoolStatus
    public let exclusiveGPUSlotUsed: Bool

    public init(
        results: [RosterSlotWarmResult],
        poolStatus: LocalModelPoolStatus,
        exclusiveGPUSlotUsed: Bool
    ) {
        self.results = results
        self.poolStatus = poolStatus
        self.exclusiveGPUSlotUsed = exclusiveGPUSlotUsed
    }

    public var loadedCount: Int {
        if poolStatus.isReachable {
            return poolStatus.loadedCount
        }
        return results.count {
            switch $0.outcome {
            case .alreadyLoaded, .loaded: return true
            default: return false
            }
        }
    }

    public var memoryUsedGB: Double {
        poolStatus.memoryUsedGB
    }

    public var memoryCeilingGB: Double? {
        poolStatus.memoryCeilingGB
    }

    public var summaryLine: String {
        if poolStatus.isReachable {
            return poolStatus.formattedMemorySummary
        }
        let localAttempts = results.filter { $0.engineID != nil }
        if localAttempts.isEmpty {
            return "No local roster slots assigned"
        }
        return "oMLX not running — start a local engine or use Cloud routes"
    }
}

public enum EngineControllerError: LocalizedError, Sendable {
    case binaryNotInstalled(EngineID)
    case modelRequired(EngineID)
    case processLaunchFailed(EngineID, String)
    case httpError(EngineID, Int, String)
    case cliNotInstalled(ExternalCodingCLI)
    case terminalLaunchFailed(String)

    public var errorDescription: String? {
        switch self {
        case .binaryNotInstalled(let id):
            return "\(EngineDescriptor.descriptor(for: id).displayName) is not installed on this Mac."
        case .modelRequired(let id):
            return "\(EngineDescriptor.descriptor(for: id).displayName) requires selecting a model before starting."
        case .processLaunchFailed(let id, let reason):
            return "Failed to start \(EngineDescriptor.descriptor(for: id).displayName): \(reason)"
        case .httpError(let id, let status, let message):
            return "\(EngineDescriptor.descriptor(for: id).displayName) returned HTTP \(status): \(message)"
        case .cliNotInstalled(let cli):
            return "\(cli.displayName) (`\(cli.binaryName)`) was not found in PATH."
        case .terminalLaunchFailed(let reason):
            return "Could not open Terminal: \(reason)"
        }
    }
}

/// Safe `Process` lifecycle manager for all 14 local Apple Silicon engines, exclusive GPU slot management,
/// live log streaming, 1-click updates, and external coding CLI bridging.
public actor LocalEngineController {
    public static let maxLogLinesPerEngine = 500

    private let scanner: LocalEngineScanner
    private let session: URLSession
    private let homeDirectory: URL

    private var managedProcesses: [EngineID: Process] = [:]
    private var logBuffers: [EngineID: [EngineLogEntry]] = [:]
    private var logSubscribers: [UUID: (EngineID?, AsyncStream<EngineLogEntry>.Continuation)] = [:]

    public init(
        scanner: LocalEngineScanner = LocalEngineScanner(),
        session: URLSession? = nil,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) {
        self.scanner = scanner
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 60
            config.timeoutIntervalForResource = 300
            config.urlCache = nil
            self.session = URLSession(configuration: config)
        }
        self.homeDirectory = homeDirectory
    }

    // MARK: - Pure Command & CLI Bridge Builders (Unit-Testable)

    /// Builds the exact non-colliding CLI command & acceleration flags for any engine.
    public static func buildStartCommand(
        for descriptor: EngineDescriptor,
        binaryPath: String,
        model: LocalModelEntry?,
        options: AccelerationOptions = .balanced,
        hostPID: Int32 = ProcessInfo.processInfo.processIdentifier,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) throws -> EngineLaunchCommand {
        let port = descriptor.managedPort
        let portStr = String(port)
        let aiModelsPath = LocalEngineScanner.defaultAIModelsDirectory(homeDirectory: homeDirectory).path
        var env: [String: String] = [
            "AI_MODELS_DIR": aiModelsPath,
            "HF_HOME": "\(aiModelsPath)/hf-cache",
            "OLLAMA_MODELS": "\(aiModelsPath)/ollama",
        ]

        switch descriptor.id {
        case .omlx:
            return EngineLaunchCommand(
                executable: binaryPath,
                arguments: ["start"],
                environment: env,
                port: port,
                isDaemonCommand: true
            )

        case .mlxServe:
            guard let model else {
                return EngineLaunchCommand(
                    executable: binaryPath,
                    arguments: ["--serve", "--model-dir", "\(aiModelsPath)/mlx", "--host", "127.0.0.1", "--port", portStr],
                    environment: env,
                    port: port
                )
            }
            var args = ["--model", model.path, "--serve", "--host", "127.0.0.1", "--port", portStr]
            let lowerName = model.name.lowercased()
            let isDeepSeekV4 = lowerName.contains("deepseek-v4") || lowerName.contains("deepseek_v4") || lowerName.contains("dsv4")
            if isDeepSeekV4 {
                let effectiveCtx = options.contextLength > 0
                    ? options.contextLength
                    : min(model.contextLength ?? 262_144, 262_144)
                args += [
                    "--ctx-size", String(effectiveCtx),
                    "--max-concurrent", "4",
                    "--prefill-chunk", "8192",
                    "--prefix-cache-entries", "8",
                    "--prefix-cache-mem", "2GB",
                    "--kv-quant", "off",
                ]
                if options.mtp {
                    args.append("--dspark")
                } else {
                    args.append("--no-mtp")
                }
            } else {
                if let ctx = options.explicitContextLengthFlag(for: model) {
                    args += ["--ctx-size", String(ctx)]
                }
                if options.dflash2, let draft = options.draftModelPath, !draft.isEmpty {
                    args += ["--drafter", draft]
                }
                if !options.mtp {
                    args.append("--no-mtp")
                }
                switch options.kvQuant {
                case .fp16: args += ["--kv-quant", "off"]
                case .q8: args += ["--kv-quant", "8"]
                case .q4: args += ["--kv-quant", "4"]
                case .auto, .turboQuant: break
                }
            }
            return EngineLaunchCommand(executable: binaryPath, arguments: args, environment: env, port: port)

        case .splash:
            guard let model else { throw EngineControllerError.modelRequired(.splash) }
            let modelDir = URL(fileURLWithPath: model.path).deletingLastPathComponent().path
            var args = ["serve", "--model", model.path, "--model-dir", modelDir, "--port", portStr]
            if let ctx = options.explicitContextLengthFlag(for: model) {
                args += ["--max-context", String(ctx)]
            }
            if options.dflash2, let draft = options.draftModelPath, !draft.isEmpty {
                args += ["--draft-model", draft]
            }
            if options.loopedT2, let loop = options.loopAdapterPath, !loop.isEmpty {
                args += ["--loop-adapter", loop]
            }
            if !options.anePrefill {
                args.append("--disable-ane")
            }
            args.append("--persistent-cache")
            return EngineLaunchCommand(executable: binaryPath, arguments: args, environment: env, port: port)

        case .sushi:
            let modelDir = model?.path ?? "\(aiModelsPath)/sushi"
            var args = ["serve", "--model-dir", modelDir, "--port", portStr]
            if options.mtp && Self.modelSupportsMTP(model) {
                args.append("--mtp")
            }
            if options.loopedT2 {
                args.append("--loop")
                if let loop = options.loopAdapterPath, !loop.isEmpty {
                    args.append(loop)
                }
            }
            if options.dflash2, let draft = options.draftModelPath, !draft.isEmpty {
                args += ["--drafter", draft]
            }
            args += ["--parent-pid", String(hostPID)]
            return EngineLaunchCommand(executable: binaryPath, arguments: args, environment: env, port: port)

        case .dankattn:
            var args = ["router", "--port", portStr]
            let dankDir = model.map { URL(fileURLWithPath: $0.path).deletingLastPathComponent().path }
                ?? "\(aiModelsPath)/dankattn"
            if FileManager.default.fileExists(atPath: dankDir) {
                args += ["--models-dir", dankDir]
            }
            return EngineLaunchCommand(executable: binaryPath, arguments: args, environment: env, port: port)

        case .qwegn:
            var args = ["serve"]
            if let model {
                args.append(model.path)
            }
            args += ["--port", portStr]
            if let ctx = options.explicitContextLengthFlag(for: model) {
                args += ["--context-tokens", String(ctx)]
            }
            switch options.kvQuant {
            case .q4: args += ["--kv-mode", "q4"]
            case .q8: args += ["--kv-mode", "q8"]
            case .fp16: args += ["--kv-mode", "f16"]
            case .auto, .turboQuant: break
            }
            if options.dflash2 {
                args += ["--mtp-backend", "dflash2"]
                if let draft = options.draftModelPath, !draft.isEmpty {
                    args += ["--dflash-draft-pack", draft]
                }
            }
            if options.loopedT2 {
                args.append("--lsa-cross-loop-reuse")
            }
            args += ["--parent-pid", String(hostPID)]
            return EngineLaunchCommand(executable: binaryPath, arguments: args, environment: env, port: port)

        case .strata:
            var args = ["launch", "--no-tui", "--port", portStr]
            if let ctx = options.explicitContextLengthFlag(for: model) {
                args += ["--context", String(ctx)]
            }
            if let model {
                if model.path.hasPrefix("/") || model.path.hasPrefix("~") {
                    args += ["--model-path", model.path]
                } else {
                    args += ["--model", model.path]
                }
            }
            if options.dflash2 {
                args += ["--drafting", "dflash2"]
            } else if options.mtp {
                args += ["--drafting", "mtp"]
            } else {
                args += ["--drafting", "off"]
            }
            return EngineLaunchCommand(executable: binaryPath, arguments: args, environment: env, port: port)

        case .tensorfold:
            guard let model else { throw EngineControllerError.modelRequired(.tensorfold) }
            var args = ["serve", model.path, "--port", portStr]
            if let ctx = options.explicitContextLengthFlag(for: model) {
                args += ["--context", String(ctx)]
            }
            if options.dflash2, let draft = options.draftModelPath, !draft.isEmpty {
                args += ["--drafter", draft]
            }
            return EngineLaunchCommand(executable: binaryPath, arguments: args, environment: env, port: port)

        case .unsloth:
            return EngineLaunchCommand(
                executable: binaryPath,
                arguments: ["studio", "run", "--port", portStr],
                environment: env,
                port: port
            )

        case .ollama:
            env["OLLAMA_HOST"] = "127.0.0.1:\(portStr)"
            return EngineLaunchCommand(
                executable: binaryPath,
                arguments: ["serve"],
                environment: env,
                port: port
            )

        case .lmstudio:
            return EngineLaunchCommand(
                executable: binaryPath,
                arguments: ["server", "start", "--port", portStr],
                environment: env,
                port: port,
                isDaemonCommand: true
            )

        case .rapidMlx:
            guard let model else { throw EngineControllerError.modelRequired(.rapidMlx) }
            var args = ["serve", model.path, "--port", portStr]
            if options.kvQuant == .turboQuant {
                args.append("--kv-cache-turboquant")
            }
            return EngineLaunchCommand(executable: binaryPath, arguments: args, environment: env, port: port)

        case .magnitude:
            return EngineLaunchCommand(
                executable: binaryPath,
                arguments: ["serve"],
                environment: env,
                port: port
            )

        case .llamaCpp:
            guard let model else { throw EngineControllerError.modelRequired(.llamaCpp) }
            var args = [
                "-m", model.path,
                "--host", "127.0.0.1",
                "--port", portStr,
                "--jinja",
                "--alias", model.name,
                "-fa", "on",
                "-np", "1",
            ]
            let lowerName = model.name.lowercased()
            let isHybridMLA = lowerName.contains("hy4") || lowerName.contains("hunyuan") || lowerName.contains("deepseek-v4")
            if let ctx = options.explicitContextLengthFlag(for: model) {
                args += ["-c", String(ctx)]
            } else if isHybridMLA {
                args += ["-c", "65536"]
            }
            let explicitPLE = options.pleShardPath?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let ple = (explicitPLE?.isEmpty == false ? explicitPLE : nil) ?? Self.findMatchingPLEPath(for: model.path) {
                args += ["--ple", ple]
            }
            if let mmproj = Self.findMatchingMMProjPath(for: model.path) {
                args += ["--mmproj", mmproj, "-b", "2048", "-ub", "2048"]
            }
            switch options.kvQuant {
            case .q8: args += ["-ctk", "q8_0", "-ctv", "q8_0"]
            case .q4: args += ["-ctk", "q4_0", "-ctv", "q4_0"]
            default: break
            }
            return EngineLaunchCommand(executable: binaryPath, arguments: args, environment: env, port: port)
        }
    }

    /// Locates a sibling (or parent repo-level) Per-Layer Embedding / Engram GGUF shard
    /// (e.g. `Hy4.1-flash-Engram-BF16.gguf`) for `llama-server --ple`.
    /// Prefers family-matching shards and highest lookup precision (`BF16 > F16 > Q8_0 > Q6_K > IQ4/Q4`).
    public static func findMatchingPLEPath(
        for modelPath: String,
        fileManager: FileManager = .default
    ) -> String? {
        let modelURL = URL(fileURLWithPath: modelPath).standardizedFileURL
        let modelFilename = modelURL.lastPathComponent
        let modelFamily = leadingFamilyToken(for: modelFilename)
        let dirURL = modelURL.deletingLastPathComponent()

        let genericRoots: Set<String> = [
            "gguf", "ai-models", "llm models", "lmstudio", "lm studio", "unsloth", "models", "hub"
        ]

        func bestPLE(in directory: URL, requireFamilyMatch: Bool) -> String? {
            guard let children = try? fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else {
                return nil
            }
            let candidates = children.filter { child in
                child.standardizedFileURL != modelURL &&
                LocalEngineScanner.isPLEOrEngramShard(filename: child.lastPathComponent)
            }
            guard !candidates.isEmpty else { return nil }

            let familyMatched = candidates.filter {
                guard let modelFamily, let shardFamily = leadingFamilyToken(for: $0.lastPathComponent) else {
                    return false
                }
                return shardFamily == modelFamily
            }

            let pool: [URL]
            if !familyMatched.isEmpty {
                pool = familyMatched
            } else if requireFamilyMatch {
                return nil
            } else {
                pool = candidates
            }

            let ranked = pool.sorted { lhs, rhs in
                let l = lhs.lastPathComponent.lowercased()
                let r = rhs.lastPathComponent.lowercased()
                func rank(_ name: String) -> Int {
                    if name.contains("bf16") { return 0 }
                    if name.contains("f16") || name.contains("fp16") { return 1 }
                    if name.contains("q8_0") || name.contains("q8") { return 2 }
                    if name.contains("q6") { return 3 }
                    if name.contains("iq4") || name.contains("q4") { return 4 }
                    return 5
                }
                if rank(l) != rank(r) { return rank(l) < rank(r) }
                return l < r
            }
            return ranked.first?.path
        }

        let dirNameLower = dirURL.lastPathComponent.lowercased()
        let inGenericRoot = genericRoots.contains(dirNameLower)
        if let found = bestPLE(in: dirURL, requireFamilyMatch: inGenericRoot) {
            return found
        }

        // Support quant subfolders inside a shared repo folder (e.g. `<repo>/Q3_K_S/model.gguf`
        // with `<repo>/Hy4.1-flash-Engram-BF16.gguf`), strictly requiring a matching family prefix.
        let parentURL = dirURL.deletingLastPathComponent()
        if !inGenericRoot && !genericRoots.contains(parentURL.lastPathComponent.lowercased()) {
            return bestPLE(in: parentURL, requireFamilyMatch: true)
        }
        return nil
    }

    private static func leadingFamilyToken(for filename: String) -> String? {
        let lower = filename.lowercased()
        let stem = lower.hasSuffix(".gguf") ? String(lower.dropLast(5)) : lower
        let parts = stem.split { $0 == "-" || $0 == "_" }
        guard let first = parts.first, !first.isEmpty else { return nil }
        return String(first)
    }

    /// Locates a sibling `mmproj*.gguf` multimodal vision projector next to a GGUF model file.
    public static func findMatchingMMProjPath(
        for modelPath: String,
        fileManager: FileManager = .default
    ) -> String? {
        let modelURL = URL(fileURLWithPath: modelPath)
        let dirURL = modelURL.deletingLastPathComponent()
        guard let children = try? fileManager.contentsOfDirectory(
            at: dirURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }
        let projectors = children.filter {
            $0.pathExtension.lowercased() == "gguf" && $0.lastPathComponent.lowercased().hasPrefix("mmproj")
        }
        guard !projectors.isEmpty else { return nil }
        let scored = projectors.sorted { lhs, rhs in
            let l = lhs.lastPathComponent.lowercased()
            let r = rhs.lastPathComponent.lowercased()
            func rank(_ name: String) -> Int {
                if name.contains("q8_0") { return 0 }
                if name.contains("bf16") { return 1 }
                if name.contains("f16") { return 2 }
                return 3
            }
            if rank(l) != rank(r) { return rank(l) < rank(r) }
            return l < r
        }
        return scored.first?.path
    }

    /// Strictly prefers an already-loaded chat-capable model over unloaded available models,
    /// skipping embedding, reranker, audio, and draft models.
    public static func preferredChatModelID(for status: EngineStatus) -> String? {
        if let loaded = status.loadedModelIDs.first(where: LocalModelEntry.isChatCapableModelID) {
            return loaded
        }
        if let available = status.availableModelIDs.first(where: LocalModelEntry.isChatCapableModelID) {
            return available
        }
        return nil
    }

    /// Builds environment variables and shell launch command bridging any external CLI to a local engine.
    public static func buildExternalCLIConfiguration(
        _ cli: ExternalCodingCLI,
        workspace: URL,
        engine: EngineStatus,
        modelID: String,
        apiKey: String? = nil,
        contextTokens: Int = 131_072,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> CLILaunchConfiguration {
        let port = engine.effectivePort
        let resolvedKey = apiKey
            ?? (engine.descriptor.id == .omlx ? LocalEngineScanner.readOMLXAPIKey(homeDirectory: homeDirectory) : nil)
            ?? "maia-local"

        let anthropicBase = "http://127.0.0.1:\(port)"
        let openAIBase = "http://127.0.0.1:\(port)/v1"

        var env: [String: String] = [
            "ANTHROPIC_BASE_URL": anthropicBase,
            "ANTHROPIC_AUTH_TOKEN": resolvedKey,
            "ANTHROPIC_MODEL": modelID,
            "OPENAI_BASE_URL": openAIBase,
            "OPENAI_API_KEY": resolvedKey,
            "OPENAI_MODEL": modelID,
        ]
        if cli == .claude {
            env["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"] = "1"
            env["CLAUDE_CODE_MAX_CONTEXT_TOKENS"] = String(max(8192, contextTokens))
            env["ANTHROPIC_DEFAULT_SONNET_MODEL"] = modelID
            env["ANTHROPIC_DEFAULT_HAIKU_MODEL"] = modelID
            env["ANTHROPIC_DEFAULT_OPUS_MODEL"] = modelID
        } else {
            env["ANTHROPIC_API_KEY"] = resolvedKey
        }

        let resolvedExec = resolveCLIExecutable(cli, homeDirectory: homeDirectory)
        let cliInvocation = resolvedExec ?? cli.binaryName

        let envExports = env.keys.sorted().map { key in
            "\(key)=\(EngineLaunchCommand.shellQuote(env[key]!))"
        }.joined(separator: " ")

        let extraArgs: String
        switch cli {
        case .claude:
            // Rely on ANTHROPIC_MODEL + ANTHROPIC_DEFAULT_*_MODEL + CLAUDE_CODE_MAX_CONTEXT_TOKENS
            // so Claude Code honors the exact context window without bogus 1M model-flag warnings.
            extraArgs = ""
        case .codex:
            extraArgs = "-m \(EngineLaunchCommand.shellQuote(modelID))"
        case .opencode, .agy, .hermes:
            extraArgs = ""
        }

        let cmdTail = extraArgs.isEmpty
            ? EngineLaunchCommand.shellQuote(cliInvocation)
            : "\(EngineLaunchCommand.shellQuote(cliInvocation)) \(extraArgs)"

        let shellCommand = "cd \(EngineLaunchCommand.shellQuote(workspace.path)) && \(envExports) \(cmdTail)"

        return CLILaunchConfiguration(
            cli: cli,
            workspaceURL: workspace,
            executablePath: resolvedExec,
            environment: env,
            shellCommand: shellCommand
        )
    }

    public static func resolveCLIExecutable(
        _ cli: ExternalCodingCLI,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> String? {
        let fm = FileManager.default
        let home = homeDirectory.path
        for candidate in cli.binaryCandidates {
            let expanded = candidate.hasPrefix("~/") ? home + "/" + candidate.dropFirst(2) : candidate
            if fm.isExecutableFile(atPath: expanded) {
                return expanded
            }
        }
        return nil
    }

    // MARK: - Engine Lifecycle

    /// Starts an engine on its dedicated `managedPort` with the selected model and acceleration options.
    public func startEngine(
        _ descriptor: EngineDescriptor,
        model: LocalModelEntry? = nil,
        options: AccelerationOptions = .balanced
    ) async throws -> EngineStatus {
        let initialStatus = await scanner.scanEngine(descriptor, isManaged: managedProcesses[descriptor.id] != nil)
        guard let binary = initialStatus.resolvedBinaryPath else {
            throw EngineControllerError.binaryNotInstalled(descriptor.id)
        }

        if options.exclusiveGPUSlot {
            await releaseCompetingGPUSlots(except: descriptor.id)
        }

        // If we already manage this engine and a new model/flag set is requested, stop cleanly first.
        if managedProcesses[descriptor.id] != nil {
            try? await stopEngine(descriptor.id)
        }

        let command = try Self.buildStartCommand(
            for: descriptor,
            binaryPath: binary,
            model: model,
            options: options,
            homeDirectory: homeDirectory
        )

        appendLog(EngineLogEntry(
            engineID: descriptor.id,
            stream: .system,
            line: "$ \(command.shellDescription)"
        ))

        if command.isDaemonCommand {
            let result = await runShortCommand(command, engineID: descriptor.id)
            if result != 0 {
                throw EngineControllerError.processLaunchFailed(descriptor.id, "Exited with status \(result)")
            }
        } else {
            try spawnManagedProcess(command, engineID: descriptor.id)
        }

        // Wait for engine HTTP health readiness (up to 120s for 20GB+ local models, 8s otherwise).
        let isLargeModel = (model?.sizeBytes ?? 0) >= 20_000_000_000
        let maxPolls = isLargeModel ? 240 : 16
        for _ in 0..<maxPolls {
            try? await Task.sleep(for: .milliseconds(500))
            if !command.isDaemonCommand, let proc = managedProcesses[descriptor.id], !proc.isRunning {
                break
            }
            let probed = await scanner.scanEngine(descriptor, isManaged: managedProcesses[descriptor.id] != nil)
            if probed.isLive {
                if let model, descriptor.id == .omlx || descriptor.id == .lmstudio || descriptor.id == .ollama {
                    try await loadModel(model, on: descriptor.id, options: options)
                    return await scanner.scanEngine(descriptor, isManaged: managedProcesses[descriptor.id] != nil)
                }
                return probed
            }
        }

        return await scanner.scanEngine(descriptor, isManaged: managedProcesses[descriptor.id] != nil)
    }

    /// Gracefully stops a managed child process (SIGTERM -> 3s drain -> SIGKILL) or invokes engine daemon stop.
    public func stopEngine(_ engineID: EngineID) async throws {
        appendLog(EngineLogEntry(engineID: engineID, stream: .system, line: "Stopping \(EngineDescriptor.descriptor(for: engineID).displayName)…"))

        if let process = managedProcesses.removeValue(forKey: engineID) {
            if process.isRunning {
                process.terminate()
                let deadline = Date().addingTimeInterval(3.0)
                while process.isRunning && Date() < deadline {
                    try? await Task.sleep(for: .milliseconds(100))
                }
                if process.isRunning {
                    kill(process.processIdentifier, SIGKILL)
                }
            }
            appendLog(EngineLogEntry(engineID: engineID, stream: .system, line: "Stopped managed process."))
            return
        }

        // Handle externally started daemons that expose clean CLI stop commands.
        let descriptor = EngineDescriptor.descriptor(for: engineID)
        let status = await scanner.scanEngine(descriptor)
        guard let binary = status.resolvedBinaryPath else { return }

        switch engineID {
        case .omlx:
            _ = await runShortCommand(EngineLaunchCommand(executable: binary, arguments: ["stop"], port: status.effectivePort), engineID: engineID)
        case .lmstudio:
            _ = await runShortCommand(EngineLaunchCommand(executable: binary, arguments: ["server", "stop"], port: status.effectivePort), engineID: engineID)
        case .strata:
            _ = await runShortCommand(EngineLaunchCommand(executable: binary, arguments: ["launch", "--stop"], port: status.effectivePort), engineID: engineID)
        default:
            break
        }
    }

    /// Loads a model onto the target engine, respecting `exclusiveGPUSlot` to prevent UMA thrashing.
    public func loadModel(
        _ model: LocalModelEntry,
        on engineID: EngineID,
        options: AccelerationOptions = .balanced
    ) async throws {
        let descriptor = EngineDescriptor.descriptor(for: engineID)
        if options.exclusiveGPUSlot {
            await releaseCompetingGPUSlots(except: engineID)
        }

        let status = await scanner.scanEngine(descriptor, isManaged: managedProcesses[engineID] != nil)

        switch engineID {
        case .omlx:
            if !status.isLive {
                _ = try await startEngine(descriptor, model: nil, options: options)
            }
            let live = await scanner.scanEngine(descriptor)
            let encoded = Self.encodePathSegment(model.id)
            // Apply acceleration settings via oMLX admin API (best-effort) before loading weights.
            if let settingsURL = URL(string: "http://127.0.0.1:\(live.effectivePort)/admin/api/models/\(encoded)/settings") {
                let settingsPayload = Self.buildOMLXSettingsPayload(options: options, model: model)
                try? await sendJSON(method: "PUT", url: settingsURL, body: settingsPayload, engineID: .omlx)
            }
            let url = URL(string: "http://127.0.0.1:\(live.effectivePort)/v1/models/\(encoded)/load")!
            try await sendJSON(method: "POST", url: url, body: nil, engineID: .omlx)
            appendLog(EngineLogEntry(engineID: .omlx, stream: .system, line: "Loaded model \(model.name) via oMLX API."))

        case .sushi:
            if status.isLive {
                let url = URL(string: "http://127.0.0.1:\(status.effectivePort)/v1/load-model")!
                try await postJSON(url: url, body: ["model": model.path], engineID: .sushi)
                appendLog(EngineLogEntry(engineID: .sushi, stream: .system, line: "Loaded model \(model.name) via Sushi API."))
            } else {
                _ = try await startEngine(descriptor, model: model, options: options)
            }

        case .lmstudio:
            guard let binary = status.resolvedBinaryPath else {
                throw EngineControllerError.binaryNotInstalled(.lmstudio)
            }
            var lmsArgs = ["load", model.id]
            if let ctx = options.explicitContextLengthFlag(for: model) {
                lmsArgs += ["--context-length", String(ctx)]
            }
            let cmd = EngineLaunchCommand(
                executable: binary,
                arguments: lmsArgs,
                port: status.effectivePort
            )
            let rc = await runShortCommand(cmd, engineID: .lmstudio)
            if rc != 0 {
                throw EngineControllerError.processLaunchFailed(.lmstudio, "`lms load` exited with \(rc)")
            }

        case .ollama:
            if !status.isLive {
                _ = try await startEngine(descriptor, model: nil, options: options)
            }
            let live = await scanner.scanEngine(descriptor)
            let url = URL(string: "http://127.0.0.1:\(live.effectivePort)/api/generate")!
            try await postJSON(url: url, body: ["model": model.id, "keep_alive": "30m"], engineID: .ollama)

        default:
            // Single-model managed servers (MLX-Serve, Splash, Qwegn, TensorFold, Rapid-MLX, llama.cpp, DankAttn, Strata)
            _ = try await startEngine(descriptor, model: model, options: options)
        }
    }

    /// Unloads a resident model from an engine (or stops a single-model managed engine).
    public func unloadModel(_ modelID: String, on engineID: EngineID) async throws {
        let descriptor = EngineDescriptor.descriptor(for: engineID)
        let status = await scanner.scanEngine(descriptor, isManaged: managedProcesses[engineID] != nil)
        guard status.isLive else { return }

        switch engineID {
        case .omlx:
            let encoded = Self.encodePathSegment(modelID)
            let url = URL(string: "http://127.0.0.1:\(status.effectivePort)/v1/models/\(encoded)/unload")!
            try await sendJSON(method: "POST", url: url, body: nil, engineID: .omlx)
            // oMLX unloads asynchronously after returning HTTP 200; poll /v1/models/status up to 10s
            // so large models (100+ GB) finish unwiring Metal memory before telemetry refreshes.
            for _ in 0..<40 {
                let refreshed = await scanner.scanEngine(descriptor, isManaged: managedProcesses[.omlx] != nil)
                if !refreshed.loadedModelIDs.contains(modelID) {
                    break
                }
                try? await Task.sleep(for: .milliseconds(250))
            }

        case .ollama:
            let url = URL(string: "http://127.0.0.1:\(status.effectivePort)/api/generate")!
            try await postJSON(url: url, body: ["model": modelID, "keep_alive": 0], engineID: .ollama)

        case .lmstudio:
            if let binary = status.resolvedBinaryPath {
                _ = await runShortCommand(
                    EngineLaunchCommand(executable: binary, arguments: ["unload", modelID], port: status.effectivePort),
                    engineID: .lmstudio
                )
            }

        case .splash:
            let url = URL(string: "http://127.0.0.1:\(status.effectivePort)/v1/memory/release")!
            try await postJSON(url: url, body: [:], engineID: .splash)

        default:
            try await stopEngine(engineID)
        }
        appendLog(EngineLogEntry(engineID: engineID, stream: .system, line: "Unloaded \(modelID)."))
    }

    /// Unloads resident models on competing engines and stops other managed child servers before loading a heavy model.
    public func releaseCompetingGPUSlots(except targetEngineID: EngineID) async {
        // 1. Stop all other MaiaChat-managed child engine processes.
        let others = managedProcesses.keys.filter { $0 != targetEngineID }
        for otherID in others {
            try? await stopEngine(otherID)
        }

        // 2. Unload any resident models from running daemon engines (oMLX, Ollama, LM Studio, Splash).
        let daemonIDs: [EngineID] = [.omlx, .ollama, .lmstudio, .splash].filter { $0 != targetEngineID }
        for daemonID in daemonIDs {
            let status = await scanner.scanEngine(EngineDescriptor.descriptor(for: daemonID))
            guard status.isLive else { continue }
            for loadedModel in status.loadedModelIDs {
                try? await unloadModel(loadedModel, on: daemonID)
            }
        }
    }

    // MARK: - Multi-Model Specialist Roster Warmup & Pool Telemetry

    /// Queries live `oMLX` multi-model residency & RAM footprint, degrading gracefully when `oMLX` is absent.
    public func inspectPoolStatus(omlxPortOverride: Int? = nil) async -> LocalModelPoolStatus {
        await scanner.fetchOMLXPoolStatus(port: omlxPortOverride)
    }

    /// Pre-warms all configured local roles in `SpecialistRosterConfig` without evicting co-resident models
    /// when `roster.exclusiveGPUSlot == false` (the default for high-RAM Apple Silicon Macs).
    /// Degrades gracefully without throwing when `oMLX` or another local engine is not installed/running.
    public func warmRoster(
        _ roster: SpecialistRosterConfig,
        omlxPortOverride: Int? = nil
    ) async -> RosterWarmupReport {
        var pool = await scanner.fetchOMLXPoolStatus(port: omlxPortOverride)
        var results: [RosterSlotWarmResult] = []
        var warmedLocalKeys = Set<String>()

        for (role, slot) in roster.allSlots {
            guard let engineID = slot.localEngineID else {
                results.append(RosterSlotWarmResult(
                    role: role,
                    engineID: nil,
                    modelID: slot.modelID,
                    outcome: .skippedCloud
                ))
                continue
            }

            let trimmedModelID = slot.modelID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedModelID.isEmpty else {
                results.append(RosterSlotWarmResult(
                    role: role,
                    engineID: engineID,
                    modelID: slot.modelID,
                    outcome: .failed("No model ID assigned")
                ))
                continue
            }

            let dedupeKey = "\(engineID.rawValue)::\(trimmedModelID.lowercased())"
            if !warmedLocalKeys.insert(dedupeKey).inserted {
                results.append(RosterSlotWarmResult(
                    role: role,
                    engineID: engineID,
                    modelID: trimmedModelID,
                    outcome: .alreadyLoaded
                ))
                continue
            }

            if engineID == .omlx {
                guard pool.isReachable, let port = pool.port else {
                    results.append(RosterSlotWarmResult(
                        role: role,
                        engineID: .omlx,
                        modelID: trimmedModelID,
                        outcome: .engineUnavailable("oMLX is not running")
                    ))
                    continue
                }

                if pool.loadedModelIDs.contains(where: { $0.caseInsensitiveCompare(trimmedModelID) == .orderedSame }) {
                    results.append(RosterSlotWarmResult(
                        role: role,
                        engineID: .omlx,
                        modelID: trimmedModelID,
                        outcome: .alreadyLoaded
                    ))
                    continue
                }

                if roster.exclusiveGPUSlot {
                    await releaseCompetingGPUSlots(except: .omlx)
                }

                let encoded = Self.encodePathSegment(trimmedModelID)
                guard let loadURL = URL(string: "http://127.0.0.1:\(port)/v1/models/\(encoded)/load") else {
                    results.append(RosterSlotWarmResult(
                        role: role,
                        engineID: .omlx,
                        modelID: trimmedModelID,
                        outcome: .failed("Invalid model ID")
                    ))
                    continue
                }
                do {
                    try await sendJSON(method: "POST", url: loadURL, body: nil, engineID: .omlx)
                    appendLog(EngineLogEntry(
                        engineID: .omlx,
                        stream: .system,
                        line: "Warmed \(role.displayName) model \(trimmedModelID) (co-resident: \(!roster.exclusiveGPUSlot))."
                    ))
                    results.append(RosterSlotWarmResult(
                        role: role,
                        engineID: .omlx,
                        modelID: trimmedModelID,
                        outcome: .loaded
                    ))
                } catch {
                    results.append(RosterSlotWarmResult(
                        role: role,
                        engineID: .omlx,
                        modelID: trimmedModelID,
                        outcome: .failed(error.localizedDescription)
                    ))
                }
            } else {
                let descriptor = EngineDescriptor.descriptor(for: engineID)
                let status = await scanner.scanEngine(descriptor, isManaged: managedProcesses[engineID] != nil)
                guard status.isLive || status.isInstalled else {
                    results.append(RosterSlotWarmResult(
                        role: role,
                        engineID: engineID,
                        modelID: trimmedModelID,
                        outcome: .engineUnavailable("\(descriptor.displayName) is not installed")
                    ))
                    continue
                }
                if status.loadedModelIDs.contains(where: { $0.caseInsensitiveCompare(trimmedModelID) == .orderedSame }) {
                    results.append(RosterSlotWarmResult(
                        role: role,
                        engineID: engineID,
                        modelID: trimmedModelID,
                        outcome: .alreadyLoaded
                    ))
                    continue
                }
                let entry = LocalModelEntry(
                    id: trimmedModelID,
                    name: trimmedModelID,
                    path: trimmedModelID,
                    sizeBytes: 0,
                    format: engineID == .ollama ? .ollama : .mlx,
                    storageLocation: .engineManaged,
                    compatibleEngines: [engineID]
                )
                let opts = AccelerationOptions(exclusiveGPUSlot: roster.exclusiveGPUSlot)
                do {
                    try await loadModel(entry, on: engineID, options: opts)
                    results.append(RosterSlotWarmResult(
                        role: role,
                        engineID: engineID,
                        modelID: trimmedModelID,
                        outcome: .loaded
                    ))
                } catch {
                    results.append(RosterSlotWarmResult(
                        role: role,
                        engineID: engineID,
                        modelID: trimmedModelID,
                        outcome: .failed(error.localizedDescription)
                    ))
                }
            }
        }

        pool = await scanner.fetchOMLXPoolStatus(port: omlxPortOverride)
        return RosterWarmupReport(
            results: results,
            poolStatus: pool,
            exclusiveGPUSlotUsed: roster.exclusiveGPUSlot
        )
    }

    // MARK: - Portable Optional Companion Tool Inspection & 1-Click Installers (~/.maiachat/tools/)

    /// Returns the portable `~/.maiachat/tools/` root directory for the current macOS user.
    public static func toolsRootDirectory(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        homeDirectory.appending(path: ".maiachat/tools", directoryHint: .isDirectory)
    }

    /// Detects whether an optional companion tool (`sculta` or `dexter`) and its runtime prerequisites are installed.
    public static func inspectOptionalTool(
        _ tool: OptionalToolKind,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> OptionalToolInstallStatus {
        let fm = FileManager.default
        let home = homeDirectory.path
        let installDir = toolsRootDirectory(homeDirectory: homeDirectory)
            .appending(path: tool.rawValue, directoryHint: .isDirectory)

        switch tool {
        case .sculta3D:
            let scultaCandidates = [
                installDir.appending(path: "node_modules/.bin/sculta").path,
                installDir.appending(path: "node_modules/sculta-3d/bin/sculta.mjs").path,
                "\(home)/.local/bin/sculta",
                "/opt/homebrew/bin/sculta",
                "/usr/local/bin/sculta",
            ]
            let found = scultaCandidates.first { fm.fileExists(atPath: $0) }
                ?? ScultaToolBridge.detectScultaExecutable(environment: environment)?.path
            let nodeFound = ScultaToolBridge.detectNodeExecutable(environment: environment) != nil
            let installCmd = "mkdir -p \"$HOME/.maiachat/tools/sculta\" && npm install --prefix \"$HOME/.maiachat/tools/sculta\" sculta-3d@0.4.6"
            return OptionalToolInstallStatus(
                tool: .sculta3D,
                isInstalled: found != nil,
                executablePath: found,
                installDirectory: installDir,
                prerequisitesMet: nodeFound,
                prerequisiteNote: nodeFound ? nil : "Requires Node.js (`brew install node`)",
                installCommand: installCmd
            )

        case .dexterComputerUse:
            let dexterCandidates = [
                installDir.appending(path: "server/.venv/bin/dexter-server").path,
                installDir.appending(path: ".venv/bin/dexter-server").path,
                "\(home)/.local/bin/dexter-server",
                "/opt/homebrew/bin/dexter-server",
                "/usr/local/bin/dexter-server",
            ]
            let found = dexterCandidates.first { fm.isExecutableFile(atPath: $0) }
            let uvCandidates = [
                "\(home)/.local/bin/uv",
                "/opt/homebrew/bin/uv",
                "/usr/local/bin/uv",
                "\(home)/.cargo/bin/uv",
            ]
            let uvFound = uvCandidates.contains { fm.isExecutableFile(atPath: $0) }
            let aiModelsPath = LocalEngineScanner.defaultAIModelsDirectory(
                homeDirectory: homeDirectory,
                environment: environment
            ).path
            let installCmd = """
            mkdir -p "$HOME/.maiachat/tools" && \
            if [ ! -d "$HOME/.maiachat/tools/dexter/.git" ]; then git clone --depth 1 https://github.com/Steelman-Labs/dexter.git "$HOME/.maiachat/tools/dexter"; else git -C "$HOME/.maiachat/tools/dexter" pull --ff-only; fi && \
            HF_HOME="${HF_HOME:-\(aiModelsPath)/hf-cache}" uv sync --project "$HOME/.maiachat/tools/dexter/server" --python 3.13
            """
            return OptionalToolInstallStatus(
                tool: .dexterComputerUse,
                isInstalled: found != nil,
                executablePath: found,
                installDirectory: installDir,
                prerequisitesMet: uvFound,
                prerequisiteNote: uvFound ? nil : "Requires `uv` (`curl -LsSf https://astral.sh/uv/install.sh | sh`)",
                installCommand: installCmd
            )

        case .nocaComputerUse:
            let bridge = NOCABridge(installRoot: installDir)
            let controllersPy = bridge.detectControllersPython()
            let agentExe = bridge.detectAgentExecutable()
            let isInstalled = bridge.isRuntimeInstalled
            let foundPath = agentExe?.path ?? controllersPy?.path
            let uvFound = DexterBridge.detectUVExecutable(environment: environment) != nil
            let opensslFound = NOCACertificateAndTokenManager.detectOpenSSLExecutable(environment: environment) != nil
            let prereqNote: String? = {
                if !uvFound {
                    return "Requires `uv` (`curl -LsSf https://astral.sh/uv/install.sh | sh`)"
                }
                if !opensslFound {
                    return "Requires `openssl` (`brew install openssl`)"
                }
                return nil
            }()
            return OptionalToolInstallStatus(
                tool: .nocaComputerUse,
                isInstalled: isInstalled,
                executablePath: foundPath,
                installDirectory: installDir,
                prerequisitesMet: uvFound && opensslFound,
                prerequisiteNote: prereqNote,
                installCommand: NOCABridge.installRuntimeScript()
            )
        }
    }

    /// Runs a 1-click isolated installation of `Sculta 3D` or `Dexter Computer Use` into `~/.maiachat/tools/`.
    public func installOptionalTool(_ tool: OptionalToolKind) -> AsyncStream<String> {
        let status = Self.inspectOptionalTool(tool, homeDirectory: homeDirectory)
        let home = homeDirectory.path
        let aiModelsPath = LocalEngineScanner.defaultAIModelsDirectory(homeDirectory: homeDirectory).path
        let command = status.installCommand

        return AsyncStream { continuation in
            let task = Task.detached(priority: .userInitiated) {
                continuation.yield("Installing \(tool.displayName) into \(status.installDirectory.path)…")
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/bin/zsh")
                process.arguments = ["-lc", command]
                var env = ProcessInfo.processInfo.environment
                env["HOME"] = home
                env["AI_MODELS_DIR"] = aiModelsPath
                env["HF_HOME"] = env["HF_HOME"] ?? "\(aiModelsPath)/hf-cache"
                env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:\(home)/.local/bin:\(home)/.cargo/bin:\(home)/.omlx/bin:" + (env["PATH"] ?? "/usr/bin:/bin")
                process.environment = env

                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = pipe
                process.standardInput = FileHandle.nullDevice

                pipe.fileHandleForReading.readabilityHandler = { handle in
                    let data = handle.availableData
                    guard !data.isEmpty else { return }
                    let text = String(decoding: data, as: UTF8.self)
                    for rawLine in text.components(separatedBy: .newlines) where !rawLine.isEmpty {
                        continuation.yield(LocalEngineScanner.stripANSI(rawLine))
                    }
                }

                do {
                    try process.run()
                    process.waitUntilExit()
                    pipe.fileHandleForReading.readabilityHandler = nil
                    let tail = pipe.fileHandleForReading.readDataToEndOfFile()
                    if !tail.isEmpty {
                        let text = String(decoding: tail, as: UTF8.self)
                        for rawLine in text.components(separatedBy: .newlines) where !rawLine.isEmpty {
                            continuation.yield(LocalEngineScanner.stripANSI(rawLine))
                        }
                    }
                    if process.terminationStatus == 0 {
                        continuation.yield("\(tool.displayName) installed cleanly.")
                    } else {
                        continuation.yield("\(tool.displayName) install exited with status \(process.terminationStatus).")
                    }
                } catch {
                    continuation.yield("Failed to run installer: \(error.localizedDescription)")
                }
                continuation.finish()
            }

            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    /// Runs the engine's `updateCommand`, streaming live stdout/stderr lines and recording them in the ring buffer.
    public func runUpdate(for descriptor: EngineDescriptor) -> AsyncStream<String> {
        streamLifecycleShellCommand(
            descriptor.updateCommand,
            verb: "Updating",
            descriptor: descriptor
        )
    }

    /// Runs 1-click installation for an engine using its `installCommand`, streaming live output lines.
    public func runInstall(for engineID: EngineID) -> AsyncStream<String> {
        runInstall(for: EngineDescriptor.descriptor(for: engineID))
    }

    /// Runs 1-click installation for an engine descriptor, streaming live output lines.
    public func runInstall(for descriptor: EngineDescriptor) -> AsyncStream<String> {
        guard let installCmd = descriptor.installCommand, !installCmd.isEmpty else {
            return AsyncStream { continuation in
                continuation.yield("No automated install command configured for \(descriptor.displayName). Visit \(descriptor.websiteURL.absoluteString).")
                continuation.finish()
            }
        }
        return streamLifecycleShellCommand(
            installCmd,
            verb: "Installing",
            descriptor: descriptor
        )
    }

    private func streamLifecycleShellCommand(
        _ command: String,
        verb: String,
        descriptor: EngineDescriptor
    ) -> AsyncStream<String> {
        let engineID = descriptor.id
        let home = homeDirectory.path

        return AsyncStream { continuation in
            let task = Task.detached(priority: .userInitiated) {
                await self.appendLog(EngineLogEntry(engineID: engineID, stream: .system, line: "\(verb) \(descriptor.displayName): $ \(command)"))
                continuation.yield("$ \(command)")

                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/bin/zsh")
                process.arguments = ["-lc", command]
                var env = ProcessInfo.processInfo.environment
                env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:\(home)/.local/bin:\(home)/.omlx/bin:\(home)/.lmstudio/bin:" + (env["PATH"] ?? "/usr/bin:/bin")
                process.environment = env

                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = pipe
                process.standardInput = FileHandle.nullDevice

                let readQueue = DispatchQueue(label: "com.maiachat.install-pipe-read")
                pipe.fileHandleForReading.readabilityHandler = { handle in
                    let data = handle.availableData
                    guard !data.isEmpty else { return }
                    readQueue.async {
                        let text = String(decoding: data, as: UTF8.self)
                        for rawLine in text.components(separatedBy: .newlines) where !rawLine.isEmpty {
                            let clean = LocalEngineScanner.stripANSI(rawLine)
                            continuation.yield(clean)
                            Task {
                                await self.appendLog(EngineLogEntry(engineID: engineID, stream: .stdout, line: clean))
                            }
                        }
                    }
                }

                do {
                    try process.run()
                    process.waitUntilExit()
                    pipe.fileHandleForReading.readabilityHandler = nil
                    // Drain any in-flight readabilityHandler chunk before reading tail and yielding final status.
                    readQueue.sync {}
                    let tail = pipe.fileHandleForReading.readDataToEndOfFile()
                    if !tail.isEmpty {
                        let text = String(decoding: tail, as: UTF8.self)
                        for rawLine in text.components(separatedBy: .newlines) where !rawLine.isEmpty {
                            let clean = LocalEngineScanner.stripANSI(rawLine)
                            continuation.yield(clean)
                            await self.appendLog(EngineLogEntry(engineID: engineID, stream: .stdout, line: clean))
                        }
                    }
                    let summary = process.terminationStatus == 0
                        ? "\(verb) finished cleanly (exit 0)."
                        : "\(verb) exited with status \(process.terminationStatus)."
                    continuation.yield(summary)
                    await self.appendLog(EngineLogEntry(engineID: engineID, stream: .system, line: summary))
                } catch {
                    let msg = "\(verb) launch error: \(error.localizedDescription)"
                    continuation.yield(msg)
                    await self.appendLog(EngineLogEntry(engineID: engineID, stream: .stderr, line: msg))
                }
                continuation.finish()
            }

            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    // MARK: - 1-Click External CLI Launcher

    /// Launches `claude`, `codex`, `opencode`, `agy`, or `hermes` pre-wired to the active local engine + model.
    @discardableResult
    public func launchExternalCLI(
        _ cli: ExternalCodingCLI,
        workspace: URL,
        engine: EngineStatus,
        modelID: String,
        openInTerminal: Bool = true
    ) async throws -> CLILaunchConfiguration {
        let config = Self.buildExternalCLIConfiguration(
            cli,
            workspace: workspace,
            engine: engine,
            modelID: modelID,
            homeDirectory: homeDirectory
        )

        guard openInTerminal else {
            return config
        }

        // Escape double quotes and backslashes for AppleScript string literal.
        let escaped = config.shellCommand
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let script = """
        tell application "Terminal"
            activate
            do script "\(escaped)"
        end tell
        """

        let exitCode = await runShortCommand(
            EngineLaunchCommand(executable: "/usr/bin/osascript", arguments: ["-e", script], port: engine.effectivePort),
            engineID: engine.descriptor.id
        )
        if exitCode != 0 {
            throw EngineControllerError.terminalLaunchFailed("osascript exited with \(exitCode)")
        }
        return config
    }

    // MARK: - Logs & Lifecycle Inspection

    public func logs(for engineID: EngineID) -> [EngineLogEntry] {
        logBuffers[engineID] ?? []
    }

    public func clearLogs(for engineID: EngineID) {
        logBuffers[engineID] = []
    }

    /// Streams live log entries for one engine (or all engines when `engineID == nil`).
    public func logStream(for engineID: EngineID? = nil) -> AsyncStream<EngineLogEntry> {
        let subID = UUID()
        return AsyncStream { continuation in
            if let engineID, let existing = logBuffers[engineID] {
                for entry in existing {
                    continuation.yield(entry)
                }
            }
            logSubscribers[subID] = (engineID, continuation)
            continuation.onTermination = { _ in
                Task { await self.removeSubscriber(subID) }
            }
        }
    }

    public func managedEngineIDs() -> Set<EngineID> {
        Set(managedProcesses.filter { $0.value.isRunning }.keys)
    }

    public func stopAllManagedEngines() async {
        for engineID in Array(managedProcesses.keys) {
            try? await stopEngine(engineID)
        }
    }

    // MARK: - Internals

    private func removeSubscriber(_ id: UUID) {
        logSubscribers.removeValue(forKey: id)
    }

    private func appendLog(_ entry: EngineLogEntry) {
        var list = logBuffers[entry.engineID] ?? []
        list.append(entry)
        if list.count > Self.maxLogLinesPerEngine {
            list.removeFirst(list.count - Self.maxLogLinesPerEngine)
        }
        logBuffers[entry.engineID] = list

        for (_, (filter, continuation)) in logSubscribers {
            if filter == nil || filter == entry.engineID {
                continuation.yield(entry)
            }
        }
    }

    private func spawnManagedProcess(_ command: EngineLaunchCommand, engineID: EngineID) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: command.executable)
        process.arguments = command.arguments

        var env = ProcessInfo.processInfo.environment
        let home = homeDirectory.path
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:\(home)/.local/bin:\(home)/.omlx/bin:\(home)/.lmstudio/bin:" + (env["PATH"] ?? "/usr/bin:/bin")
        for (k, v) in command.environment {
            env[k] = v
        }
        process.environment = env

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        process.standardInput = FileHandle.nullDevice

        outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let self else { return }
            let text = String(decoding: data, as: UTF8.self)
            Task {
                for line in text.components(separatedBy: .newlines) where !line.isEmpty {
                    await self.appendLog(EngineLogEntry(engineID: engineID, stream: .stdout, line: LocalEngineScanner.stripANSI(line)))
                }
            }
        }
        errPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let self else { return }
            let text = String(decoding: data, as: UTF8.self)
            Task {
                for line in text.components(separatedBy: .newlines) where !line.isEmpty {
                    await self.appendLog(EngineLogEntry(engineID: engineID, stream: .stderr, line: LocalEngineScanner.stripANSI(line)))
                }
            }
        }

        process.terminationHandler = { [weak self] proc in
            outPipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil
            let status = proc.terminationStatus
            Task {
                await self?.handleManagedExit(engineID: engineID, status: status)
            }
        }

        do {
            try process.run()
            managedProcesses[engineID] = process
        } catch {
            outPipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil
            throw EngineControllerError.processLaunchFailed(engineID, error.localizedDescription)
        }
    }

    private func handleManagedExit(engineID: EngineID, status: Int32) {
        managedProcesses.removeValue(forKey: engineID)
        appendLog(EngineLogEntry(engineID: engineID, stream: .system, line: "Process exited (status \(status))."))
    }

    private func runShortCommand(_ command: EngineLaunchCommand, engineID: EngineID) async -> Int32 {
        let home = homeDirectory.path
        let result: (Int32, String) = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: command.executable)
                process.arguments = command.arguments
                var env = ProcessInfo.processInfo.environment
                env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:\(home)/.local/bin:\(home)/.omlx/bin:\(home)/.lmstudio/bin:" + (env["PATH"] ?? "/usr/bin:/bin")
                for (k, v) in command.environment { env[k] = v }
                process.environment = env

                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = pipe
                process.standardInput = FileHandle.nullDevice

                do {
                    try process.run()
                    let data = pipe.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    continuation.resume(returning: (process.terminationStatus, String(decoding: data, as: UTF8.self)))
                } catch {
                    continuation.resume(returning: (-1, error.localizedDescription))
                }
            }
        }
        for line in result.1.components(separatedBy: .newlines) where !line.isEmpty {
            appendLog(EngineLogEntry(engineID: engineID, stream: .stdout, line: LocalEngineScanner.stripANSI(line)))
        }
        return result.0
    }

    /// Encodes a model ID for use as a single URL path segment (escaping `/` as `%2F`).
    public static func encodePathSegment(_ raw: String) -> String {
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))
        return raw.addingPercentEncoding(withAllowedCharacters: allowed) ?? raw
    }

    /// Returns true if a model is known to carry an MTP head (preventing Sushi startup error on non-MTP models).
    public static func modelSupportsMTP(_ model: LocalModelEntry?) -> Bool {
        guard let model else { return false }
        let lower = model.name.lowercased()
        let markers = ["mtp", "qwen4", "qwen3.8", "mimo", "step-5", "deepseek", "inkling"]
        return markers.contains(where: { lower.contains($0) })
    }

    /// Maps `AccelerationOptions` onto oMLX's `PUT /admin/api/models/{model_id}/settings` schema.
    /// When `options.contextLength == 0` (Max available), passes `model.contextLength` if discovered
    /// from `config.json`, or omits `max_context_window` so oMLX uses the model's full native context.
    public static func buildOMLXSettingsPayload(
        options: AccelerationOptions,
        model: LocalModelEntry? = nil
    ) -> [String: Any] {
        let useDFlash = options.dflash2 && (options.draftModelPath?.isEmpty == false)
        var payload: [String: Any] = [
            "dflash_enabled": useDFlash,
            "mtp_enabled": options.mtp && !useDFlash,
            "loopcd_enabled": options.loopedT2,
            "qwen35_ane_prefill_enabled": options.anePrefill,
        ]
        if let ctx = options.explicitContextLengthFlag(for: model) {
            payload["max_context_window"] = ctx
        }
        if useDFlash, let draft = options.draftModelPath {
            payload["dflash_draft_model"] = draft
        }
        switch options.kvQuant {
        case .turboQuant:
            payload["turboquant_kv_enabled"] = true
        case .q4:
            payload["turboquant_kv_enabled"] = true
            payload["turboquant_kv_bits"] = 4
        case .q8:
            payload["turboquant_kv_enabled"] = true
            payload["turboquant_kv_bits"] = 8
        case .auto, .fp16:
            payload["turboquant_kv_enabled"] = false
        }
        return payload
    }

    private func postJSON(url: URL, body: [String: Any], engineID: EngineID) async throws {
        try await sendJSON(method: "POST", url: url, body: body, engineID: engineID)
    }

    private func sendJSON(method: String, url: URL, body: [String: Any]?, engineID: EngineID) async throws {
        var req = URLRequest(url: url)
        req.httpMethod = method
        for (k, v) in LocalEngineScanner.authHeaders(for: engineID, homeDirectory: homeDirectory) {
            req.setValue(v, forHTTPHeaderField: k)
        }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw EngineControllerError.httpError(engineID, 0, "Invalid response")
        }
        guard (200..<300).contains(http.statusCode) else {
            let text = String(decoding: data, as: UTF8.self)
            throw EngineControllerError.httpError(engineID, http.statusCode, text.isEmpty ? "Request failed" : text)
        }
    }
}

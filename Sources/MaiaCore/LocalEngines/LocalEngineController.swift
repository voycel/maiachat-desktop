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
    case unloadFailed(EngineID, String)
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
        case .unloadFailed(let id, let reason):
            return "Failed to eject \(EngineDescriptor.descriptor(for: id).displayName): \(reason)"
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
            let isAgnesPLE = lowerName.contains("agnes")
            if let ctx = options.explicitContextLengthFlag(for: model) {
                args += ["-c", String(ctx)]
            } else if isAgnesPLE {
                args += ["-c", "131072"]
            } else if isHybridMLA {
                args += ["-c", "65536"]
            }
            let explicitPLE = options.pleShardPath?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let ple = (explicitPLE?.isEmpty == false ? explicitPLE : nil) ?? Self.findMatchingPLEPath(for: model.path) {
                args += ["--ple", ple, "-ot", "per_layer_token_embd.weight=CPU"]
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

    /// Strictly returns an already-loaded chat-capable model ID, NEVER falling back to unloaded on-disk
    /// `availableModelIDs`. Background automation (Archon triage, compaction, watchdogs) must use this so
    /// an idle multi-model daemon like oMLX never cold-loads a huge unloaded model unexpectedly.
    public static func loadedChatModelID(for status: EngineStatus) -> String? {
        status.loadedModelIDs.first(where: LocalModelEntry.isChatCapableModelID)
    }

    /// Returns live local engines that currently have a chat-capable model resident in memory, ordered by
    /// lightest known resident memory footprint first so background triage reuses an already-warm model
    /// without ever triggering an unsolicited cold load.
    public static func preferredLoadedLocalRoutes(from engines: [EngineStatus]) -> [(engine: EngineStatus, modelID: String)] {
        let candidates: [(engine: EngineStatus, modelID: String, bytes: Int64)] = engines.compactMap { engine in
            guard engine.isLive, let modelID = loadedChatModelID(for: engine) else { return nil }
            let mem = engine.loadedMemoryBytes(for: modelID) ?? Int64.max
            return (engine, modelID, mem)
        }
        return candidates
            .sorted { lhs, rhs in
                if lhs.bytes != rhs.bytes { return lhs.bytes < rhs.bytes }
                return false
            }
            .map { ($0.engine, $0.modelID) }
    }

    /// Strictly prefers an already-loaded chat-capable model over unloaded available models,
    /// skipping embedding, reranker, audio, and draft models.
    public static func preferredChatModelID(for status: EngineStatus) -> String? {
        if let loaded = loadedChatModelID(for: status) {
            return loaded
        }
        if let available = status.availableModelIDs.first(where: LocalModelEntry.isChatCapableModelID) {
            return available
        }
        return nil
    }

    /// Verified process executable/command tokens allowed when stopping an externally launched
    /// single-model server on its detected listening port.
    public static func expectedProcessNames(for engineID: EngineID) -> [String] {
        switch engineID {
        case .llamaCpp: return ["llama-server"]
        case .mlxServe: return ["mlx-serve", "mlx_lm"]
        case .splash: return ["splash"]
        case .rapidMlx: return ["vllm-mlx", "rapid-mlx", "vllm_mlx"]
        case .tensorfold: return ["tensorfold", "tensorfold-native"]
        case .qwegn: return ["qwg"]
        case .sushi: return ["sushi"]
        case .dankattn: return ["dankattn"]
        case .unsloth: return ["unsloth"]
        case .magnitude: return ["magnitude"]
        case .omlx, .ollama, .lmstudio, .strata: return []
        }
    }

    /// Checks whether a process's command/arguments match an expected external engine binary token.
    public static func processMatchesEngine(comm: String, args: String, engineID: EngineID) -> Bool {
        let expected = expectedProcessNames(for: engineID)
        guard !expected.isEmpty else { return false }
        let baseComm = URL(fileURLWithPath: comm.trimmingCharacters(in: .whitespacesAndNewlines))
            .lastPathComponent
            .lowercased()
        let lowerArgs = args.lowercased()
        return expected.contains { token in
            baseComm == token || baseComm.hasPrefix(token) || lowerArgs.contains(token)
        }
    }

    private static func findListeningExternalPIDs(port: Int, engineID: EngineID) -> [pid_t] {
        let expected = expectedProcessNames(for: engineID)
        guard !expected.isEmpty, port > 0 else { return [] }

        let lsof = Process()
        lsof.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        lsof.arguments = ["-nP", "-iTCP:\(port)", "-sTCP:LISTEN", "-t"]
        let pipe = Pipe()
        lsof.standardOutput = pipe
        lsof.standardError = FileHandle.nullDevice
        guard (try? lsof.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        lsof.waitUntilExit()

        let selfPID = getpid()
        let rawPIDs = String(decoding: data, as: UTF8.self)
            .split(whereSeparator: \.isNewline)
            .compactMap { pid_t($0.trimmingCharacters(in: .whitespaces)) }
            .filter { $0 > 1 && $0 != selfPID }

        var matched: [pid_t] = []
        for pid in rawPIDs {
            let comm = queryProcessField(pid: pid, format: "comm=")
            let args = queryProcessField(pid: pid, format: "args=")
            if processMatchesEngine(comm: comm, args: args, engineID: engineID) {
                matched.append(pid)
            }
        }
        return matched
    }

    private static func queryProcessField(pid: pid_t, format: String) -> String {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/ps")
        proc.arguments = ["-p", String(pid), "-o", format]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        guard (try? proc.run()) != nil else { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func terminatePIDsGracefully(_ pids: [pid_t]) async {
        for pid in pids {
            _ = kill(pid, SIGTERM)
        }
        let deadline = Date().addingTimeInterval(3.0)
        while Date() < deadline {
            let stillAlive = pids.filter { kill($0, 0) == 0 }
            if stillAlive.isEmpty { return }
            try? await Task.sleep(for: .milliseconds(100))
        }
        for pid in pids where kill(pid, 0) == 0 {
            _ = kill(pid, SIGKILL)
        }
        try? await Task.sleep(for: .milliseconds(150))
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

        // Handle externally started daemons that expose clean CLI stop commands,
        // or externally launched single-model servers verified by listening port + binary name.
        let descriptor = EngineDescriptor.descriptor(for: engineID)
        let status = await scanner.scanEngine(descriptor)

        switch engineID {
        case .omlx:
            guard let binary = status.resolvedBinaryPath else { return }
            _ = await runShortCommand(EngineLaunchCommand(executable: binary, arguments: ["stop"], port: status.effectivePort), engineID: engineID)
        case .lmstudio:
            guard let binary = status.resolvedBinaryPath else { return }
            _ = await runShortCommand(EngineLaunchCommand(executable: binary, arguments: ["server", "stop"], port: status.effectivePort), engineID: engineID)
        case .strata:
            guard let binary = status.resolvedBinaryPath else { return }
            _ = await runShortCommand(EngineLaunchCommand(executable: binary, arguments: ["launch", "--stop"], port: status.effectivePort), engineID: engineID)
        default:
            let externalPIDs = Self.findListeningExternalPIDs(port: status.effectivePort, engineID: engineID)
            guard !externalPIDs.isEmpty else { return }
            await Self.terminatePIDsGracefully(externalPIDs)
            let pidList = externalPIDs.map(String.init).joined(separator: ", ")
            appendLog(EngineLogEntry(
                engineID: engineID,
                stream: .system,
                line: "Stopped external \(descriptor.displayName) process (PID \(pidList)) on :\(status.effectivePort)."
            ))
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
            let started = try await startEngine(descriptor, model: model, options: options)
            if !started.isLive {
                let recentTail = logs(for: engineID).suffix(3).map(\.line).joined(separator: " | ")
                let reason = recentTail.isEmpty
                    ? "Server did not become healthy on :\(started.effectivePort)."
                    : recentTail
                throw EngineControllerError.processLaunchFailed(engineID, reason)
            }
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
            // oMLX unloads asynchronously after returning HTTP 200; poll /v1/models/status up to 15s
            // so large models (100+ GB) finish unwiring Metal memory before telemetry refreshes.
            for _ in 0..<60 {
                let refreshed = await scanner.scanEngine(descriptor, isManaged: managedProcesses[.omlx] != nil)
                if !refreshed.loadedModelIDs.contains(modelID) && !refreshed.loadingModelIDs.contains(modelID) {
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
            var stillLive = true
            for _ in 0..<12 {
                let refreshed = await scanner.scanEngine(descriptor, isManaged: managedProcesses[engineID] != nil)
                if !refreshed.isLive {
                    stillLive = false
                    break
                }
                try? await Task.sleep(for: .milliseconds(250))
            }
            if stillLive {
                throw EngineControllerError.unloadFailed(
                    engineID,
                    "The external \(descriptor.displayName) server on :\(status.effectivePort) is still running and could not be stopped automatically."
                )
            }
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

        // 2. Unload any resident or mid-load models from running daemon engines (oMLX, Ollama, LM Studio, Splash).
        let daemonIDs: [EngineID] = [.omlx, .ollama, .lmstudio, .splash].filter { $0 != targetEngineID }
        for daemonID in daemonIDs {
            let status = await scanner.scanEngine(EngineDescriptor.descriptor(for: daemonID))
            guard status.isLive else { continue }
            var seen = Set<String>()
            for activeModel in status.loadedModelIDs + status.loadingModelIDs where seen.insert(activeModel).inserted {
                try? await unloadModel(activeModel, on: daemonID)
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

    /// Asset selected from a GitHub Release payload for native macOS engine updates.
    public struct GitHubReleaseAsset: Equatable, Sendable {
        public let name: String
        public let downloadURL: URL
        public let sha256URL: URL?

        public init(name: String, downloadURL: URL, sha256URL: URL? = nil) {
            self.name = name
            self.downloadURL = downloadURL
            self.sha256URL = sha256URL
        }
    }

    /// Selects the best macOS `.dmg` asset from a GitHub release asset array for the host macOS version.
    /// On macOS 26+ prefers `macos26`/`macos27` DMGs; on macOS 15 prefers `macos15`/`sequoia` DMGs.
    public static func selectGitHubDMGAsset(
        from assets: [[String: Any]],
        macOSMajorVersion: Int
    ) -> GitHubReleaseAsset? {
        let dmgAssets: [(name: String, lower: String, url: URL)] = assets.compactMap { asset in
            guard let name = asset["name"] as? String,
                  let rawURL = asset["browser_download_url"] as? String,
                  let url = URL(string: rawURL),
                  name.lowercased().hasSuffix(".dmg") else {
                return nil
            }
            return (name, name.lowercased(), url)
        }
        guard !dmgAssets.isEmpty else { return nil }

        let picked: (name: String, lower: String, url: URL)
        if macOSMajorVersion >= 26 {
            picked = dmgAssets.first(where: { $0.lower.contains("macos26") || $0.lower.contains("macos27") || $0.lower.contains("tahoe") })
                ?? dmgAssets.first(where: { $0.lower.contains("macos15") || $0.lower.contains("sequoia") })
                ?? dmgAssets[0]
        } else {
            picked = dmgAssets.first(where: { $0.lower.contains("macos15") || $0.lower.contains("sequoia") })
                ?? dmgAssets.first(where: { !$0.lower.contains("macos26") && !$0.lower.contains("macos27") })
                ?? dmgAssets[0]
        }
        return GitHubReleaseAsset(name: picked.name, downloadURL: picked.url)
    }

    /// Selects the macOS binary `.tar.gz` asset (and companion `.sha256` if published) for TensorFold releases.
    public static func selectTensorFoldArchiveAsset(
        from assets: [[String: Any]],
        isARM64: Bool = true
    ) -> GitHubReleaseAsset? {
        let archToken = isARM64 ? "arm64" : "x86_64"
        let tarballs: [(name: String, lower: String, url: URL)] = assets.compactMap { asset in
            guard let name = asset["name"] as? String,
                  let rawURL = asset["browser_download_url"] as? String,
                  let url = URL(string: rawURL),
                  name.lowercased().hasSuffix(".tar.gz") else {
                return nil
            }
            return (name, name.lowercased(), url)
        }
        let macMatches = tarballs.filter {
            ($0.lower.contains("macos") || $0.lower.contains("darwin"))
                && $0.lower.contains(archToken)
                && !$0.lower.contains("-engine-")
        }
        guard let picked = macMatches.first(where: { !$0.lower.contains("myelin") }) ?? macMatches.first else {
            return nil
        }
        let shaName = picked.name + ".sha256"
        let shaURL: URL? = assets.first(where: { ($0["name"] as? String) == shaName })
            .flatMap { $0["browser_download_url"] as? String }
            .flatMap(URL.init(string:))
        return GitHubReleaseAsset(name: picked.name, downloadURL: picked.url, sha256URL: shaURL)
    }

    /// Returns true when a shell command only opens a browser URL or GUI app instead of installing an update.
    public static func isBrowserOnlyCommand(_ command: String) -> Bool {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("open http://")
            || trimmed.hasPrefix("open https://")
            || trimmed.hasPrefix("open -a ")
    }

    /// Runs the engine's updater (using native automated GitHub/app updaters for oMLX, TensorFold, and Ollama,
    /// and shell commands for CLI/Homebrew engines), streaming live progress lines.
    public func runUpdate(for descriptor: EngineDescriptor) -> AsyncStream<String> {
        let canonical = EngineDescriptor.descriptor(for: descriptor.id)
        if descriptor.updateCommand == canonical.updateCommand {
            switch descriptor.id {
            case .omlx:
                return runOMLXGitHubDMGUpdate(descriptor: descriptor)
            case .tensorfold:
                return runTensorFoldGitHubTarballUpdate(descriptor: descriptor)
            case .ollama:
                return runOllamaUpdate(descriptor: descriptor)
            default:
                break
            }
        }
        return streamLifecycleShellCommand(
            descriptor.updateCommand,
            verb: "Updating",
            descriptor: descriptor
        )
    }

    private func runOMLXGitHubDMGUpdate(descriptor: EngineDescriptor) -> AsyncStream<String> {
        let engineID = descriptor.id
        let home = homeDirectory

        return AsyncStream { continuation in
            let task = Task.detached(priority: .userInitiated) {
                func emit(_ line: String, stream: EngineLogEntry.StreamKind = .stdout) async {
                    continuation.yield(line)
                    await self.appendLog(EngineLogEntry(engineID: engineID, stream: stream, line: line))
                }

                await emit("Checking latest jundot/omlx release on GitHub…", stream: .system)

                do {
                    guard let apiURL = URL(string: "https://api.github.com/repos/jundot/omlx/releases?per_page=10") else {
                        throw EngineControllerError.processLaunchFailed(engineID, "Invalid GitHub releases URL")
                    }
                    var req = URLRequest(url: apiURL)
                    req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                    req.setValue("MaiaChat-macOS", forHTTPHeaderField: "User-Agent")
                    req.timeoutInterval = 20

                    let (data, response) = try await URLSession.shared.data(for: req)
                    guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                          let releases = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
                        throw EngineControllerError.processLaunchFailed(engineID, "Could not query GitHub releases for jundot/omlx")
                    }

                    let macMajor = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
                    var chosenTag: String?
                    var chosenAsset: GitHubReleaseAsset?
                    for rel in releases {
                        if (rel["draft"] as? Bool) == true { continue }
                        guard let assets = rel["assets"] as? [[String: Any]],
                              let asset = Self.selectGitHubDMGAsset(from: assets, macOSMajorVersion: macMajor) else {
                            continue
                        }
                        chosenTag = (rel["tag_name"] as? String) ?? (rel["name"] as? String) ?? "latest"
                        chosenAsset = asset
                        break
                    }

                    guard let asset = chosenAsset, let tag = chosenTag else {
                        throw EngineControllerError.processLaunchFailed(engineID, "No macOS .dmg asset found in jundot/omlx releases")
                    }

                    await emit("Found oMLX \(tag) — downloading \(asset.name) (macOS \(macMajor))…")

                    let workDir = FileManager.default.temporaryDirectory
                        .appending(path: "maia-omlx-update-\(UUID().uuidString)", directoryHint: .isDirectory)
                    try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
                    defer { try? FileManager.default.removeItem(at: workDir) }

                    let dmgURL = workDir.appending(path: asset.name)
                    let dlExit = Self.runSyncProcess(
                        executable: "/usr/bin/curl",
                        arguments: ["-fSL", "--retry", "2", "-o", dmgURL.path, asset.downloadURL.absoluteString]
                    )
                    guard dlExit.code == 0, FileManager.default.fileExists(atPath: dmgURL.path) else {
                        throw EngineControllerError.processLaunchFailed(engineID, "Download failed (\(dlExit.stderr.trimmingCharacters(in: .whitespacesAndNewlines)))")
                    }
                    let dmgBytes = (try? dmgURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                    await emit(String(format: "Downloaded %.1f MB — mounting disk image…", Double(dmgBytes) / 1_048_576.0))

                    let attach = Self.runSyncProcess(
                        executable: "/usr/bin/hdiutil",
                        arguments: ["attach", "-nobrowse", "-readonly", "-plist", dmgURL.path]
                    )
                    guard attach.code == 0,
                          let mountPoint = Self.parseHdiutilMountPoint(from: attach.stdout) else {
                        throw EngineControllerError.processLaunchFailed(engineID, "Could not mount \(asset.name): \(attach.stderr)")
                    }
                    defer {
                        _ = Self.runSyncProcess(executable: "/usr/bin/hdiutil", arguments: ["detach", mountPoint, "-force"])
                    }

                    let mountURL = URL(fileURLWithPath: mountPoint, isDirectory: true)
                    let mountedItems = (try? FileManager.default.contentsOfDirectory(at: mountURL, includingPropertiesForKeys: nil)) ?? []
                    guard let sourceApp = mountedItems.first(where: { $0.lastPathComponent.lowercased() == "omlx.app" })
                        ?? mountedItems.first(where: { $0.pathExtension.lowercased() == "app" }) else {
                        throw EngineControllerError.processLaunchFailed(engineID, "No oMLX.app bundle found inside \(asset.name)")
                    }

                    let wasRunningApp = Self.isProcessRunning(exactName: "oMLX")
                    let wasRunningServer = Self.isProcessRunning(exactName: "omlx-server")
                    if wasRunningApp || wasRunningServer {
                        await emit("Stopping running oMLX before replacing app bundle…")
                        try? await self.stopEngine(.omlx)
                        if wasRunningApp {
                            _ = Self.runSyncProcess(
                                executable: "/usr/bin/osascript",
                                arguments: ["-e", #"tell application "oMLX" to quit"#]
                            )
                        }
                        for _ in 0..<20 {
                            if !Self.isProcessRunning(exactName: "oMLX") && !Self.isProcessRunning(exactName: "omlx-server") {
                                break
                            }
                            try? await Task.sleep(for: .milliseconds(250))
                        }
                        if Self.isProcessRunning(exactName: "omlx-server") {
                            _ = Self.runSyncProcess(executable: "/usr/bin/pkill", arguments: ["-TERM", "-x", "omlx-server"])
                            try? await Task.sleep(for: .milliseconds(500))
                        }
                        if Self.isProcessRunning(exactName: "oMLX") {
                            _ = Self.runSyncProcess(executable: "/usr/bin/pkill", arguments: ["-TERM", "-x", "oMLX"])
                            try? await Task.sleep(for: .milliseconds(500))
                        }
                    }

                    let targetAppsDir = FileManager.default.isWritableFile(atPath: "/Applications")
                        ? URL(fileURLWithPath: "/Applications", isDirectory: true)
                        : home.appending(path: "Applications", directoryHint: .isDirectory)
                    try FileManager.default.createDirectory(at: targetAppsDir, withIntermediateDirectories: true)

                    let targetApp = targetAppsDir.appending(path: "oMLX.app", directoryHint: .isDirectory)
                    let stagingApp = targetAppsDir.appending(path: ".oMLX.app.staging-\(UUID().uuidString)", directoryHint: .isDirectory)
                    let backupApp = targetAppsDir.appending(path: ".oMLX.app.backup-\(UUID().uuidString)", directoryHint: .isDirectory)
                    defer { try? FileManager.default.removeItem(at: stagingApp) }

                    await emit("Installing \(sourceApp.lastPathComponent) into \(targetAppsDir.path)…")
                    let copyRes = Self.runSyncProcess(
                        executable: "/usr/bin/ditto",
                        arguments: [sourceApp.path, stagingApp.path]
                    )
                    guard copyRes.code == 0 else {
                        throw EngineControllerError.processLaunchFailed(engineID, "Failed to copy oMLX.app: \(copyRes.stderr)")
                    }

                    let fm = FileManager.default
                    let hadExisting = fm.fileExists(atPath: targetApp.path)
                    do {
                        if hadExisting {
                            try fm.moveItem(at: targetApp, to: backupApp)
                        }
                        try fm.moveItem(at: stagingApp, to: targetApp)
                        if hadExisting {
                            try? fm.removeItem(at: backupApp)
                        }
                    } catch {
                        if hadExisting && !fm.fileExists(atPath: targetApp.path) && fm.fileExists(atPath: backupApp.path) {
                            try? fm.moveItem(at: backupApp, to: targetApp)
                        }
                        throw EngineControllerError.processLaunchFailed(engineID, "Failed to replace \(targetApp.path): \(error.localizedDescription)")
                    }

                    let plistURL = targetApp.appending(path: "Contents/Info.plist")
                    let installedVer: String = {
                        if let data = try? Data(contentsOf: plistURL),
                           let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                           let short = plist["CFBundleShortVersionString"] as? String {
                            return short
                        }
                        return tag
                    }()
                    await emit("Verified /Applications/oMLX.app version \(installedVer).")

                    if wasRunningApp || wasRunningServer {
                        await emit("Relaunching oMLX…")
                        _ = Self.runSyncProcess(executable: "/usr/bin/open", arguments: ["-g", "-a", targetApp.path])
                        try? await Task.sleep(for: .seconds(2))
                    }

                    await emit("Updating finished cleanly (exit 0) — oMLX is now at \(installedVer).", stream: .system)
                } catch {
                    await emit("Update failed: \(error.localizedDescription)", stream: .stderr)
                }
                continuation.finish()
            }

            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    private func runTensorFoldGitHubTarballUpdate(descriptor: EngineDescriptor) -> AsyncStream<String> {
        let engineID = descriptor.id
        let home = homeDirectory

        return AsyncStream { continuation in
            let task = Task.detached(priority: .userInitiated) {
                func emit(_ line: String, stream: EngineLogEntry.StreamKind = .stdout) async {
                    continuation.yield(line)
                    await self.appendLog(EngineLogEntry(engineID: engineID, stream: stream, line: line))
                }

                await emit("Checking latest ashhart/TensorFold release on GitHub…", stream: .system)

                do {
                    guard let apiURL = URL(string: "https://api.github.com/repos/ashhart/TensorFold/releases/latest") else {
                        throw EngineControllerError.processLaunchFailed(engineID, "Invalid TensorFold releases URL")
                    }
                    var req = URLRequest(url: apiURL)
                    req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                    req.setValue("MaiaChat-macOS", forHTTPHeaderField: "User-Agent")
                    req.timeoutInterval = 20

                    let (data, response) = try await URLSession.shared.data(for: req)
                    guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                          let rel = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                          let assets = rel["assets"] as? [[String: Any]] else {
                        throw EngineControllerError.processLaunchFailed(engineID, "Could not query GitHub releases for ashhart/TensorFold")
                    }

                    let tag = (rel["tag_name"] as? String) ?? "latest"
                    let cleanVer = LocalEngineScanner.parseVersion(from: tag) ?? tag
                    #if arch(arm64)
                    let isARM64 = true
                    #else
                    let isARM64 = false
                    #endif
                    guard let asset = Self.selectTensorFoldArchiveAsset(from: assets, isARM64: isARM64) else {
                        throw EngineControllerError.processLaunchFailed(engineID, "No macOS archive found in TensorFold \(tag)")
                    }

                    await emit("Found TensorFold \(tag) — downloading \(asset.name)…")

                    let workDir = FileManager.default.temporaryDirectory
                        .appending(path: "maia-tensorfold-update-\(UUID().uuidString)", directoryHint: .isDirectory)
                    try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
                    defer { try? FileManager.default.removeItem(at: workDir) }

                    let tgzURL = workDir.appending(path: asset.name)
                    let dl = Self.runSyncProcess(
                        executable: "/usr/bin/curl",
                        arguments: ["-fSL", "--retry", "2", "-o", tgzURL.path, asset.downloadURL.absoluteString]
                    )
                    guard dl.code == 0 else {
                        throw EngineControllerError.processLaunchFailed(engineID, "Download failed: \(dl.stderr)")
                    }

                    if let shaURL = asset.sha256URL {
                        let shaFile = workDir.appending(path: asset.name + ".sha256")
                        let dlSha = Self.runSyncProcess(
                            executable: "/usr/bin/curl",
                            arguments: ["-fSL", "-o", shaFile.path, shaURL.absoluteString]
                        )
                        if dlSha.code == 0,
                           let expectedRaw = try? String(contentsOf: shaFile, encoding: .utf8),
                           let expectedHash = expectedRaw.split(whereSeparator: \.isWhitespace).first.map(String.init)?.lowercased() {
                            let actualOut = Self.runSyncProcess(executable: "/usr/bin/shasum", arguments: ["-a", "256", tgzURL.path])
                            let actualHash = actualOut.stdout.split(whereSeparator: \.isWhitespace).first.map(String.init)?.lowercased()
                            guard actualHash == expectedHash else {
                                throw EngineControllerError.processLaunchFailed(engineID, "SHA-256 mismatch for \(asset.name)")
                            }
                            await emit("SHA-256 verified (\(expectedHash.prefix(12))…).")
                        }
                    }

                    let extractDir = workDir.appending(path: "extracted", directoryHint: .isDirectory)
                    try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)
                    let untar = Self.runSyncProcess(
                        executable: "/usr/bin/tar",
                        arguments: ["-xzf", tgzURL.path, "-C", extractDir.path]
                    )
                    guard untar.code == 0 else {
                        throw EngineControllerError.processLaunchFailed(engineID, "Extraction failed: \(untar.stderr)")
                    }

                    let fm = FileManager.default
                    let extractedChildren = (try? fm.contentsOfDirectory(at: extractDir, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
                    let sourceRoot = extractedChildren.first(where: {
                        (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                    }) ?? extractDir

                    let optDir = home.appending(path: ".local/opt", directoryHint: .isDirectory)
                    let binDir = home.appending(path: ".local/bin", directoryHint: .isDirectory)
                    try fm.createDirectory(at: optDir, withIntermediateDirectories: true)
                    try fm.createDirectory(at: binDir, withIntermediateDirectories: true)

                    let destRoot = optDir.appending(path: "tensorfold-\(cleanVer)", directoryHint: .isDirectory)
                    if fm.fileExists(atPath: destRoot.path) {
                        try fm.removeItem(at: destRoot)
                    }
                    let cp = Self.runSyncProcess(executable: "/usr/bin/ditto", arguments: [sourceRoot.path, destRoot.path])
                    guard cp.code == 0 else {
                        throw EngineControllerError.processLaunchFailed(engineID, "Could not install into \(destRoot.path): \(cp.stderr)")
                    }

                    let candidateBinaries = [
                        destRoot.appending(path: "bin/tensorfold-native"),
                        destRoot.appending(path: "bin/tensorfold"),
                        destRoot.appending(path: "tensorfold-native"),
                        destRoot.appending(path: "tensorfold"),
                    ]
                    guard let binary = candidateBinaries.first(where: { fm.isExecutableFile(atPath: $0.path) }) else {
                        throw EngineControllerError.processLaunchFailed(engineID, "No executable tensorfold binary found inside archive")
                    }

                    let symlinkURL = binDir.appending(path: "tensorfold")
                    if fm.fileExists(atPath: symlinkURL.path) || (try? fm.attributesOfItem(atPath: symlinkURL.path)) != nil {
                        try? fm.removeItem(at: symlinkURL)
                    }
                    try fm.createSymbolicLink(at: symlinkURL, withDestinationURL: binary)

                    let verCheck = Self.runSyncProcess(executable: symlinkURL.path, arguments: ["--version"])
                    let verText = verCheck.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
                    await emit("Installed \(symlinkURL.path) -> \(binary.path)")
                    if !verText.isEmpty {
                        await emit("Verified: \(verText)")
                    }
                    await emit("Updating finished cleanly (exit 0).", stream: .system)
                } catch {
                    await emit("Update failed: \(error.localizedDescription)", stream: .stderr)
                }
                continuation.finish()
            }

            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    private func runOllamaUpdate(descriptor: EngineDescriptor) -> AsyncStream<String> {
        let brewPath = FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/brew")
            ? "/opt/homebrew/bin/brew"
            : "/usr/local/bin/brew"
        if FileManager.default.isExecutableFile(atPath: brewPath) {
            let caskCheck = Self.runSyncProcess(executable: brewPath, arguments: ["list", "--cask", "ollama"])
            if caskCheck.code == 0 {
                return streamLifecycleShellCommand("brew upgrade --cask ollama", verb: "Updating", descriptor: descriptor)
            }
            let formulaCheck = Self.runSyncProcess(executable: brewPath, arguments: ["list", "--formula", "ollama"])
            if formulaCheck.code == 0 {
                return streamLifecycleShellCommand("brew upgrade ollama", verb: "Updating", descriptor: descriptor)
            }
        }

        let engineID = descriptor.id
        let home = homeDirectory
        return AsyncStream { continuation in
            let task = Task.detached(priority: .userInitiated) {
                func emit(_ line: String, stream: EngineLogEntry.StreamKind = .stdout) async {
                    continuation.yield(line)
                    await self.appendLog(EngineLogEntry(engineID: engineID, stream: stream, line: line))
                }
                do {
                    await emit("Downloading latest Ollama for macOS…", stream: .system)
                    let workDir = FileManager.default.temporaryDirectory
                        .appending(path: "maia-ollama-update-\(UUID().uuidString)", directoryHint: .isDirectory)
                    try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
                    defer { try? FileManager.default.removeItem(at: workDir) }

                    let zipURL = workDir.appending(path: "Ollama-darwin.zip")
                    let dl = Self.runSyncProcess(
                        executable: "/usr/bin/curl",
                        arguments: ["-fSL", "--retry", "2", "-o", zipURL.path, "https://ollama.com/download/Ollama-darwin.zip"]
                    )
                    guard dl.code == 0 else {
                        throw EngineControllerError.processLaunchFailed(engineID, "Download failed: \(dl.stderr)")
                    }
                    let unpackDir = workDir.appending(path: "unpacked", directoryHint: .isDirectory)
                    try FileManager.default.createDirectory(at: unpackDir, withIntermediateDirectories: true)
                    let unzip = Self.runSyncProcess(executable: "/usr/bin/ditto", arguments: ["-x", "-k", zipURL.path, unpackDir.path])
                    guard unzip.code == 0 else {
                        throw EngineControllerError.processLaunchFailed(engineID, "Unzip failed: \(unzip.stderr)")
                    }
                    let sourceApp = unpackDir.appending(path: "Ollama.app", directoryHint: .isDirectory)
                    guard FileManager.default.fileExists(atPath: sourceApp.path) else {
                        throw EngineControllerError.processLaunchFailed(engineID, "Ollama.app not found in downloaded archive")
                    }

                    let wasRunning = Self.isProcessRunning(exactName: "Ollama") || Self.isProcessRunning(exactName: "ollama")
                    if wasRunning {
                        await emit("Stopping running Ollama before replacing app bundle…")
                        _ = Self.runSyncProcess(executable: "/usr/bin/osascript", arguments: ["-e", #"tell application "Ollama" to quit"#])
                        try? await Task.sleep(for: .seconds(1))
                    }

                    let targetAppsDir = FileManager.default.isWritableFile(atPath: "/Applications")
                        ? URL(fileURLWithPath: "/Applications", isDirectory: true)
                        : home.appending(path: "Applications", directoryHint: .isDirectory)
                    let targetApp = targetAppsDir.appending(path: "Ollama.app", directoryHint: .isDirectory)
                    let stagingApp = targetAppsDir.appending(path: ".Ollama.app.staging-\(UUID().uuidString)", directoryHint: .isDirectory)
                    let backupApp = targetAppsDir.appending(path: ".Ollama.app.backup-\(UUID().uuidString)", directoryHint: .isDirectory)
                    defer { try? FileManager.default.removeItem(at: stagingApp) }

                    let cp = Self.runSyncProcess(executable: "/usr/bin/ditto", arguments: [sourceApp.path, stagingApp.path])
                    guard cp.code == 0 else {
                        throw EngineControllerError.processLaunchFailed(engineID, "Failed to copy Ollama.app: \(cp.stderr)")
                    }
                    let fm = FileManager.default
                    let hadExisting = fm.fileExists(atPath: targetApp.path)
                    do {
                        if hadExisting { try fm.moveItem(at: targetApp, to: backupApp) }
                        try fm.moveItem(at: stagingApp, to: targetApp)
                        if hadExisting { try? fm.removeItem(at: backupApp) }
                    } catch {
                        if hadExisting && !fm.fileExists(atPath: targetApp.path) && fm.fileExists(atPath: backupApp.path) {
                            try? fm.moveItem(at: backupApp, to: targetApp)
                        }
                        throw error
                    }
                    if wasRunning {
                        await emit("Relaunching Ollama…")
                        _ = Self.runSyncProcess(executable: "/usr/bin/open", arguments: ["-g", "-a", targetApp.path])
                    }
                    await emit("Updating finished cleanly (exit 0).", stream: .system)
                } catch {
                    await emit("Update failed: \(error.localizedDescription)", stream: .stderr)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func runSyncProcess(executable: String, arguments: [String]) -> (code: Int32, stdout: String, stderr: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = arguments
        p.standardInput = FileHandle.nullDevice
        let outPipe = Pipe()
        let errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe
        do {
            try p.run()
            let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return (
                p.terminationStatus,
                String(decoding: outData, as: UTF8.self),
                String(decoding: errData, as: UTF8.self)
            )
        } catch {
            return (-1, "", error.localizedDescription)
        }
    }

    private static func isProcessRunning(exactName: String) -> Bool {
        runSyncProcess(executable: "/usr/bin/pgrep", arguments: ["-x", exactName]).code == 0
    }

    private static func parseHdiutilMountPoint(from plistXML: String) -> String? {
        guard let data = plistXML.data(using: .utf8),
              let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let entities = root["system-entities"] as? [[String: Any]] else {
            return nil
        }
        for entity in entities {
            if let mp = entity["mount-point"] as? String, !mp.isEmpty {
                return mp
            }
        }
        return nil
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
        let isBrowserOnly = Self.isBrowserOnlyCommand(command)

        return AsyncStream { continuation in
            let task = Task.detached(priority: .userInitiated) {
                await self.appendLog(EngineLogEntry(engineID: engineID, stream: .system, line: "\(verb) \(descriptor.displayName): $ \(command)"))
                continuation.yield("$ \(command)")

                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/bin/zsh")
                process.arguments = ["-lc", command]
                var env = ProcessInfo.processInfo.environment
                let extraPaths = [
                    "/opt/homebrew/bin",
                    "/usr/local/bin",
                    "\(home)/.local/bin",
                    "\(home)/.omlx/bin",
                    "\(home)/.lmstudio/bin",
                    "\(home)/.magnitude/cli/current",
                    "\(home)/.unsloth/studio/unsloth_studio/bin",
                    "\(home)/.local/share/strata/terminal/current/bin",
                ].joined(separator: ":")
                env["PATH"] = extraPaths + ":" + (env["PATH"] ?? "/usr/bin:/bin")
                if command.contains("brew ") {
                    env.removeValue(forKey: "HOMEBREW_NO_AUTO_UPDATE")
                }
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
                    let summary: String
                    if process.terminationStatus != 0 {
                        summary = "\(verb) exited with status \(process.terminationStatus)."
                    } else if isBrowserOnly {
                        summary = "Opened external release page — complete installation manually, then click Rescan."
                    } else {
                        summary = "\(verb) finished cleanly (exit 0)."
                    }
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

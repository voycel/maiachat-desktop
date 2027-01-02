import Foundation
import os

/// Snapshot produced by `LocalEngineScanner.scanAll()`.
public struct LocalScanResult: Sendable {
    public let engines: [EngineStatus]
    public let models: [LocalModelEntry]
    public let memory: MacMemorySnapshot
    public let scannedAt: Date

    public init(
        engines: [EngineStatus],
        models: [LocalModelEntry],
        memory: MacMemorySnapshot,
        scannedAt: Date = Date()
    ) {
        self.engines = engines
        self.models = models
        self.memory = memory
        self.scannedAt = scannedAt
    }
}

/// Per-model residency & memory footprint reported by a multi-model engine (such as `oMLX /v1/models/status`).
public struct ResidentModelMemoryInfo: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let loaded: Bool
    public let pinned: Bool
    public let actualSizeBytes: Int64?
    public let estimatedSizeBytes: Int64?
    public let engineType: String?
    public let contextLength: Int?

    public init(
        id: String,
        loaded: Bool,
        pinned: Bool = false,
        actualSizeBytes: Int64? = nil,
        estimatedSizeBytes: Int64? = nil,
        engineType: String? = nil,
        contextLength: Int? = nil
    ) {
        self.id = id
        self.loaded = loaded
        self.pinned = pinned
        self.actualSizeBytes = actualSizeBytes
        self.estimatedSizeBytes = estimatedSizeBytes
        self.engineType = engineType
        self.contextLength = contextLength
    }

    public var effectiveSizeBytes: Int64 {
        actualSizeBytes ?? estimatedSizeBytes ?? 0
    }

    public var effectiveSizeGB: Double {
        Double(effectiveSizeBytes) / 1_073_741_824.0
    }
}

/// Live multi-model pool residency & unified-memory telemetry snapshot (e.g. `oMLX` `/v1/models/status`).
public struct LocalModelPoolStatus: Codable, Hashable, Sendable {
    public let engineID: EngineID
    public let isReachable: Bool
    public let port: Int?
    public let loadedCount: Int
    public let totalModelCount: Int
    public let memoryUsedBytes: Int64
    public let memoryCeilingBytes: Int64?
    public let models: [ResidentModelMemoryInfo]

    public init(
        engineID: EngineID,
        isReachable: Bool,
        port: Int? = nil,
        loadedCount: Int = 0,
        totalModelCount: Int = 0,
        memoryUsedBytes: Int64 = 0,
        memoryCeilingBytes: Int64? = nil,
        models: [ResidentModelMemoryInfo] = []
    ) {
        self.engineID = engineID
        self.isReachable = isReachable
        self.port = port
        self.loadedCount = loadedCount
        self.totalModelCount = totalModelCount
        self.memoryUsedBytes = memoryUsedBytes
        self.memoryCeilingBytes = memoryCeilingBytes
        self.models = models
    }

    public var memoryUsedGB: Double {
        Double(memoryUsedBytes) / 1_073_741_824.0
    }

    public var memoryCeilingGB: Double? {
        memoryCeilingBytes.map { Double($0) / 1_073_741_824.0 }
    }

    public var loadedModelIDs: [String] {
        models.filter(\.loaded).map(\.id)
    }

    public var formattedMemorySummary: String {
        guard isReachable else { return "Engine offline" }
        let usedStr = String(format: "%.1f GB", memoryUsedGB)
        if let ceiling = memoryCeilingGB, ceiling > 0 {
            return String(format: "%d loaded · %@ / %.0f GB", loadedCount, usedStr, ceiling)
        }
        return "\(loadedCount) loaded · \(usedStr)"
    }

    public static func unavailable(engineID: EngineID = .omlx) -> LocalModelPoolStatus {
        LocalModelPoolStatus(engineID: engineID, isReachable: false)
    }
}

/// Concurrent async scanner for all 14 Apple Silicon local engines, their live ports/models/metrics,
/// and unified local model storage (`~/AI-Models/` + optional external volumes).
public actor LocalEngineScanner {
    private let session: URLSession
    private let homeDirectory: URL
    private let aiModelsDirectory: URL
    private let externalModelsDirectory: URL

    /// Resolves the default `AI-Models` root from `AI_MODELS_DIR` or `~/AI-Models`.
    public static func defaultAIModelsDirectory(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL {
        if let raw = environment["AI_MODELS_DIR"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty {
            let expanded = raw.hasPrefix("~/")
                ? homeDirectory.path + "/" + raw.dropFirst(2)
                : raw
            return URL(fileURLWithPath: expanded, isDirectory: true)
        }
        return homeDirectory.appending(path: "AI-Models", directoryHint: .isDirectory)
    }

    /// Resolves an optional external models directory from `MAIACHAT_EXTERNAL_MODELS_DIR`,
    /// falling back to a portable `~/AI-Models/external` path so brand-new Macs have zero machine-specific paths.
    public static func defaultExternalModelsDirectory(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL {
        if let raw = environment["MAIACHAT_EXTERNAL_MODELS_DIR"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty {
            let expanded = raw.hasPrefix("~/")
                ? homeDirectory.path + "/" + raw.dropFirst(2)
                : raw
            return URL(fileURLWithPath: expanded, isDirectory: true)
        }
        return defaultAIModelsDirectory(homeDirectory: homeDirectory, environment: environment)
            .appending(path: "external", directoryHint: .isDirectory)
    }

    public init(
        session: URLSession? = nil,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        aiModelsDirectory: URL? = nil,
        externalModelsDirectory: URL? = nil
    ) {
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 1.5
            config.timeoutIntervalForResource = 2.5
            config.httpShouldSetCookies = false
            config.urlCache = nil
            self.session = URLSession(configuration: config)
        }
        self.homeDirectory = homeDirectory
        self.aiModelsDirectory = aiModelsDirectory ?? Self.defaultAIModelsDirectory(homeDirectory: homeDirectory)
        self.externalModelsDirectory = externalModelsDirectory ?? Self.defaultExternalModelsDirectory(homeDirectory: homeDirectory)
    }

    // MARK: - Public API

    /// Concurrently scans all 14 engines, live ports, memory telemetry, and local model directories.
    /// Defaults `includeExternalVolumes: false` so startup never triggers a blocking macOS Removable Volumes TCC prompt.
    public func scanAll(
        managedEngineIDs: Set<EngineID> = [],
        includeExternalVolumes: Bool = false
    ) async -> LocalScanResult {
        let runningProcesses = await Self.captureRunningProcessLines()
        let engines = await scanEngines(managedEngineIDs: managedEngineIDs, runningProcesses: runningProcesses)
        let models = await scanModels(liveEngines: engines, includeExternalVolumes: includeExternalVolumes)
        let memory = MacMemoryTelemetry.sample()
        return LocalScanResult(engines: engines, models: models, memory: memory, scannedAt: Date())
    }

    /// Scans all 14 registered engines concurrently.
    public func scanEngines(managedEngineIDs: Set<EngineID> = []) async -> [EngineStatus] {
        let runningProcesses = await Self.captureRunningProcessLines()
        return await scanEngines(managedEngineIDs: managedEngineIDs, runningProcesses: runningProcesses)
    }

    /// Lightweight live HTTP refresh of engine runtime status & loaded-model memory without
    /// spawning `--version` CLI subprocesses or touching disk/external volumes.
    public func refreshLiveEngines(
        existing: [EngineStatus],
        managedEngineIDs: Set<EngineID> = []
    ) async -> [EngineStatus] {
        let runningProcesses = await Self.captureRunningProcessLines()
        return await withTaskGroup(of: (Int, EngineStatus).self) { group in
            for (idx, current) in existing.enumerated() {
                let managed = managedEngineIDs.contains(current.id)
                group.addTask {
                    let refreshed = await self.probeEngine(
                        current.descriptor,
                        isManaged: managed,
                        runningProcesses: runningProcesses,
                        cachedInstalled: current.isInstalled,
                        cachedBinaryPath: current.resolvedBinaryPath,
                        cachedVersion: current.installedVersion
                    )
                    return (idx, refreshed)
                }
            }
            var ordered = Array<EngineStatus?>(repeating: nil, count: existing.count)
            for await (idx, status) in group {
                ordered[idx] = status
            }
            return ordered.compactMap { $0 }
        }
    }

    /// Scans a single engine descriptor for installation, version, and live HTTP status.
    public func scanEngine(
        _ descriptor: EngineDescriptor,
        isManaged: Bool = false
    ) async -> EngineStatus {
        let runningProcesses = await Self.captureRunningProcessLines()
        return await probeEngine(descriptor, isManaged: isManaged, runningProcesses: runningProcesses)
    }

    /// Scans `~/AI-Models/` (and optionally an external models directory when `includeExternalVolumes == true`),
    /// deduplicating symlinks and merging live API state.
    public func scanModels(
        liveEngines: [EngineStatus] = [],
        includeExternalVolumes: Bool = false
    ) async -> [LocalModelEntry] {
        let aiDir = aiModelsDirectory
        let extDir = externalModelsDirectory
        let diskModels = await Task.detached(priority: .utility) {
            Self.discoverDiskModels(
                aiModelsDirectory: aiDir,
                externalModelsDirectory: extDir,
                includeExternalVolumes: includeExternalVolumes
            )
        }.value
        return Self.mergeModels(diskModels: diskModels, liveEngines: liveEngines)
    }

    /// Returns auth headers for engines that require local tokens (e.g. oMLX `~/.omlx/settings.json`).
    public func authHeaders(for engineID: EngineID) -> [String: String] {
        Self.authHeaders(for: engineID, homeDirectory: homeDirectory)
    }

    /// Queries live `oMLX` multi-model residency & RAM usage from `/v1/models/status` (and `/api/status` fallback).
    /// Degrades gracefully with `isReachable == false` (never throws) on Macs without `oMLX` installed or running.
    public func fetchOMLXPoolStatus(port overridePort: Int? = nil) async -> LocalModelPoolStatus {
        let headers = Self.authHeaders(for: .omlx, homeDirectory: homeDirectory)
        let descriptor = EngineDescriptor.descriptor(for: .omlx)
        let omlxAuth = Self.readOMLXAuthInfo(homeDirectory: homeDirectory)

        var portsToTry: [Int] = []
        if let overridePort {
            portsToTry.append(overridePort)
        } else {
            if let configured = omlxAuth?.configuredPort {
                portsToTry.append(configured)
            }
            if !portsToTry.contains(descriptor.managedPort) {
                portsToTry.append(descriptor.managedPort)
            }
            if !portsToTry.contains(descriptor.defaultPort) {
                portsToTry.append(descriptor.defaultPort)
            }
        }

        for port in portsToTry {
            guard let statusURL = URL(string: "http://127.0.0.1:\(port)/v1/models/status"),
                  let (statusCode, contentType, modelsData) = await httpGet(url: statusURL, headers: headers),
                  (200..<300).contains(statusCode),
                  !contentType.lowercased().contains("text/html") else {
                continue
            }
            var fallbackData: Data?
            if let apiStatusURL = URL(string: "http://127.0.0.1:\(port)/api/status"),
               let (apiCode, apiCT, data) = await httpGet(url: apiStatusURL, headers: headers),
               (200..<300).contains(apiCode),
               !apiCT.lowercased().contains("text/html") {
                fallbackData = data
            }
            return Self.parseOMLXModelsStatus(modelsData, fallbackStatusData: fallbackData, port: port)
        }

        return .unavailable(engineID: .omlx)
    }

    /// Pure parser for `oMLX` `/v1/models/status` (plus optional `/api/status`) JSON payloads.
    public static func parseOMLXModelsStatus(
        _ data: Data,
        fallbackStatusData: Data? = nil,
        port: Int? = nil
    ) -> LocalModelPoolStatus {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return .unavailable(engineID: .omlx)
        }
        let fallback = fallbackStatusData.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
        let rawItems = (root["models"] as? [[String: Any]]) ?? (root["data"] as? [[String: Any]]) ?? []

        var parsedModels: [ResidentModelMemoryInfo] = []
        parsedModels.reserveCapacity(rawItems.count)

        for item in rawItems {
            guard let id = item["id"] as? String, !id.isEmpty else { continue }
            let loaded = (item["loaded"] as? Bool) ?? false
            let pinned = (item["pinned"] as? Bool) ?? false
            let actual = int64Value(item["actual_size"])
                ?? int64Value(item["memory_bytes"])
                ?? int64Value(item["resident_bytes"])
            let estimated = int64Value(item["estimated_size"])
                ?? int64Value(item["size_bytes"])
            let engineType = item["engine_type"] as? String
            let ctx = extractLoadedContextLength(from: item)
            parsedModels.append(ResidentModelMemoryInfo(
                id: id,
                loaded: loaded,
                pinned: pinned,
                actualSizeBytes: actual,
                estimatedSizeBytes: estimated,
                engineType: engineType,
                contextLength: ctx
            ))
        }

        let loadedFromItems = parsedModels.filter(\.loaded)
        let loadedCount = (root["loaded_count"] as? Int) ?? loadedFromItems.count
        let totalCount = (root["model_count"] as? Int) ?? parsedModels.count

        let memGuard = root["memory_guard"] as? [String: Any]
        let enginePool = root["engine_pool"] as? [String: Any]

        let sumLoadedBytes = loadedFromItems.reduce(Int64(0)) { $0 + $1.effectiveSizeBytes }
        let reportedUsed = int64Value(root["current_model_memory"])
            ?? int64Value(root["model_memory_used"])
            ?? int64Value(enginePool?["current_model_memory"])
            ?? int64Value(memGuard?["current_model_memory"])
            ?? int64Value(fallback?["model_memory_used"])
            ?? int64Value(fallback?["current_model_memory"])
            ?? sumLoadedBytes

        let reportedCeiling = int64Value(root["final_ceiling"])
            ?? int64Value(root["model_memory_max"])
            ?? int64Value(memGuard?["final_ceiling"])
            ?? int64Value(enginePool?["final_ceiling"])
            ?? int64Value(fallback?["model_memory_max"])
            ?? int64Value(fallback?["final_ceiling"])

        return LocalModelPoolStatus(
            engineID: .omlx,
            isReachable: true,
            port: port,
            loadedCount: loadedCount,
            totalModelCount: totalCount,
            memoryUsedBytes: max(0, reportedUsed),
            memoryCeilingBytes: reportedCeiling,
            models: parsedModels
        )
    }

    private static func int64Value(_ raw: Any?) -> Int64? {
        if let i = raw as? Int64 { return i }
        if let i = raw as? Int { return Int64(i) }
        if let n = raw as? NSNumber { return n.int64Value }
        return nil
    }

    // MARK: - Static Helpers (Auth, Version Parsing, Model Discovery)

    public static func authHeaders(
        for engineID: EngineID,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [String: String] {
        switch engineID {
        case .omlx:
            guard let info = readOMLXAuthInfo(homeDirectory: homeDirectory),
                  let key = info.apiKey, !key.isEmpty else {
                return [:]
            }
            return [
                "Authorization": "Bearer \(key)",
                "x-api-key": key,
            ]
        case .unsloth:
            guard let token = readUnslothAuthToken(homeDirectory: homeDirectory), !token.isEmpty else {
                return [:]
            }
            return [
                "Authorization": "Bearer \(token)",
                "x-api-key": token,
            ]
        default:
            return [:]
        }
    }

    public struct OMLXAuthInfo: Hashable, Sendable {
        public let apiKey: String?
        public let requiresAuth: Bool
        public let configuredPort: Int?
    }

    /// Reads `~/.omlx/settings.json` so MaiaChat authenticates cleanly against local oMLX without 401s.
    public static func readOMLXAuthInfo(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> OMLXAuthInfo? {
        let settingsURL = homeDirectory.appending(path: ".omlx/settings.json")
        guard let data = try? Data(contentsOf: settingsURL),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return nil
        }
        let auth = json["auth"] as? [String: Any]
        let apiKey = (auth?["api_key"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let skip = (auth?["skip_api_key_verification"] as? Bool) ?? false
        let allowUnauth = (auth?["allow_unauthenticated_inference"] as? Bool) ?? false
        let server = json["server"] as? [String: Any]
        let port = server?["port"] as? Int
        return OMLXAuthInfo(
            apiKey: apiKey?.isEmpty == true ? nil : apiKey,
            requiresAuth: !(skip || allowUnauth),
            configuredPort: port
        )
    }

    public static func readOMLXAPIKey(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> String? {
        readOMLXAuthInfo(homeDirectory: homeDirectory)?.apiKey
    }

    public static func readUnslothAuthToken(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> String? {
        let candidates = [
            homeDirectory.appending(path: ".unsloth/studio/auth/token.json"),
            homeDirectory.appending(path: ".unsloth/studio/auth.json"),
            homeDirectory.appending(path: ".unsloth/studio/settings.json"),
        ]
        for url in candidates {
            guard let data = try? Data(contentsOf: url),
                  let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                continue
            }
            for key in ["api_key", "token", "access_token", "auth_token"] {
                if let value = obj[key] as? String, !value.isEmpty {
                    return value
                }
            }
        }
        return nil
    }

    /// Extracts a clean semantic/calver version string from arbitrary CLI `--version` output (ANSI-safe).
    public static func parseVersion(from rawOutput: String) -> String? {
        let stripped = stripANSI(rawOutput)
        // Match calver (2026.12.06.1, 2026.12.4) or semver (0.8.6rc1, 0.8.10.dev2, 0.4.30-beta+1, 1.7.7) with optional leading 'v'.
        let pattern = #"(?i)\bv?(\d{1,4}\.\d+(?:\.\d+){0,2}(?:\.?(?:rc|a|b|alpha|beta|dev|pre)\d+|-[0-9A-Za-z.\-]+)?(?:\+[0-9A-Za-z.\-]+)?)\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        for line in stripped.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let range = NSRange(trimmed.startIndex..., in: trimmed)
            if let match = regex.firstMatch(in: trimmed, range: range),
               match.numberOfRanges > 1,
               let capture = Range(match.range(at: 1), in: trimmed) {
                return String(trimmed[capture])
            }
        }
        return nil
    }

    /// Strips ANSI escape sequences from terminal output.
    public static func stripANSI(_ text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"\u{001B}\[[0-9;]*[A-Za-z]"#) else {
            return text
        }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: "")
    }

    /// Infers quantization tag (e.g. `oQ4e`, `Q4_K_M`, `BF16`, `4bpw`, `MXFP4`) from a model name or filename.
    public static func detectQuantization(from name: String) -> String? {
        let patterns = [
            #"(?i)\b(oQ\d+[a-z]?)\b"#,
            #"(?i)\b(Q\d+_[0-9A-Z_]+)\b"#,
            #"(?i)\b(IQ\d+_[0-9A-Z_]+)\b"#,
            #"(?i)\b(\d+(?:\.\d+)?bpw)\b"#,
            #"(?i)\b(NVFP4|MXFP4|EXL3|EXLR8|BF16|FP16|FP8|F16|INT4|INT8|Q4|Q8)\b"#,
            #"(?i)\b(\d+bit)\b"#,
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(name.startIndex..., in: name)
            if let match = regex.firstMatch(in: name, range: range),
               match.numberOfRanges > 1,
               let r = Range(match.range(at: 1), in: name) {
                return String(name[r])
            }
        }
        return nil
    }

    /// Returns engines capable of serving a given model format.
    public static func compatibleEngines(for format: LocalModelFormat, name: String = "") -> [EngineID] {
        let lower = name.lowercased()
        switch format {
        case .mlx:
            var list: [EngineID] = [.omlx, .mlxServe, .splash, .sushi, .rapidMlx, .tensorfold, .qwegn, .lmstudio]
            if lower.contains("mlx-256gb") || lower.contains("mlx-serve") || lower.contains("deepseek-v4") {
                list = [.mlxServe, .omlx, .splash, .sushi, .rapidMlx, .tensorfold, .qwegn, .lmstudio]
            } else if lower.contains("inkling") || lower.contains("loop") {
                list = [.splash, .sushi, .omlx, .mlxServe, .qwegn, .rapidMlx]
            }
            return list
        case .gguf:
            // Raw .gguf files on disk cannot be loaded directly by Ollama (which requires imported
            // Ollama registry tags via `/api/tags`) or mlx-serve (MLX safetensors only).
            return [.llamaCpp, .strata, .lmstudio, .unsloth, .tensorfold, .magnitude]
        case .stq:
            return [.sushi]
        case .dankattn:
            return [.dankattn]
        case .hf:
            return [.splash, .mlxServe, .tensorfold, .omlx, .rapidMlx, .unsloth]
        case .ollama:
            return [.ollama]
        case .unknown:
            return [.omlx, .llamaCpp]
        }
    }

    // MARK: - Internal Engine Probing

    private func scanEngines(managedEngineIDs: Set<EngineID>, runningProcesses: [String]) async -> [EngineStatus] {
        let descriptors = EngineDescriptor.all
        return await withTaskGroup(of: (Int, EngineStatus).self) { group in
            for (idx, descriptor) in descriptors.enumerated() {
                let managed = managedEngineIDs.contains(descriptor.id)
                group.addTask {
                    let status = await self.probeEngine(descriptor, isManaged: managed, runningProcesses: runningProcesses)
                    return (idx, status)
                }
            }
            var ordered = Array<EngineStatus?>(repeating: nil, count: descriptors.count)
            for await (idx, status) in group {
                ordered[idx] = status
            }
            return ordered.compactMap { $0 }
        }
    }

    private func probeEngine(
        _ descriptor: EngineDescriptor,
        isManaged: Bool,
        runningProcesses: [String],
        cachedInstalled: Bool? = nil,
        cachedBinaryPath: String? = nil,
        cachedVersion: String? = nil
    ) async -> EngineStatus {
        let fm = FileManager.default
        let resolvedBinary: String?
        let isInstalled: Bool
        if let cachedInstalled {
            resolvedBinary = cachedBinaryPath
            isInstalled = cachedInstalled
        } else {
            resolvedBinary = resolveBinaryPath(for: descriptor, fileManager: fm)
            let appInstalled = descriptor.appBundlePath.map { fm.fileExists(atPath: $0) } ?? false
            isInstalled = resolvedBinary != nil || appInstalled
        }

        let headers = Self.authHeaders(for: descriptor.id, homeDirectory: homeDirectory)
        let omlxAuth = descriptor.id == .omlx ? Self.readOMLXAuthInfo(homeDirectory: homeDirectory) : nil
        let requiresAuthDefault = omlxAuth?.requiresAuth ?? false
        let hasAuthToken = !headers.isEmpty

        // Ports to probe (prefer managedPort first, then defaultPort if distinct).
        var portsToProbe: [Int] = [descriptor.managedPort]
        if let configuredPort = omlxAuth?.configuredPort, !portsToProbe.contains(configuredPort) {
            portsToProbe.insert(configuredPort, at: 0)
        }
        if !portsToProbe.contains(descriptor.defaultPort) {
            portsToProbe.append(descriptor.defaultPort)
        }

        // Probe live HTTP endpoints first so live API versions (e.g. oMLX /api/status, Magnitude /health) are available.
        var probeResult: LiveProbeResult?
        for port in portsToProbe {
            let isSharedDefault = (port == descriptor.defaultPort) && Self.isSharedDefaultPort(port, for: descriptor.id)
            if let hit = await probePort(
                port,
                descriptor: descriptor,
                headers: headers,
                isSharedDefaultPort: isSharedDefault,
                runningProcesses: runningProcesses
            ) {
                probeResult = hit
                break
            }
        }

        // Resolve local version (cached -> app bundle Info.plist -> live probe version -> binary `--version`).
        var version = cachedVersion ?? readAppBundleVersion(appBundlePath: descriptor.appBundlePath)
        if version == nil {
            version = probeResult?.reportedVersion
        }
        if version == nil && cachedInstalled == nil, let binary = resolvedBinary {
            version = await Self.probeBinaryVersion(binary: binary, arguments: descriptor.versionArguments)
        }

        let state: EngineRuntimeState
        if probeResult != nil {
            state = .running
        } else if isInstalled {
            state = .idle
        } else {
            state = .notInstalled
        }

        return EngineStatus(
            descriptor: descriptor,
            isInstalled: isInstalled || (probeResult != nil),
            resolvedBinaryPath: resolvedBinary,
            installedVersion: version,
            state: state,
            activePort: probeResult?.port,
            isManagedProcess: isManaged,
            requiresAuth: (probeResult?.requiresAuth == true) || requiresAuthDefault,
            hasResolvedAuthToken: hasAuthToken,
            loadedModelIDs: probeResult?.loadedModels ?? [],
            loadingModelIDs: probeResult?.loadingModels ?? [],
            loadedModelMemoryBytes: probeResult?.loadedModelMemoryBytes ?? [:],
            availableModelIDs: probeResult?.availableModels ?? [],
            modelContextLengths: probeResult?.modelContextLengths ?? [:],
            metrics: probeResult?.metrics,
            lastError: probeResult?.errorNote
        )
    }

    private func resolveBinaryPath(for descriptor: EngineDescriptor, fileManager: FileManager) -> String? {
        for path in descriptor.resolvedBinaryCandidates(homeDirectory: homeDirectory) {
            if fileManager.isExecutableFile(atPath: path) {
                return path
            }
        }
        // Magnitude stores versioned CLIs in ~/.magnitude/cli/<semver>/magnitude.
        if descriptor.id == .magnitude {
            let cliRoot = homeDirectory.appending(path: ".magnitude/cli", directoryHint: .isDirectory)
            if let entries = try? fileManager.contentsOfDirectory(at: cliRoot, includingPropertiesForKeys: nil) {
                let candidates = entries
                    .map { ($0.lastPathComponent, $0.appending(path: "magnitude").path) }
                    .filter { fileManager.isExecutableFile(atPath: $0.1) }
                    .sorted { lhs, rhs in
                        let lv = SemanticVersion.parse(lhs.0)
                        let rv = SemanticVersion.parse(rhs.0)
                        if let lv, let rv { return lv > rv }
                        return lhs.0 > rhs.0
                    }
                if let best = candidates.first {
                    return best.1
                }
            }
        }
        return nil
    }

    private func readAppBundleVersion(appBundlePath: String?) -> String? {
        guard let appBundlePath else { return nil }
        let plistURL = URL(fileURLWithPath: appBundlePath).appending(path: "Contents/Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let plist = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] else {
            return nil
        }
        if let short = plist["CFBundleShortVersionString"] as? String, !short.isEmpty {
            return short
        }
        if let bundle = plist["CFBundleVersion"] as? String, !bundle.isEmpty {
            return bundle
        }
        return nil
    }

    private static func isSharedDefaultPort(_ port: Int, for engineID: EngineID) -> Bool {
        // Port 8000 is shared by omlx, splash, rapidMlx; 8080 is shared by strata, tensorfold, qwegn, llamaCpp.
        switch port {
        case 8000:
            return engineID == .omlx || engineID == .splash || engineID == .rapidMlx
        case 8080:
            return engineID == .strata || engineID == .tensorfold || engineID == .qwegn || engineID == .llamaCpp
        default:
            return false
        }
    }

    private struct LiveProbeResult: Sendable {
        let port: Int
        let reportedVersion: String?
        let loadedModels: [String]
        let loadingModels: [String]
        let loadedModelMemoryBytes: [String: Int64]
        let availableModels: [String]
        let modelContextLengths: [String: Int]
        let metrics: EngineMetricsSnapshot?
        let requiresAuth: Bool
        let errorNote: String?
    }

    private func probePort(
        _ port: Int,
        descriptor: EngineDescriptor,
        headers: [String: String],
        isSharedDefaultPort: Bool,
        runningProcesses: [String]
    ) async -> LiveProbeResult? {
        guard let healthURL = URL(string: "http://127.0.0.1:\(port)\(descriptor.healthPath)") else { return nil }
        guard let (healthStatus, healthContentType, healthData) = await httpGet(url: healthURL, headers: headers) else {
            return nil
        }
        // Reject non-live or HTML SPA fallback responses unless status is 401 (meaning server IS listening, just auth-gated).
        guard (200..<300).contains(healthStatus) || healthStatus == 401 else {
            return nil
        }
        if healthStatus != 401, healthContentType.lowercased().contains("text/html") {
            return nil
        }

        let healthText = String(decoding: healthData, as: UTF8.self)
        let healthJSON = (try? JSONSerialization.jsonObject(with: healthData)) as? [String: Any]

        // Prevent cross-attribution when multiple engines share defaultPort (:8000 or :8080).
        if isSharedDefaultPort && !Self.matchesEngineIdentity(
            engineID: descriptor.id,
            healthJSON: healthJSON,
            healthText: healthText,
            runningProcesses: runningProcesses
        ) {
            return nil
        }

        var loadedModels: [String] = []
        var loadingModels: [String] = []
        var loadedModelMemoryBytes: [String: Int64] = [:]
        var availableModels: [String] = []
        var modelContextLengths: [String: Int] = [:]
        var metrics: EngineMetricsSnapshot?
        var reportedVersion: String? = healthJSON?["version"] as? String
        var requiresAuth = (healthStatus == 401)
        var errorNote: String? = requiresAuth ? "Authentication required on port \(port)" : nil

        switch descriptor.id {
        case .omlx:
            if let pool = healthJSON?["engine_pool"] as? [String: Any] {
                let used = Self.int64Value(pool["current_model_memory"])
                let ceiling = Self.int64Value(pool["final_ceiling"])
                if used != nil || ceiling != nil {
                    metrics = EngineMetricsSnapshot(memoryUsedBytes: used, memoryCeilingBytes: ceiling)
                }
            }
            if let statusObj = await fetchJSON(url: URL(string: "http://127.0.0.1:\(port)/api/status")!, headers: headers) {
                reportedVersion = (statusObj["version"] as? String) ?? reportedVersion
                metrics = EngineMetricsSnapshot(
                    avgGenerationTPS: statusObj["avg_generation_tps"] as? Double,
                    avgPrefillTPS: statusObj["avg_prefill_tps"] as? Double,
                    memoryUsedBytes: (statusObj["model_memory_used"] as? NSNumber)?.int64Value ?? metrics?.memoryUsedBytes,
                    memoryCeilingBytes: (statusObj["model_memory_max"] as? NSNumber)?.int64Value ?? metrics?.memoryCeilingBytes,
                    activeRequests: statusObj["active_requests"] as? Int,
                    cacheEfficiency: statusObj["cache_efficiency"] as? Double,
                    uptimeSeconds: statusObj["uptime_seconds"] as? Double
                )
                if let loaded = statusObj["loaded_models"] as? [String] {
                    loadedModels = loaded
                }
            }
            if let modelsStatus = await fetchJSON(url: URL(string: "http://127.0.0.1:\(port)/v1/models/status")!, headers: headers),
               let items = modelsStatus["models"] as? [[String: Any]] {
                availableModels = items.compactMap { $0["id"] as? String }
                let loadedFromStatus = items.compactMap { ($0["loaded"] as? Bool == true) ? ($0["id"] as? String) : nil }
                if !loadedFromStatus.isEmpty || loadedModels.isEmpty {
                    loadedModels = loadedFromStatus
                }
                loadingModels = items.compactMap { ($0["is_loading"] as? Bool == true) ? ($0["id"] as? String) : nil }
                for item in items {
                    guard let id = item["id"] as? String else { continue }
                    if let ctx = Self.extractLoadedContextLength(from: item) {
                        modelContextLengths[id] = ctx
                    }
                    if (item["loaded"] as? Bool == true) || (item["is_loading"] as? Bool == true) {
                        if let bytes = Self.int64Value(item["actual_size"])
                            ?? Self.int64Value(item["resident_estimated_size"])
                            ?? Self.int64Value(item["estimated_size"]),
                           bytes > 0 {
                            loadedModelMemoryBytes[id] = bytes
                        }
                    }
                }
            }
            if let list = await fetchOpenAIModelIDs(port: port, path: descriptor.modelsPath, headers: headers) {
                if availableModels.isEmpty { availableModels = list.ids }
                if list.unauthorized { requiresAuth = true }
                for (id, ctx) in list.contextLengths where modelContextLengths[id] == nil {
                    modelContextLengths[id] = ctx
                }
            }

        case .ollama:
            let tags: [String: Any]?
            if let healthJSON {
                tags = healthJSON
            } else {
                tags = await fetchJSON(url: URL(string: "http://127.0.0.1:\(port)/api/tags")!, headers: headers)
            }
            if let tags, let models = tags["models"] as? [[String: Any]] {
                availableModels = models.compactMap { $0["name"] as? String ?? $0["model"] as? String }
            }
            if let ps = await fetchJSON(url: URL(string: "http://127.0.0.1:\(port)/api/ps")!, headers: headers),
               let running = ps["models"] as? [[String: Any]] {
                loadedModels = running.compactMap { $0["name"] as? String ?? $0["model"] as? String }
                let totalVRAM = running.compactMap { ($0["size_vram"] as? NSNumber)?.int64Value }.reduce(0, +)
                if totalVRAM > 0 {
                    metrics = EngineMetricsSnapshot(memoryUsedBytes: totalVRAM)
                }
                for item in running {
                    if let name = item["name"] as? String ?? item["model"] as? String {
                        if let ctx = Self.extractLoadedContextLength(from: item) {
                            modelContextLengths[name] = ctx
                        }
                        if let mem = Self.int64Value(item["size_vram"]) ?? Self.int64Value(item["size"]), mem > 0 {
                            loadedModelMemoryBytes[name] = mem
                        }
                    }
                }
                for name in loadedModels.prefix(2) where modelContextLengths[name] == nil {
                    if let ctx = await fetchOllamaShowContextLength(port: port, modelName: name, headers: headers) {
                        modelContextLengths[name] = ctx
                    }
                }
            }

        case .sushi:
            if let list = await fetchOpenAIModelIDs(port: port, path: descriptor.modelsPath, headers: headers) {
                availableModels = list.ids
                loadedModels = list.ids
                modelContextLengths = list.contextLengths
            }
            if let metricsJSON = await fetchJSON(url: URL(string: "http://127.0.0.1:\(port)/metrics.json")!, headers: headers) {
                let genTPS = (metricsJSON["avg_generation_tps"] as? Double)
                    ?? (metricsJSON["decode_tps"] as? Double)
                    ?? (metricsJSON["generation_tps"] as? Double)
                let prefillTPS = (metricsJSON["avg_prefill_tps"] as? Double)
                    ?? (metricsJSON["prefill_tps"] as? Double)
                let memUsed = (metricsJSON["memory_used_bytes"] as? NSNumber)?.int64Value
                    ?? (metricsJSON["resident_memory_bytes"] as? NSNumber)?.int64Value
                let active = metricsJSON["active_requests"] as? Int
                let uptime = metricsJSON["uptime_seconds"] as? Double
                metrics = EngineMetricsSnapshot(
                    avgGenerationTPS: genTPS,
                    avgPrefillTPS: prefillTPS,
                    memoryUsedBytes: memUsed,
                    activeRequests: active,
                    uptimeSeconds: uptime
                )
                if let resident = metricsJSON["resident_models"] as? [String], !resident.isEmpty {
                    loadedModels = resident
                } else if let loaded = metricsJSON["loaded_models"] as? [String], !loaded.isEmpty {
                    loadedModels = loaded
                }
            }

        case .unsloth:
            if let list = await fetchOpenAIModelIDs(port: port, path: descriptor.modelsPath, headers: headers) {
                availableModels = list.ids
                modelContextLengths = list.contextLengths
                if list.unauthorized {
                    requiresAuth = true
                    errorNote = nil
                }
            }

        case .magnitude:
            // Magnitude serves its SPA HTML on /v1/models; read version cleanly from /health JSON.
            if let version = healthJSON?["version"] as? String {
                reportedVersion = version
            }

        default:
            if let list = await fetchOpenAIModelIDs(port: port, path: descriptor.modelsPath, headers: headers) {
                availableModels = list.ids
                modelContextLengths = list.contextLengths
                if descriptor.id == .mlxServe || descriptor.id == .lmstudio || descriptor.id == .splash || descriptor.id == .qwegn || descriptor.id == .llamaCpp || descriptor.id == .tensorfold || descriptor.id == .dankattn || descriptor.id == .rapidMlx || descriptor.id == .strata {
                    loadedModels = list.ids
                }
                if list.unauthorized { requiresAuth = true }
            }
        }

        return LiveProbeResult(
            port: port,
            reportedVersion: reportedVersion,
            loadedModels: loadedModels,
            loadingModels: loadingModels,
            loadedModelMemoryBytes: loadedModelMemoryBytes,
            availableModels: availableModels,
            modelContextLengths: modelContextLengths,
            metrics: metrics,
            requiresAuth: requiresAuth,
            errorNote: errorNote
        )
    }

    /// Distinguishes engines that share default port 8000 or 8080 to avoid false positives.
    public static func matchesEngineIdentity(
        engineID: EngineID,
        healthJSON: [String: Any]?,
        healthText: String,
        runningProcesses: [String]
    ) -> Bool {
        let lowerHealth = healthText.lowercased()
        let isOMLXPayload = healthJSON?["engine_pool"] != nil || lowerHealth.contains("\"omlx\"")
        let hasProcess: (String) -> Bool = { needle in
            let low = needle.lowercased()
            return runningProcesses.contains { $0.lowercased().contains(low) }
        }

        switch engineID {
        case .omlx:
            return isOMLXPayload || hasProcess("omlx")
        case .splash:
            if isOMLXPayload { return false }
            return lowerHealth.contains("splash") || hasProcess("splash serve")
        case .rapidMlx:
            if isOMLXPayload { return false }
            return lowerHealth.contains("vllm") || lowerHealth.contains("rapid") || hasProcess("vllm-mlx")
        case .strata:
            return lowerHealth.contains("strata") || hasProcess("strata serve") || hasProcess("strata launch")
        case .tensorfold:
            return lowerHealth.contains("tensorfold") || hasProcess("tensorfold")
        case .qwegn:
            return lowerHealth.contains("qwegn") || hasProcess("qwg serve")
        case .llamaCpp:
            return lowerHealth.contains("llama") || hasProcess("llama-server")
        default:
            return true
        }
    }

    private func httpGet(url: URL, headers: [String: String]) async -> (Int, String, Data)? {
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 1.5
        for (k, v) in headers {
            req.setValue(v, forHTTPHeaderField: k)
        }
        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse else { return nil }
            let contentType = http.value(forHTTPHeaderField: "Content-Type") ?? ""
            return (http.statusCode, contentType, data)
        } catch {
            return nil
        }
    }

    private func fetchJSON(url: URL, headers: [String: String]) async -> [String: Any]? {
        guard let (status, contentType, data) = await httpGet(url: url, headers: headers),
              (200..<300).contains(status),
              !contentType.lowercased().contains("text/html") else {
            return nil
        }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// Pure parser for OpenAI-compatible `/v1/models` and oMLX `/v1/models/status` JSON payloads,
    /// extracting both model IDs and actual server-loaded context windows (`max_model_len`, `context_length`,
    /// `max_context_window`, `n_ctx`, `meta.n_ctx_train`).
    public static func parseOpenAIModelsWithContext(_ data: Data) -> (ids: [String], contextLengths: [String: Int]) {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return ([], [:])
        }
        let list = (obj["data"] as? [[String: Any]]) ?? (obj["models"] as? [[String: Any]]) ?? []
        var ids: [String] = []
        var contexts: [String: Int] = [:]
        for item in list {
            guard let id = item["id"] as? String, !id.isEmpty else { continue }
            ids.append(id)
            if let ctx = extractLoadedContextLength(from: item) {
                contexts[id] = ctx
            }
        }
        return (ids, contexts)
    }

    /// Pure parser for Ollama `POST /api/show` JSON payloads extracting active `num_ctx` or model context length.
    public static func parseOllamaShowContextLength(_ data: Data) -> Int? {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return nil
        }
        // Check explicit Modelfile `parameters` (e.g. "num_ctx 131072") first because it reflects loaded runtime cap.
        if let params = obj["parameters"] as? String {
            for line in params.components(separatedBy: .newlines) {
                let parts = line.split(whereSeparator: \.isWhitespace)
                if parts.count >= 2, parts[0].lowercased() == "num_ctx", let val = Int(parts[1]), val > 0 {
                    return val
                }
            }
        }
        if let modelInfo = obj["model_info"] as? [String: Any] {
            for (k, v) in modelInfo where k.lowercased().hasSuffix(".context_length") || k.lowercased() == "context_length" {
                if let ctx = positiveInt(v) { return ctx }
            }
        }
        return extractLoadedContextLength(from: obj)
    }

    private static func extractLoadedContextLength(from item: [String: Any]) -> Int? {
        if let v = positiveInt(item["max_model_len"]) { return v }
        if let v = positiveInt(item["max_context_window"]) { return v }
        if let v = positiveInt(item["context_length"]) { return v }
        if let v = positiveInt(item["loaded_context_length"]) { return v }
        if let v = positiveInt(item["n_ctx"]) { return v }
        if let meta = item["meta"] as? [String: Any] {
            if let v = positiveInt(meta["n_ctx"]) { return v }
            if let v = positiveInt(meta["n_ctx_train"]) { return v }
            if let v = positiveInt(meta["context_length"]) { return v }
        }
        if let config = item["config"] as? [String: Any] {
            if let v = positiveInt(config["max_model_len"]) { return v }
            if let v = positiveInt(config["max_position_embeddings"]) { return v }
        }
        return nil
    }

    private func fetchOllamaShowContextLength(
        port: Int,
        modelName: String,
        headers: [String: String]
    ) async -> Int? {
        guard let url = URL(string: "http://127.0.0.1:\(port)/api/show"),
              let body = try? JSONSerialization.data(withJSONObject: ["name": modelName]) else {
            return nil
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 1.5
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        req.httpBody = body
        guard let (data, response) = try? await session.data(for: req),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else {
            return nil
        }
        return Self.parseOllamaShowContextLength(data)
    }

    private func fetchOpenAIModelIDs(
        port: Int,
        path: String,
        headers: [String: String]
    ) async -> (ids: [String], contextLengths: [String: Int], unauthorized: Bool)? {
        guard let url = URL(string: "http://127.0.0.1:\(port)\(path)"),
              let (status, contentType, data) = await httpGet(url: url, headers: headers) else {
            return nil
        }
        if status == 401 {
            return ([], [:], true)
        }
        guard (200..<300).contains(status),
              !contentType.lowercased().contains("text/html") else {
            return nil
        }
        let parsed = Self.parseOpenAIModelsWithContext(data)
        return (parsed.ids, parsed.contextLengths, false)
    }

    // MARK: - Subprocess Helpers

    private static func captureRunningProcessLines() async -> [String] {
        guard let output = await runCommandWithTimeout(
            executable: "/bin/ps",
            arguments: ["-axo", "command="],
            timeoutSeconds: 1.5
        ) else {
            return []
        }
        return output.components(separatedBy: .newlines)
    }

    private static func probeBinaryVersion(binary: String, arguments: [String]) async -> String? {
        guard let output = await runCommandWithTimeout(
            executable: binary,
            arguments: arguments,
            timeoutSeconds: 2.5
        ) else {
            return nil
        }
        return parseVersion(from: output)
    }

    static func runCommandWithTimeout(
        executable: String,
        arguments: [String],
        environment: [String: String]? = nil,
        timeoutSeconds: Double
    ) async -> String? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = arguments
                if let environment {
                    process.environment = environment
                }
                let outPipe = Pipe()
                let errPipe = Pipe()
                process.standardOutput = outPipe
                process.standardError = errPipe
                process.standardInput = FileHandle.nullDevice

                let finished = OSAllocatedUnfairLock(initialState: false)
                let resumeOnce: @Sendable (String?) -> Void = { value in
                    let shouldResume = finished.withLock { done -> Bool in
                        if done { return false }
                        done = true
                        return true
                    }
                    if shouldResume {
                        continuation.resume(returning: value)
                    }
                }

                let killer = DispatchWorkItem {
                    if process.isRunning {
                        process.terminate()
                    }
                    resumeOnce(nil)
                }
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeoutSeconds, execute: killer)

                do {
                    try process.run()
                    let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                    let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    killer.cancel()
                    let combined = String(decoding: outData, as: UTF8.self) + "\n" + String(decoding: errData, as: UTF8.self)
                    resumeOnce(combined)
                } catch {
                    killer.cancel()
                    resumeOnce(nil)
                }
            }
        }
    }

    // MARK: - Unified Model Discovery (~/AI-Models + Optional External Volumes)

    /// Scans `~/AI-Models/` (and optionally `externalModelsDirectory` when `includeExternalVolumes == true`)
    /// without double-counting symlinks. When `includeExternalVolumes == false`, symlinks whose raw `readlink`
    /// target points into `/Volumes/` (or `externalModelsDirectory`) are NEVER dereferenced, avoiding macOS
    /// Removable Volumes TCC hangs on startup while still surfacing lightweight `.externalM2HDD` entries.
    public static func discoverDiskModels(
        aiModelsDirectory: URL,
        externalModelsDirectory: URL,
        includeExternalVolumes: Bool = false
    ) -> [LocalModelEntry] {
        let fm = FileManager.default
        var seenRealPaths = Set<String>()
        var results: [LocalModelEntry] = []

        // Keep externalRootPath purely lexical when includeExternalVolumes == false so we NEVER stat `/Volumes/...`.
        let externalRootPath = includeExternalVolumes
            ? externalModelsDirectory.resolvingSymlinksInPath().standardizedFileURL.path
            : externalModelsDirectory.standardizedFileURL.path

        func storageLocation(for resolvedPath: String) -> ModelStorageLocation {
            if resolvedPath.hasPrefix(externalRootPath) || resolvedPath.hasPrefix("/Volumes/") {
                return .externalM2HDD
            }
            return .internalSSD
        }

        func addModel(
            logicalURL: URL,
            displayName: String,
            format: LocalModelFormat,
            sizeBytes: Int64,
            explicitDedupeKey: String? = nil,
            explicitLocation: ModelStorageLocation? = nil
        ) {
            let dedupeKey = explicitDedupeKey ?? logicalURL.resolvingSymlinksInPath().standardizedFileURL.path
            guard seenRealPaths.insert(dedupeKey).inserted else { return }
            let location = explicitLocation ?? storageLocation(for: dedupeKey)
            let quant = detectQuantization(from: displayName)
            let lower = displayName.lowercased()
            let isDraft = lower.contains("dflash") || lower.contains("dspark") || lower.contains("dfly") || lower.contains("draft") || lower.contains("eagle")
            // Only read config.json when we are permitted to access this path (never dereference /Volumes when includeExternalVolumes == false).
            let detectedContextLength: Int? = (explicitLocation == nil || includeExternalVolumes)
                ? Self.readModelContextLength(at: logicalURL)
                : nil
            let entry = LocalModelEntry(
                id: displayName,
                name: displayName,
                path: logicalURL.path,
                sizeBytes: sizeBytes,
                format: format,
                storageLocation: location,
                quantization: quant,
                compatibleEngines: compatibleEngines(for: format, name: displayName),
                isLoaded: false,
                activeEngineID: nil,
                contextLength: detectedContextLength,
                isDraftModel: isDraft
            )
            results.append(entry)
        }

        // Pure `readlink` check: detects symlinks targeting `/Volumes/...` or `externalRootPath` WITHOUT calling stat/open on the target.
        func externalSymlinkTarget(for url: URL) -> String? {
            guard let rawDest = try? fm.destinationOfSymbolicLink(atPath: url.path) else {
                return nil
            }
            let targetPath: String
            if rawDest.hasPrefix("/") {
                targetPath = URL(fileURLWithPath: rawDest).standardizedFileURL.path
            } else {
                targetPath = URL(fileURLWithPath: rawDest, relativeTo: url.deletingLastPathComponent()).standardizedFileURL.path
            }
            if targetPath.hasPrefix("/Volumes/") || targetPath.hasPrefix(externalRootPath) {
                return targetPath
            }
            return nil
        }

        // 1. Scan ~/AI-Models/mlx (direct entries, including symlinks to external volumes)
        let mlxDir = aiModelsDirectory.appending(path: "mlx", directoryHint: .isDirectory)
        for child in directoryChildren(mlxDir, fileManager: fm) {
            if !includeExternalVolumes, let extTarget = externalSymlinkTarget(for: child) {
                addModel(
                    logicalURL: child,
                    displayName: child.lastPathComponent,
                    format: .mlx,
                    sizeBytes: 0,
                    explicitDedupeKey: extTarget,
                    explicitLocation: .externalM2HDD
                )
                continue
            }
            guard isDirectoryResolvingSymlink(child, fileManager: fm) else { continue }
            let size = fastModelSize(at: child, fileManager: fm)
            addModel(logicalURL: child, displayName: child.lastPathComponent, format: .mlx, sizeBytes: size)
        }

        // 2. Scan ~/AI-Models/sushi (org/model or direct model dirs)
        let sushiDir = aiModelsDirectory.appending(path: "sushi", directoryHint: .isDirectory)
        scanStructuredDirectory(
            sushiDir,
            defaultFormat: .stq,
            maxDepth: 2,
            includeExternalVolumes: includeExternalVolumes,
            externalRootPath: externalRootPath,
            fileManager: fm
        ) { url, name, format, size, extTarget in
            addModel(
                logicalURL: url,
                displayName: name,
                format: format,
                sizeBytes: size,
                explicitDedupeKey: extTarget,
                explicitLocation: extTarget != nil ? .externalM2HDD : nil
            )
        }

        // 3. Scan ~/AI-Models/gguf
        let ggufDir = aiModelsDirectory.appending(path: "gguf", directoryHint: .isDirectory)
        scanGGUFDirectory(
            ggufDir,
            maxDepth: 3,
            includeExternalVolumes: includeExternalVolumes,
            externalRootPath: externalRootPath,
            fileManager: fm
        ) { url, name, size, extTarget in
            addModel(
                logicalURL: url,
                displayName: name,
                format: .gguf,
                sizeBytes: size,
                explicitDedupeKey: extTarget,
                explicitLocation: extTarget != nil ? .externalM2HDD : nil
            )
        }

        // 4. Scan ~/AI-Models/qwegn & ~/AI-Models/lmstudio
        let qwegnDir = aiModelsDirectory.appending(path: "qwegn", directoryHint: .isDirectory)
        scanStructuredDirectory(
            qwegnDir,
            defaultFormat: .mlx,
            maxDepth: 2,
            includeExternalVolumes: includeExternalVolumes,
            externalRootPath: externalRootPath,
            fileManager: fm
        ) { url, name, format, size, extTarget in
            addModel(
                logicalURL: url,
                displayName: name,
                format: format,
                sizeBytes: size,
                explicitDedupeKey: extTarget,
                explicitLocation: extTarget != nil ? .externalM2HDD : nil
            )
        }
        let lmstudioDir = aiModelsDirectory.appending(path: "lmstudio", directoryHint: .isDirectory)
        scanStructuredDirectory(
            lmstudioDir,
            defaultFormat: .gguf,
            maxDepth: 3,
            includeExternalVolumes: includeExternalVolumes,
            externalRootPath: externalRootPath,
            fileManager: fm
        ) { url, name, format, size, extTarget in
            addModel(
                logicalURL: url,
                displayName: name,
                format: format,
                sizeBytes: size,
                explicitDedupeKey: extTarget,
                explicitLocation: extTarget != nil ? .externalM2HDD : nil
            )
        }

        // 5. Scan ~/AI-Models/hf-cache/hub/models--*
        let hfHubDir = aiModelsDirectory.appending(path: "hf-cache/hub", directoryHint: .isDirectory)
        for child in directoryChildren(hfHubDir, fileManager: fm) {
            let folderName = child.lastPathComponent
            guard folderName.hasPrefix("models--") else { continue }
            let repoName = folderName.dropFirst("models--".count).replacingOccurrences(of: "--", with: "/")
            let inferredFormat: LocalModelFormat
            if repoName.lowercased().contains("mlx") {
                inferredFormat = .mlx
            } else if repoName.lowercased().contains("gguf") {
                inferredFormat = .gguf
            } else {
                inferredFormat = .hf
            }
            if !includeExternalVolumes, let extTarget = externalSymlinkTarget(for: child) {
                addModel(
                    logicalURL: child,
                    displayName: repoName,
                    format: inferredFormat,
                    sizeBytes: 0,
                    explicitDedupeKey: extTarget,
                    explicitLocation: .externalM2HDD
                )
                continue
            }
            guard isDirectoryResolvingSymlink(child, fileManager: fm) else { continue }
            let snapshotsDir = child.appending(path: "snapshots", directoryHint: .isDirectory)
            let snapshot = directoryChildren(snapshotsDir, fileManager: fm).first
            let targetURL = snapshot ?? child
            let size = fastModelSize(at: child, fileManager: fm)
            guard size >= 50_000_000 else { continue } // skip tiny metadata-only cache stubs (<50 MB)
            addModel(logicalURL: targetURL, displayName: repoName, format: inferredFormat, sizeBytes: size)
        }

        // 6. Scan external models directory ONLY when explicitly requested (prevents startup TCC hang).
        if includeExternalVolumes && fm.fileExists(atPath: externalModelsDirectory.path) {
            let subBuckets: [(String, LocalModelFormat, Int)] = [
                ("DankAttn", .dankattn, 2),
                ("oMLX", .mlx, 4),
                ("Qwen4", .hf, 3),
                ("inkling-metal4", .gguf, 2),
                ("Splash", .mlx, 2),
                ("LM Studio", .gguf, 3),
                ("Unsloth", .gguf, 3),
                ("MTPLX", .mlx, 2),
            ]
            for (sub, defaultFmt, depth) in subBuckets {
                let dir = externalModelsDirectory.appending(path: sub, directoryHint: .isDirectory)
                guard fm.fileExists(atPath: dir.path) else { continue }
                if defaultFmt == .gguf {
                    scanGGUFDirectory(
                        dir,
                        maxDepth: depth,
                        includeExternalVolumes: true,
                        externalRootPath: externalRootPath,
                        fileManager: fm
                    ) { url, name, size, extTarget in
                        addModel(logicalURL: url, displayName: name, format: .gguf, sizeBytes: size, explicitDedupeKey: extTarget)
                    }
                } else {
                    scanStructuredDirectory(
                        dir,
                        defaultFormat: defaultFmt,
                        maxDepth: depth,
                        includeExternalVolumes: true,
                        externalRootPath: externalRootPath,
                        fileManager: fm
                    ) { url, name, format, size, extTarget in
                        addModel(logicalURL: url, displayName: name, format: format, sizeBytes: size, explicitDedupeKey: extTarget)
                    }
                }
            }
        }

        return sortModels(results)
    }

    /// Merges live engine API model lists into discovered disk models, updating `isLoaded` & `activeEngineID`.
    public static func mergeModels(
        diskModels: [LocalModelEntry],
        liveEngines: [EngineStatus]
    ) -> [LocalModelEntry] {
        var merged = diskModels

        for engine in liveEngines where engine.isLive {
            let loadedSet = Set(engine.loadedModelIDs)
            let allAPIIDs = Array(NSOrderedSet(array: engine.loadedModelIDs + engine.availableModelIDs))
                .compactMap { $0 as? String }

            for modelID in allAPIIDs {
                let isLoaded = loadedSet.contains(modelID)
                let serverCtx = engine.loadedContextLength(for: modelID)
                if let index = merged.firstIndex(where: {
                    $0.id.caseInsensitiveCompare(modelID) == .orderedSame
                        || $0.name.caseInsensitiveCompare(modelID) == .orderedSame
                        || URL(fileURLWithPath: $0.path).lastPathComponent.caseInsensitiveCompare(modelID) == .orderedSame
                }) {
                    if isLoaded || merged[index].activeEngineID == nil || serverCtx != nil {
                        merged[index] = merged[index].withRuntimeState(
                            isLoaded: isLoaded || merged[index].isLoaded,
                            activeEngineID: isLoaded ? engine.id : merged[index].activeEngineID,
                            loadedContextLength: serverCtx
                        )
                    }
                } else {
                    let format: LocalModelFormat = switch engine.descriptor.id {
                    case .ollama: .ollama
                    case .omlx, .mlxServe, .splash, .rapidMlx: .mlx
                    case .sushi: .stq
                    case .dankattn: .dankattn
                    default: .gguf
                    }
                    let quant = detectQuantization(from: modelID)
                    merged.append(LocalModelEntry(
                        id: modelID,
                        name: modelID,
                        path: modelID,
                        sizeBytes: 0,
                        format: format,
                        storageLocation: .engineManaged,
                        quantization: quant,
                        compatibleEngines: [engine.descriptor.id],
                        isLoaded: isLoaded,
                        activeEngineID: isLoaded ? engine.descriptor.id : nil,
                        loadedContextLength: serverCtx,
                        isDraftModel: modelID.lowercased().contains("dflash")
                    ))
                }
            }
        }

        return sortModels(merged)
    }

    private static func sortModels(_ list: [LocalModelEntry]) -> [LocalModelEntry] {
        list.sorted { lhs, rhs in
            if lhs.isLoaded != rhs.isLoaded { return lhs.isLoaded && !rhs.isLoaded }
            if lhs.isDraftModel != rhs.isDraftModel { return !lhs.isDraftModel && rhs.isDraftModel }
            if lhs.storageLocation != rhs.storageLocation {
                let rank: (ModelStorageLocation) -> Int = {
                    switch $0 {
                    case .internalSSD: return 0
                    case .engineManaged: return 1
                    case .externalM2HDD: return 2
                    }
                }
                return rank(lhs.storageLocation) < rank(rhs.storageLocation)
            }
            if lhs.sizeBytes != rhs.sizeBytes { return lhs.sizeBytes > rhs.sizeBytes }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    private static func directoryChildren(_ url: URL, fileManager: FileManager) -> [URL] {
        guard let items = try? fileManager.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        return items
    }

    private static func isDirectoryResolvingSymlink(_ url: URL, fileManager: FileManager) -> Bool {
        var isDir: ObjCBool = false
        let resolved = url.resolvingSymlinksInPath().path
        return fileManager.fileExists(atPath: resolved, isDirectory: &isDir) && isDir.boolValue
    }

    private static func externalSymlinkTargetPath(
        for url: URL,
        externalRootPath: String,
        fileManager: FileManager
    ) -> String? {
        guard let rawDest = try? fileManager.destinationOfSymbolicLink(atPath: url.path) else {
            return nil
        }
        let targetPath: String
        if rawDest.hasPrefix("/") {
            targetPath = URL(fileURLWithPath: rawDest).standardizedFileURL.path
        } else {
            targetPath = URL(fileURLWithPath: rawDest, relativeTo: url.deletingLastPathComponent()).standardizedFileURL.path
        }
        if targetPath.hasPrefix("/Volumes/") || targetPath.hasPrefix(externalRootPath) {
            return targetPath
        }
        return nil
    }

    /// Returns `true` for companion Per-Layer Embedding (PLE) / Engram lookup-table GGUF files
    /// (e.g. `Hy4.1-flash-Engram-BF16.gguf`, `DeepSeek-V4.1-Flash-Engram-IQ4_NL.gguf`,
    /// `Qwen4-35B-A3B-PLE-Q8_0.gguf`) that are passed via `llama-server --ple` rather than run standalone.
    public static func isPLEOrEngramShard(filename: String) -> Bool {
        let lower = filename.lowercased()
        guard lower.hasSuffix(".gguf") else { return false }
        let stem = String(lower.dropLast(5))
        let tokens = stem.split { !$0.isLetter && !$0.isNumber }
        return tokens.contains("engram") || tokens.contains("ple")
    }

    /// Returns `true` for auxiliary GGUF files (`mmproj*`, `*Engram*`, `*PLE*`) that should not appear
    /// as standalone runnable models in the library.
    public static func isCompanionGGUF(filename: String) -> Bool {
        let lower = filename.lowercased()
        guard lower.hasSuffix(".gguf") else { return false }
        return lower.hasPrefix("mmproj") || isPLEOrEngramShard(filename: filename)
    }

    /// Parses standard llama.cpp split-shard filenames such as `Model-Q4_K_M-00001-of-00002.gguf`.
    public static func splitGGUFShardInfo(for filename: String) -> (stem: String, index: Int, total: Int)? {
        let pattern = #"(?i)^(.+)-(\d{5})-of-(\d{5})\.gguf$"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(filename.startIndex..., in: filename)
        guard let match = regex.firstMatch(in: filename, range: range),
              match.numberOfRanges == 4,
              let stemRange = Range(match.range(at: 1), in: filename),
              let indexRange = Range(match.range(at: 2), in: filename),
              let totalRange = Range(match.range(at: 3), in: filename),
              let index = Int(filename[indexRange]),
              let total = Int(filename[totalRange]),
              total >= 2 else {
            return nil
        }
        return (String(filename[stemRange]), index, total)
    }

    private static func summedSplitGGUFSize(
        stem: String,
        total: Int,
        in dir: URL,
        fallbackURL: URL,
        fileManager: FileManager
    ) -> Int64 {
        var totalSize: Int64 = 0
        for child in directoryChildren(dir, fileManager: fileManager) {
            if let info = splitGGUFShardInfo(for: child.lastPathComponent),
               info.stem.caseInsensitiveCompare(stem) == .orderedSame,
               info.total == total {
                totalSize += fileByteSize(child, fileManager: fileManager)
            }
        }
        return totalSize > 0 ? totalSize : fileByteSize(fallbackURL, fileManager: fileManager)
    }

    private static func scanGGUFDirectory(
        _ dir: URL,
        maxDepth: Int,
        includeExternalVolumes: Bool,
        externalRootPath: String,
        fileManager: FileManager,
        onFound: (URL, String, Int64, String?) -> Void
    ) {
        guard maxDepth >= 0 else { return }
        for child in directoryChildren(dir, fileManager: fileManager) {
            if !includeExternalVolumes,
               let extTarget = externalSymlinkTargetPath(for: child, externalRootPath: externalRootPath, fileManager: fileManager) {
                let ext = child.pathExtension.lowercased()
                if ext == "gguf" {
                    if isCompanionGGUF(filename: child.lastPathComponent) { continue }
                    if let shard = splitGGUFShardInfo(for: child.lastPathComponent) {
                        if shard.index == 1 {
                            onFound(child, shard.stem, 0, extTarget)
                        }
                    } else {
                        onFound(child, child.deletingPathExtension().lastPathComponent, 0, extTarget)
                    }
                }
                continue
            }
            let ext = child.pathExtension.lowercased()
            if ext == "gguf" {
                if isCompanionGGUF(filename: child.lastPathComponent) { continue } // skip mmproj / PLE / Engram companion files
                if let shard = splitGGUFShardInfo(for: child.lastPathComponent) {
                    guard shard.index == 1 else { continue } // collapse multi-part GGUF shards into shard 1
                    let size = summedSplitGGUFSize(
                        stem: shard.stem,
                        total: shard.total,
                        in: dir,
                        fallbackURL: child,
                        fileManager: fileManager
                    )
                    onFound(child, shard.stem, size, nil)
                } else {
                    let size = fileByteSize(child, fileManager: fileManager)
                    onFound(child, child.deletingPathExtension().lastPathComponent, size, nil)
                }
            } else if isDirectoryResolvingSymlink(child, fileManager: fileManager) {
                scanGGUFDirectory(
                    child,
                    maxDepth: maxDepth - 1,
                    includeExternalVolumes: includeExternalVolumes,
                    externalRootPath: externalRootPath,
                    fileManager: fileManager,
                    onFound: onFound
                )
            }
        }
    }

    private static func scanStructuredDirectory(
        _ dir: URL,
        defaultFormat: LocalModelFormat,
        maxDepth: Int,
        includeExternalVolumes: Bool,
        externalRootPath: String,
        fileManager: FileManager,
        onFound: (URL, String, LocalModelFormat, Int64, String?) -> Void
    ) {
        guard maxDepth > 0 else { return }
        for child in directoryChildren(dir, fileManager: fileManager) {
            let name = child.lastPathComponent
            if name == "cache" || name == "caches" || name == "_migration" { continue }
            if !includeExternalVolumes,
               let extTarget = externalSymlinkTargetPath(for: child, externalRootPath: externalRootPath, fileManager: fileManager) {
                let fmt: LocalModelFormat = child.pathExtension.lowercased() == "gguf" ? .gguf : defaultFormat
                if fmt == .gguf && isCompanionGGUF(filename: child.lastPathComponent) { continue }
                let display = fmt == .gguf ? child.deletingPathExtension().lastPathComponent : name
                onFound(child, display, fmt, 0, extTarget)
                continue
            }
            if child.pathExtension.lowercased() == "gguf" {
                if isCompanionGGUF(filename: child.lastPathComponent) { continue }
                if let shard = splitGGUFShardInfo(for: child.lastPathComponent) {
                    guard shard.index == 1 else { continue }
                    let size = summedSplitGGUFSize(
                        stem: shard.stem,
                        total: shard.total,
                        in: dir,
                        fallbackURL: child,
                        fileManager: fileManager
                    )
                    onFound(child, shard.stem, .gguf, size, nil)
                } else {
                    let size = fileByteSize(child, fileManager: fileManager)
                    onFound(child, child.deletingPathExtension().lastPathComponent, .gguf, size, nil)
                }
                continue
            }
            guard isDirectoryResolvingSymlink(child, fileManager: fileManager) else { continue }
            if name.lowercased() == "gguf" {
                scanGGUFDirectory(
                    child,
                    maxDepth: maxDepth,
                    includeExternalVolumes: includeExternalVolumes,
                    externalRootPath: externalRootPath,
                    fileManager: fileManager
                ) { url, ggufName, size, extTarget in
                    onFound(url, ggufName, .gguf, size, extTarget)
                }
                continue
            }
            if looksLikeModelRoot(child, fileManager: fileManager) {
                let size = fastModelSize(at: child, fileManager: fileManager)
                let fmt = inferDirectoryFormat(child, fallback: defaultFormat, fileManager: fileManager)
                onFound(child, name, fmt, size, nil)
            } else {
                scanStructuredDirectory(
                    child,
                    defaultFormat: defaultFormat,
                    maxDepth: maxDepth - 1,
                    includeExternalVolumes: includeExternalVolumes,
                    externalRootPath: externalRootPath,
                    fileManager: fileManager,
                    onFound: onFound
                )
            }
        }
    }

    /// Reads native max context length from `<modelDir>/config.json` (`max_position_embeddings`,
    /// `text_config.max_position_embeddings`, or `max_seq_len`).
    public static func readModelContextLength(at modelURL: URL) -> Int? {
        let resolved = modelURL.resolvingSymlinksInPath()
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: resolved.path, isDirectory: &isDir),
              isDir.boolValue else {
            return nil
        }
        let configURL = resolved.appending(path: "config.json")
        guard let values = try? configURL.resourceValues(forKeys: [.fileSizeKey]),
              (values.fileSize ?? 0) <= 512 * 1024,
              let data = try? Data(contentsOf: configURL),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return nil
        }
        if let v = positiveInt(json["max_position_embeddings"]) { return v }
        if let textConfig = json["text_config"] as? [String: Any] {
            if let v = positiveInt(textConfig["max_position_embeddings"]) { return v }
            if let v = positiveInt(textConfig["max_seq_len"]) { return v }
            if let v = positiveInt(textConfig["max_sequence_length"]) { return v }
        }
        if let v = positiveInt(json["max_seq_len"]) { return v }
        if let v = positiveInt(json["max_sequence_length"]) { return v }
        if let v = positiveInt(json["n_ctx"]) { return v }
        return nil
    }

    private static func positiveInt(_ raw: Any?) -> Int? {
        if let i = raw as? Int, i > 0 { return i }
        if let n = raw as? NSNumber {
            let v = n.intValue
            return v > 0 ? v : nil
        }
        return nil
    }

    private static func looksLikeModelRoot(_ dir: URL, fileManager: FileManager) -> Bool {
        let resolved = dir.resolvingSymlinksInPath()
        let markers = [
            "config.json",
            "pack.json",
            "model.safetensors.index.json",
            "model.safetensors",
            "weights.safetensors",
            "manifest.json",
            "sushi.json",
        ]
        for marker in markers {
            if fileManager.fileExists(atPath: resolved.appending(path: marker).path) {
                return true
            }
        }
        let children = directoryChildren(resolved, fileManager: fileManager)
        return children.contains {
            let ext = $0.pathExtension.lowercased()
            return ext == "safetensors" || ext == "gguf" || ext == "stq" || ext == "npz"
        }
    }

    private static func inferDirectoryFormat(_ dir: URL, fallback: LocalModelFormat, fileManager: FileManager) -> LocalModelFormat {
        let lower = dir.lastPathComponent.lowercased()
        if lower.contains("stq") || lower.contains("sushi") { return .stq }
        let resolved = dir.resolvingSymlinksInPath()
        if fileManager.fileExists(atPath: resolved.appending(path: "pack.json").path) { return .dankattn }
        let children = directoryChildren(resolved, fileManager: fileManager)
        if children.contains(where: { $0.pathExtension.lowercased() == "gguf" }) { return .gguf }
        if children.contains(where: { $0.pathExtension.lowercased() == "stq" }) { return .stq }
        if lower.contains("mlx") || lower.contains("oq") { return .mlx }
        return fallback
    }

    private static func fileByteSize(_ url: URL, fileManager: FileManager) -> Int64 {
        let resolved = url.resolvingSymlinksInPath()
        guard let values = try? resolved.resourceValues(forKeys: [.fileSizeKey, .totalFileAllocatedSizeKey]) else {
            return 0
        }
        return Int64(values.fileSize ?? values.totalFileAllocatedSize ?? 0)
    }

    /// Computes total byte size of a model directory without recursively chasing external symlinks.
    private static func fastModelSize(at dir: URL, fileManager: FileManager) -> Int64 {
        let resolved = dir.resolvingSymlinksInPath()
        var total: Int64 = 0
        guard let enumerator = fileManager.enumerator(
            at: resolved,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }
        var count = 0
        for case let fileURL as URL in enumerator {
            count += 1
            if count > 4000 { break }
            guard let vals = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  vals.isRegularFile == true else { continue }
            total += Int64(vals.fileSize ?? 0)
        }
        return total
    }
}

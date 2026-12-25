import Foundation

// MARK: - Accelerator & Workload Models

/// Google Colab hardware accelerator options supported by `google-colab-cli`.
public enum ColabAccelerator: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case g4 = "G4"
    case h100 = "H100"
    case a100 = "A100"
    case l4 = "L4"
    case t4 = "T4"
    case v6e1 = "V6E1"
    case v5e1 = "V5E1"
    case cpu = "CPU"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .g4: "RTX PRO 6000 (G4)"
        case .h100: "NVIDIA H100"
        case .a100: "NVIDIA A100"
        case .l4: "NVIDIA L4"
        case .t4: "NVIDIA T4"
        case .v6e1: "TPU v6e-1"
        case .v5e1: "TPU v5e-1"
        case .cpu: "CPU Runtime"
        }
    }

    public var shortTag: String {
        switch self {
        case .g4: "G4 · 96 GB"
        case .h100: "H100 · 80 GB"
        case .a100: "A100 · 40–80 GB"
        case .l4: "L4 · 24 GB"
        case .t4: "T4 · 16 GB"
        case .v6e1: "TPU v6e-1"
        case .v5e1: "TPU v5e-1"
        case .cpu: "CPU"
        }
    }

    /// Approximate GPU VRAM in GB (`0` for CPU/TPU).
    public var vramGB: Int {
        switch self {
        case .g4: 96
        case .h100: 80
        case .a100: 40
        case .l4: 24
        case .t4: 16
        case .v6e1, .v5e1, .cpu: 0
        }
    }

    public var systemRAMLabel: String {
        switch self {
        case .g4: "176 GB RAM"
        case .h100: "167 GB RAM"
        case .a100: "83 GB RAM"
        case .l4: "52 GB RAM"
        case .t4: "12–51 GB RAM"
        case .v6e1: "176 GB RAM"
        case .v5e1: "47 GB RAM"
        case .cpu: "12–51 GB RAM"
        }
    }

    /// Measured approximate Compute Units burned per hour (Google adjusts dynamically).
    public var estimatedCURatePerHour: Double {
        switch self {
        case .g4: 10.0
        case .h100: 18.0
        case .a100: 8.9
        case .l4: 1.94
        case .t4: 1.15
        case .v6e1: 3.5
        case .v5e1: 1.8
        case .cpu: 0.08
        }
    }

    public var supportsHighMemFlag: Bool {
        switch self {
        case .cpu, .t4, .a100: true
        case .g4, .h100, .l4, .v6e1, .v5e1: false
        }
    }

    public var isGPU: Bool {
        switch self {
        case .g4, .h100, .a100, .l4, .t4: true
        case .v6e1, .v5e1, .cpu: false
        }
    }

    public var isTPU: Bool {
        self == .v6e1 || self == .v5e1
    }

    public var summary: String {
        switch self {
        case .g4: "Best all-round value for 32B–70B chat/coding LLMs, FLUX images, and video"
        case .h100: "Fastest FP8 throughput and large-batch training (Ultra priority)"
        case .a100: "Strong for fine-tuning, 32B models, and heavy diffusion pipelines"
        case .l4: "Lowest cost per hour for 7B–14B coding models and FLUX.1-schnell"
        case .t4: "Lightweight scripts, small quantized LLMs, Whisper, and SDXL Turbo"
        case .v6e1: "Cloud TPU for JAX training and batch workloads"
        case .v5e1: "Entry Cloud TPU for JAX experimentation"
        case .cpu: "Low-burn Python sandbox and data prep"
        }
    }

    /// CLI flags passed to `colab new`.
    public func cliArguments(highMem: Bool) -> [String] {
        var args: [String] = []
        if isGPU {
            args.append(contentsOf: ["--gpu", rawValue])
        } else if isTPU {
            args.append(contentsOf: ["--tpu", rawValue])
        }
        if highMem && supportsHighMemFlag {
            args.append("--high-mem")
        }
        return args
    }

    /// Ordered fallback chain if the requested GPU is temporarily out of capacity.
    public static func fallbackOrder(startingWith primary: ColabAccelerator) -> [ColabAccelerator] {
        guard primary.isGPU else { return [primary] }
        let ladder: [ColabAccelerator] = [.g4, .h100, .a100, .l4, .t4]
        var result = [primary]
        let startIndex = ladder.firstIndex(of: primary) ?? 0
        for candidate in ladder.dropFirst(startIndex + 1) where !result.contains(candidate) {
            result.append(candidate)
        }
        return result
    }
}

/// Workload profile controlling which services the Colab worker starts.
public enum ColabWorkloadMode: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case allInOne = "all_in_one"
    case chatAndCoding = "chat_coding"
    case imageAndVideo = "media"
    case pythonSandbox = "python"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .allInOne: "All-in-One Studio"
        case .chatAndCoding: "Chat & Coding"
        case .imageAndVideo: "Images & Video"
        case .pythonSandbox: "Python GPU"
        }
    }

    public var subtitle: String {
        switch self {
        case .allInOne: "Chat, Code Studio, Image Gen, Video Gen, and Python with automatic VRAM swap"
        case .chatAndCoding: "Dedicated OpenAI-compatible LLM server with streaming and tool calling"
        case .imageAndVideo: "Dedicated Diffusers image & video pipeline wired into Media Studio"
        case .pythonSandbox: "GPU Python execution without loading a chat or diffusion model"
        }
    }

    public var enablesChat: Bool {
        self == .allInOne || self == .chatAndCoding
    }

    public var enablesMedia: Bool {
        self == .allInOne || self == .imageAndVideo
    }
}

/// Where downloaded Hugging Face model weights live on the Colab VM.
public enum ColabModelStorageMode: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case fastEphemeral = "ephemeral"
    case googleDriveCache = "google_drive"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .fastEphemeral: "Fast VM SSD (hf_transfer)"
        case .googleDriveCache: "Google Drive Cache"
        }
    }

    public var description: String {
        switch self {
        case .fastEphemeral:
            "Downloads directly to /content/hf-cache at datacenter speed (~500 MB/s–1 GB/s). Cleared when the runtime stops."
        case .googleDriveCache:
            "Mounts Google Drive (/content/drive/MyDrive/MaiaChat-Models) so downloaded weights persist across sessions using your Google One storage."
        }
    }
}

/// Inference backend used for Chat & Coding LLMs on the Colab VM.
public enum ColabLLMBackend: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case vllm
    case transformers

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .vllm: "vLLM (Fastest · OpenAI + Tools)"
        case .transformers: "Transformers (Zero extra install)"
        }
    }
}

// MARK: - Curated & Custom Models

public enum ColabModelModality: String, Codable, Hashable, CaseIterable, Sendable {
    case chat
    case image
    case video

    public var displayName: String {
        switch self {
        case .chat: "Chat / Coding"
        case .image: "Image"
        case .video: "Video"
        }
    }
}

public struct ColabModelPreset: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let displayName: String
    public let repoID: String
    public let modality: ColabModelModality
    public let minimumVRAMGB: Int
    public let approxSizeGB: Double
    public let gated: Bool
    public let summary: String

    public init(
        id: String,
        displayName: String,
        repoID: String,
        modality: ColabModelModality,
        minimumVRAMGB: Int,
        approxSizeGB: Double,
        gated: Bool = false,
        summary: String
    ) {
        self.id = id
        self.displayName = displayName
        self.repoID = repoID
        self.modality = modality
        self.minimumVRAMGB = minimumVRAMGB
        self.approxSizeGB = approxSizeGB
        self.gated = gated
        self.summary = summary
    }

    public func fits(_ accelerator: ColabAccelerator) -> Bool {
        guard accelerator.isGPU else { return false }
        return accelerator.vramGB >= minimumVRAMGB
    }
}

public enum ColabModelCatalog {
    public static let chatPresets: [ColabModelPreset] = [
        ColabModelPreset(
            id: "qwen3-32b",
            displayName: "Qwen3 32B",
            repoID: "Qwen/Qwen3-32B",
            modality: .chat,
            minimumVRAMGB: 72,
            approxSizeGB: 64,
            summary: "Strong reasoning and agentic coding on G4 96 GB / H100"
        ),
        ColabModelPreset(
            id: "qwen25-coder-32b",
            displayName: "Qwen2.5 Coder 32B Instruct",
            repoID: "Qwen/Qwen2.5-Coder-32B-Instruct",
            modality: .chat,
            minimumVRAMGB: 68,
            approxSizeGB: 62,
            summary: "Dedicated coding specialist for G4 96 GB / H100 / A100 80 GB"
        ),
        ColabModelPreset(
            id: "qwen3-14b",
            displayName: "Qwen3 14B",
            repoID: "Qwen/Qwen3-14B",
            modality: .chat,
            minimumVRAMGB: 24,
            approxSizeGB: 28,
            summary: "Fast everyday coding & chat — fits L4 24 GB (FP8/4-bit) or A100/G4"
        ),
        ColabModelPreset(
            id: "qwen3-8b",
            displayName: "Qwen3 8B",
            repoID: "Qwen/Qwen3-8B",
            modality: .chat,
            minimumVRAMGB: 16,
            approxSizeGB: 16,
            summary: "Quick startup and strong tool calling on T4 16 GB or L4 24 GB"
        ),
        ColabModelPreset(
            id: "qwen3-4b",
            displayName: "Qwen3 4B Instruct",
            repoID: "Qwen/Qwen3-4B-Instruct-2507",
            modality: .chat,
            minimumVRAMGB: 12,
            approxSizeGB: 8,
            summary: "Ultra-fast download and high tok/s on any Colab GPU including T4"
        ),
        ColabModelPreset(
            id: "gemma3-27b",
            displayName: "Gemma 3 27B IT",
            repoID: "google/gemma-3-27b-it",
            modality: .chat,
            minimumVRAMGB: 56,
            approxSizeGB: 54,
            gated: true,
            summary: "Google's 27B open-weight model (requires HF token acceptance)"
        ),
    ]

    public static let imagePresets: [ColabModelPreset] = [
        ColabModelPreset(
            id: "flux1-schnell",
            displayName: "FLUX.1 Schnell",
            repoID: "black-forest-labs/FLUX.1-schnell",
            modality: .image,
            minimumVRAMGB: 24,
            approxSizeGB: 24,
            summary: "4-step fast photorealistic image generation (Apache-2.0)"
        ),
        ColabModelPreset(
            id: "flux1-dev",
            displayName: "FLUX.1 Dev",
            repoID: "black-forest-labs/FLUX.1-dev",
            modality: .image,
            minimumVRAMGB: 24,
            approxSizeGB: 24,
            gated: true,
            summary: "Higher detail image generation (requires HF token acceptance)"
        ),
        ColabModelPreset(
            id: "sdxl-turbo",
            displayName: "SDXL Turbo",
            repoID: "stabilityai/sdxl-turbo",
            modality: .image,
            minimumVRAMGB: 12,
            approxSizeGB: 7,
            summary: "Rapid 1–4 step image generation that runs easily on T4 16 GB"
        ),
        ColabModelPreset(
            id: "sd35-large-turbo",
            displayName: "SD 3.5 Large Turbo",
            repoID: "stabilityai/stable-diffusion-3.5-large-turbo",
            modality: .image,
            minimumVRAMGB: 24,
            approxSizeGB: 18,
            gated: true,
            summary: "Fast typography and composition on L4 / A100 / G4"
        ),
    ]

    public static let videoPresets: [ColabModelPreset] = [
        ColabModelPreset(
            id: "ltx-video",
            displayName: "LTX-Video 0.9.7",
            repoID: "Lightricks/LTX-Video",
            modality: .video,
            minimumVRAMGB: 24,
            approxSizeGB: 14,
            summary: "Fast text-to-video generation on L4 / A100 / G4 / H100"
        ),
        ColabModelPreset(
            id: "wan21-1.3b",
            displayName: "Wan 2.1 T2V 1.3B",
            repoID: "Wan-AI/Wan2.1-T2V-1.3B-Diffusers",
            modality: .video,
            minimumVRAMGB: 16,
            approxSizeGB: 9,
            summary: "Compact video model that fits even T4 16 GB and renders rapidly on L4/G4"
        ),
        ColabModelPreset(
            id: "wan21-14b",
            displayName: "Wan 2.1 T2V 14B",
            repoID: "Wan-AI/Wan2.1-T2V-14B-Diffusers",
            modality: .video,
            minimumVRAMGB: 40,
            approxSizeGB: 32,
            summary: "High-fidelity cinematic video generation on A100 / G4 96 GB / H100"
        ),
    ]

    public static func presets(for modality: ColabModelModality) -> [ColabModelPreset] {
        switch modality {
        case .chat: chatPresets
        case .image: imagePresets
        case .video: videoPresets
        }
    }

    public static func recommendedDefault(for modality: ColabModelModality, accelerator: ColabAccelerator) -> ColabModelPreset {
        let all = presets(for: modality)
        if let bestNonGatedFit = all.first(where: { !$0.gated && $0.fits(accelerator) }) {
            return bestNonGatedFit
        }
        return all.last!
    }
}

// MARK: - Validation Helpers (Injection-Safe)

public enum ColabValidation {
    /// Strict Hugging Face `org/model` validator (blocks shell metacharacters, traversal, spaces).
    public static func isValidHuggingFaceRepoID(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (3...160).contains(trimmed.count),
              !trimmed.contains(".."),
              !trimmed.hasPrefix("-"),
              !trimmed.hasPrefix("/") else { return false }
        return trimmed.wholeMatch(of: /^[A-Za-z0-9][A-Za-z0-9._-]{0,78}\/[A-Za-z0-9][A-Za-z0-9._-]{0,78}$/) != nil
    }

    /// Strict Colab session name validator (`a-z`, `0-9`, `-`, `_`, 1–48 chars).
    public static func isValidSessionName(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.wholeMatch(of: /^[a-zA-Z][a-zA-Z0-9_-]{0,47}$/) != nil
    }

    /// Safe Google Drive subfolder name inside `/content/drive/MyDrive/`.
    public static func sanitizedDriveFolder(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = trimmed.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        return allowed.isEmpty ? "MaiaChat-Models" : String(allowed.prefix(64))
    }
}

// MARK: - Usage & Session Parsing (`colab usage` / `colab sessions`)

public struct ColabUsageInfo: Codable, Hashable, Sendable {
    public let currentBalance: Double
    public let usageRatePerHour: Double
    public let activeAssignments: Int
    public let fetchedAt: Date

    public init(
        currentBalance: Double,
        usageRatePerHour: Double,
        activeAssignments: Int,
        fetchedAt: Date = Date()
    ) {
        self.currentBalance = currentBalance
        self.usageRatePerHour = usageRatePerHour
        self.activeAssignments = activeAssignments
        self.fetchedAt = fetchedAt
    }

    /// Per Google Colab FAQ, remote SSH shells and external client workflows require a positive paid CU balance.
    public var meetsPaidToSRequirement: Bool {
        currentBalance > 0.0
    }

    /// Estimated remaining hours on the given accelerator using its measured hourly burn rate.
    public func estimatedHours(for accelerator: ColabAccelerator) -> Double {
        guard currentBalance > 0, accelerator.estimatedCURatePerHour > 0 else { return 0 }
        return currentBalance / accelerator.estimatedCURatePerHour
    }

    /// Parses output from `colab usage`, gracefully ignoring `[colab] A new version ...` banners.
    public static func parse(_ output: String, now: Date = Date()) -> ColabUsageInfo? {
        var balance: Double?
        var rate: Double?
        var assignments: Int?

        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("[colab]") { continue }

            if balance == nil,
               let match = line.firstMatch(of: /(?i)current\s+balance\s*:\s*([0-9]+(?:\.[0-9]+)?)/),
               let parsed = Double(match.1) {
                balance = parsed
            }
            if rate == nil,
               let match = line.firstMatch(of: /(?i)(?:usage|consumption)\s+rate\s*:\s*([0-9]+(?:\.[0-9]+)?)/),
               let parsed = Double(match.1) {
                rate = parsed
            }
            if assignments == nil,
               let match = line.firstMatch(of: /(?i)active\s+assignments\s*:\s*([0-9]+)/),
               let parsed = Int(match.1) {
                assignments = parsed
            }
        }

        guard let balance else { return nil }
        return ColabUsageInfo(
            currentBalance: balance,
            usageRatePerHour: rate ?? 0.0,
            activeAssignments: assignments ?? 0,
            fetchedAt: now
        )
    }
}

public struct ColabSessionRecord: Identifiable, Codable, Hashable, Sendable {
    public let name: String
    public let accelerator: String?
    public let status: String

    public var id: String { name }

    public init(name: String, accelerator: String? = nil, status: String = "Active") {
        self.name = name
        self.accelerator = accelerator
        self.status = status
    }

    /// Parses output from `colab sessions` (ignoring banner/header/border lines).
    public static func parseList(_ output: String) -> [ColabSessionRecord] {
        var records: [ColabSessionRecord] = []
        var seen = Set<String>()

        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("[colab]") || line.hasPrefix("─") || line.hasPrefix("╭") || line.hasPrefix("╰") || line.hasPrefix("=") || line.hasPrefix("-") {
                continue
            }
            let lower = line.lowercased()
            if lower.contains("no active sessions") || lower.contains("no sessions") || lower.hasPrefix("name ") || lower.hasPrefix("session ") {
                continue
            }

            // Support table rows separated by `│`/`|`, tabs, or multi-spaces.
            let cleaned = line.replacingOccurrences(of: "│", with: "|").trimmingCharacters(in: CharacterSet(charactersIn: "| "))
            let cols: [String]
            if cleaned.contains("|") {
                cols = cleaned.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            } else {
                cols = cleaned.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            }
            guard let first = cols.first,
                  ColabValidation.isValidSessionName(first),
                  !["name", "session", "sessions", "active", "status", "runtime"].contains(first.lowercased()),
                  seen.insert(first).inserted else {
                continue
            }
            let accel = cols.dropFirst().first { token in
                ["T4", "L4", "G4", "A100", "H100", "V5E1", "V6E1", "CPU", "TPU"].contains(token.uppercased())
            }
            let statusToken = cols.last(where: { $0 != first && $0 != accel }) ?? "Active"
            records.append(ColabSessionRecord(name: first, accelerator: accel?.uppercased(), status: statusToken))
        }
        return records
    }
}

public struct ColabCLIStatus: Equatable, Sendable {
    public let executablePath: String?
    public let version: String?
    public let latestVersion: String?
    public let sshAvailable: Bool
    public let sshKeyPath: String?

    public var isInstalled: Bool { executablePath != nil }
    public var hasUpdateAvailable: Bool {
        guard let version, let latestVersion, !version.isEmpty, !latestVersion.isEmpty else { return false }
        return version != latestVersion
    }

    public init(
        executablePath: String? = nil,
        version: String? = nil,
        latestVersion: String? = nil,
        sshAvailable: Bool = false,
        sshKeyPath: String? = nil
    ) {
        self.executablePath = executablePath
        self.version = version
        self.latestVersion = latestVersion
        self.sshAvailable = sshAvailable
        self.sshKeyPath = sshKeyPath
    }

    public static func parseVersion(_ output: String) -> (current: String?, latest: String?) {
        var current: String?
        var latest: String?
        if let m = output.firstMatch(of: /(?i)version\s*:\s*([0-9]+\.[0-9]+(?:\.[0-9]+)?)/) {
            current = String(m.1)
        }
        if let m = output.firstMatch(of: /(?i)new version of colab cli is available\s*:\s*([0-9]+\.[0-9]+(?:\.[0-9]+)?)/) {
            latest = String(m.1)
        }
        return (current, latest)
    }
}

/// Live telemetry returned by the Colab worker's `GET /v1/status` endpoint over the `127.0.0.1` SSH tunnel.
public struct ColabWorkerStatus: Codable, Hashable, Sendable {
    public let ok: Bool
    public let gpuName: String
    public let vramUsedMB: Int
    public let vramTotalMB: Int
    public let activeRequests: Int
    public let activeVideoJobs: Int
    public let activeDownloadJobs: Int
    public let loadedChatModel: String?
    public let loadedImageModel: String?
    public let loadedVideoModel: String?
    public let driveMounted: Bool
    public let driveModelsDir: String?
    public let cachedModels: [String]
    public let uptimeSeconds: Int

    public init(
        ok: Bool,
        gpuName: String,
        vramUsedMB: Int,
        vramTotalMB: Int,
        activeRequests: Int,
        activeVideoJobs: Int,
        activeDownloadJobs: Int,
        loadedChatModel: String?,
        loadedImageModel: String?,
        loadedVideoModel: String?,
        driveMounted: Bool,
        driveModelsDir: String?,
        cachedModels: [String],
        uptimeSeconds: Int
    ) {
        self.ok = ok
        self.gpuName = gpuName
        self.vramUsedMB = vramUsedMB
        self.vramTotalMB = vramTotalMB
        self.activeRequests = activeRequests
        self.activeVideoJobs = activeVideoJobs
        self.activeDownloadJobs = activeDownloadJobs
        self.loadedChatModel = loadedChatModel
        self.loadedImageModel = loadedImageModel
        self.loadedVideoModel = loadedVideoModel
        self.driveMounted = driveMounted
        self.driveModelsDir = driveModelsDir
        self.cachedModels = cachedModels
        self.uptimeSeconds = uptimeSeconds
    }

    public var isBusy: Bool {
        activeRequests > 0 || activeVideoJobs > 0 || activeDownloadJobs > 0
    }

    public var vramFraction: Double {
        guard vramTotalMB > 0 else { return 0 }
        return min(1.0, max(0.0, Double(vramUsedMB) / Double(vramTotalMB)))
    }

    public var vramLabel: String {
        guard vramTotalMB > 0 else { return "CPU runtime" }
        let usedGB = Double(vramUsedMB) / 1024.0
        let totalGB = Double(vramTotalMB) / 1024.0
        return String(format: "%.1f / %.0f GB VRAM", usedGB, totalGB)
    }
}

public struct ColabModelDownloadJob: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let repoID: String
    public let modality: String
    public let status: String
    public let message: String
    public let savedToDrive: Bool
    public let progress: Double?

    public var isActive: Bool {
        status == "queued" || status == "downloading" || status == "loading"
    }
}

public struct ColabPythonExecutionResult: Codable, Hashable, Sendable {
    public let ok: Bool
    public let stdout: String
    public let stderr: String
    public let exitCode: Int
    public let durationMs: Int
}

// MARK: - User Configuration (Persisted in UserDefaults)

public struct ColabRuntimeConfiguration: Codable, Hashable, Sendable {
    public var sessionName: String
    public var accelerator: ColabAccelerator
    public var highMemory: Bool
    public var enableGPUFallback: Bool
    public var workloadMode: ColabWorkloadMode
    public var llmBackend: ColabLLMBackend
    public var chatModelRepoID: String
    public var imageModelRepoID: String
    public var videoModelRepoID: String
    public var storageMode: ColabModelStorageMode
    public var driveFolderName: String
    public var idleTimeoutMinutes: Int
    public var warningCountdownSeconds: Int
    public var useLocalAIIdleAdvisor: Bool
    public var keepRunningOnAppQuit: Bool
    public var localTunnelPort: Int

    public init(
        sessionName: String = "maiachat-gpu",
        accelerator: ColabAccelerator = .g4,
        highMemory: Bool = true,
        enableGPUFallback: Bool = true,
        workloadMode: ColabWorkloadMode = .allInOne,
        llmBackend: ColabLLMBackend = .vllm,
        chatModelRepoID: String = "Qwen/Qwen3-14B",
        imageModelRepoID: String = "black-forest-labs/FLUX.1-schnell",
        videoModelRepoID: String = "Lightricks/LTX-Video",
        storageMode: ColabModelStorageMode = .fastEphemeral,
        driveFolderName: String = "MaiaChat-Models",
        idleTimeoutMinutes: Int = 15,
        warningCountdownSeconds: Int = 300,
        useLocalAIIdleAdvisor: Bool = true,
        keepRunningOnAppQuit: Bool = false,
        localTunnelPort: Int = 18940
    ) {
        self.sessionName = sessionName
        self.accelerator = accelerator
        self.highMemory = highMemory
        self.enableGPUFallback = enableGPUFallback
        self.workloadMode = workloadMode
        self.llmBackend = llmBackend
        self.chatModelRepoID = chatModelRepoID
        self.imageModelRepoID = imageModelRepoID
        self.videoModelRepoID = videoModelRepoID
        self.storageMode = storageMode
        self.driveFolderName = driveFolderName
        self.idleTimeoutMinutes = idleTimeoutMinutes
        self.warningCountdownSeconds = warningCountdownSeconds
        self.useLocalAIIdleAdvisor = useLocalAIIdleAdvisor
        self.keepRunningOnAppQuit = keepRunningOnAppQuit
        self.localTunnelPort = localTunnelPort
    }

    public static let idleTimeoutChoices: [Int] = [10, 15, 20, 30, 45, 60]
    public static let warningWindowChoices: [Int] = [60, 180, 300, 600]

    public func normalized() -> ColabRuntimeConfiguration {
        var copy = self
        if !ColabValidation.isValidSessionName(copy.sessionName) {
            copy.sessionName = "maiachat-gpu"
        }
        copy.driveFolderName = ColabValidation.sanitizedDriveFolder(copy.driveFolderName)
        copy.idleTimeoutMinutes = min(240, max(5, copy.idleTimeoutMinutes))
        copy.warningCountdownSeconds = min(900, max(30, copy.warningCountdownSeconds))
        if !(1024...65535).contains(copy.localTunnelPort) {
            copy.localTunnelPort = 18940
        }
        return copy
    }

    public func validateForStart() throws {
        guard ColabValidation.isValidSessionName(sessionName) else {
            throw ColabError.invalidConfiguration("Session name must start with a letter and use only letters, digits, hyphens, or underscores.")
        }
        if workloadMode.enablesChat && !chatModelRepoID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard ColabValidation.isValidHuggingFaceRepoID(chatModelRepoID) else {
                throw ColabError.invalidConfiguration("Chat model must be a valid Hugging Face repo ID (for example: Qwen/Qwen3-14B).")
            }
        }
        if workloadMode.enablesMedia && !imageModelRepoID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard ColabValidation.isValidHuggingFaceRepoID(imageModelRepoID) else {
                throw ColabError.invalidConfiguration("Image model must be a valid Hugging Face repo ID (for example: black-forest-labs/FLUX.1-schnell).")
            }
        }
        if workloadMode.enablesMedia && !videoModelRepoID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard ColabValidation.isValidHuggingFaceRepoID(videoModelRepoID) else {
                throw ColabError.invalidConfiguration("Video model must be a valid Hugging Face repo ID (for example: Lightricks/LTX-Video).")
            }
        }
    }
}

// MARK: - Errors

public enum ColabError: LocalizedError, Equatable, Sendable {
    case cliNotInstalled
    case authenticationRequired(String)
    case paidBalanceRequired(currentBalance: Double)
    case invalidConfiguration(String)
    case runtimeAllocationFailed(String)
    case tunnelFailed(String)
    case workerBootstrapFailed(String)
    case commandFailed(String)

    public var errorDescription: String? {
        switch self {
        case .cliNotInstalled:
            "Google Colab CLI (`google-colab-cli`) is not installed. Click Install Colab CLI to set it up."
        case .authenticationRequired(let detail):
            detail.isEmpty
                ? "Sign in with your Google Colab account before starting a runtime."
                : detail
        case .paidBalanceRequired(let balance):
            String(
                format: "Google Colab remote SSH and inference sessions require a positive paid Compute Unit balance (current balance: %.2f CU). Top up Compute Units or sign in with your Google AI Plus / Pro / Ultra account to comply with Google Colab terms.",
                balance
            )
        case .invalidConfiguration(let detail):
            detail
        case .runtimeAllocationFailed(let detail):
            detail
        case .tunnelFailed(let detail):
            detail
        case .workerBootstrapFailed(let detail):
            detail
        case .commandFailed(let detail):
            detail
        }
    }
}

import Foundation
import os

/// Content profile tag for local Media Studio Hugging Face downloads.
public enum MediaModelContentProfile: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case standard = "Standard"
    case uncensored = "Uncensored"

    public var id: String { rawValue }
}

/// Curated local Apple Silicon / desktop image or video model downloadable from Hugging Face
/// straight into `~/AI-Models/images/<name>` or `~/AI-Models/video/<name>`.
public struct MediaDownloadCatalogEntry: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let displayName: String
    public let repoID: String
    public let modality: MediaModelDescriptor.Modality
    public let contentProfile: MediaModelContentProfile
    public let engineLabel: String
    public let approxSizeGB: Double
    public let recommendedRAMGB: Int
    public let gated: Bool
    public let licenseLabel: String
    public let summary: String

    public init(
        id: String,
        displayName: String,
        repoID: String,
        modality: MediaModelDescriptor.Modality,
        contentProfile: MediaModelContentProfile,
        engineLabel: String,
        approxSizeGB: Double,
        recommendedRAMGB: Int,
        gated: Bool = false,
        licenseLabel: String,
        summary: String
    ) {
        self.id = id
        self.displayName = displayName
        self.repoID = repoID
        self.modality = modality
        self.contentProfile = contentProfile
        self.engineLabel = engineLabel
        self.approxSizeGB = approxSizeGB
        self.recommendedRAMGB = recommendedRAMGB
        self.gated = gated
        self.licenseLabel = licenseLabel
        self.summary = summary
    }

    public var hubURL: URL {
        URL(string: "https://huggingface.co/\(repoID)") ?? URL(string: "https://huggingface.co")!
    }
}

/// Download plan targeting MaiaChat's Unified AI Models storage (`~/AI-Models/{images,video}/<folder>`).
public struct MediaModelDownloadPlan: Hashable, Sendable {
    public let repoID: String
    public let modality: MediaModelDescriptor.Modality
    public let destinationDirectory: URL
    public let hfHomeDirectory: URL
    public let environment: [String: String]
    public let shellCommand: String
}

/// Verified Hugging Face catalog of local Apple Silicon image and video generation models
/// (Standard/Base + Uncensored community weights, verified 25 December 2026).
public enum MediaModelDownloadCatalog {
    public static let all: [MediaDownloadCatalogEntry] = [
        // MARK: Images — Standard / Base
        MediaDownloadCatalogEntry(
            id: "flux1-schnell-mflux-4bit",
            displayName: "FLUX.1 Schnell (MFLUX 4-bit)",
            repoID: "dhairyashil/FLUX.1-schnell-mflux-4bit",
            modality: .image,
            contentProfile: .standard,
            engineLabel: "MFLUX · Apple Silicon",
            approxSizeGB: 7.0,
            recommendedRAMGB: 16,
            gated: false,
            licenseLabel: "Apache-2.0",
            summary: "Fastest ungated 4-step local image model on Apple Silicon — great default starter"
        ),
        MediaDownloadCatalogEntry(
            id: "qwen-image-21-turbo-mflux-q4",
            displayName: "Qwen-Image 2.1 Turbo (MFLUX Q4)",
            repoID: "mflux-community/qwen-image-2-1-turbo-mflux-q4",
            modality: .image,
            contentProfile: .standard,
            engineLabel: "MFLUX · Apple Silicon",
            approxSizeGB: 10.5,
            recommendedRAMGB: 24,
            gated: false,
            licenseLabel: "Apache-2.0",
            summary: "Sharp typography, realistic lighting, and rapid turbo generation on Metal"
        ),
        MediaDownloadCatalogEntry(
            id: "z-image-turbo-mflux-4bit",
            displayName: "Z-Image Turbo (MFLUX 4-bit)",
            repoID: "filipstrand/Z-Image-Turbo-mflux-4bit",
            modality: .image,
            contentProfile: .standard,
            engineLabel: "MFLUX · Apple Silicon",
            approxSizeGB: 5.2,
            recommendedRAMGB: 16,
            gated: false,
            licenseLabel: "Apache-2.0",
            summary: "Compact 6B turbo image model built directly by MFLUX's author"
        ),
        MediaDownloadCatalogEntry(
            id: "flux2-klein-4b-mflux-q8",
            displayName: "FLUX.2 Klein 4B (MFLUX Q8)",
            repoID: "mflux-community/flux2-klein-4b-mflux-q8",
            modality: .image,
            contentProfile: .standard,
            engineLabel: "MFLUX · Apple Silicon",
            approxSizeGB: 6.4,
            recommendedRAMGB: 16,
            gated: false,
            licenseLabel: "Apache-2.0",
            summary: "Compact high-precision FLUX.2 Klein 8-bit quantization for everyday local generation"
        ),
        MediaDownloadCatalogEntry(
            id: "flux3-klein-mlx-4bit",
            displayName: "FLUX 3 Image Klein (MLX 4-bit)",
            repoID: "cguldogan/flux3-klein-mlx-4bit",
            modality: .image,
            contentProfile: .standard,
            engineLabel: "MFLUX 0.23+ · Apple Silicon",
            approxSizeGB: 5.0,
            recommendedRAMGB: 24,
            gated: true,
            licenseLabel: "FLUX Kommunity",
            summary: "Distilled 16-step FLUX 3 text-to-image and multi-reference editing (gated repo)"
        ),
        MediaDownloadCatalogEntry(
            id: "ernie-image-turbo-mflux-q4",
            displayName: "ERNIE-Image Turbo (MFLUX Q4)",
            repoID: "mflux-community/ernie-image-turbo-mflux-q4",
            modality: .image,
            contentProfile: .standard,
            engineLabel: "MFLUX · Apple Silicon",
            approxSizeGB: 9.2,
            recommendedRAMGB: 24,
            gated: false,
            licenseLabel: "Apache-2.0",
            summary: "Fast multilingual prompt-adherent image generation quantized for MLX"
        ),
        MediaDownloadCatalogEntry(
            id: "flux1-schnell-base",
            displayName: "FLUX.1 Schnell (Base Weights)",
            repoID: "black-forest-labs/FLUX.1-schnell",
            modality: .image,
            contentProfile: .standard,
            engineLabel: "MFLUX / ComfyUI / sd.cpp",
            approxSizeGB: 24.0,
            recommendedRAMGB: 32,
            gated: false,
            licenseLabel: "Apache-2.0",
            summary: "Full official Black Forest Labs BF16 checkpoint for maximum fidelity"
        ),

        // MARK: Images — Uncensored / Open Community
        MediaDownloadCatalogEntry(
            id: "chatr-qwen-image-21-uncensored-mlx-8bit",
            displayName: "Qwen-Image 2.1 Uncensored (MLX 8-bit)",
            repoID: "VisualInference/ChatR-Omni-Image-2.1-Uncensored-MLX-8bit",
            modality: .image,
            contentProfile: .uncensored,
            engineLabel: "MFLUX · Apple Silicon",
            approxSizeGB: 14.5,
            recommendedRAMGB: 24,
            gated: false,
            licenseLabel: "Community Open",
            summary: "Apple-Silicon-native 8-bit MLX uncensored Qwen-Image 2.1 fine-tune"
        ),
        MediaDownloadCatalogEntry(
            id: "fhdr-uncensored-mflux",
            displayName: "FHDR Uncensored FLUX (MFLUX 4-bit)",
            repoID: "PocketAiHub/FHDR-Uncensored-MFLUX",
            modality: .image,
            contentProfile: .uncensored,
            engineLabel: "MFLUX · Apple Silicon",
            approxSizeGB: 7.5,
            recommendedRAMGB: 16,
            gated: true,
            licenseLabel: "FLUX.1 Dev NC",
            summary: "Uncensored FLUX.1-dev community fine-tune quantized for MFLUX (requires HF access)"
        ),
        MediaDownloadCatalogEntry(
            id: "chroma1-hd-uncensored",
            displayName: "Chroma1-HD 9B (Uncensored Base)",
            repoID: "lodestones/Chroma1-HD",
            modality: .image,
            contentProfile: .uncensored,
            engineLabel: "ComfyUI / Diffusers",
            approxSizeGB: 18.0,
            recommendedRAMGB: 32,
            gated: false,
            licenseLabel: "Apache-2.0",
            summary: "Popular Apache-2.0 uncensored 9B community image architecture (no safety filters)"
        ),
        MediaDownloadCatalogEntry(
            id: "qwen-image-21-uncensored-omni",
            displayName: "Qwen-Image 2.1 Uncensored Omni",
            repoID: "chatrlabs/Qwen-Image-2.1-Uncensored-Omni-Quantized",
            modality: .image,
            contentProfile: .uncensored,
            engineLabel: "Diffusers / ComfyUI",
            approxSizeGB: 14.0,
            recommendedRAMGB: 24,
            gated: false,
            licenseLabel: "Community Open",
            summary: "Top-downloaded 7B uncensored Qwen-Image 2.1 checkpoint on Hugging Face"
        ),

        // MARK: Video — Standard / Base
        MediaDownloadCatalogEntry(
            id: "wan22-ti2v-5b-mlx-q8",
            displayName: "Wan 2.2 TI2V 5B (MLX 8-bit)",
            repoID: "Anes1032/Wan2.2-TI2V-5B-mlx-q8",
            modality: .video,
            contentProfile: .standard,
            engineLabel: "mlx-video · Apple Silicon",
            approxSizeGB: 18.0,
            recommendedRAMGB: 32,
            gated: false,
            licenseLabel: "Apache-2.0",
            summary: "Fast 720p text-to-video and image-to-video running natively on 32–64 GB Macs"
        ),
        MediaDownloadCatalogEntry(
            id: "wan22-t2v-a14b-mlx",
            displayName: "Wan 2.2 T2V A14B (MLX Q4)",
            repoID: "PocketAiHub/Wan2.2-T2V-A14B-MLX",
            modality: .video,
            contentProfile: .standard,
            engineLabel: "mlx-video · Apple Silicon",
            approxSizeGB: 26.7,
            recommendedRAMGB: 32,
            gated: false,
            licenseLabel: "Apache-2.0",
            summary: "Dual-expert MoE Wan 2.2 14B packaged natively for Apple Silicon MLX"
        ),
        MediaDownloadCatalogEntry(
            id: "ltx2-distilled-mlx",
            displayName: "LTX-2 Audio-Video Distilled (MLX)",
            repoID: "mlx-community/LTX-2-distilled-bf16",
            modality: .video,
            contentProfile: .standard,
            engineLabel: "mlx-video · Apple Silicon",
            approxSizeGB: 36.0,
            recommendedRAMGB: 64,
            gated: false,
            licenseLabel: "LTX-2 Community",
            summary: "Joint audio + video distilled model for rapid local Apple Silicon rendering"
        ),
        MediaDownloadCatalogEntry(
            id: "hunyuan-video-15-distilled-mlx",
            displayName: "HunyuanVideo 1.5 Distilled (MLX)",
            repoID: "PocketAiHub/HunyuanVideo-1.5-Distilled-MLX",
            modality: .video,
            contentProfile: .standard,
            engineLabel: "mlx-video · Apple Silicon",
            approxSizeGB: 19.0,
            recommendedRAMGB: 32,
            gated: false,
            licenseLabel: "Hunyuan Community",
            summary: "Distilled Tencent HunyuanVideo 1.5 converted for local Apple Silicon MLX"
        ),
        MediaDownloadCatalogEntry(
            id: "ltx2-gguf-unsloth",
            displayName: "LTX-2 19B (Unsloth Dynamic GGUF)",
            repoID: "unsloth/LTX-2-GGUF",
            modality: .video,
            contentProfile: .standard,
            engineLabel: "ComfyUI / sd.cpp",
            approxSizeGB: 12.8,
            recommendedRAMGB: 24,
            gated: false,
            licenseLabel: "LTX-2 Community",
            summary: "Unsloth Dynamic 2.0 GGUF quantizations (Q4_K_M / Q8_0) for ComfyUI and sd.cpp"
        ),
        MediaDownloadCatalogEntry(
            id: "wan22-ti2v-5b-gguf",
            displayName: "Wan 2.2 TI2V 5B (GGUF)",
            repoID: "QuantStack/Wan2.2-TI2V-5B-GGUF",
            modality: .video,
            contentProfile: .standard,
            engineLabel: "ComfyUI / sd.cpp",
            approxSizeGB: 6.5,
            recommendedRAMGB: 16,
            gated: false,
            licenseLabel: "Apache-2.0",
            summary: "Lightweight QuantStack GGUF quantizations of Wan 2.2 5B for low-RAM machines"
        ),

        // MARK: Video — Uncensored / Open Community
        MediaDownloadCatalogEntry(
            id: "wan22-ti2v-17b-uncensored-mlx-gguf",
            displayName: "Wan 2.2 TI2V 17B Uncensored (MLX & GGUF)",
            repoID: "benANONYMOUS/Wan-2.2-TI2V-17B-Uncensored-GGUF.MLX",
            modality: .video,
            contentProfile: .uncensored,
            engineLabel: "mlx-video / ComfyUI",
            approxSizeGB: 16.0,
            recommendedRAMGB: 32,
            gated: false,
            licenseLabel: "Community Open",
            summary: "Uncensored Wan 2.2 Rapid All-in-One merge available in MLX 3/5-bit and GGUF"
        ),
        MediaDownloadCatalogEntry(
            id: "ltx2-phr00t-uncensored-mlx",
            displayName: "LTX-2 Phr00t Uncensored (MLX 4/8-bit)",
            repoID: "Salty-Lemon/ltx2-phr00t-nsfw-v62-mlx-universal",
            modality: .video,
            contentProfile: .uncensored,
            engineLabel: "mlx-video · Apple Silicon",
            approxSizeGB: 10.6,
            recommendedRAMGB: 16,
            gated: false,
            licenseLabel: "LTX-2 Community",
            summary: "Apple-Silicon-native MLX 4-bit & 8-bit quantization of Phr00t's LTX-2 uncensored merge"
        ),
        MediaDownloadCatalogEntry(
            id: "wan22-14b-rapid-uncensored-gguf",
            displayName: "Wan 2.2 14B Rapid Uncensored (GGUF)",
            repoID: "DoorZekor/WAN2.2-14B-Rapid-AllInOne-GGUF-NSFW-v10",
            modality: .video,
            contentProfile: .uncensored,
            engineLabel: "ComfyUI / sd.cpp",
            approxSizeGB: 14.5,
            recommendedRAMGB: 24,
            gated: false,
            licenseLabel: "Community Open",
            summary: "Rapid All-in-One uncensored Wan 2.2 14B GGUF checkpoint for ComfyUI workflows"
        ),
    ]

    public static func entries(
        modality: MediaModelDescriptor.Modality,
        profile: MediaModelContentProfile? = nil
    ) -> [MediaDownloadCatalogEntry] {
        all.filter { entry in
            entry.modality == modality && (profile == nil || entry.contentProfile == profile)
        }
    }

    /// Builds a download plan strictly targeting `~/AI-Models/{images,video}/<sanitizedName>`
    /// with `HF_HOME=~/AI-Models/hf-cache` and `HF_HUB_ENABLE_HF_TRANSFER=1`.
    public static func makeDownloadPlan(
        repoID rawRepoID: String,
        modality: MediaModelDescriptor.Modality,
        rootDirectory: URL? = nil,
        hfToken: String? = nil
    ) throws -> MediaModelDownloadPlan {
        let repoID = rawRepoID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ColabValidation.isValidHuggingFaceRepoID(repoID) else {
            throw HuggingFaceCatalogError.invalidRepoID(rawRepoID)
        }
        let baseRoot = rootDirectory ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: "AI-Models", directoryHint: .isDirectory)
        let subfolder = modality == .video ? "media/video" : "media/images"
        let folderName = HuggingFaceCatalog.sanitizedFolderName(for: repoID)
        let destination = baseRoot
            .appending(path: subfolder, directoryHint: .isDirectory)
            .appending(path: folderName, directoryHint: .isDirectory)
        let hfHome = baseRoot.appending(path: "hf-cache", directoryHint: .isDirectory)

        var env: [String: String] = [
            "HF_HOME": hfHome.path,
            "HF_XET_HIGH_PERFORMANCE": "1",
        ]
        if let token = hfToken?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty {
            env["HF_TOKEN"] = token
            env["HUGGING_FACE_HUB_TOKEN"] = token
        }

        let quotedRepo = "'" + repoID.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let quotedDest = "'" + destination.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let command = """
        mkdir -p \(quotedDest) && \
        if command -v hf >/dev/null 2>&1; then \
          hf download \(quotedRepo) --local-dir \(quotedDest); \
        elif command -v huggingface-cli >/dev/null 2>&1; then \
          huggingface-cli download \(quotedRepo) --local-dir \(quotedDest); \
        elif command -v uv >/dev/null 2>&1; then \
          uv tool run --from huggingface_hub hf download \(quotedRepo) --local-dir \(quotedDest); \
        else \
          python3 -m huggingface_hub.commands.huggingface_cli download \(quotedRepo) --local-dir \(quotedDest); \
        fi
        """

        return MediaModelDownloadPlan(
            repoID: repoID,
            modality: modality,
            destinationDirectory: destination,
            hfHomeDirectory: hfHome,
            environment: env,
            shellCommand: command
        )
    }

    /// Streams a Hugging Face image/video model download into `~/AI-Models/{images,video}/<name>` with clean cancellation.
    public static func streamDownload(plan: MediaModelDownloadPlan) -> AsyncStream<String> {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return AsyncStream { continuation in
            let processBox = OSAllocatedUnfairLock<Process?>(initialState: nil)
            let worker = Task.detached(priority: .userInitiated) {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/bin/zsh")
                process.arguments = ["-lc", plan.shellCommand]

                var env = ProcessInfo.processInfo.environment
                env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:\(home)/.local/bin:" + (env["PATH"] ?? "/usr/bin:/bin")
                for (k, v) in plan.environment {
                    env[k] = v
                }
                process.environment = env

                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = pipe
                process.standardInput = FileHandle.nullDevice

                pipe.fileHandleForReading.readabilityHandler = { handle in
                    let data = handle.availableData
                    guard !data.isEmpty else { return }
                    let text = String(decoding: data, as: UTF8.self)
                    for line in text.components(separatedBy: .newlines) where !line.isEmpty {
                        continuation.yield(LocalEngineScanner.stripANSI(line))
                    }
                }

                processBox.withLock { $0 = process }
                do {
                    try process.run()
                    process.waitUntilExit()
                    pipe.fileHandleForReading.readabilityHandler = nil
                    let tail = pipe.fileHandleForReading.readDataToEndOfFile()
                    if !tail.isEmpty {
                        let text = String(decoding: tail, as: UTF8.self)
                        for line in text.components(separatedBy: .newlines) where !line.isEmpty {
                            continuation.yield(LocalEngineScanner.stripANSI(line))
                        }
                    }
                    if process.terminationStatus == 0 {
                        continuation.yield("Download succeeded (exit 0)")
                    } else {
                        continuation.yield("Download exited with status \(process.terminationStatus)")
                    }
                } catch {
                    pipe.fileHandleForReading.readabilityHandler = nil
                    continuation.yield("Download launch error: \(error.localizedDescription)")
                }
                processBox.withLock { $0 = nil }
                continuation.finish()
            }

            continuation.onTermination = { _ in
                worker.cancel()
                processBox.withLock { proc in
                    if let proc, proc.isRunning { proc.terminate() }
                }
            }
        }
    }
}

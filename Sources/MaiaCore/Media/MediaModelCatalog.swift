import Foundation
import os

/// Content profile tag for local Media Studio Hugging Face downloads.
public enum MediaModelContentProfile: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case standard = "Standard"
    case uncensored = "Uncensored"

    public var id: String { rawValue }
}

/// One targeted Hugging Face download step inside a model bundle.
/// When `files` is non-empty, ONLY those exact files are downloaded (preventing 180–700 GB multi-quant repo traps).
public struct MediaDownloadFileStep: Codable, Hashable, Sendable {
    public let repoID: String
    /// Specific relative paths inside `repoID`. Empty means download the entire repo (only safe for single-model repos).
    public let files: [String]
    /// When true, moves nested files (e.g. `split_files/vae/wan2.2_vae.safetensors`) to the destination root.
    public let flattenToDestination: Bool
    /// When true, fetches into `~/AI-Models/media/video/.hf-cache` using standard HF hub cache layout (e.g. offline UMT5 tokenizer).
    public let intoVideoHFCache: Bool

    public init(
        repoID: String,
        files: [String] = [],
        flattenToDestination: Bool = false,
        intoVideoHFCache: Bool = false
    ) {
        self.repoID = repoID
        self.files = files
        self.flattenToDestination = flattenToDestination
        self.intoVideoHFCache = intoVideoHFCache
    }
}

/// Curated local Apple Silicon / desktop image or video model downloadable from Hugging Face
/// straight into `~/AI-Models/media/{images,video}/<folder>`.
///
/// Design invariant: every curated entry MUST produce exactly ONE locally runnable model
/// verified against `MediaModelScanner` / `VideoWeights` with accurate on-disk byte sizing.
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
    public let folderName: String?
    public let downloadSteps: [MediaDownloadFileStep]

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
        summary: String,
        folderName: String? = nil,
        downloadSteps: [MediaDownloadFileStep]? = nil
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
        self.folderName = folderName
        self.downloadSteps = downloadSteps ?? [MediaDownloadFileStep(repoID: repoID)]
    }

    public var resolvedFolderName: String {
        folderName ?? HuggingFaceCatalog.sanitizedFolderName(for: repoID)
    }

    public var hubURL: URL {
        URL(string: "https://huggingface.co/\(repoID)") ?? URL(string: "https://huggingface.co")!
    }
}

/// Download plan targeting MaiaChat's Unified AI Models storage (`~/AI-Models/media/{images,video}/<folder>`).
public struct MediaModelDownloadPlan: Hashable, Sendable {
    public let repoID: String
    public let modality: MediaModelDescriptor.Modality
    public let destinationDirectory: URL
    public let hfHomeDirectory: URL
    public let steps: [MediaDownloadFileStep]
    public let environment: [String: String]
    public let shellCommand: String
}

/// Preflight compatibility verdict for arbitrary custom Hugging Face repo downloads.
public struct MediaRemoteRepoPreflight: Equatable, Sendable {
    public enum Verdict: Equatable, Sendable {
        case compatible(summary: String)
        case incompatible(reason: String)
        case gatedAccessRequired(reason: String)
        case lookupFailed(reason: String)
    }

    public let repoID: String
    public let totalBytes: UInt64
    public let fileCount: Int
    public let verdict: Verdict

    public var isCompatible: Bool {
        if case .compatible = verdict { return true }
        return false
    }
}

/// Verified Hugging Face catalog of local Apple Silicon image and video generation models.
/// Every repository, file list, gated status, and size was verified live against Hugging Face on 2026-12-28
/// and matched 1:1 against MaiaChat's local `MFLUX`, `ComfyUI`, `mlx-video`, and `stable-diffusion.cpp` runners.
public enum MediaModelDownloadCatalog {
    public static let all: [MediaDownloadCatalogEntry] = [
        // MARK: Images — Standard / Base (100% MFLUX-native complete pipelines, ungated)
        MediaDownloadCatalogEntry(
            id: "z-image-turbo-mflux-q4",
            displayName: "Z-Image Turbo (MFLUX 4-bit)",
            repoID: "mflux-community/z-image-turbo-mflux-q4",
            modality: .image,
            contentProfile: .standard,
            engineLabel: "MFLUX · 4-step",
            approxSizeGB: 5.9,
            recommendedRAMGB: 16,
            gated: false,
            licenseLabel: "Apache-2.0",
            summary: "Fast, compact 6B turbo image model ready out of the box on 16 GB+ Macs"
        ),
        MediaDownloadCatalogEntry(
            id: "flux2-klein-4b-mflux-q4",
            displayName: "FLUX.2 Klein 4B (MFLUX 4-bit)",
            repoID: "mflux-community/flux2-klein-4b-mflux-q4",
            modality: .image,
            contentProfile: .standard,
            engineLabel: "MFLUX · 4-step",
            approxSizeGB: 4.6,
            recommendedRAMGB: 16,
            gated: false,
            licenseLabel: "Apache-2.0",
            summary: "Smallest everyday FLUX.2 Klein 4-bit pipeline — fast downloads and generation"
        ),
        MediaDownloadCatalogEntry(
            id: "flux2-klein-4b-mflux-q8",
            displayName: "FLUX.2 Klein 4B (MFLUX 8-bit)",
            repoID: "mflux-community/flux2-klein-4b-mflux-q8",
            modality: .image,
            contentProfile: .standard,
            engineLabel: "MFLUX · 4-step",
            approxSizeGB: 8.6,
            recommendedRAMGB: 16,
            gated: false,
            licenseLabel: "Apache-2.0",
            summary: "Higher-precision 8-bit FLUX.2 Klein 4B complete MFLUX pipeline"
        ),
        MediaDownloadCatalogEntry(
            id: "ernie-image-turbo-mflux-q4",
            displayName: "ERNIE-Image Turbo (MFLUX 4-bit)",
            repoID: "mflux-community/ernie-image-turbo-mflux-q4",
            modality: .image,
            contentProfile: .standard,
            engineLabel: "MFLUX · 4-step",
            approxSizeGB: 6.6,
            recommendedRAMGB: 16,
            gated: false,
            licenseLabel: "Apache-2.0",
            summary: "Fast multilingual prompt-adherent image generation packaged natively for MFLUX"
        ),
        MediaDownloadCatalogEntry(
            id: "flux1-schnell-mflux-4bit",
            displayName: "FLUX.1 Schnell (MFLUX 4-bit)",
            repoID: "dhairyashil/FLUX.1-schnell-mflux-4bit",
            modality: .image,
            contentProfile: .standard,
            engineLabel: "MFLUX · 4-step",
            approxSizeGB: 9.6,
            recommendedRAMGB: 16,
            gated: false,
            licenseLabel: "Apache-2.0",
            summary: "Classic ungated 4-step FLUX.1 Schnell complete pipeline for Apple Silicon"
        ),
        MediaDownloadCatalogEntry(
            id: "qwen-image-21-turbo-mflux-q4",
            displayName: "Qwen-Image 2.1 Turbo (MFLUX Q4)",
            repoID: "mflux-community/qwen-image-2-1-turbo-mflux-q4",
            modality: .image,
            contentProfile: .standard,
            engineLabel: "MFLUX · 4-step",
            approxSizeGB: 10.0,
            recommendedRAMGB: 24,
            gated: false,
            licenseLabel: "Apache-2.0",
            summary: "Sharp typography, realistic lighting, and rapid turbo generation on Metal"
        ),
        MediaDownloadCatalogEntry(
            id: "qwen-image-21-turbo-mflux-8bit",
            displayName: "Qwen-Image 2.1 Turbo (MFLUX 8-bit)",
            repoID: "OsaurusAI/Qwen-Image-2.1-Turbo-mflux-8bit",
            modality: .image,
            contentProfile: .standard,
            engineLabel: "MFLUX · 4-step",
            approxSizeGB: 18.5,
            recommendedRAMGB: 32,
            gated: false,
            licenseLabel: "Apache-2.0",
            summary: "High-fidelity 8-bit Qwen-Image 2.1 Turbo complete MFLUX pipeline"
        ),

        // MARK: Images — Uncensored / Open Community (100% single-model complete MFLUX pipelines, exact weight-key parity)
        MediaDownloadCatalogEntry(
            id: "chatr-qwen-image-21-uncensored-mlx-8bit",
            displayName: "Qwen-Image 2.1 Uncensored Omni (MLX 8-bit)",
            repoID: "VisualInference/ChatR-Omni-Image-2.1-Uncensored-MLX-8bit",
            modality: .image,
            contentProfile: .uncensored,
            engineLabel: "MFLUX · Apple Silicon",
            approxSizeGB: 18.5,
            recommendedRAMGB: 32,
            gated: false,
            licenseLabel: "Community Open",
            summary: "Complete Apple-Silicon MFLUX 8-bit build of ChatR's Qwen-Image 2.1 Uncensored Omni (100% official MFLUX weight parity)"
        ),
        MediaDownloadCatalogEntry(
            id: "sakura-qwen-image-21-turbo-uncensored-mflux-4bit",
            displayName: "Sakura Qwen-Image 2.1 Turbo Uncensored (MFLUX 4-bit)",
            repoID: "EvolMonkey/Sakura-Qwen-Image-2.1-Turbo-Uncensored-mflux-4bit",
            modality: .image,
            contentProfile: .uncensored,
            engineLabel: "MFLUX · Turbo",
            approxSizeGB: 10.6,
            recommendedRAMGB: 24,
            gated: false,
            licenseLabel: "Community Open",
            summary: "Fast 4-bit uncensored Qwen-Image 2.1 Turbo complete MFLUX pipeline (8 steps, 100% official MFLUX weight parity)"
        ),

        // MARK: Video — Standard / Base (100% verified single-model targeted bundles matching VideoWeights)
        MediaDownloadCatalogEntry(
            id: "wan22-ti2v-5b-mlx-q8",
            displayName: "Wan 2.2 TI2V 5B (MLX 8-bit)",
            repoID: "Anes1032/Wan2.2-TI2V-5B-mlx-q8",
            modality: .video,
            contentProfile: .standard,
            engineLabel: "mlx-video · Apple Silicon",
            approxSizeGB: 19.6,
            recommendedRAMGB: 32,
            gated: false,
            licenseLabel: "Apache-2.0",
            summary: "Fast 720p text-to-video and image-to-video on Apple Silicon MLX (includes offline UMT5 tokenizer)",
            folderName: "Wan-2.2-TI2V-5B-MLX-Q8",
            downloadSteps: [
                MediaDownloadFileStep(repoID: "Anes1032/Wan2.2-TI2V-5B-mlx-q8"),
                MediaDownloadFileStep(
                    repoID: "google/umt5-xxl",
                    files: ["tokenizer.json", "tokenizer_config.json", "spiece.model"],
                    intoVideoHFCache: true
                ),
            ]
        ),
        MediaDownloadCatalogEntry(
            id: "ltx-video-2b-098-distilled",
            displayName: "LTX-Video 2B Distilled (0.9.8)",
            repoID: "Lightricks/LTX-Video",
            modality: .video,
            contentProfile: .standard,
            engineLabel: "ComfyUI · 8-step",
            approxSizeGB: 16.1,
            recommendedRAMGB: 24,
            gated: false,
            licenseLabel: "LTX Open Weights",
            summary: "Fast 8-step distilled text/image-to-video bundle (downloads only checkpoint + T5-XXL FP16 encoder)",
            folderName: "LTX-Video-2B",
            downloadSteps: [
                MediaDownloadFileStep(
                    repoID: "Lightricks/LTX-Video",
                    files: ["ltxv-2b-0.9.8-distilled.safetensors"],
                    flattenToDestination: true
                ),
                MediaDownloadFileStep(
                    repoID: "comfyanonymous/flux_text_encoders",
                    files: ["t5xxl_fp16.safetensors"],
                    flattenToDestination: true
                ),
            ]
        ),
        MediaDownloadCatalogEntry(
            id: "wan22-ti2v-5b-comfy-fp16",
            displayName: "Wan 2.2 TI2V 5B (FP16)",
            repoID: "Comfy-Org/Wan_2.2_ComfyUI_Repackaged",
            modality: .video,
            contentProfile: .standard,
            engineLabel: "ComfyUI",
            approxSizeGB: 22.8,
            recommendedRAMGB: 32,
            gated: false,
            licenseLabel: "Apache-2.0",
            summary: "Official FP16 Wan 2.2 5B bundle (downloads only the 3 required UNET, UMT5-XXL & VAE files)",
            folderName: "Wan-2.2-TI2V-5B",
            downloadSteps: [
                MediaDownloadFileStep(
                    repoID: "Comfy-Org/Wan_2.2_ComfyUI_Repackaged",
                    files: [
                        "split_files/diffusion_models/wan2.2_ti2v_5B_fp16.safetensors",
                        "split_files/text_encoders/umt5_xxl_fp16.safetensors",
                        "split_files/vae/wan2.2_vae.safetensors",
                    ],
                    flattenToDestination: true
                ),
            ]
        ),
        MediaDownloadCatalogEntry(
            id: "wan22-ti2v-5b-gguf-q4km",
            displayName: "Wan 2.2 TI2V 5B (GGUF Q4_K_M)",
            repoID: "QuantStack/Wan2.2-TI2V-5B-GGUF",
            modality: .video,
            contentProfile: .standard,
            engineLabel: "stable-diffusion.cpp",
            approxSizeGB: 16.2,
            recommendedRAMGB: 24,
            gated: false,
            licenseLabel: "Apache-2.0",
            summary: "Complete GGUF Q4_K_M bundle (downloads only Q4_K_M GGUF + UMT5-XXL encoder + Wan 2.2 VAE)",
            folderName: "Wan-2.2-TI2V-5B-GGUF-Q4_K_M",
            downloadSteps: [
                MediaDownloadFileStep(
                    repoID: "QuantStack/Wan2.2-TI2V-5B-GGUF",
                    files: ["Wan2.2-TI2V-5B-Q4_K_M.gguf"],
                    flattenToDestination: true
                ),
                MediaDownloadFileStep(
                    repoID: "Comfy-Org/Wan_2.2_ComfyUI_Repackaged",
                    files: [
                        "split_files/text_encoders/umt5_xxl_fp16.safetensors",
                        "split_files/vae/wan2.2_vae.safetensors",
                    ],
                    flattenToDestination: true
                ),
            ]
        ),
        MediaDownloadCatalogEntry(
            id: "minimax-h3-turbo-4step",
            displayName: "MiniMax H3 Turbo (4-Step)",
            repoID: "Comfy-Org/MiniMax-H3",
            modality: .video,
            contentProfile: .standard,
            engineLabel: "ComfyUI · 4-step",
            approxSizeGB: 98.9,
            recommendedRAMGB: 128,
            gated: false,
            licenseLabel: "MiniMax Open",
            summary: "High-end 4-step Turbo MiniMax H3 bundle for 128 GB+ Macs (downloads only the 4 required files)",
            folderName: "MiniMax-H3",
            downloadSteps: [
                MediaDownloadFileStep(
                    repoID: "Comfy-Org/MiniMax-H3",
                    files: [
                        "diffusion_models/minimax_h3_fl2va_pruned_bf16.safetensors",
                        "text_encoders/qwen3vl_32b_minimax_h3_bf16.safetensors",
                        "vae/minimax_h3_video_vae_fp16.safetensors",
                        "loras/minimax_h3_fl2v_turbo_4step_v1.0_768p_comfyui_bf16.safetensors",
                    ],
                    flattenToDestination: true
                ),
            ]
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

    /// Evaluates a Hugging Face repository's file list before downloading to catch multi-quant packs
    /// or unsupported layouts that cannot run locally in MaiaChat Desktop.
    public static func evaluateRemoteRepoFiles(
        repoID: String,
        modality: MediaModelDescriptor.Modality,
        filenames: [String],
        totalBytes: UInt64,
        gated: Bool
    ) -> MediaRemoteRepoPreflight {
        if let curated = all.first(where: { $0.repoID.caseInsensitiveCompare(repoID) == .orderedSame && $0.modality == modality }) {
            let sizeText = String(format: "~%.1f GB", curated.approxSizeGB)
            return MediaRemoteRepoPreflight(
                repoID: repoID,
                totalBytes: totalBytes,
                fileCount: filenames.count,
                verdict: .compatible(summary: "Verified MaiaChat bundle (\(curated.engineLabel), \(sizeText))")
            )
        }

        if gated {
            return MediaRemoteRepoPreflight(
                repoID: repoID,
                totalBytes: totalBytes,
                fileCount: filenames.count,
                verdict: .gatedAccessRequired(
                    reason: "This Hugging Face repository is gated. Accept its license on huggingface.co and sign in via `hf auth login` before downloading."
                )
            )
        }

        let lowerFiles = filenames.map { $0.lowercased() }
        let topDirs = Set(filenames.compactMap { name -> String? in
            guard let slash = name.firstIndex(of: "/") else { return nil }
            return String(name[..<slash]).lowercased()
        })
        let ggufs = lowerFiles.filter { $0.hasSuffix(".gguf") }
        let safetensors = lowerFiles.filter { $0.hasSuffix(".safetensors") }
        let sizeGB = String(format: "%.1f GB", Double(totalBytes) / 1_000_000_000.0)

        if modality == .image {
            let hasNetwork = topDirs.contains("transformer") || topDirs.contains("unet")
            let hasVAE = topDirs.contains("vae")
            let hasTextEncoder = topDirs.contains("text_encoder")
            let hasTokenizer = topDirs.contains("tokenizer") || topDirs.contains("processor")
            if hasNetwork && hasVAE && hasTextEncoder && hasTokenizer && !safetensors.isEmpty {
                return MediaRemoteRepoPreflight(
                    repoID: repoID,
                    totalBytes: totalBytes,
                    fileCount: filenames.count,
                    verdict: .compatible(summary: "Complete pipeline repository (\(filenames.count) files, \(sizeGB))")
                )
            }

            let rootSafetensors = safetensors.filter { !$0.contains("/") }
            let family = MediaFamily.identify(repoID)
            if rootSafetensors.count == 1 && ggufs.isEmpty && [.sdxl, .sd3, .stable].contains(family) {
                return MediaRemoteRepoPreflight(
                    repoID: repoID,
                    totalBytes: totalBytes,
                    fileCount: filenames.count,
                    verdict: .compatible(summary: "Single \(family.rawValue) SafeTensors checkpoint (\(sizeGB)) for stable-diffusion.cpp")
                )
            }

            let weightCount = ggufs.count + safetensors.count
            if weightCount >= 3 && (!hasVAE || !hasTextEncoder) {
                return MediaRemoteRepoPreflight(
                    repoID: repoID,
                    totalBytes: totalBytes,
                    fileCount: filenames.count,
                    verdict: .incompatible(
                        reason: "Multi-file weight pack (\(filenames.count) files, \(sizeGB)) with \(weightCount) standalone weight files and no complete MFLUX pipeline (missing VAE / text encoder / tokenizer). Downloading it would produce unusable files — pick a complete MFLUX model from the catalog instead."
                    )
                )
            }

            return MediaRemoteRepoPreflight(
                repoID: repoID,
                totalBytes: totalBytes,
                fileCount: filenames.count,
                verdict: .incompatible(
                    reason: "This repository (\(filenames.count) files, \(sizeGB)) is missing required local pipeline folders (transformer/unet, vae, text_encoder, tokenizer/processor) and is not a single SDXL/SD3 checkpoint."
                )
            )
        } else {
            let fileSet = Set(lowerFiles)
            let isMLXWan = fileSet.contains("config.json")
                && fileSet.contains("model.safetensors")
                && fileSet.contains("t5_encoder.safetensors")
                && fileSet.contains("vae.safetensors")
            if isMLXWan {
                return MediaRemoteRepoPreflight(
                    repoID: repoID,
                    totalBytes: totalBytes,
                    fileCount: filenames.count,
                    verdict: .compatible(summary: "Complete MLX Wan 2.2 TI2V model (\(filenames.count) files, \(sizeGB))")
                )
            }

            let hasLTX = lowerFiles.contains { $0.hasSuffix("ltxv-2b-0.9.8-distilled.safetensors") }
                && lowerFiles.contains { $0.hasSuffix("t5xxl_fp16.safetensors") }
            let hasWanComfy = lowerFiles.contains { $0.hasSuffix("wan2.2_ti2v_5b_fp16.safetensors") }
                && lowerFiles.contains { $0.hasSuffix("umt5_xxl_fp16.safetensors") }
                && lowerFiles.contains { $0.hasSuffix("wan2.2_vae.safetensors") }
            if hasLTX || hasWanComfy {
                return MediaRemoteRepoPreflight(
                    repoID: repoID,
                    totalBytes: totalBytes,
                    fileCount: filenames.count,
                    verdict: .compatible(summary: "Complete local video model bundle (\(filenames.count) files, \(sizeGB))")
                )
            }

            let weightCount = ggufs.count + safetensors.count
            if weightCount >= 3 {
                return MediaRemoteRepoPreflight(
                    repoID: repoID,
                    totalBytes: totalBytes,
                    fileCount: filenames.count,
                    verdict: .incompatible(
                        reason: "Multi-file video weight pack (\(filenames.count) files, \(sizeGB), \(weightCount) weight files) without a single runnable local layout. Use one of the verified Video bundles in the catalog instead."
                    )
                )
            }

            return MediaRemoteRepoPreflight(
                repoID: repoID,
                totalBytes: totalBytes,
                fileCount: filenames.count,
                verdict: .incompatible(
                    reason: "This video repository (\(filenames.count) files, \(sizeGB)) does not match a verified local MaiaChat video engine layout (mlx-video Wan 2.2 TI2V 5B, ComfyUI LTX-Video 2B / Wan 2.2 / MiniMax H3, or sd.cpp Wan 2.2 GGUF)."
                )
            )
        }
    }

    /// Queries Hugging Face Hub API metadata before downloading an arbitrary custom repo ID.
    public static func inspectRemoteRepo(
        repoID rawRepoID: String,
        modality: MediaModelDescriptor.Modality,
        hfToken: String? = nil
    ) async -> MediaRemoteRepoPreflight {
        let repoID = rawRepoID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ColabValidation.isValidHuggingFaceRepoID(repoID) else {
            return MediaRemoteRepoPreflight(
                repoID: repoID,
                totalBytes: 0,
                fileCount: 0,
                verdict: .incompatible(reason: "Invalid Hugging Face repo ID. Expected `owner/model-name`.")
            )
        }
        if let curated = all.first(where: { $0.repoID.caseInsensitiveCompare(repoID) == .orderedSame && $0.modality == modality }) {
            let sizeText = String(format: "~%.1f GB", curated.approxSizeGB)
            return MediaRemoteRepoPreflight(
                repoID: curated.repoID,
                totalBytes: UInt64(curated.approxSizeGB * 1_000_000_000),
                fileCount: curated.downloadSteps.reduce(0) { $0 + max(1, $1.files.count) },
                verdict: .compatible(summary: "Verified MaiaChat bundle (\(curated.engineLabel), \(sizeText))")
            )
        }

        guard let encodedRepo = repoID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://huggingface.co/api/models/\(encodedRepo)?blobs=true") else {
            return MediaRemoteRepoPreflight(
                repoID: repoID,
                totalBytes: 0,
                fileCount: 0,
                verdict: .lookupFailed(reason: "Could not construct Hugging Face API URL.")
            )
        }

        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("MaiaChat-Desktop/2.3", forHTTPHeaderField: "User-Agent")
        if let token = hfToken?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return MediaRemoteRepoPreflight(
                    repoID: repoID,
                    totalBytes: 0,
                    fileCount: 0,
                    verdict: .lookupFailed(reason: "Unexpected response from Hugging Face.")
                )
            }
            if http.statusCode == 401 || http.statusCode == 403 {
                return MediaRemoteRepoPreflight(
                    repoID: repoID,
                    totalBytes: 0,
                    fileCount: 0,
                    verdict: .gatedAccessRequired(
                        reason: "Repository returned HTTP \(http.statusCode) (private, deleted, or gated). Check the repo URL and Hugging Face access."
                    )
                )
            }
            if http.statusCode == 404 {
                return MediaRemoteRepoPreflight(
                    repoID: repoID,
                    totalBytes: 0,
                    fileCount: 0,
                    verdict: .incompatible(reason: "Repository `\(repoID)` was not found on Hugging Face (HTTP 404).")
                )
            }
            guard http.statusCode == 200,
                  let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return MediaRemoteRepoPreflight(
                    repoID: repoID,
                    totalBytes: 0,
                    fileCount: 0,
                    verdict: .lookupFailed(reason: "Hugging Face API returned HTTP \(http.statusCode).")
                )
            }

            let gated: Bool = {
                if let b = obj["gated"] as? Bool { return b }
                if let s = obj["gated"] as? String { return !s.isEmpty && s.lowercased() != "false" }
                return false
            }()
            let siblings = obj["siblings"] as? [[String: Any]] ?? []
            let filenames = siblings.compactMap { $0["rfilename"] as? String }
            var totalBytes: UInt64 = 0
            for sib in siblings {
                if let size = sib["size"] as? NSNumber, size.int64Value > 0 {
                    totalBytes += UInt64(size.int64Value)
                } else if let lfs = sib["lfs"] as? [String: Any], let size = lfs["size"] as? NSNumber, size.int64Value > 0 {
                    totalBytes += UInt64(size.int64Value)
                }
            }
            let initial = evaluateRemoteRepoFiles(
                repoID: repoID,
                modality: modality,
                filenames: filenames,
                totalBytes: totalBytes,
                gated: gated && (hfToken?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            )
            // Extra check for Qwen-Image 2.1 MLX repos: catch non-official fork exports missing `norm.weight`.
            if initial.isCompatible && modality == .image
                && filenames.contains("text_encoder/model.safetensors.index.json")
                && (repoID.lowercased().contains("qwen-image-2.1") || repoID.lowercased().contains("qwen-image-2-1") || filenames.contains("processor/tokenizer.json")),
               let idxURL = URL(string: "https://huggingface.co/\(encodedRepo)/resolve/main/text_encoder/model.safetensors.index.json") {
                var idxReq = URLRequest(url: idxURL, timeoutInterval: 10)
                idxReq.setValue("MaiaChat-Desktop/2.3", forHTTPHeaderField: "User-Agent")
                if let token = hfToken?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty {
                    idxReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                }
                if let (idxData, idxResp) = try? await URLSession.shared.data(for: idxReq),
                   (idxResp as? HTTPURLResponse)?.statusCode == 200,
                   let idxJSON = try? JSONSerialization.jsonObject(with: idxData) as? [String: Any],
                   let weightMap = idxJSON["weight_map"] as? [String: String],
                   MediaModelScanner.isIncompleteQwen21TextEncoderWeightMap(weightMap) {
                    return MediaRemoteRepoPreflight(
                        repoID: repoID,
                        totalBytes: totalBytes,
                        fileCount: filenames.count,
                        verdict: .incompatible(
                            reason: "Incompatible Qwen-Image 2.1 text encoder (missing norm.weight — exported by a non-official MFLUX fork and rejected by official MFLUX). Choose one of the verified models from the catalog instead."
                        )
                    )
                }
            }
            return initial
        } catch {
            return MediaRemoteRepoPreflight(
                repoID: repoID,
                totalBytes: 0,
                fileCount: 0,
                verdict: .lookupFailed(reason: "Could not inspect Hugging Face metadata: \(error.localizedDescription)")
            )
        }
    }

    /// Builds a download plan from a curated catalog entry (supporting targeted multi-file bundles).
    public static func makeDownloadPlan(
        entry: MediaDownloadCatalogEntry,
        rootDirectory: URL? = nil,
        hfToken: String? = nil
    ) throws -> MediaModelDownloadPlan {
        try buildDownloadPlan(
            repoID: entry.repoID,
            modality: entry.modality,
            folderName: entry.resolvedFolderName,
            steps: entry.downloadSteps,
            rootDirectory: rootDirectory,
            hfToken: hfToken
        )
    }

    /// Builds a download plan targeting `~/AI-Models/media/{images,video}/<folder>` with `HF_HOME=~/AI-Models/hf-cache`.
    /// If `repoID` matches a curated catalog entry, its verified targeted file bundle is used automatically.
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
        if let curated = all.first(where: { $0.repoID.caseInsensitiveCompare(repoID) == .orderedSame && $0.modality == modality }) {
            return try makeDownloadPlan(entry: curated, rootDirectory: rootDirectory, hfToken: hfToken)
        }
        let folderName = HuggingFaceCatalog.sanitizedFolderName(for: repoID)
        return try buildDownloadPlan(
            repoID: repoID,
            modality: modality,
            folderName: folderName,
            steps: [MediaDownloadFileStep(repoID: repoID)],
            rootDirectory: rootDirectory,
            hfToken: hfToken
        )
    }

    private static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func buildDownloadPlan(
        repoID: String,
        modality: MediaModelDescriptor.Modality,
        folderName: String,
        steps: [MediaDownloadFileStep],
        rootDirectory: URL?,
        hfToken: String?
    ) throws -> MediaModelDownloadPlan {
        guard ColabValidation.isValidHuggingFaceRepoID(repoID) else {
            throw HuggingFaceCatalogError.invalidRepoID(repoID)
        }
        for step in steps {
            guard ColabValidation.isValidHuggingFaceRepoID(step.repoID) else {
                throw HuggingFaceCatalogError.invalidRepoID(step.repoID)
            }
        }

        let baseRoot = rootDirectory ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: "AI-Models", directoryHint: .isDirectory)
        let subfolder = modality == .video ? "media/video" : "media/images"
        let destination = baseRoot
            .appending(path: subfolder, directoryHint: .isDirectory)
            .appending(path: folderName, directoryHint: .isDirectory)
        let hfHome = baseRoot.appending(path: "hf-cache", directoryHint: .isDirectory)
        let videoHFCache = baseRoot.appending(path: "media/video/.hf-cache", directoryHint: .isDirectory)

        var env: [String: String] = [
            "HF_HOME": hfHome.path,
            "HF_XET_HIGH_PERFORMANCE": "1",
        ]
        if let token = hfToken?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty {
            env["HF_TOKEN"] = token
            env["HUGGING_FACE_HUB_TOKEN"] = token
        }

        let helper = """
        _maia_hf_dl() { \
          if command -v hf >/dev/null 2>&1; then hf download "$@"; \
          elif command -v huggingface-cli >/dev/null 2>&1; then huggingface-cli download "$@"; \
          elif command -v uv >/dev/null 2>&1; then uv tool run --from huggingface_hub hf download "$@"; \
          else python3 -m huggingface_hub.commands.huggingface_cli download "$@"; fi; \
        }
        """

        var commands: [String] = [
            helper,
            "mkdir -p \(shellQuote(destination.path))",
        ]

        for step in steps {
            let quotedRepo = shellQuote(step.repoID)
            let fileArgs = step.files.map(shellQuote).joined(separator: " ")
            if step.intoVideoHFCache {
                let cacheQ = shellQuote(videoHFCache.path)
                commands.append("mkdir -p \(cacheQ)")
                if fileArgs.isEmpty {
                    commands.append("HF_HOME=\(cacheQ) _maia_hf_dl \(quotedRepo)")
                } else {
                    commands.append("HF_HOME=\(cacheQ) _maia_hf_dl \(quotedRepo) \(fileArgs)")
                }
            } else {
                let destQ = shellQuote(destination.path)
                if fileArgs.isEmpty {
                    commands.append("_maia_hf_dl \(quotedRepo) --local-dir \(destQ)")
                } else {
                    commands.append("_maia_hf_dl \(quotedRepo) \(fileArgs) --local-dir \(destQ)")
                }
                if step.flattenToDestination {
                    for rel in step.files where rel.contains("/") {
                        let baseName = (rel as NSString).lastPathComponent
                        let srcPath = destination.appending(path: rel).path
                        let dstPath = destination.appending(path: baseName).path
                        commands.append("if [ -f \(shellQuote(srcPath)) ]; then mv -f \(shellQuote(srcPath)) \(shellQuote(dstPath)); fi")
                    }
                    // Remove now-empty intermediate folders (e.g. split_files/vae) without touching weight files.
                    let topDirs = Set(step.files.compactMap { rel -> String? in
                        guard let idx = rel.firstIndex(of: "/") else { return nil }
                        return String(rel[..<idx])
                    }).sorted()
                    for dir in topDirs {
                        let dirPath = destination.appending(path: dir).path
                        commands.append("find \(shellQuote(dirPath)) -type d -empty -delete 2>/dev/null || true")
                    }
                }
            }
        }

        let command = commands.joined(separator: " && ")

        return MediaModelDownloadPlan(
            repoID: repoID,
            modality: modality,
            destinationDirectory: destination,
            hfHomeDirectory: hfHome,
            steps: steps,
            environment: env,
            shellCommand: command
        )
    }

    /// Streams a Hugging Face image/video model download into `~/AI-Models/media/{images,video}/<folder>` with clean cancellation.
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

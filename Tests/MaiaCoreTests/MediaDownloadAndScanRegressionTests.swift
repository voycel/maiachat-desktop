import CoreGraphics
import Foundation
import ImageIO
import os
import Testing
import UniformTypeIdentifiers
@testable import MaiaCore

/// Regression suite reproducing the Media Studio download & multi-file dropdown bugs:
/// 1. Multi-file weight packs (like chatrlabs' 59-file Qwen-Image pack) must collapse to 1 folder entry,
///    never flooding the Image model dropdown with 20+ individual Missing/Unsupported files.
/// 2. Curated MFLUX image models (FLUX.2 Klein, ERNIE-Image Turbo, ChatR Uncensored MLX 8-bit,
///    Qwen-Image 2.1 Heretic without model_index.json, Sakura Turbo Uncensored) must all scan as Ready.
/// 3. Curated catalog must contain ONLY verified runnable models (no multi-quant 187GB/304GB packs,
///    no 401 dead repos), and multi-component video bundles must download ONLY their required files.
struct MediaDownloadAndScanRegressionTests {
    private static let allMFLUXCommands: Set<String> = [
        "mflux-generate",
        "mflux-generate-flux2",
        "mflux-generate-flux3",
        "mflux-generate-krea2",
        "mflux-generate-ideogram4",
        "mflux-generate-qwen",
        "mflux-generate-qwen-2.1",
        "mflux-generate-z-image",
        "mflux-generate-z-image-turbo",
        "mflux-generate-ernie-image",
        "mflux-generate-ernie-image-turbo",
        "mflux-generate-moss-image",
        "mflux-generate-fibo",
        "mflux-generate-fibo2",
        "mflux-generate-anima",
        "mflux-generate-iris",
        "mflux-generate-ming",
        "mflux-generate-boogu",
        "mflux-generate-lens",
        "sd-cli",
        "comfy-managed",
        "mlx_video.wan_2.generate",
        "ffmpeg",
    ]

    private func put(_ root: URL, _ relPath: String, _ content: String = "weights") throws {
        let url = root.appending(path: relPath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(content.utf8).write(to: url)
    }

    @Test func multiFileQuantPackCollapsesToSingleFolderEntryInsteadOfSpammingDropdown() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "media-pack-repro-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }

        let pack = "images/Qwen-Image-2.1-Uncensored-Omni-Quantized"
        // Mirror the exact real on-disk structure of chatrlabs/Qwen-Image-2.1-Uncensored-Omni-Quantized
        try put(root, "\(pack)/chatrlabs-omni-turbo-4step-fp32.safetensors")
        try put(root, "\(pack)/qwen-image-2.1-step90000-BF16.gguf")
        try put(root, "\(pack)/qwen-image-2.1-step90000-Q4_0.gguf")
        try put(root, "\(pack)/qwen-image-2.1-step90000-Q4_K_M.gguf")
        try put(root, "\(pack)/qwen-image-2.1-step90000-Q5_K_M.gguf")
        try put(root, "\(pack)/qwen-image-2.1-step90000-Q6_K.gguf")
        try put(root, "\(pack)/qwen-image-2.1-step90000-Q8_0.gguf")
        try put(root, "\(pack)/qwen-image-2.1-step90000-FP8-comfy.safetensors")
        try put(root, "\(pack)/qwen-image-2.1-step90000-INT8-ConvRot-comfy.safetensors")
        try put(root, "\(pack)/qwen-image-2.1-step90000-NVFP4-comfy.safetensors")
        try put(root, "\(pack)/omni_v0.2/qwen-image-2.1-omni-v0.2-Q4_K_M.gguf")
        try put(root, "\(pack)/omni_v0.2/qwen-image-2.1-omni-v0.2-Q8_0.gguf")
        try put(root, "\(pack)/omni_v0.2/chatrlabs-omni-turbo-v0.2-4step-fp32.safetensors")
        try put(root, "\(pack)/qwen-image-2.1-step90000-NF4-bnb/config.json", #"{"_class_name":"QwenImage21Transformer2DModel"}"#)
        try put(root, "\(pack)/qwen-image-2.1-step90000-NF4-bnb/diffusion_pytorch_model.safetensors")

        // Also place one real ready MFLUX model alongside it
        let ready = "images/qwen-image-2-1-turbo-mflux-q4"
        try put(root, "\(ready)/model_index.json", #"{"_class_name":"QwenImage21Pipeline","processor":["transformers","Qwen3VLProcessor"]}"#)
        try put(root, "\(ready)/transformer/0.safetensors")
        try put(root, "\(ready)/text_encoder/0.safetensors")
        try put(root, "\(ready)/vae/0.safetensors")
        try put(root, "\(ready)/processor/tokenizer.json", "{}")

        let scanner = MediaModelScanner(
            roots: [root.appending(path: "images")],
            commands: Self.allMFLUXCommands,
            available: .max
        )
        let models = scanner.scan()

        // Must be exactly 2 entries total: 1 Ready model + 1 collapsed folder entry for the broken pack (NOT 16!)
        #expect(models.count == 2)
        #expect(models.filter { $0.status == .ready }.count == 1)
        let collapsed = try #require(models.first { $0.status != .ready })
        #expect(collapsed.name == "Qwen-Image-2.1-Uncensored-Omni-Quantized")
        #expect(collapsed.url.lastPathComponent == "Qwen-Image-2.1-Uncensored-Omni-Quantized")
    }

    @Test func allCuratedMFLUXImageLayoutsScanAsReadyWithValidCommands() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "media-mflux-layouts-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }

        // 1. FLUX.2 Klein 4B (single text_encoder + tokenizer, no model_index.json)
        let flux2 = "images/flux2-klein-4b-mflux-q4"
        try put(root, "\(flux2)/transformer/0.safetensors")
        try put(root, "\(flux2)/text_encoder/0.safetensors")
        try put(root, "\(flux2)/vae/0.safetensors")
        try put(root, "\(flux2)/tokenizer/tokenizer.json", "{}")

        // 2. ERNIE-Image Turbo (mflux_model_config.json, single text_encoder + tokenizer)
        let ernie = "images/ernie-image-turbo-mflux-q4"
        try put(root, "\(ernie)/mflux_model_config.json", #"{"model_name":"baidu/ERNIE-Image-Turbo","base_model":"baidu/ERNIE-Image-Turbo"}"#)
        try put(root, "\(ernie)/transformer/0.safetensors")
        try put(root, "\(ernie)/text_encoder/0.safetensors")
        try put(root, "\(ernie)/vae/0.safetensors")
        try put(root, "\(ernie)/tokenizer/tokenizer.json", "{}")

        // 3. ChatR-Omni-Image-2.1-Uncensored-MLX-8bit (folder name does NOT say "qwen-image", has model_index.json + mflux_model.json)
        let chatr = "images/ChatR-Omni-Image-2.1-Uncensored-MLX-8bit"
        try put(root, "\(chatr)/model_index.json", #"{"_class_name":"QwenImage21Pipeline","processor":["transformers","Qwen3VLProcessor"]}"#)
        try put(root, "\(chatr)/mflux_model.json", #"{"base_model":"qwen-image-2.1","quantize":8}"#)
        try put(root, "\(chatr)/transformer/0.safetensors")
        try put(root, "\(chatr)/text_encoder/0.safetensors")
        try put(root, "\(chatr)/vae/0.safetensors")
        try put(root, "\(chatr)/processor/tokenizer.json", "{}")

        // 4. Qwen-Image-2.1 without model_index.json, valid processor/ and complete norm.weight
        let completeNoIndex = "images/Qwen-Image-2.1-Valid-mlx-4bit"
        try put(root, "\(completeNoIndex)/transformer/config.json", #"{"_class_name":"QwenImage21Transformer2DModel"}"#)
        try put(root, "\(completeNoIndex)/transformer/0.safetensors")
        try put(root, "\(completeNoIndex)/text_encoder/0.safetensors")
        try put(root, "\(completeNoIndex)/text_encoder/model.safetensors.index.json", #"{"weight_map":{"language_model.layers.0.input_layernorm.weight":"0.safetensors","language_model.norm.weight":"0.safetensors"}}"#)
        try put(root, "\(completeNoIndex)/vae/0.safetensors")
        try put(root, "\(completeNoIndex)/processor/tokenizer.json", "{}")

        let scanner = MediaModelScanner(
            roots: [root.appending(path: "images")],
            commands: Self.allMFLUXCommands,
            available: .max
        )
        let models = scanner.scan()

        #expect(models.count == 4)
        for model in models {
            #expect(model.status == .ready, "Expected \(model.name) to be Ready, got \(model.status.rawValue): \(model.detail)")
            #expect(model.compatibleEngines == [.mflux])
            #expect(model.commandName != nil)
        }
        let flux2Model = try #require(models.first { $0.name == "flux2-klein-4b-mflux-q4" })
        #expect(flux2Model.mfluxBase == "flux2-klein-4b")
        #expect(flux2Model.commandName == "mflux-generate-flux2")

        let ernieModel = try #require(models.first { $0.name == "ernie-image-turbo-mflux-q4" })
        #expect(ernieModel.mfluxBase == "ernie-image-turbo")
        #expect(ernieModel.commandName == "mflux-generate-ernie-image-turbo")

        let chatrModel = try #require(models.first { $0.name == "ChatR-Omni-Image-2.1-Uncensored-MLX-8bit" })
        #expect(chatrModel.mfluxBase == "qwen-image-2.1")
        #expect(chatrModel.commandName == "mflux-generate-qwen-2.1")

        let validNoIdx = try #require(models.first { $0.name == "Qwen-Image-2.1-Valid-mlx-4bit" })
        #expect(validNoIdx.mfluxBase == "qwen-image-2.1")
        #expect(validNoIdx.commandName == "mflux-generate-qwen-2.1")
    }

    @Test func qwen21ForkExportMissingNormWeightIsFlaggedUnsupportedAndSanitizedErrorExtractsCause() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "media-qwen21-fork-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }

        // Exact layout of vanch007/Qwen-Image-2.1-Heretic-mlx-8bit (missing language_model.norm.weight)
        let forkDir = "images/Qwen-Image-2.1-Heretic-mlx-8bit"
        try put(root, "\(forkDir)/transformer/config.json", #"{"_class_name":"QwenImage21Transformer2DModel"}"#)
        try put(root, "\(forkDir)/transformer/0.safetensors")
        try put(root, "\(forkDir)/text_encoder/0.safetensors")
        try put(root, "\(forkDir)/text_encoder/model.safetensors.index.json", #"{"weight_map":{"language_model.layers.0.input_layernorm.weight":"0.safetensors"}}"#)
        try put(root, "\(forkDir)/vae/0.safetensors")
        try put(root, "\(forkDir)/processor/tokenizer.json", "{}")

        let scanner = MediaModelScanner(
            roots: [root.appending(path: "images")],
            commands: Self.allMFLUXCommands,
            available: .max
        )
        let models = scanner.scan()
        let forkModel = try #require(models.first)
        #expect(forkModel.status == .unsupported)
        #expect(forkModel.detail.contains("norm.weight"))

        let traceback = """
        Traceback (most recent call last):
          File "/Users/alice/.local/bin/mflux-generate-qwen-2.1", line 10, in <module>
        ValueError: text_encoder checkpoint mismatch at /Users/alice/AI-Models/model: missing=['norm.weight'], unexpected=[], shapes=[]
        """
        let extracted = try #require(LocalEngineController.extractSanitizedEngineError(from: traceback))
        #expect(extracted.contains("text_encoder checkpoint mismatch"))
        #expect(extracted.contains("norm.weight"))
        #expect(!extracted.contains("/Users/alice"))
    }

    @Test func curatedCatalogContainsNoBrokenMultiQuantOrUnsupportedRepos() throws {
        let brokenRepos: Set<String> = [
            "chatrlabs/Qwen-Image-2.1-Uncensored-Omni-Quantized",
            "vanch007/Qwen-Image-2.1-Heretic-mlx-4bit",
            "vanch007/Qwen-Image-2.1-Heretic-mlx-8bit",
            "lodestones/Chroma1-HD",
            "unsloth/LTX-2-GGUF",
            "DoorZekor/WAN2.2-14B-Rapid-AllInOne-GGUF-NSFW-v10",
            "benANONYMOUS/Wan-2.2-TI2V-17B-Uncensored-GGUF.MLX",
            "Salty-Lemon/ltx2-phr00t-nsfw-v62-mlx-universal",
            "PocketAiHub/HunyuanVideo-1.5-Distilled-MLX",
            "PocketAiHub/Wan2.2-T2V-A14B-MLX",
            "mlx-community/LTX-2-distilled-bf16",
        ]
        for entry in MediaModelDownloadCatalog.all {
            #expect(!brokenRepos.contains(entry.repoID), "Broken/unrunnable repo still in catalog: \(entry.repoID)")
        }
    }

    @Test func targetedVideoBundlesDownloadOnlyRequiredFilesAndFlattenToRunnableLayout() throws {
        let tmpRoot = FileManager.default.temporaryDirectory.appending(path: "video-bundle-plans-\(UUID().uuidString)")

        let ltxEntry = try #require(MediaModelDownloadCatalog.all.first { $0.id == "ltx-video-2b-098-distilled" })
        let ltxPlan = try MediaModelDownloadCatalog.makeDownloadPlan(entry: ltxEntry, rootDirectory: tmpRoot)
        #expect(ltxPlan.destinationDirectory.lastPathComponent == "LTX-Video-2B")
        #expect(ltxPlan.shellCommand.contains("ltxv-2b-0.9.8-distilled.safetensors"))
        #expect(ltxPlan.shellCommand.contains("t5xxl_fp16.safetensors"))

        let wanFP16 = try #require(MediaModelDownloadCatalog.all.first { $0.id == "wan22-ti2v-5b-comfy-fp16" })
        let wanFP16Plan = try MediaModelDownloadCatalog.makeDownloadPlan(entry: wanFP16, rootDirectory: tmpRoot)
        #expect(wanFP16Plan.destinationDirectory.lastPathComponent == "Wan-2.2-TI2V-5B")
        #expect(wanFP16Plan.shellCommand.contains("split_files/diffusion_models/wan2.2_ti2v_5B_fp16.safetensors"))
        #expect(wanFP16Plan.shellCommand.contains("split_files/text_encoders/umt5_xxl_fp16.safetensors"))
        #expect(wanFP16Plan.shellCommand.contains("split_files/vae/wan2.2_vae.safetensors"))
        #expect(wanFP16Plan.shellCommand.contains("mv -f"))

        let wanGGUF = try #require(MediaModelDownloadCatalog.all.first { $0.id == "wan22-ti2v-5b-gguf-q4km" })
        let wanGGUFPlan = try MediaModelDownloadCatalog.makeDownloadPlan(entry: wanGGUF, rootDirectory: tmpRoot)
        #expect(wanGGUFPlan.shellCommand.contains("Wan2.2-TI2V-5B-Q4_K_M.gguf"))
        #expect(wanGGUFPlan.shellCommand.contains("umt5_xxl_fp16.safetensors"))
        #expect(wanGGUFPlan.shellCommand.contains("wan2.2_vae.safetensors"))
        // Must NOT download all 13 GGUF quants blindly
        #expect(!wanGGUFPlan.shellCommand.contains("Q8_0.gguf"))

        let wanMLX = try #require(MediaModelDownloadCatalog.all.first { $0.id == "wan22-ti2v-5b-mlx-q8" })
        let wanMLXPlan = try MediaModelDownloadCatalog.makeDownloadPlan(entry: wanMLX, rootDirectory: tmpRoot)
        #expect(wanMLXPlan.shellCommand.contains("google/umt5-xxl"))
        #expect(wanMLXPlan.shellCommand.contains("media/video/.hf-cache"))
    }

    @Test func remoteRepoPreflightRejectsMultiQuantPacksAndAcceptsCompleteMFLUXPipelines() {
        // Reject chatrlabs 59-file 187 GB multi-quant pack
        let chatrPack = MediaModelDownloadCatalog.evaluateRemoteRepoFiles(
            repoID: "chatrlabs/Qwen-Image-2.1-Uncensored-Omni-Quantized",
            modality: .image,
            filenames: [
                "README.md",
                "chatrlabs-omni-turbo-4step-fp32.safetensors",
                "qwen-image-2.1-step90000-BF16.gguf",
                "qwen-image-2.1-step90000-Q4_K_M.gguf",
                "qwen-image-2.1-step90000-Q8_0.gguf",
                "qwen-image-2.1-step90000-FP8-comfy.safetensors",
            ],
            totalBytes: 187_040_000_000,
            gated: false
        )
        #expect(!chatrPack.isCompatible)
        if case .incompatible(let reason) = chatrPack.verdict {
            #expect(reason.contains("Multi-file weight pack"))
        } else {
            Issue.record("Expected incompatible verdict for multi-quant pack")
        }

        // Accept a genuine complete MFLUX pipeline repo
        let validMFLUX = MediaModelDownloadCatalog.evaluateRemoteRepoFiles(
            repoID: "some-org/custom-qwen-image-2.1-mflux-q4",
            modality: .image,
            filenames: [
                "model_index.json",
                "transformer/0.safetensors",
                "text_encoder/0.safetensors",
                "vae/0.safetensors",
                "processor/tokenizer.json",
            ],
            totalBytes: 10_000_000_000,
            gated: false
        )
        #expect(validMFLUX.isCompatible)

        // Reject unsloth 304 GB multi-GGUF LTX-2 video pack
        let ltxPack = MediaModelDownloadCatalog.evaluateRemoteRepoFiles(
            repoID: "unsloth/LTX-2-GGUF",
            modality: .video,
            filenames: [
                "ltx-2-19b-dev-BF16.gguf",
                "ltx-2-19b-dev-Q4_K_M.gguf",
                "ltx-2-19b-dev-Q8_0.gguf",
                "vae/ltx_vae.safetensors",
            ],
            totalBytes: 303_860_000_000,
            gated: false
        )
        #expect(!ltxPack.isCompatible)
    }

    @Test func trashTargetURLResolvesSafeModelFoldersAndRejectsExternalOrHiddenPaths() {
        let fakeHome = URL(filePath: "/private/tmp/maia-trash-home")
        func makeDesc(_ path: String, remoteID: String? = nil) -> MediaModelDescriptor {
            var d = MediaModelDescriptor(
                url: URL(filePath: path),
                name: "test",
                modality: .image,
                family: .qwen,
                format: "safetensors",
                requiredComponents: [],
                estimatedBytes: 100,
                compatibleEngines: [.mflux],
                status: .ready,
                detail: "",
                mfluxBase: "qwen-image-2.1"
            )
            d.remoteID = remoteID
            return d
        }

        // Media images folder
        let imgTarget = MediaModelScanner.trashTargetURL(
            for: makeDesc("/private/tmp/maia-trash-home/AI-Models/media/images/ChatR-8bit"),
            home: fakeHome,
            environment: [:]
        )
        #expect(imgTarget?.path == "/private/tmp/maia-trash-home/AI-Models/media/images/ChatR-8bit")

        // Nested video weight file resolves up to its model folder, NOT media/video itself
        let vidTarget = MediaModelScanner.trashTargetURL(
            for: makeDesc("/private/tmp/maia-trash-home/AI-Models/media/video/Wan-2.2-TI2V-5B/wan2.2_ti2v_5B_fp16.safetensors"),
            home: fakeHome,
            environment: [:]
        )
        #expect(vidTarget?.path == "/private/tmp/maia-trash-home/AI-Models/media/video/Wan-2.2-TI2V-5B")

        // Legacy ~/AI-Models/images folder
        let legacyTarget = MediaModelScanner.trashTargetURL(
            for: makeDesc("/private/tmp/maia-trash-home/AI-Models/images/qwen-image-2-1-turbo-mflux-q4"),
            home: fakeHome,
            environment: [:]
        )
        #expect(legacyTarget?.path == "/private/tmp/maia-trash-home/AI-Models/images/qwen-image-2-1-turbo-mflux-q4")

        // HF hub snapshot resolves up to top-level models--* repo folder
        let hfTarget = MediaModelScanner.trashTargetURL(
            for: makeDesc("/private/tmp/maia-trash-home/AI-Models/hf-cache/hub/models--mflux-community--qwen-image-2-1-turbo-mflux-q4/snapshots/abc123"),
            home: fakeHome,
            environment: [:]
        )
        #expect(hfTarget?.path == "/private/tmp/maia-trash-home/AI-Models/hf-cache/hub/models--mflux-community--qwen-image-2-1-turbo-mflux-q4")

        // Hidden runtime directories, external drives, and remote models must NEVER be trashable
        #expect(MediaModelScanner.trashTargetURL(for: makeDesc("/private/tmp/maia-trash-home/AI-Models/media/video/.engines/ComfyUI"), home: fakeHome, environment: [:]) == nil)
        #expect(MediaModelScanner.trashTargetURL(for: makeDesc("/Volumes/M2HDD/LLM Models/foo"), home: fakeHome, environment: [:]) == nil)
        #expect(MediaModelScanner.trashTargetURL(for: makeDesc("/private/tmp/maia-trash-home/AI-Models/media/images/x", remoteID: "remote"), home: fakeHome, environment: [:]) == nil)
    }

    @Test func flagshipMFLUX025ArchitecturesScanReadyWithExactCommandsAndFlags() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "media-mflux025-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }

        // 1. FLUX 3 Image Klein (tokenizer embedded inside text_encoder/, no separate tokenizer/ or text_encoder_2/)
        let flux3 = "images/flux-3-image-klein-mflux-q8"
        try put(root, "\(flux3)/transformer/0.safetensors")
        try put(root, "\(flux3)/text_encoder/0.safetensors")
        try put(root, "\(flux3)/text_encoder/tokenizer.json", "{}")
        try put(root, "\(flux3)/vae/0.safetensors")

        // 2. Krea-2 Turbo (transformer shards live at root alongside text_encoder/tokenizer/vae)
        let krea2 = "images/krea-2-turbo-mflux-q8"
        try put(root, "\(krea2)/0.safetensors")
        try put(root, "\(krea2)/model.safetensors.index.json", #"{"weight_map":{"blocks.0.weight":"0.safetensors"}}"#)
        try put(root, "\(krea2)/text_encoder/0.safetensors")
        try put(root, "\(krea2)/tokenizer/tokenizer.json", "{}")
        try put(root, "\(krea2)/vae/0.safetensors")

        // 3. Ideogram 4 (includes unconditional_transformer/)
        let ideogram = "images/ideogram-4-mflux-8bit"
        try put(root, "\(ideogram)/transformer/0.safetensors")
        try put(root, "\(ideogram)/unconditional_transformer/0.safetensors", String(repeating: "x", count: 4096))
        try put(root, "\(ideogram)/text_encoder/0.safetensors")
        try put(root, "\(ideogram)/tokenizer/tokenizer.json", "{}")
        try put(root, "\(ideogram)/vae/0.safetensors")

        // 4. FLUX.2 Klein 9B (must omit --guidance flag so MFLUX distilled parser does not error)
        let flux2_9b = "images/flux2-klein-9b-mflux-q8"
        try put(root, "\(flux2_9b)/transformer/0.safetensors")
        try put(root, "\(flux2_9b)/text_encoder/0.safetensors")
        try put(root, "\(flux2_9b)/tokenizer/tokenizer.json", "{}")
        try put(root, "\(flux2_9b)/vae/0.safetensors")

        // 5. FLUX.1 Krea-dev (dual text_encoder + tokenizer)
        let kreaDev = "images/flux-1-krea-dev-mflux-q8"
        try put(root, "\(kreaDev)/transformer/0.safetensors")
        try put(root, "\(kreaDev)/text_encoder/0.safetensors")
        try put(root, "\(kreaDev)/text_encoder_2/0.safetensors")
        try put(root, "\(kreaDev)/tokenizer/tokenizer.json", "{}")
        try put(root, "\(kreaDev)/tokenizer_2/tokenizer.json", "{}")
        try put(root, "\(kreaDev)/vae/0.safetensors")

        // 6. MOSS-Image SFT & Anima Aesthetic
        let moss = "images/MOSS-Image-SFT-MLX-8bit"
        try put(root, "\(moss)/model_index.json", #"{"_class_name":"MOSSImagePipeline"}"#)
        try put(root, "\(moss)/transformer/0.safetensors")
        try put(root, "\(moss)/text_encoder/0.safetensors")
        try put(root, "\(moss)/tokenizer/tokenizer.json", "{}")
        try put(root, "\(moss)/vae/0.safetensors")

        let anima = "images/anima-aesthetic-mflux-q8"
        try put(root, "\(anima)/mflux_model.json", #"{"model_name":"anima-aesthetic"}"#)
        try put(root, "\(anima)/transformer/0.safetensors")
        try put(root, "\(anima)/text_encoder/0.safetensors")
        try put(root, "\(anima)/tokenizer/tokenizer.json", "{}")
        try put(root, "\(anima)/vae/0.safetensors")

        // 7. Non-txt2img edit utility must NOT scan as Ready for text-to-image
        let qwenEdit = "images/qwen-image-edit-2511-mflux-q8"
        try put(root, "\(qwenEdit)/transformer/0.safetensors")
        try put(root, "\(qwenEdit)/text_encoder/0.safetensors")
        try put(root, "\(qwenEdit)/tokenizer/tokenizer.json", "{}")
        try put(root, "\(qwenEdit)/vae/0.safetensors")

        let scanner = MediaModelScanner(
            roots: [root.appending(path: "images")],
            commands: Self.allMFLUXCommands,
            available: .max
        )
        let models = scanner.scan()
        let byName = Dictionary(uniqueKeysWithValues: models.map { ($0.name, $0) })

        let mFlux3 = try #require(byName["flux-3-image-klein-mflux-q8"])
        #expect(mFlux3.status == .ready)
        #expect(mFlux3.mfluxBase == "flux3-image-klein")
        #expect(mFlux3.commandName == "mflux-generate-flux3")
        #expect(mFlux3.omitsMFLUXGuidanceFlag)
        #expect(!mFlux3.supportsReferenceImage)
        #expect(mFlux3.recommendedSteps == 16)

        let mKrea2 = try #require(byName["krea-2-turbo-mflux-q8"])
        #expect(mKrea2.status == .ready)
        #expect(mKrea2.mfluxBase == "krea-2")
        #expect(mKrea2.commandName == "mflux-generate-krea2")
        #expect(mKrea2.supportsReferenceImage)
        #expect(mKrea2.recommendedSteps == 8)
        #expect(mKrea2.recommendedGuidance == 1.0)

        let mIdeogram = try #require(byName["ideogram-4-mflux-8bit"])
        #expect(mIdeogram.status == .ready)
        #expect(mIdeogram.mfluxBase == "ideogram-4-fp8")
        #expect(mIdeogram.commandName == "mflux-generate-ideogram4")
        #expect(mIdeogram.requiredComponents.contains("unconditional_transformer"))
        #expect(mIdeogram.omitsMFLUXGuidanceFlag)
        #expect(!mIdeogram.supportsReferenceImage)

        let mFlux2 = try #require(byName["flux2-klein-9b-mflux-q8"])
        #expect(mFlux2.status == .ready)
        #expect(mFlux2.mfluxBase == "flux2-klein-9b")
        #expect(mFlux2.commandName == "mflux-generate-flux2")
        #expect(mFlux2.fixedGuidance == 1)
        #expect(mFlux2.omitsMFLUXGuidanceFlag)

        var settings = MediaSettings()
        settings.prompt = "A lighthouse at dawn"
        settings.reference = root.appending(path: "ref.png")
        let flux3Req = try MediaRequest(model: mFlux3, settings: settings, commands: ["mflux-generate-flux3": URL(filePath: "/usr/bin/false")])
        let flux3Args = flux3Req.command(output: root.appending(path: "out.png")).arguments
        #expect(!flux3Args.contains("--guidance"))
        #expect(!flux3Args.contains("--image-path"))

        let flux2Req = try MediaRequest(model: mFlux2, settings: settings, commands: ["mflux-generate-flux2": URL(filePath: "/usr/bin/false")])
        let flux2Args = flux2Req.command(output: root.appending(path: "out2.png")).arguments
        #expect(!flux2Args.contains("--guidance"))
        #expect(flux2Args.contains("--image-path"))

        let mKreaDev = try #require(byName["flux-1-krea-dev-mflux-q8"])
        #expect(mKreaDev.status == .ready)
        #expect(mKreaDev.mfluxBase == "krea-dev")
        #expect(mKreaDev.commandName == "mflux-generate")

        let mMoss = try #require(byName["MOSS-Image-SFT-MLX-8bit"])
        #expect(mMoss.status == .ready)
        #expect(mMoss.mfluxBase == "moss-image-sft")
        #expect(mMoss.commandName == "mflux-generate-moss-image")

        let mAnima = try #require(byName["anima-aesthetic-mflux-q8"])
        #expect(mAnima.status == .ready)
        #expect(mAnima.mfluxBase == "anima-aesthetic")
        #expect(mAnima.commandName == "mflux-generate-anima")

        let mEdit = try #require(byName["qwen-image-edit-2511-mflux-q8"])
        #expect(mEdit.status == .unsupported)

        // Ensure chat LLM names aren't accidentally misclassified as image families
        for chatID in ["Anima-7B-Chat", "Iris-LLM-8B", "MOSS-Chat-7B", "Ming-LLM-16B", "Fibonacci-8B"] {
            #expect(LocalModelEntry.isChatCapableModelID(chatID), "Chat model \(chatID) should remain chat-capable")
        }
        for imgID in ["FLUX-3-Image-Klein", "Krea-2-Turbo", "Ideogram-4-fp8", "MOSS-Image-SFT"] {
            #expect(!LocalModelEntry.isChatCapableModelID(imgID), "Image model \(imgID) should be filtered from chat")
        }
    }

    @Test func hubTop50FilteringRanksByDownloadsOrLikesAndExcludesUtilities() {
        let items: [MediaHubModelItem] = [
            .init(repoID: "mflux-community/flux-3-image-klein-mflux-q8", downloads: 38_585, likes: 5, gated: false, modality: .image, tags: ["mflux"], engineHint: "MFLUX"),
            .init(repoID: "mflux-community/FLUX-3-IMAGE-KLEIN-MFLUX-Q8", downloads: 100, likes: 1, gated: false, modality: .image, tags: ["mflux"], engineHint: "MFLUX"),
            .init(repoID: "mflux-community/qwen-image-edit-2511-mflux-q8", downloads: 99_000, likes: 50, gated: false, modality: .image, tags: ["mflux"], engineHint: "MFLUX"),
            .init(repoID: "vanch007/Qwen-Image-2.1-Heretic-mlx-8bit", downloads: 50_000, likes: 40, gated: false, modality: .image, tags: ["mlx"], engineHint: "MLX"),
            .init(repoID: "filipstrand/FLUX.1-Krea-dev-mflux-4bit", downloads: 1_958, likes: 25, gated: false, modality: .image, tags: ["mflux"], engineHint: "MFLUX"),
            .init(repoID: "mflux-community/krea-2-turbo-mflux-q8", downloads: 23_348, likes: 12, gated: false, modality: .image, tags: ["mflux"], engineHint: "MFLUX"),
        ]

        let byDownloads = MediaModelDownloadCatalog.filterAndRankHubModels(items, modality: .image, sort: .downloads, limit: 50)
        #expect(byDownloads.map(\.repoID) == [
            "mflux-community/flux-3-image-klein-mflux-q8",
            "mflux-community/krea-2-turbo-mflux-q8",
            "filipstrand/FLUX.1-Krea-dev-mflux-4bit",
        ])

        let byLikes = MediaModelDownloadCatalog.filterAndRankHubModels(items, modality: .image, sort: .likes, limit: 2)
        #expect(byLikes.map(\.repoID) == [
            "filipstrand/FLUX.1-Krea-dev-mflux-4bit",
            "mflux-community/krea-2-turbo-mflux-q8",
        ])

        // Preflight accepts FLUX 3 (embedded tokenizer in text_encoder/) and Krea-2 (root transformer shards), rejects edits & Heretic fork
        let flux3Check = MediaModelDownloadCatalog.evaluateRemoteRepoFiles(
            repoID: "custom-org/flux-3-custom-q8",
            modality: .image,
            filenames: ["transformer/0.safetensors", "text_encoder/0.safetensors", "text_encoder/tokenizer.json", "vae/0.safetensors"],
            totalBytes: 9_900_000_000,
            gated: false
        )
        #expect(flux3Check.isCompatible)

        let krea2Check = MediaModelDownloadCatalog.evaluateRemoteRepoFiles(
            repoID: "custom-org/krea-2-custom-q8",
            modality: .image,
            filenames: ["0.safetensors", "model.safetensors.index.json", "text_encoder/0.safetensors", "tokenizer/tokenizer.json", "vae/0.safetensors"],
            totalBytes: 22_000_000_000,
            gated: false
        )
        #expect(krea2Check.isCompatible)

        let editCheck = MediaModelDownloadCatalog.evaluateRemoteRepoFiles(
            repoID: "mflux-community/qwen-image-edit-2511-mflux-q8",
            modality: .image,
            filenames: ["transformer/0.safetensors", "text_encoder/0.safetensors", "tokenizer/tokenizer.json", "vae/0.safetensors"],
            totalBytes: 18_000_000_000,
            gated: false
        )
        #expect(!editCheck.isCompatible)

        let hereticCheck = MediaModelDownloadCatalog.evaluateRemoteRepoFiles(
            repoID: "vanch007/Qwen-Image-2.1-Heretic-mlx-8bit",
            modality: .image,
            filenames: ["transformer/0.safetensors", "text_encoder/0.safetensors", "processor/tokenizer.json", "vae/0.safetensors"],
            totalBytes: 18_000_000_000,
            gated: false
        )
        #expect(!hereticCheck.isCompatible)
    }

    @MainActor
    @Test func queueRemoveJobClearFinishedAndClearAllPreserveLibraryAssets() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "media-queue-clear-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }

        let modelDir = "images/Z-Image-Turbo"
        try put(root, "\(modelDir)/transformer/0.safetensors")
        try put(root, "\(modelDir)/text_encoder/0.safetensors")
        try put(root, "\(modelDir)/vae/0.safetensors")
        try put(root, "\(modelDir)/tokenizer/tokenizer.json", "{}")
        let model = try #require(
            MediaModelScanner(roots: [root.appending(path: "images")], commands: ["mflux-generate-z-image-turbo"], available: .max).scan().first
        )

        var settings = MediaSettings()
        settings.prompt = "A glass prism"
        settings.seed = 42
        let request = try MediaRequest(model: model, settings: settings, commands: ["mflux-generate-z-image-turbo": URL(filePath: "/usr/bin/false")])

        let scheduler = UnifiedMemoryCoordinator()
        let library = MediaLibrary(root: root.appending(path: "library"))
        let renderAttempts = OSAllocatedUnfairLock(initialState: 0)
        let blockLLM = OSAllocatedUnfairLock(initialState: false)
        let queue = MediaJobQueue(library: library, coordinator: scheduler, activeLLM: { blockLLM.withLock { $0 } }, available: { .max }) { _, url, _ in
            let attempt = renderAttempts.withLock { state -> Int in
                state += 1
                return state
            }
            if attempt == 1 {
                let ctx = try #require(CGContext(
                    data: nil, width: 512, height: 512, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ))
                let cgImage = try #require(ctx.makeImage())
                let dst = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
                CGImageDestinationAddImage(dst, cgImage, nil)
                #expect(CGImageDestinationFinalize(dst))
            } else {
                throw MediaFailure("Simulated failure")
            }
        }

        // 1. Completed job -> saved to Library
        let completedID = queue.enqueue(request)
        for _ in 0..<200 where queue.jobs.first(where: { $0.id == completedID })?.state != .completed {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(queue.assets.contains { $0.id == completedID })

        // 2. Failed job
        let failedID = queue.enqueue(request)
        for _ in 0..<200 where queue.jobs.first(where: { $0.id == failedID })?.state != .failed {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(queue.jobs.count == 2)

        // 3. Queued job (held by activeLLM)
        blockLLM.withLock { $0 = true }
        let queuedID = queue.enqueue(request)
        try await Task.sleep(for: .milliseconds(30))
        #expect(queue.jobs.count == 3)

        // removeJob removes only the failed job, preserving completed + queued
        queue.removeJob(failedID)
        #expect(queue.jobs.map(\.id) == [completedID, queuedID])

        // clearFinishedJobs removes the completed job from Queue history, keeping the queued job AND preserving the saved Library asset!
        queue.clearFinishedJobs()
        #expect(queue.jobs.map(\.id) == [queuedID])
        #expect(queue.assets.contains { $0.id == completedID })
        #expect(FileManager.default.fileExists(atPath: library.image(completedID).path))

        // clearAllJobs cancels active/queued jobs, empties Queue, releases coordinator, and still preserves Library assets!
        queue.clearAllJobs()
        #expect(queue.jobs.isEmpty)
        #expect(!scheduler.rendering)
        #expect(queue.assets.contains { $0.id == completedID })
        #expect(FileManager.default.fileExists(atPath: library.image(completedID).path))
    }

    @MainActor
    @Test func libraryReloadPrunesOrphansHandlesFolderDeletionAndSupportsBatchDelete() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "media-library-sync-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }

        let modelDir = "images/Z-Image-Turbo"
        try put(root, "\(modelDir)/transformer/0.safetensors")
        try put(root, "\(modelDir)/text_encoder/0.safetensors")
        try put(root, "\(modelDir)/vae/0.safetensors")
        try put(root, "\(modelDir)/tokenizer/tokenizer.json", "{}")
        let model = try #require(
            MediaModelScanner(roots: [root.appending(path: "images")], commands: ["mflux-generate-z-image-turbo"], available: .max).scan().first
        )

        var settings = MediaSettings()
        settings.prompt = "A cobalt vase"
        settings.seed = 7
        let request = try MediaRequest(model: model, settings: settings, commands: ["mflux-generate-z-image-turbo": URL(filePath: "/usr/bin/false")])

        let library = MediaLibrary(root: root.appending(path: "library"))
        let queue = MediaJobQueue(library: library, coordinator: .init(), activeLLM: { false }, available: { .max }) { _, url, _ in
            let ctx = try #require(CGContext(
                data: nil, width: 512, height: 512, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            let cgImage = try #require(ctx.makeImage())
            let dst = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(dst, cgImage, nil)
            #expect(CGImageDestinationFinalize(dst))
        }

        // Generate 4 images
        var ids = [UUID]()
        for _ in 0..<4 {
            let id = queue.enqueue(request)
            ids.append(id)
            for _ in 0..<200 where queue.jobs.first(where: { $0.id == id })?.state != .completed {
                try await Task.sleep(for: .milliseconds(10))
            }
        }
        #expect(queue.assets.count == 4)

        // 1. Batch-delete 2 items via deleteMany(_:)
        let batchToDelete: Set<UUID> = [ids[0], ids[1]]
        try queue.deleteMany(batchToDelete)
        #expect(queue.assets.count == 2)
        #expect(!FileManager.default.fileExists(atPath: library.image(ids[0]).path))
        #expect(!FileManager.default.fileExists(atPath: library.image(ids[1]).path))
        #expect(FileManager.default.fileExists(atPath: library.image(ids[2]).path))

        // 2. Externally delete ids[2]'s PNG in Finder (leaving its .json behind) -> reload() clears it AND prunes the orphan .json!
        try FileManager.default.removeItem(at: library.image(ids[2]))
        let orphanJSON = library.root.appending(path: ids[2].uuidString + ".json")
        #expect(FileManager.default.fileExists(atPath: orphanJSON.path))
        queue.reload()
        #expect(queue.assets.map(\.id) == [ids[3]])
        #expect(!FileManager.default.fileExists(atPath: orphanJSON.path))

        // 3. Deleting an item whose PNG was already removed externally must not throw
        try FileManager.default.removeItem(at: library.image(ids[3]))
        try queue.delete(ids[3])
        #expect(queue.assets.isEmpty)

        // 4. Generate 1 more image, then delete the entire Library folder externally -> reload() clears assets AND finished jobs!
        let id5 = queue.enqueue(request)
        for _ in 0..<200 where queue.jobs.first(where: { $0.id == id5 })?.state != .completed {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(queue.assets.count == 1)
        try FileManager.default.removeItem(at: library.root)
        queue.reload()
        #expect(queue.assets.isEmpty)
        #expect(queue.jobs.isEmpty)
    }

    @Test func mediaScannerSkipsUnenabledExternalVolumeSymlinkRootsWithoutTouchingVolumes() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "media-ext-symlink-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appending(path: "images"), withIntermediateDirectories: true)

        let localImages = root.appending(path: "images")
        let externalVideoLink = root.appending(path: "video")
        try FileManager.default.createSymbolicLink(
            atPath: externalVideoLink.path,
            withDestinationPath: "/Volumes/M2 HDD/LLM Models/video"
        )

        #expect(MediaModelScanner.externalVolumeRoot(forSymlinkAt: localImages) == nil)
        #expect(MediaModelScanner.externalVolumeRoot(forSymlinkAt: externalVideoLink) == "/Volumes/M2 HDD")

        // When external drives are disabled, the symlink pointing into /Volumes/M2 HDD is filtered out
        let filteredDisabled = MediaModelScanner.filterUnenabledExternalSymlinkRoots(
            [localImages, externalVideoLink],
            enabledVolumes: []
        )
        #expect(filteredDisabled == [localImages])

        // When /Volumes/M2 HDD is explicitly enabled, it is preserved
        let filteredEnabled = MediaModelScanner.filterUnenabledExternalSymlinkRoots(
            [localImages, externalVideoLink],
            enabledVolumes: ["/Volumes/M2 HDD"]
        )
        #expect(filteredEnabled == [localImages, externalVideoLink])
    }

    @Test func engineStatusStoresLoadedModelMemoryBytesAndDecodesLegacyJSON() throws {
        let descriptor = EngineDescriptor.descriptor(for: .omlx)
        let status = EngineStatus(
            descriptor: descriptor,
            isInstalled: true,
            state: .running,
            activePort: 8000,
            loadedModelIDs: ["DeepSeek-V4.1-Flash-1214", "Nanbeige4.3-3B-oQ8e"],
            loadingModelIDs: ["Qwen4-35B"],
            loadedModelMemoryBytes: [
                "DeepSeek-V4.1-Flash-1214": 183_171_240_920,
                "Nanbeige4.3-3B-oQ8e": 4_617_089_843,
            ]
        )
        #expect(status.loadedMemoryBytes(for: "DeepSeek-V4.1-Flash-1214") == 183_171_240_920)
        #expect(status.loadedMemoryBytes(for: "deepseek-v4.1-flash-1214") == 183_171_240_920)
        #expect(status.loadedMemoryBytes(for: "unknown") == nil)

        // Round-trip & backward compatibility when loadingModelIDs/loadedModelMemoryBytes are absent
        let encoded = try JSONEncoder().encode(status)
        var json = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        json.removeValue(forKey: "loadingModelIDs")
        json.removeValue(forKey: "loadedModelMemoryBytes")
        let legacyData = try JSONSerialization.data(withJSONObject: json)
        let decoded = try JSONDecoder().decode(EngineStatus.self, from: legacyData)
        #expect(decoded.loadedModelIDs == status.loadedModelIDs)
        #expect(decoded.loadingModelIDs.isEmpty)
        #expect(decoded.loadedModelMemoryBytes.isEmpty)
    }
}

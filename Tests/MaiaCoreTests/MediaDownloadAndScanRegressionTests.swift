import Foundation
import Testing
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
        "mflux-generate-qwen",
        "mflux-generate-qwen-2.1",
        "mflux-generate-z-image",
        "mflux-generate-z-image-turbo",
        "mflux-generate-flux2",
        "mflux-generate-ernie-image",
        "mflux-generate-ernie-image-turbo",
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
}

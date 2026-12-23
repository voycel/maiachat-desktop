import AVFoundation
import Foundation
import Testing
@testable import MaiaCore

struct VideoFixture: Sendable {
    let root: URL
    var commands: [String: URL] {
        Dictionary(uniqueKeysWithValues: ["comfy-managed", "sd-cli", "ffmpeg", "mlx_video.wan_2.generate"].map {
            ($0, URL(filePath: "/fake/" + $0))
        })
    }
    func put(_ name: String, _ text: String = "weight") throws {
        let url = root.appending(path: name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }
    func models(_ available: UInt64 = .max) -> [MediaModelDescriptor] {
        MediaModelScanner(roots: [root], commands: Set(commands.keys), available: available).scan()
    }
    func ltx() throws -> MediaModelDescriptor {
        try put("LTX/ltxv-2b-0.9.8-distilled.safetensors")
        try put("LTX/t5xxl_fp16.safetensors")
        return try #require(models().first { $0.family == .ltx })
    }

    static func movie(_ request: MediaRequest, _ file: URL, _ progress: @escaping @Sendable (Double) -> Void) async throws {
        let video = try #require(request.settings.video)
        let (w, h) = video.preset.dimensions()
        let writer = try AVAssetWriter(outputURL: file, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h
        ])
        writer.add(input)
        try #require(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        let pool = try #require(adaptor.pixelBufferPool)
        for i in 0..<video.frames {
            while !input.isReadyForMoreMediaData {
                try #require(writer.status == .writing)
                try await Task.sleep(for: .milliseconds(5))
            }
            var buffer: CVPixelBuffer?
            try #require(CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess)
            let pixel = try #require(buffer)
            CVPixelBufferLockBaseAddress(pixel, [])
            memset(CVPixelBufferGetBaseAddress(pixel), Int32(20 + i), CVPixelBufferGetDataSize(pixel))
            CVPixelBufferUnlockBaseAddress(pixel, [])
            try #require(adaptor.append(pixel, withPresentationTime: CMTime(value: Int64(i), timescale: Int32(video.fps))))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: Int64(video.seconds), timescale: 1))
        await writer.finishWriting()
        try #require(writer.status == .completed)
    }
}

struct VideoTests {
    private var fixture: VideoFixture { VideoFixture(root: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)) }

    @Test func componentsNeverCrossFolders() throws {
        let f = fixture
        defer { try? FileManager.default.removeItem(at: f.root) }
        try f.put("Wan/split_files/diffusion_models/wan2.2_ti2v_5B_fp16.safetensors")
        try f.put("Wan/split_files/vae/wan2.2_vae.safetensors")
        try f.put("other/umt5_xxl_fp16.safetensors")
        #expect(f.models().first?.status == .missing)
        try f.put("Wan/split_files/text_encoders/umt5_xxl_fp16.safetensors")
        #expect(f.models().first?.status == .ready)
        #expect(f.models().first?.compatibleEngines == [.comfy])
        let cliOnly = MediaModelScanner(roots: [f.root], commands: ["sd-cli", "ffmpeg"], available: .max).scan()
        #expect(cliOnly.first?.status == .missing && cliOnly.first?.detail.contains("ComfyUI") == true)
        try f.put("H3/minimax_h3_fl2va_pruned_bf16.safetensors")
        #expect(f.models().first { $0.family == .h3 }?.status == .missing)
        try f.put("H3/minimax_h3_video_vae_fp16.safetensors")
        try f.put("H3/qwen3vl_32b_minimax_h3_bf16.safetensors")
        try f.put("H3/minimax_h3_fl2v_turbo_4step_v1.0_768p_comfyui_bf16.safetensors")
        try f.put("unsupported/ltxv-2b-0.9.8-distilled-fp8.safetensors")
        #expect(f.models().first { $0.family == .ltx }?.status == .unsupported)
        let ltx = try f.ltx()
        #expect(ltx.status == .ready && ltx.requiredComponents.count == 2)
        #expect(f.models(1).filter { $0.status == .memory }.count == 3)
        let ready = f.models().filter { $0.status == .ready }
        #expect(ready.count == 3)
        for model in ready {
            for reference in [false, true] {
                var settings = MediaSettings.videoDefaults(model.family)
                settings.prompt = "A boat \"on the lake\""
                if reference { settings.reference = f.root.appending(path: "frame.png") }
                let request = try MediaRequest(model: model, settings: settings, commands: f.commands)
                let data = try request.workflow(encoder: "encoder.safetensors")
                let graph = try #require(try JSONSerialization.jsonObject(with: data) as? [String: [String: Any]])
                #expect((graph["1"] != nil) == reference)
                #expect(graph["17"]?["class_type"] as? String == "SaveVideo")
                #expect(graph["14"]?["class_type"] as? String == "VAEDecodeTiled")
                let expected = model.family == .wan ? "Wan22ImageToVideoLatent" : model.family == .h3 ? "MiniMaxH3ImageToVideo" : reference ? "LTXVImgToVideo" : "EmptyLTXVLatentVideo"
                #expect(graph["7"]?["class_type"] as? String == expected)
                #expect(!String(decoding: data, as: UTF8.self).contains(f.root.path))
            }
        }
    }

    @Test func flatAndNestedModelFoldersCoexist() throws {
        let f = fixture
        defer { try? FileManager.default.removeItem(at: f.root) }
        try f.put("ltxv-2b-0.9.8-distilled.safetensors")
        try f.put("t5xxl_fp16.safetensors")
        try f.put("Wan/wan2.2_ti2v_5B_fp16.safetensors")
        let models = f.models()
        #expect(models.count == 2)
        #expect(models.first { $0.family == .ltx }?.status == .ready)
        #expect(models.first { $0.family == .wan }?.status == .missing)
    }

    @Test func snappingAndTemporalPadding() {
        let expected = [(640,352), (832,480), (1280,704), (1920,1088)]
        for (preset, pair) in zip(VideoPreset.allCases, expected) {
            #expect(preset.dimensions() == pair)
            #expect(preset.dimensions(multiple: 16).1.isMultiple(of: 16))
            #expect(VideoPreset.parse("\(pair.0)x\(pair.1)") == preset)
            #expect(VideoPreset.parse(preset.rawValue) == preset)
        }
        #expect(VideoPreset.parse("1920x8192") == nil)
        var video = VideoSettings()
        for fps in VideoSettings.frameRates {
            video.fps = fps
            for seconds in 1...5 {
                video.seconds = seconds
                for (family, stride, base) in [(MediaFamily.wan,4,1), (.ltx,8,1), (.h3,17,5)] {
                    let n = video.latentFrames(family)
                    #expect(n >= video.frames && n < video.frames + stride && (n - base).isMultiple(of: stride))
                }
            }
        }
    }

    @Test func offlineMLXAndGGUFCommands() throws {
        let f = fixture
        defer { try? FileManager.default.removeItem(at: f.root) }
        try f.put("Wan-MLX/config.json", #"{"model_type":"ti2v","vae_z_dim":48,"quantization":{"bits":8}}"#)
        for name in ["model", "t5_encoder", "vae"] { try f.put("Wan-MLX/" + name + ".safetensors") }
        try f.put("Wan/wan2.2-ti2v-5b-Q8_0.gguf")
        try f.put("Wan/wan2.2_vae.safetensors")
        try f.put("Wan/umt5_xxl_fp16.safetensors")
        let mlxFolder = f.root.appending(path: "Wan-MLX")
        let missing = try #require(VideoWeights.inspect(mlxFolder, commands: Set(f.commands.keys), available: .max, tokenizer: false).first)
        #expect(missing.status == .missing && missing.detail.contains("tokenizer"))
        let models = f.models().filter { $0.format != "MLX" } +
            VideoWeights.inspect(mlxFolder, commands: Set(f.commands.keys), available: .max, tokenizer: true)
        #expect(models.count == 2)
        for model in models {
            let mlx = model.format == "MLX"
            var settings = MediaSettings.videoDefaults(.wan)
            settings.prompt = "--model-dir=not-an-argument"
            settings.seed = 0
            settings.reference = f.root.appending(path: "frame.png")
            let request = try MediaRequest(model: model, settings: settings, commands: f.commands)
            let cmd = request.command(output: f.root.appending(path: "output.mp4"))
            if mlx {
                settings.video?.preset = .hd
                #expect(throws: MediaFailure.self) { try MediaRequest(model: model, settings: settings, commands: f.commands) }
            } else {
                let shift = try #require(cmd.arguments.firstIndex(of: "--flow-shift"))
                #expect(cmd.arguments[shift + 1] == "3.0")
                #expect(cmd.arguments.contains("640x640"))
                settings.video?.tiled = false
                let untiled = try MediaRequest(model: model, settings: settings, commands: f.commands)
                #expect(!untiled.command(output: f.root.appending(path: "raw.avi")).arguments.contains("--vae-tiling"))
            }
            #expect(cmd.arguments.contains(mlx ? "--image" : "--init-img"))
            #expect(cmd.arguments.contains(mlx ? "--num-frames" : "--video-frames"))
            #expect(cmd.arguments.contains("17") && cmd.arguments.contains("0"))
            #expect(cmd.environment["HF_HUB_OFFLINE"] == "1" && cmd.port == 0)
            #expect(cmd.arguments.contains(mlx ? "--prompt=" + settings.prompt : settings.prompt))
        }
    }

    @Test func estimatedTimeExcludesModelLoading() throws {
        let f = fixture
        defer { try? FileManager.default.removeItem(at: f.root) }
        var options = MediaSettings.videoDefaults(.ltx)
        options.prompt = "A wave"
        var job = MediaJob(owner: nil, request: try MediaRequest(model: f.ltx(), settings: options, commands: f.commands))
        let start = Date()
        job.started = start
        job.state = .running
        job.advance(to: 0.03, at: start)
        job.advance(to: 0.25, at: start.addingTimeInterval(110))
        #expect(job.estimatedSecondsLeft(at: start.addingTimeInterval(111)) == nil)
        job.advance(to: 0.5, at: start.addingTimeInterval(112))
        job.advance(to: 0.2)
        #expect(job.estimatedSecondsLeft(at: start.addingTimeInterval(112)) == 4)
        job.advance(to: 0.95)
        #expect(job.estimatedSecondsLeft(at: start.addingTimeInterval(113)) == nil)
    }

    @Test func headlessLoopbackOnly() throws {
        let f = fixture
        let port = try ComfyRender.freePort(occupied: [18840, 18841])
        let cmd = ComfyRender.launch(script: f.root.appending(path: "ComfyUI/main.py"), base: f.root, port: port)
        #expect(![1234,11434,18840,18841].contains(port))
        #expect(cmd.arguments.contains("127.0.0.1") && cmd.arguments.contains("--disable-all-custom-nodes"))
        #expect(cmd.arguments.contains("--offline") && cmd.arguments.contains("--disable-metadata"))
        #expect(throws: MediaFailure.self) { try ComfyRender.freePort(occupied: Set(ComfyRender.ports)) }
        #expect(throws: LocalAPIError.self) { try LocalAPIBinding(port: port) }
    }

    @MainActor @Test func deletingEarlierClipWhileRenderingKeepsCorrectJobAndUserPhoto() async throws {
        let f = fixture
        defer { try? FileManager.default.removeItem(at: f.root) }
        try f.put("photo.png")
        let model = try f.ltx()
        var options = MediaSettings.videoDefaults(.ltx)
        options.prompt = "A wave"
        options.reference = f.root.appending(path: "photo.png")
        let library = MediaLibrary(root: f.root.appending(path: "library"))
        let request = try MediaRequest(model: model, settings: options, commands: f.commands)
        let queue = MediaJobQueue(library: library, coordinator: .init(), activeLLM: { false }, available: { .max }) { request, output, progress in
            try await Task.sleep(for: .milliseconds(100))
            try await VideoFixture.movie(request, output, progress)
        }
        let first = queue.enqueue(request)
        let second = queue.enqueue(request)
        for _ in 0..<300 where queue.jobs[1].state != .running { try await Task.sleep(for: .milliseconds(10)) }
        try #require(queue.jobs[1].state == .running)
        try queue.delete(first)
        for _ in 0..<300 where queue.jobs[0].state != .completed { try await Task.sleep(for: .milliseconds(10)) }
        #expect(queue.jobs[0].id == second && queue.jobs[0].state == .completed)
        #expect(library.read().map(\.id) == [second])
        #expect(FileManager.default.fileExists(atPath: f.root.appending(path: "photo.png").path))
        #expect(MediaJobQueue(library: library, activeLLM: { false }).jobs.map(\.id) == [second])
    }

    @MainActor @Test func damagedJournalIsNeverOverwritten() throws {
        let f = fixture
        defer { try? FileManager.default.removeItem(at: f.root) }
        try f.put("library/.jobs.json", "[{")
        let queue = MediaJobQueue(library: MediaLibrary(root: f.root.appending(path: "library")), activeLLM: { false })
        #expect(queue.persistenceError != nil)
        queue.stop()
        #expect(try String(contentsOf: f.root.appending(path: "library/.jobs.json"), encoding: .utf8) == "[{")
    }

    @MainActor @Test func interruptionAndWaitingJobRecovery() async throws {
        let f = fixture
        defer { try? FileManager.default.removeItem(at: f.root) }
        let model = try f.ltx()
        var options = MediaSettings.videoDefaults(.ltx)
        options.prompt = "A wave"
        let library = MediaLibrary(root: f.root.appending(path: "library"))
        let request = try MediaRequest(model: model, settings: options, commands: f.commands)
        let first = MediaJobQueue(library: library, coordinator: .init(), activeLLM: { false }, available: { .max }) { _, _, _ in
            try await Task.sleep(for: .seconds(20))
        }
        let key = UUID()
        let interrupted = first.enqueue(request, owner: key)
        let waiting = first.enqueue(request)
        for _ in 0..<100 where first.jobs[0].state != .running { try await Task.sleep(for: .milliseconds(10)) }
        first.stop()
        await first.finishStopping()
        let next = MediaJobQueue(library: library, coordinator: .init(), activeLLM: { true }, available: { .max }) { _, _, _ in
            Issue.record("Ran while Code Studio was active")
        }
        #expect(next.jobs[0].id == interrupted && next.jobs[0].owner == key)
        #expect(next.jobs[0].state == .failed && next.jobs[0].message.contains("Interrupted"))
        #expect(next.jobs[1].state == .queued)
        next.resume(models: [model], commands: ["comfy-managed": URL(filePath: "/new/main.py")])
        #expect(next.jobs[1].request.executable.path == "/new/main.py")
        next.cancel(waiting)
        let retry = next.enqueue(request, owner: key)
        #expect(retry != interrupted && next.jobs.last?.state == .queued)
        next.cancel(retry)
        let reloaded = MediaJobQueue(library: library, activeLLM: { true })
        #expect(reloaded.jobs.map(\.state) == [.failed, .cancelled, .cancelled])
    }
}

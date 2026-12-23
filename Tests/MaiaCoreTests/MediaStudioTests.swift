import CryptoKit
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import MaiaCore

private final class MediaFixture {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let tool = "mflux-generate-z-image-turbo"

    deinit { try? FileManager.default.removeItem(at: root) }

    func put(_ path: String, _ contents: String = "weights") throws {
        let file = root.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: file)
    }

    func pipeline(_ folder: String = "images/Z-Image-Turbo") throws {
        for part in ["transformer", "text_encoder", "vae"] { try put(folder + "/" + part + "/weights.safetensors") }
        try put(folder + "/tokenizer/tokenizer.json", "{}")
    }

    func models(_ paths: [String] = ["images"], available: UInt64 = .max) -> [MediaModelDescriptor] {
        MediaModelScanner(roots: paths.map { root.appending(path: $0) }, commands: [tool, "sd-cli", "comfy"],
                          available: available).scan()
    }

    func request() throws -> MediaRequest {
        try pipeline()
        let model = try #require(models().first)
        var settings = MediaSettings()
        settings.prompt = "A heron in flight"
        settings.seed = 0
        return try MediaRequest(model: model, settings: settings, commands: [tool: URL(filePath: "/usr/bin/false")])
    }
}

struct MediaDiscoveryTests {
    @Test func revisionIsolationAndRealSymlinks() throws {
        let f = MediaFixture()
        let repo = "hub/models--org--Z-Image-Turbo"
        try f.put(repo + "/refs/main", "zzz")
        try f.put(repo + "/snapshots/zzz/transformer/w.safetensors")
        try f.pipeline(repo + "/snapshots/aaa")
        try f.put(repo + "/blobs/123")
        try FileManager.default.createSymbolicLink(at: f.root.appending(path: repo + "/snapshots/aaa/vae/blob.safetensors"),
                                                    withDestinationURL: f.root.appending(path: repo + "/blobs/123"))
        try FileManager.default.createSymbolicLink(at: f.root.appending(path: "alias"), withDestinationURL: f.root.appending(path: "hub"))
        try f.put("hub/models--org--Chat-8B/snapshots/main/model.safetensors")
        let models = f.models(["hub", "alias"])
        #expect(models.count == 1)
        let value = try #require(models.first)
        #expect(value.status == .ready)
        #expect(value.url.lastPathComponent == "aaa")
        #expect(value.requiredComponents.contains("text_encoder"))
        #expect(value.estimatedBytes > 0)
        try f.put(repo + "/snapshots/aaa/transformer/model.safetensors.index.json", #"{"weight_map":{"a":"absent.safetensors"}}"#)
        #expect(f.models(["hub"]).first?.status == .missing)
    }

    @Test func modelIndexConfigAndCustomVolumes() throws {
        let f = MediaFixture()
        try f.pipeline("custom/artist")
        try f.put("custom/artist/model_index.json", #"{"_class_name":"WanPipeline"}"#)
        try f.put("custom/portrait/config.json", #"{"model_type":"qwen_image"}"#)
        try f.put("custom/portrait/model.gguf")
        try f.put("images/unknown.safetensors")
        try f.put("video/HunyuanVideo.gguf")
        try f.put("volume/LLM Models/checkpoints/SDXL-lightning.safetensors")
        let models = f.models(["images", "video", "custom"])
        #expect(models.count == 4)
        #expect(!models.contains { $0.family == .sdxl })
        #expect(models.first { $0.family == .wan }?.modality == .video)
        #expect(models.first { $0.family == .wan }?.status == .unsupported)
        #expect(models.first { $0.family == .unknown }?.status == .unsupported)
        let qwen = try #require(models.first { $0.family == .qwen })
        #expect(qwen.detail.contains("VAE") && qwen.detail.contains("text encoder"))
        #expect(qwen.format == "gguf")
        #expect(models.first { $0.family == .hunyuan }?.status == .missing)
        #expect(f.models(["volume"]).first?.status == .ready)
    }

    @Test func memoryAndMissingEngine() throws {
        let f = MediaFixture()
        try f.pipeline()
        #expect(f.models(available: 1).first?.status == .memory)
        let missing = MediaModelScanner(roots: [f.root], commands: [], available: .max).scan()
        #expect(missing.first?.status == .missing)
        #expect(missing.first?.detail.contains(f.tool) == true)
        try f.put("images/Z-Image-Turbo/vae/weights.safetensors", "")
        #expect(f.models().first?.detail.contains("vae") == true)
    }

    @Test func filterGeneratorsWithoutHidingMultimodalChat() {
        for id in ["Qwen/Qwen-Image-2.1-Turbo", "Z-Image-Turbo", "black-forest-labs/FLUX.1-schnell",
                   "org/SDXL", "sd3.5-large", "Wan2.2-T2V", "LTX-Video", "MiniMaxAI/MiniMax-H3", "HunyuanVideo-1.5"] {
            #expect(!LocalModelEntry.isChatCapableModelID(id))
        }
        for id in ["Qwen3-VL", "MiniMax-M3", "Swan-8B", "chat-vision", "Qwen4-32B"] {
            #expect(LocalModelEntry.isChatCapableModelID(id))
        }
    }

    @Test func offlineCommandUsesResolvedSnapshotAndFixedArguments() throws {
        let f = MediaFixture()
        let request = try f.request()
        let cmd = request.command(output: f.root.appending(path: "result.png"))
        #expect(cmd.environment["HF_HUB_OFFLINE"] == "1")
        #expect(cmd.arguments.contains(request.model.url.path))
        #expect(cmd.arguments.contains("z-image-turbo"))
        #expect(cmd.arguments.contains("--prompt=A heron in flight"))
        #expect(!cmd.arguments.contains("--guidance"))
        #expect(request.settings.seed == 0)
        var options = request.settings
        options.engine = .sd
        #expect(throws: MediaFailure.self) { try MediaRequest(model: request.model, settings: options, commands: [:]) }
    }

    @Test func localBinAndUVDetection() async throws {
        let f = MediaFixture()
        for folder in [".local/bin", ".local/share/uv/tools/mflux/bin"] {
            let name = folder.hasSuffix("mflux/bin") ? "mflux-generate-qwen-2.1" : f.tool
            try f.put(folder + "/" + name)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: f.root.appending(path: folder + "/" + name).path)
        }
        let found = await LocalEngineScanner().scanMediaEngines(home: f.root, managedRoot: f.root.appending(path: "managed"))
        let mflux = try #require(found.first { $0.id == .mflux })
        #expect(mflux.commands[f.tool] != nil && mflux.commands["mflux-generate-qwen-2.1"] != nil)
    }
}

struct MediaCatalogTests {
    private var root: URL {
        URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Sources/MaiaChat/Resources/MediaCatalog")
    }

    @Test func bundledSignaturePinsAndRollback() throws {
        let catalog = try MediaEngineCatalog(directory: root)
        #expect(catalog.current(.remote) == nil)
        for engine in MediaEngine.localEngines {
            let latest = try #require(catalog.current(engine))
            let prior = try #require(catalog.rollback(engine, from: latest.version))
            #expect(latest.rollback == prior.version)
            #expect(EngineUpdateChecker.isNewerMediaVersion(latest.version, than: prior.version))
            #expect(catalog.rollback(engine, from: prior.version) == nil)
            #expect(throws: MediaFailure.self) { try catalog.resolve(engine, version: "latest") }
        }
        #expect(MediaEngineCatalog.verify(Data("abc".utf8), sha256: "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"))
        #expect(!MediaEngineCatalog.verify(Data("abc!".utf8), sha256: "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"))
    }

    @Test func rejectsForeignKeyEditedPayloadAndChangedLock() throws {
        let f = MediaFixture()
        try FileManager.default.copyItem(at: root, to: f.root)
        let payload = try Data(contentsOf: root.appending(path: "catalog.json"))
        let attacker = Curve25519.Signing.PrivateKey()
        try attacker.signature(for: payload).base64EncodedData().write(to: f.root.appending(path: "catalog.sig"))
        #expect(throws: MediaFailure.self) { try MediaEngineCatalog(directory: f.root) }
        try Data(contentsOf: root.appending(path: "catalog.sig")).write(to: f.root.appending(path: "catalog.sig"))
        try (payload + Data([32])).write(to: f.root.appending(path: "catalog.json"))
        #expect(throws: MediaFailure.self) { try MediaEngineCatalog(directory: f.root) }
        try payload.write(to: f.root.appending(path: "catalog.json"))
        let lock = try #require(try MediaEngineCatalog(directory: root).current(.mflux)?.lockName)
        try f.put(lock, "untrusted==1")
        #expect(throws: MediaFailure.self) { try MediaEngineCatalog(directory: f.root) }
    }

    @Test func evenValidSignatureCannotAddCommandsOrChangeOrigin() throws {
        let key = Curve25519.Signing.PrivateKey()
        let original = try String(contentsOf: root.appending(path: "catalog.json"), encoding: .utf8)
        for modified in [original.replacingOccurrences(of: "\"schema\":", with: "\"shell\": \"run\", \"schema\":"),
                         original.replacingOccurrences(of: "\"engine\":", with: "\"installCommand\": \"run\", \"engine\":"),
                         original.replacingOccurrences(of: "https://github.com/", with: "https://invalid.example/")] {
            let data = Data(modified.utf8)
            let signature = try key.signature(for: data)
            #expect(throws: MediaFailure.self) {
                try MediaEngineCatalog(payload: data, signature: signature, directory: root, trustedKey: key.publicKey.rawRepresentation)
            }
        }
    }

    @Test func diffusionServerCannotUseLMStudioPort() throws {
        let tool = URL(filePath: "/usr/local/bin/sd-server")
        for occupied: Set<Int> in [[], [1244], [1234, 1244, 1245]] {
            let cmd = try LocalEngineController.diffusionServerCommand(binary: tool, occupied: occupied)
            #expect(cmd.port != 1234 && !occupied.contains(cmd.port))
            #expect(cmd.arguments == ["--listen-ip", "127.0.0.1", "--listen-port", String(cmd.port)])
        }
        #expect(throws: MediaFailure.self) { try LocalEngineController.diffusionServerCommand(binary: tool, occupied: Set(1244...1299)) }
    }
}

@MainActor struct MediaQueueTests {
    private func waitFor(_ check: () -> Bool) async throws {
        for _ in 0..<300 {
            if check() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("Queue did not reach its expected state")
    }

    @Test func memoryReservesSystemAndHonoursMetalLimit() {
        let gb: UInt64 = 1_073_741_824
        let sample = MacMemorySnapshot(chipName: "Test", cpuCoreCount: 8, totalMemoryBytes: 16 * gb,
            activeMemoryBytes: 5 * gb, wiredMemoryBytes: gb, compressedMemoryBytes: gb, availableMemoryBytes: 10 * gb,
            gpuAllocatedBytes: 2 * gb, gpuRecommendedMaxBytes: 8 * gb, gpuName: "Test", sampledAt: Date())
        #expect(UnifiedMemoryCoordinator.budget(sample) == 6 * gb)
        let scheduler = UnifiedMemoryCoordinator()
        #expect(scheduler.reserve(bytes: 1, available: 10, activeLLM: true) != nil)
        #expect(!scheduler.rendering)
        #expect(scheduler.reserve(bytes: 11, available: 10, activeLLM: false) != nil)
        #expect(scheduler.reserve(bytes: 10, available: 10, activeLLM: false) == nil)
        #expect(scheduler.reserve(bytes: 1, available: 100, activeLLM: false) != nil)
        scheduler.release()
        #expect(!scheduler.rendering)
    }

    @Test func queuedCancellationAndSessionProtection() async throws {
        let f = MediaFixture()
        let request = try f.request()
        let scheduler = UnifiedMemoryCoordinator()
        let queue = MediaJobQueue(library: MediaLibrary(root: f.root), coordinator: scheduler, activeLLM: { true },
                                  available: { .max }) { _, _, _ in Issue.record("Ran during a coding session") }
        let first = queue.enqueue(request)
        let second = queue.enqueue(request)
        try await waitFor { queue.jobs[0].message.contains("Code Studio") }
        queue.cancel(second)
        queue.cancel(first)
        #expect(queue.jobs.allSatisfy { $0.state == .cancelled })
        #expect(!scheduler.rendering)
    }

    @Test func cancelRunningThenSaveAndReopen() async throws {
        let f = MediaFixture()
        let request = try f.request()
        let scheduler = UnifiedMemoryCoordinator()
        let library = MediaLibrary(root: f.root.appending(path: "library"))
        let queue = MediaJobQueue(library: library, coordinator: scheduler, activeLLM: { false }, available: { .max }) { _, url, progress in
            progress(0.5)
            try await Task.sleep(for: .milliseconds(150))
            let context = try #require(CGContext(data: nil, width: 512, height: 512, bitsPerComponent: 8, bytesPerRow: 0,
                                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            let image = try #require(context.makeImage())
            let target = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(target, image, nil)
            #expect(CGImageDestinationFinalize(target))
        }
        let first = queue.enqueue(request)
        let second = queue.enqueue(request)
        try await waitFor { queue.jobs[0].progress == 0.5 }
        #expect(queue.jobs[1].state == .queued)
        queue.cancel(first)
        try await waitFor { queue.jobs[1].state == .completed }
        #expect(queue.jobs[0].state == .cancelled)
        #expect(!scheduler.rendering)
        let reopened = MediaLibrary(root: library.root)
        let asset = try #require(reopened.read().first)
        #expect(asset.id == second && asset.settings == request.settings && asset.modelName == "Z-Image-Turbo")
        try queue.delete(second)
        #expect(reopened.read().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: library.image(second).path))
    }

    @Test func invalidOutputFailsWithoutPublishingAndAllowsRetry() async throws {
        let f = MediaFixture()
        let request = try f.request()
        let queue = MediaJobQueue(library: .init(root: f.root), coordinator: .init(), activeLLM: { false }, available: { .max }) { _, url, _ in
            try Data("broken".utf8).write(to: url)
        }
        let first = queue.enqueue(request)
        try await waitFor { queue.jobs[0].state == .failed }
        #expect(queue.jobs[0].message.contains("complete image"))
        #expect(!FileManager.default.fileExists(atPath: queue.library.image(first).path))
        let second = queue.enqueue(queue.jobs[0].request)
        try await waitFor { queue.jobs[1].state == .failed }
        #expect(first != second && queue.assets.isEmpty)
    }
}

struct MediaInvocationTests {
    @Test func qwenProcessorAndDistilledSettings() throws {
        let f = MediaFixture()
        let path = "hub/models--Qwen--Qwen-Image-2.1-Turbo/snapshots/local"
        for component in ["vae", "transformer", "text_encoder"] {
            try f.put(path + "/" + component + "/model.safetensors")
        }
        try f.put(path + "/model_index.json", #"{"_class_name":"QwenImage21Pipeline","processor":["transformers","Qwen3VLProcessor"]}"#)
        let command = "mflux-generate-qwen-2.1"
        let scanner = MediaModelScanner(roots: [f.root], commands: [command], available: .max)
        #expect(scanner.scan().first?.detail.contains("processor") == true)
        try f.put(path + "/processor/tokenizer.json", "{}")
        let model = try #require(scanner.scan().first)
        var settings = MediaSettings()
        settings.prompt = "--model another-path"
        settings.negative = "unwanted"
        settings.guidance = 8
        let request = try MediaRequest(model: model, settings: settings, commands: [command: URL(filePath: "/opt/bin/" + command)])
        let args = request.command(output: f.root.appending(path: "test.png")).arguments
        #expect(args.contains("--prompt=--model another-path"))
        #expect(args.contains("qwen-image-2.1-turbo"))
        #expect(request.settings.guidance == 1 && request.settings.negative.isEmpty)
        #expect(!args.contains("unwanted"))
    }

    @Test func standaloneSDUsesCLIWithReferenceAndNoListener() throws {
        let f = MediaFixture()
        try f.put("images/SDXL.safetensors")
        let model = try #require(f.models().first)
        let server = URL(filePath: "/engine/sd-server")
        let cli = URL(filePath: "/engine/sd-cli")
        var options = MediaSettings()
        options.prompt = "glacier"
        options.reference = f.root.appending(path: "a reference.png")
        options.negative = "noise"
        options.size = .landscape
        options.seed = 0
        options.sampler = .heun
        #expect(throws: MediaFailure.self) { try MediaRequest(model: model, settings: options, commands: ["sd-server": server]) }
        let request = try MediaRequest(model: model, settings: options, commands: ["sd-cli": cli, "sd-server": server])
        let command = request.command(output: f.root.appending(path: "result.png"))
        #expect(command.port == 0 && command.executable == cli.path)
        #expect(command.arguments.contains("1152") && command.arguments.contains("768"))
        #expect(command.arguments.contains("heun") && command.arguments.contains("noise"))
        #expect(command.arguments.contains(f.root.appending(path: "a reference.png").path))
        #expect(!command.arguments.contains("--listen-port"))
    }

    @Test func noFalseCompletionOnEngineFailure() async throws {
        let f = MediaFixture()
        let request = try f.request()
        let output = f.root.appending(path: "failed.png")
        await #expect(throws: MediaFailure.self) {
            try await LocalEngineController.renderImage(request, output: output) { _ in }
        }
        #expect(!FileManager.default.fileExists(atPath: output.path))
    }
}

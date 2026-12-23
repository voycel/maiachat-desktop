import CryptoKit
import Foundation
import Testing
@testable import MaiaCore

struct DriveSelectionTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private var fixture: VideoFixture { .init(root: root) }
    private func selected(_ url: URL, available: UInt64 = .max) -> [MediaModelDescriptor] {
        MediaModelScanner(roots: [], commands: Set(fixture.commands.keys).union(["mflux-generate-z-image-turbo"]),
                          available: available).selected(.init(url: url, hint: .image))
    }

    @Test @MainActor func rememberReopenAndForgetWithoutDeleting() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try fixture.put("SDXL.safetensors")
        let url = root.appending(path: "SDXL.safetensors")
        let name = "drive-test-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let first = DriveModelRegistry(defaults: defaults)
        first.register(url, hint: .image)
        first.register(url, hint: .image)
        let second = DriveModelRegistry(defaults: defaults)
        #expect(second.entries.count == 1)
        let entry = try #require(second.entries.first)
        #expect(entry.displayPath(.normal) == url.standardizedFileURL.path)
        #expect(entry.displayPath(.recording) == "Path hidden")
        #expect(entry.displayPath(.broadcast) == "Path hidden")
        #expect(selected(url).first?.status == .ready)
        #expect(selected(url, available: 1).first?.status == .memory)
        second.forget(entry)
        #expect(DriveModelRegistry(defaults: defaults).entries.isEmpty)
        #expect(try String(contentsOf: url, encoding: .utf8) == "weight")
    }

    @Test func selectOnlyOneVariantAndStayWithinRevision() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let path = "split/diffusion_models/wan2.2_ti2v_5B_fp16.safetensors"
        try fixture.put(path)
        try fixture.put("split/diffusion_models/wan2.2-ti2v-5b-Q8_0.gguf")
        try fixture.put("other/umt5_xxl_fp16.safetensors")
        try fixture.put("split/vae/wan2.2_vae.safetensors")
        let file = root.appending(path: path)
        #expect(selected(file).first?.status == .missing)
        try fixture.put("split/text_encoders/umt5_xxl_fp16.safetensors")
        #expect(selected(file).count == 1)
        let model = try #require(selected(file).first)
        #expect(model.wanFP16 && model.status == .ready && model.modality == .video)
        #expect(selected(root.appending(path: "split")).count == 2)
        for ext in ["bin", "mlx", "ckpt", "gguf", "safetensors"] {
            try fixture.put("something." + ext)
            #expect(selected(root.appending(path: "something." + ext)).first?.status == .unsupported)
        }
        #expect(selected(root.appending(path: "offline")).first?.status == .missing)
    }

    @Test func pickHuggingFaceSnapshotOrShard() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = "models--org--Z-Image-Turbo/snapshots/abc"
        for part in ["transformer", "vae", "text_encoder"] { try fixture.put(folder + "/\(part)/weights.safetensors") }
        try fixture.put(folder + "/tokenizer/tokenizer.json", "{}")
        for suffix in ["", "/transformer/weights.safetensors"] {
            let model = try #require(selected(root.appending(path: folder + suffix)).first)
            #expect(model.status == .ready && model.mfluxBase == "z-image-turbo")
            #expect(model.url.lastPathComponent == "abc")
        }
    }

    @Test func fitTiersAndExternalBoundary() {
        let gb: UInt64 = 1_073_741_824
        for tier in HardwareFit.pc {
            #expect(HardwareFit(bytes: UInt64(tier) * gb).fits(tier, unified: false))
            #expect(!HardwareFit(bytes: UInt64(tier) * gb + 1).fits(tier, unified: false))
        }
        #expect(HardwareFit(bytes: 14 * gb).fits(16, unified: true))
        #expect(!HardwareFit(bytes: 15 * gb).fits(16, unified: true))
        #expect(HardwareFit(bytes: 30 * gb).tier(HardwareFit.mac, unified: true) == "36 GB+")
        #expect(HardwareFit(bytes: 130 * gb).tier(HardwareFit.studio, unified: true) == "192 GB+")
        #expect(HardwareFit(bytes: 250 * gb).tier(HardwareFit.studio, unified: true) == "Over 256 GB")
        let external = URL(filePath: "/Volumes/Drive With Spaces/model")
        #expect(!HardwareFit.coldLoad(url: external, weightBytes: 10_000_000_000))
        #expect(HardwareFit.coldLoad(url: external, weightBytes: 10_000_000_001))
        #expect(!HardwareFit.coldLoad(url: URL(filePath: "/VolumesOther/file"), weightBytes: 20_000_000_000))
        #expect(PresentationPrivacy.recording.diagnostic("Bearer synthetic.token") == "Bearer ••••")
        for text in [external.path, "/private/tmp/mock", "api_key=synthetic", "token: synthetic"] {
            #expect(PresentationPrivacy.recording.diagnostic(text) == "••••")
            #expect(PresentationPrivacy.normal.diagnostic(text) == text)
        }
    }
}

struct MediaReleaseTests {
    @Test func rotationAndDigestEnforcement() throws {
        let source = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Sources/MaiaChat/Resources/MediaCatalog")
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.copyItem(at: source, to: dir)
        defer { try? FileManager.default.removeItem(at: dir) }
        let payload = try Data(contentsOf: dir.appending(path: "catalog.json"))
        let key = Curve25519.Signing.PrivateKey()
        let keys = ["next": key.publicKey.rawRepresentation]
        let file = dir.appending(path: "catalog.sig")
        var envelope = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: file))
        envelope["keyID"] = "next"
        envelope["signature"] = try key.signature(for: payload).base64EncodedString()
        try JSONEncoder().encode(envelope).write(to: file)
        #expect(throws: MediaFailure.self) { try MediaEngineCatalog(directory: dir) }
        let catalog = try MediaEngineCatalog(directory: dir, keys: keys)
        #expect(catalog.keyID == "next")
        let pin = try #require(catalog.current(.sd))
        #expect(!MediaEngineCatalog.verify(Data("tampered archive".utf8), sha256: try #require(pin.sha256)))
        #expect(throws: MediaFailure.self) { try MediaEngineCatalog(directory: dir, keys: [:]) }
        let changed = payload + Data([10])
        try changed.write(to: dir.appending(path: "catalog.json"))
        envelope["sha256"] = SHA256.hash(data: changed).map { String(format: "%02x", $0) }.joined()
        try JSONEncoder().encode(envelope).write(to: file)
        #expect(throws: MediaFailure.self) { try MediaEngineCatalog(directory: dir, keys: keys) }
        envelope["signature"] = try key.signature(for: changed).base64EncodedString()
        envelope["sha256"] = String(repeating: "0", count: 64)
        try JSONEncoder().encode(envelope).write(to: file)
        #expect(throws: MediaFailure.self) { try MediaEngineCatalog(directory: dir, keys: keys) }
    }

    @Test func retryBeforeSamplingStopsAtThree() async throws {
        var delays: [Duration] = []
        var count = 0
        let failure = MLXStartupFailure(code: 1, stage: "", reason: .temporary)
        try await MLXStartupFailure.run(sleep: { delays.append($0) }) {
            count += 1
            if count < 3 { throw failure }
        }
        #expect(count == 3 && delays == [.seconds(1), .seconds(2)])
        count = 0
        do {
            try await MLXStartupFailure.run(sleep: { _ in }) { count += 1; throw failure }
            Issue.record("Unbounded startup")
        } catch let error as MediaFailure {
            #expect(count == 3 && error.localizedDescription.contains("attempt 3"))
        }
        #expect(!MLXStartupFailure(code: 1, stage: "Denoising", reason: nil).retryable)
        #expect(!MLXStartupFailure(code: 1, stage: "", reason: .memory).retryable)
        #expect(MLXStartupFailure.Reason.parse("ModuleNotFoundError: /Users/private") == .dependency)
        await #expect(throws: CancellationError.self) {
            try await MLXStartupFailure.run(sleep: { _ in throw CancellationError() }) { throw failure }
        }
    }

    @Test func wanFP16SafePresetDoesNotChangeImageToVideoOrGGUF() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let f = VideoFixture(root: root)
        for name in ["wan2.2_ti2v_5B_fp16.safetensors", "wan2.2-ti2v-5b-Q8_0.gguf", "wan2.2_vae.safetensors", "umt5_xxl_fp16.safetensors"] {
            try f.put(name)
        }
        let models = f.models()
        #expect(models.count == 2)
        for model in models {
            var options = MediaSettings.videoDefaults(.wan)
            options.prompt = "A red car"
            options.steps = 16
            let request = try MediaRequest(model: model, settings: options, commands: f.commands)
            #expect(request.settings.video?.preset == (model.wanFP16 ? .fast : .draft))
            #expect(request.settings.steps == (model.wanFP16 ? 32 : 16))
            if model.wanFP16 {
                let graph = try request.workflow(encoder: "test")
                #expect(String(decoding: graph, as: UTF8.self).contains("832"))
            }
            options.reference = root.appending(path: "image.png")
            #expect(try MediaRequest(model: model, settings: options, commands: f.commands).settings.video?.preset == .draft)
        }
    }
}

struct RemoteGPUTests {
    @Test func verifiedTokenRotationAndRemovalStayBoundToEndpoint() throws {
        let service = "com.maiachat.mac.test.remote-gpu.\(UUID().uuidString)"
        let a = try RemoteGPUConfiguration(endpoint: "https://gpu.example", enabled: true)
        let b = try RemoteGPUConfiguration(endpoint: "https://gpu.example:9000", enabled: true)
        let store = OpenRouterKeyStore(service: service, account: a.credentialID)
        defer { store.clear() }
        try store.replaceVerifiedToken("synthetic-first")
        #expect(store.load() == "synthetic-first")
        #expect(OpenRouterKeyStore(service: service, account: b.credentialID).load() == nil)
        #expect(throws: MediaFailure.self) { try store.replaceVerifiedToken("") }
        #expect(store.load() == "synthetic-first")
        try store.replaceVerifiedToken("synthetic-next")
        #expect(store.load() == "synthetic-next")
        try store.removeVerifiedToken()
        #expect(!store.hasKey)
        try store.removeVerifiedToken()
    }

    @Test func explicitEnableAndPrivateLANOnly() throws {
        #expect(throws: MediaFailure.self) { try RemoteGPUConfiguration(endpoint: "https://gpu.example") }
        for host in ["localhost", "127.0.0.1", "[::1]"] {
            let config = try RemoteGPUConfiguration(endpoint: "http://\(host):8080/v1/", enabled: true)
            #expect(!config.plaintextLAN && config.baseURL.path == "/v1")
        }
        for host in ["192.168.1.4", "10.0.0.1", "172.16.1.2", "172.31.255.254"] {
            let address = "http://" + host
            #expect(throws: MediaFailure.self) { try RemoteGPUConfiguration(endpoint: address, enabled: true) }
            #expect(try RemoteGPUConfiguration(endpoint: address, enabled: true, allowPrivateHTTP: true).plaintextLAN)
        }
        for address in ["http://gpu.local", "http://172.32.1.4", "http://10.0.0.1.example", "http://8.8.8.8",
                        "http://127.1", "http://012.0.0.1", "https://user:key@host", "https://host?a=secret",
                        "https://host/#token", "ftp://host", "https://host/other", "http://127.0.0.1:0"] {
            #expect(throws: MediaFailure.self) { try RemoteGPUConfiguration(endpoint: address, enabled: true, allowPrivateHTTP: true) }
        }
    }

    @Test func credentialsAndModelCapabilitiesStaySeparate() throws {
        let config = try RemoteGPUConfiguration(endpoint: "https://GPU.example/v1", enabled: true)
        let other = try RemoteGPUConfiguration(endpoint: "https://gpu.example:8123", enabled: true)
        #expect(config.credentialID != other.credentialID)
        let client = try RemoteGPUClient(configuration: config, token: "test-only-secret")
        #expect(!String(reflecting: client).contains("test-only-secret"))
        #expect(throws: MediaFailure.self) { try RemoteGPUClient(configuration: config, token: "abc\r\nInjected: x") }
        let data = Data(#"{"data":[{"id":"chat-id"},{"id":"img","modality":"images"},{"id":"vid","capabilities":["video","chat"]},{"id":"bad","modality":"audio"},{"id":"pending","status":"Missing components"},{"id":"/Users/private/path"},{"id":"img"}]}"#.utf8)
        let models = try RemoteGPUModel.parse(data)
        #expect(models.count == 4)
        #expect(models[0].capabilities == [.chat])
        #expect(models[1].capabilities == [.images])
        #expect(models[2].capabilities == [.videos, .chat])
        #expect(!models[3].ready)
        #expect(throws: MediaFailure.self) { try RemoteGPUModel.parse(Data(#"{"error":"token"}"#.utf8)) }
        let media = models.flatMap { $0.mediaModels(on: config) }
        #expect(media.count == 2 && media.allSatisfy { $0.compatibleEngines == [.remote] })
        var options = MediaSettings()
        options.prompt = "sunrise"
        let request = try MediaRequest(model: media[0], settings: options, commands: [:])
        let journal = String(decoding: try JSONEncoder().encode(request), as: UTF8.self)
        #expect(!journal.contains("test-only-secret") && !journal.contains("gpu.example"))
        options.reference = URL(filePath: "/Users/private/image.png")
        #expect(throws: MediaFailure.self) { try MediaRequest(model: media[0], settings: options, commands: [:]) }
    }
}

struct MediaProcessRecoveryTests {
    @Test func failedChildIsReapedBeforeRetryAndStderrRemainsPrivate() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let f = VideoFixture(root: root)
        try f.put("config.json", #"{"model_type":"ti2v","vae_z_dim":48,"quantization":{"bits":8}}"#)
        for name in ["model", "t5_encoder", "vae"] { try f.put(name + ".safetensors") }
        let model = try #require(VideoWeights.inspect(root, commands: Set(f.commands.keys), available: .max, tokenizer: true).first)
        var settings = MediaSettings.videoDefaults(.wan)
        settings.prompt = "A lake"
        let request = try MediaRequest(model: model, settings: settings, commands: f.commands)
        let cmd = EngineLaunchCommand(executable: "/bin/sh", arguments: ["-c", """
            if [ ! -e first-attempt ]; then
              touch first-attempt
              echo 'Resource temporarily unavailable /Users/PrivateMarker Bearer synthetic' >&2
              exit 1
            fi
            echo 'Denoising' >&2
            echo 'Out of memory /Users/PrivateMarker' >&2
            exit 1
            """], environment: [:], port: 0)
        var attempts = 0
        do {
            try await MLXStartupFailure.run(sleep: { _ in }) {
                attempts += 1
                try await LocalEngineController.runMediaCommand(cmd, request: request, output: root.appending(path: "out.mp4")) { _ in }
            }
            Issue.record("Expected a terminal failure")
        } catch let failure as MediaFailure {
            let message = failure.localizedDescription
            #expect(attempts == 2 && message.contains("Denoising") && message.contains("out of memory"))
            #expect(!message.contains("PrivateMarker") && !message.contains("synthetic"))
        }
    }
}

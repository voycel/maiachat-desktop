import CryptoKit
import Foundation
import Network
import Testing
@testable import MaiaCore

@MainActor private final class TestInference: LocalAPIInference {
    static let price = OpenRouterModel(id: "fixture/paid", name: "Paid", contextLength: 1000,
                                       promptPricePerMillion: 1, completionPricePerMillion: 2)
    func models(for scopes: Set<LocalAPIScope>, includeCloud: Bool) async -> [LocalAPIModel] {
        [
            .init(id: "fixture", route: .local(.lmstudio)),
            .init(id: "paid", route: .openRouter(Self.price)),
            .init(id: "image", route: .image),
            .init(id: descriptor?.name ?? "video", route: .video),
        ]
    }
    var videoQueue: MediaJobQueue?
    var descriptor: MediaModelDescriptor?
    func videoModel(_ name: String) -> (MediaModelDescriptor, [String: URL])? {
        guard let descriptor, name == descriptor.name else { return nil }
        return (descriptor, ["comfy-managed": URL(filePath: "/test/main.py")])
    }
    var chats = [LocalAPIChat]()
    var renders = [MediaSettings]()
    var cost: Double? = 0.0005
    var png = Data([137, 80, 78, 71, 13, 10, 26, 10])
    func stream(_ chat: LocalAPIChat) async throws -> AsyncThrowingStream<LocalStreamEvent, Error> {
        chats.append(chat)
        let usage = LocalStreamTelemetry(promptTokens: 3, completionTokens: 2, totalTokens: 5, costUSD: cost)
        return AsyncThrowingStream { continuation in
            continuation.yield(.textDelta("Hello "))
            continuation.yield(.textDelta("world"))
            continuation.yield(.finished(finishReason: "stop", telemetry: usage))
            continuation.finish()
        }
    }
    func image(model: String, settings: MediaSettings) async throws -> Data {
        renders.append(settings)
        return png
    }
}

@MainActor private final class APIFixture {
    let file: URL
    let keys: LocalAPIKeys
    let backend = TestInference()
    let server: LocalAPIServer
    let port = Int.random(in: 20000...48000)
    var base: String { "http://127.0.0.1:\(port)/v1" }
    let chat = #"{"model":"fixture","messages":[{"role":"user","content":"Hello"}]}"#
    let image = #"{"model":"image","prompt":"A boat","size":"512x512","steps":4,"seed":0}"#

    init() throws {
        file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).appending(path: "keys.json")
        keys = try LocalAPIKeys(file: file)
        server = LocalAPIServer(keys: keys, inference: backend)
    }
    func close() {
        server.stop()
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }
    func start() async throws {
        try server.start(LocalAPIBinding(port: port))
        for _ in 0..<200 where !server.listening && server.failure == nil { try await Task.sleep(for: .milliseconds(10)) }
        try #require(server.listening, "Listener failed to start")
    }

    struct Reply {
        let status: Int
        let mime: String?
        let data: Data
        var text: String { String(decoding: data, as: UTF8.self) }
        var json: [String: Any] { (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:] }
        var code: String? { (json["error"] as? [String: String])?["code"] }
        var ids: Set<String> { Set((json["data"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }) }
    }

    func call(_ path: String, _ secret: String? = nil, _ body: String? = nil) async throws -> Reply {
        let url = try #require(URL(string: base + path))
        var req = URLRequest(url: url, timeoutInterval: 5)
        if let secret { req.setValue("Bearer " + secret, forHTTPHeaderField: "Authorization") }
        if let body {
            req.httpMethod = "POST"
            req.httpBody = Data(body.utf8)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await URLSession.shared.data(for: req)
        let http = try #require(response as? HTTPURLResponse)
        return Reply(status: http.statusCode, mime: http.mimeType, data: data)
    }
}

@Suite(.serialized) @MainActor struct LocalAPITests {
    @Test func oneTimeSecretsAreRandomAndOnlyDigestsPersist() throws {
        let f = try APIFixture()
        defer { f.close() }
        let a = try f.keys.create(label: "First", scopes: [.chat])
        let b = try f.keys.create(label: "Second", scopes: [.images])
        #expect(a.secret != b.secret)
        #expect(a.secret.hasPrefix("maia_local_") && a.secret.utf8.count == 54)
        let raw = try String(contentsOf: f.file, encoding: .utf8)
        #expect(!raw.contains(a.secret) && !raw.contains(b.secret) && !raw.contains("maia_local_"))
        let expected = Data(SHA256.hash(data: Data(a.secret.utf8))).base64EncodedString()
        let stored = try #require(JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [[String: Any]])
        #expect(stored.first?["digest"] as? String == expected)
        let restored = try LocalAPIKeys(file: f.file)
        #expect(try restored.authenticate(a.secret).id == a.id)
        #expect(throws: LocalAPIError.self) { try restored.create(label: a.secret, scopes: [.chat]) }
        #expect(throws: LocalAPIError.self) { try restored.create(label: "Zero", scopes: []) }
        #expect(throws: LocalAPIError.self) { try restored.create(label: "Budget", scopes: [.chat], cloudCapMicros: 0) }
        #expect(throws: LocalAPIError.self) { try restored.create(label: "Rate", scopes: [.chat], rpm: 0) }
    }

    @Test func expiryRevocationAndRateWindow() throws {
        let f = try APIFixture()
        defer { f.close() }
        let now = Date()
        let a = try f.keys.create(label: "Scoped", scopes: [.chat], expires: now.addingTimeInterval(120), rpm: 1)
        let key = try f.keys.authenticate(a.secret, now: now)
        try f.keys.countRequest(key, now: now)
        #expect(throws: LocalAPIError.self) { try f.keys.countRequest(key, now: now.addingTimeInterval(59)) }
        try f.keys.countRequest(key, now: now.addingTimeInterval(60))
        #expect(throws: LocalAPIError.unauthorized) { try f.keys.authenticate(a.secret, now: now.addingTimeInterval(120)) }
        try f.server.revoke(a.id)
        #expect(throws: LocalAPIError.unauthorized) { try LocalAPIKeys(file: f.file).authenticate(a.secret) }
    }

    @Test func defaultOffLoopbackOnlyAndReservedPorts() throws {
        let f = try APIFixture()
        defer { f.close() }
        #expect(!f.server.listening && f.server.binding == nil)
        let binding = try LocalAPIBinding()
        #expect(binding.baseURL == "http://127.0.0.1:18765/v1")
        #expect(!binding.lan)
        for port in [0, 443, 1234, 1244, 8000, 11434, 65536] {
            #expect(throws: LocalAPIError.self) { try LocalAPIBinding(port: port) }
        }
        for address in ["0.0.0.0", "192.168.1.2", "::", "10.0.0.4"] {
            #expect(throws: LocalAPIError.self) { try LocalAPIBinding(lanAddress: address) }
        }
    }

    @Test func bindConflictDoesNotSilentlyChangePortOrInterface() async throws {
        let f = try APIFixture(), other = try APIFixture()
        defer { f.close(); other.close() }
        try await f.start()
        do { try other.server.start(LocalAPIBinding(port: f.port)) } catch { return }
        for _ in 0..<200 where other.server.failure == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!other.server.listening && other.server.failure != nil)
        #expect(try await f.call("/models").status == 401)
        try await other.start()
        #expect(other.server.binding?.port == other.port)
    }

    @Test func remoteClientAgainstLocalMediaServer() async throws {
        let f = try APIFixture()
        defer { f.close() }
        try await f.start()
        let key = try f.keys.create(label: "Remote node", scopes: [.chat, .images, .videos])
        let fixture = VideoFixture(root: f.file.deletingLastPathComponent().appending(path: "video"))
        f.backend.descriptor = try fixture.ltx()
        let queue = MediaJobQueue(library: .init(root: fixture.root.appending(path: "library")), coordinator: UnifiedMemoryCoordinator(),
                                  activeLLM: { false }, available: { .max }, render: VideoFixture.movie)
        f.backend.videoQueue = queue
        let config = try RemoteGPUConfiguration(endpoint: f.base, enabled: true)
        let rejected = try RemoteGPUClient(configuration: config, token: "wrong")
        await #expect(throws: MediaFailure.self) { try await rejected.discover() }
        let client = try RemoteGPUClient(configuration: config, token: key.secret)
        let models = try await client.discover()
        let chat = try #require(models.first { $0.capabilities == [.chat] })
        let reply = try await client.chat(model: chat, messages: [.init(text: "Hello", user: true)])
        #expect(reply.text == "Hello world")
        let media = models.flatMap { $0.mediaModels(on: config) }
        #expect(media.count == 2)
        for model in media {
            var settings = MediaSettings()
            settings.prompt = "A sailing boat"
            if model.modality == .video { settings.video = VideoSettings() }
            let request = try MediaRequest(model: model, settings: settings, commands: [:])
            let url = fixture.root.appending(path: model.modality.rawValue)
            try await client.render(request, to: url) { _ in }
            let received = try Data(contentsOf: url)
            if model.modality == .video {
                #expect(received.dropFirst(4).prefix(4) == Data("ftyp".utf8))
            } else { #expect(received == f.backend.png) }
        }
        try f.server.revoke(key.id)
        await #expect(throws: MediaFailure.self) { try await client.discover() }
        #expect(f.server.recent.allSatisfy { !$0.path.contains(key.secret) })
    }

    @Test func wanExplicitDraftRejectedBeforeQueueAndDefaultIsFast() async throws {
        let f = try APIFixture()
        defer { f.close() }
        try await f.start()
        let key = try f.keys.create(label: "Video", scopes: [.videos])
        let fixture = VideoFixture(root: f.file.deletingLastPathComponent().appending(path: "video"))
        for file in ["wan2.2_ti2v_5B_fp16.safetensors", "umt5_xxl_fp16.safetensors", "wan2.2_vae.safetensors"] {
            try fixture.put(file)
        }
        let model = try #require(fixture.models().first)
        f.backend.descriptor = model
        let queue = MediaJobQueue(library: .init(root: fixture.root.appending(path: "library")), activeLLM: { true })
        defer { queue.stop() }
        f.backend.videoQueue = queue
        let draft = #"{"model":"\#(model.name)","prompt":"Lake","preset":"360p"}"#
        let result = try await f.call("/videos", key.secret, draft)
        #expect(result.status == 400 && result.code == "unsafe_wan_draft" && queue.jobs.isEmpty)
        let safe = try await f.call("/videos", key.secret, #"{"model":"\#(model.name)","prompt":"Lake"}"#)
        #expect(safe.status == 202 && safe.json["size"] as? String == "832x480")
    }

    @Test func liveModelsScopesAllowlistAndRevocation() async throws {
        let f = try APIFixture()
        defer { f.close() }
        try await f.start()
        let all = try f.keys.create(label: "Studio", scopes: [.chat, .images, .videos])
        let one = try f.keys.create(label: "Limited", scopes: [.chat, .images], models: ["image"])
        let images = try f.keys.create(label: "Images", scopes: [.images])
        #expect(try await f.call("/models", all.secret).ids == ["fixture", "image", "video"])
        #expect(try await f.call("/models", one.secret).ids == ["image"])
        #expect(try await f.call("/models", images.secret).ids == ["image"])
        let denied = try await f.call("/chat/completions", images.secret, f.chat)
        #expect(denied.status == 403 && denied.code == "insufficient_scope")
        #expect(try await f.call("/chat/completions", one.secret, f.chat).code == "model_not_allowed")
        #expect(try await f.call("/videos", one.secret, "{}").status == 403)
        #expect(f.backend.chats.isEmpty)
        try f.server.revoke(images.id)
        for secret in [nil, "maia_local_invalid", images.secret] {
            let rejected = try await f.call("/models", secret)
            #expect(rejected.status == 401 && rejected.code == "invalid_api_key")
        }
    }

    @Test func liveJSONAndIncrementalSSE() async throws {
        let f = try APIFixture()
        defer { f.close() }
        try await f.start()
        let key = try f.keys.create(label: "Chat", scopes: [.chat]).secret
        let result = try await f.call("/chat/completions", key, f.chat)
        #expect(result.status == 200 && result.mime == "application/json")
        let choice = try #require((result.json["choices"] as? [[String: Any]])?.first)
        #expect((choice["message"] as? [String: String])?["content"] == "Hello world")
        #expect((result.json["usage"] as? [String: Int])?["total_tokens"] == 5)
        let streaming = f.chat.dropLast() + #","stream":true,"max_tokens":23}"#
        let reply = try await f.call("/chat/completions", key, String(streaming))
        #expect(reply.mime == "text/event-stream")
        let frames = reply.text.components(separatedBy: "\n\n").filter { !$0.isEmpty }
        #expect(frames.count == 5 && frames.last == "data: [DONE]")
        #expect(frames[1].contains("Hello ") && frames[2].contains("world") && frames[3].contains("stop"))
        #expect(f.backend.chats.last?.maxTokens == 23)
        #expect(try await f.call("/images/generations", key, f.image).status == 403)
        #expect(try await f.call("/chat/completions", key, "{}").status == 400)
    }

    @Test func liveImageBase64AndOwnerOnlyURL() async throws {
        let f = try APIFixture()
        defer { f.close() }
        try await f.start()
        let key = try f.keys.create(label: "Images", scopes: [.images])
        let other = try f.keys.create(label: "Other", scopes: [.images]).secret
        let result = try await f.call("/images/generations", key.secret, f.image)
        #expect(result.status == 200)
        #expect((result.json["data"] as? [[String: String]])?.first?["b64_json"] == f.backend.png.base64EncodedString())
        #expect(f.backend.renders.first?.size == .draft && f.backend.renders.first?.seed == 0)
        let request = f.image.dropLast() + #","response_format":"url"}"#
        let urlReply = try await f.call("/images/generations", key.secret, String(request))
        let url = try #require((urlReply.json["data"] as? [[String: String]])?.first?["url"])
        #expect(url.hasPrefix(f.base + "/images/assets/") && !url.contains(key.secret))
        let path = String(url.dropFirst(f.base.count))
        #expect(try await f.call(path).status == 401)
        #expect(try await f.call(path, other).status == 404)
        let download = try await f.call(path, key.secret)
        #expect(download.mime == "image/png" && download.data == f.backend.png)
        try f.server.revoke(key.id)
        #expect(try await f.call(path, key.secret).status == 401)
        #expect(try await f.call("/images/generations", other, f.image.replacingOccurrences(of: "512x512", with: "1x1")).status == 400)
    }

    @Test func videoReferenceAndRevocationWhileRunning() async throws {
        let f = try APIFixture()
        defer { f.close() }
        try await f.start()
        let fixture = VideoFixture(root: f.file.deletingLastPathComponent().appending(path: "video"))
        let model = try fixture.ltx()
        f.backend.descriptor = model
        let coordinator = UnifiedMemoryCoordinator()
        let queue = MediaJobQueue(library: .init(root: fixture.root.appending(path: "library")), coordinator: coordinator,
                                  activeLLM: { false }, available: { .max }) { _, _, progress in
            progress(0.42)
            try await Task.sleep(for: .seconds(30))
        }
        f.backend.videoQueue = queue
        let owner = try f.keys.create(label: "Owner", scopes: [.videos])
        let png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
        let data = #"{"model":"\#(model.name)","prompt":"Lake","input_reference":"data:image/png;base64,\#(png)"}"#
        let submitted = try await f.call("/videos", owner.secret, data)
        try #require(submitted.status == 202)
        #expect(submitted.json["mode"] as? String == "i2v")
        let reference = try #require(queue.jobs[0].request.settings.reference)
        #expect(reference.deletingLastPathComponent().lastPathComponent == ".references")
        #expect(FileManager.default.fileExists(atPath: reference.path))
        let path = "/videos/" + (try #require(submitted.json["id"] as? String))
        for _ in 0..<100 where queue.jobs[0].progress == 0 { try await Task.sleep(for: .milliseconds(10)) }
        let active = try await f.call(path, owner.secret)
        #expect(active.json["status"] as? String == "in_progress" && active.json["progress"] as? Int == 42)
        try f.server.revoke(owner.id)
        #expect(try await f.call(path, owner.secret).status == 401)
        for _ in 0..<100 where coordinator.rendering { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!coordinator.rendering && queue.jobs[0].state == .cancelled)
        #expect(MediaJobQueue(library: queue.library, activeLLM: { false }).jobs.first?.state == .cancelled)
    }

    @Test func liveVideoContractAndIsolation() async throws {
        let f = try APIFixture()
        defer { f.close() }
        try await f.start()
        let key = try f.keys.create(label: "User", scopes: Set(LocalAPIScope.allCases)).secret
        let fixture = VideoFixture(root: f.file.deletingLastPathComponent().appending(path: "video"))
        let model = try fixture.ltx()
        f.backend.descriptor = model
        let scheduler = UnifiedMemoryCoordinator()
        try #require(scheduler.reserve(bytes: 1, available: 2, activeLLM: false) == nil)
        let queue = MediaJobQueue(library: .init(root: fixture.root.appending(path: "library")), coordinator: scheduler,
                                  activeLLM: { false }, available: { .max }, render: VideoFixture.movie)
        f.backend.videoQueue = queue
        let other = try f.keys.create(label: "Other", scopes: [.videos]).secret
        let chat = try f.keys.create(label: "No video", scopes: [.chat]).secret
        let restricted = try f.keys.create(label: "Restricted", scopes: [.videos], models: ["other"]).secret
        let body = #"{"model":"\#(model.name)","prompt":"A lake","size":"640x352","duration":1,"fps":8,"seed":0}"#
        #expect(try await f.call("/videos", nil, body).status == 401)
        #expect(try await f.call("/videos", chat, body).status == 403)
        #expect(try await f.call("/videos", restricted, body).status == 403)
        for extra in [#""input_reference":"file:///private/example""#, #""input_reference":"https://example.com""#, #""command":"ls""#, #""seconds":6"#] {
            #expect(try await f.call("/videos", key, String(body.dropLast()) + "," + extra + "}").status == 400)
        }
        let submitted = try await f.call("/videos", key, body)
        #expect(submitted.status == 202 && submitted.json["status"] as? String == "queued")
        let path = "/videos/" + (try #require(submitted.json["id"] as? String))
        for route in [path, path + "/content", path + "/cancel"] {
            let post = route.hasSuffix("cancel") ? "{}" : nil
            #expect(try await f.call(route, "bad", post).status == 401)
            #expect(try await f.call(route, chat, post).status == 403)
            #expect(try await f.call(route, other, post).status == 404)
        }
        #expect(try await f.call(path + "/content", key).status == 409)
        let waiting = try await f.call("/videos", other, body)
        let cancel = "/videos/" + (try #require(waiting.json["id"] as? String)) + "/cancel"
        #expect(try await f.call(cancel, other, "{}").json["status"] as? String == "cancelled")
        scheduler.release()
        for _ in 0..<250 where queue.jobs[0].state != .completed { try await Task.sleep(for: .milliseconds(20)) }
        let final = try await f.call(path, key)
        #expect(final.json["status"] as? String == "completed" && final.json["progress"] as? Int == 100)
        #expect(final.json["seed"] as? Int == 0 && final.json["completed_at"] != nil && !final.text.contains(fixture.root.path))
        let restored = MediaJobQueue(library: queue.library, activeLLM: { false })
        f.backend.videoQueue = restored
        let movie = try await f.call(path + "/content", key)
        #expect(movie.status == 200 && movie.mime == "video/mp4")
        #expect(movie.data.dropFirst(4).prefix(4) == Data("ftyp".utf8))
        #expect(try await f.call(path + "/content", other).status == 404)
        try restored.delete(queue.jobs[0].id)
        #expect(try await f.call(path + "/content", key).status == 404)
        #expect(try await f.call(path, key).status == 404)
        for path in ["/shell", "/files", "/computer/control", "/bridge", "/tools", "/cli", "/responses", "/images/assets/secret"] {
            #expect(try await f.call(path, key, "{}").status == 404)
        }
        #expect(try await f.call("/chat/completions", key, String(f.chat.dropLast()) + #","tools":[]}"#).status == 400)
        #expect(try await f.call("/chat/completions", key, f.chat.replacingOccurrences(of: "fixture", with: "claudeCLI")).status == 403)
        let file = String(f.image.dropLast()) + #","reference":"file:///private/example"}"#
        #expect(try await f.call("/images/generations", key, file).status == 400)
        #expect(f.backend.chats.isEmpty && f.backend.renders.isEmpty)
        _ = try await f.call("/\(key)?token=\(key)", key)
        #expect(f.server.recent.allSatisfy { !$0.path.contains(key) && !$0.keyLabel.contains(key) && !$0.method.contains(key) })
    }

    @Test func liveRateAndPreflightCloudSpend() async throws {
        let f = try APIFixture()
        defer { f.close() }
        try await f.start()
        let limited = try f.keys.create(label: "Slow", scopes: [.chat], rpm: 1).secret
        let paid = f.chat.replacingOccurrences(of: "fixture", with: "paid")
        #expect(try await f.call("/chat/completions", limited, paid).status == 403)
        let slow = try await f.call("/models", limited)
        #expect(slow.status == 429 && slow.code == "rate_limit_exceeded")
        let key = try f.keys.create(label: "Paid", scopes: [.chat], cloudCapMicros: 5100)
        #expect(try await f.call("/models", key.secret).ids == ["fixture", "paid"])
        #expect(try await f.call("/chat/completions", key.secret, paid).status == 200)
        let next = try await f.call("/chat/completions", key.secret, paid)
        #expect(next.status == 429 && next.code == "spend_cap_exceeded")
        #expect(f.backend.chats.count == 1 && f.backend.chats.first?.priceLimit != nil)
        #expect(try LocalAPIKeys(file: f.file).authenticate(key.secret).spentMicros == 500)
    }

    @Test func reservationsSurviveMissingCostAndRelaunch() throws {
        let f = try APIFixture()
        defer { f.close() }
        let key = try f.keys.create(label: "Shared", scopes: [.chat], cloudCapMicros: 1000)
        try f.keys.reserve(600, for: key.id)
        #expect(throws: LocalAPIError.self) { try f.keys.reserve(401, for: key.id) }
        try f.keys.settle(600, actualUSD: nil, for: key.id)
        #expect(try LocalAPIKeys(file: f.file).authenticate(key.secret).spentMicros == 600)
        try f.keys.settle(600, actualUSD: 0.0001, for: key.id)
        try f.keys.reserve(900, for: key.id)
        #expect(throws: LocalAPIError.self) { try f.keys.reserve(1, for: key.id) }
    }

    @Test func sharedEngineRoutesRejectCLIsAndRemoteTargets() async throws {
        let engine = EngineStatus(descriptor: .descriptor(for: .lmstudio), isInstalled: true, state: .running,
                                  loadedModelIDs: ["fixture", "embed", "/Users/example/model", "llm:cloud", "Z-Image-Turbo"])
        let list = LocalAPIModel.localModels([engine])
        #expect(list.map(\.id) == ["fixture"])
        let resolved = try DesktopInferenceService.localEndpoint(engine: engine, id: .lmstudio, modelID: "",
                                                                 fallback: "fixture", preferAnthropic: false, thinking: .auto)
        #expect(resolved.modelID == "fixture" && resolved.baseURL.host == "127.0.0.1")
        let chat = LocalAPIChat(model: try #require(list.first), messages: [], temperature: nil, maxTokens: 2, priceLimit: nil)
        for endpoint in [LocalEndpointConfig(engineID: .lmstudio, baseURL: URL(string: "https://example.invalid")!, modelID: "fixture"),
                         LocalEndpointConfig(engineID: .lmstudio, baseURL: resolved.baseURL, dialect: .codexCLI, modelID: "fixture")] {
            await #expect(throws: LocalAPIError.forbidden) { try await DesktopInferenceService.stream(chat, endpoint: endpoint) }
        }
        let cloud = try DesktopInferenceService.openRouterEndpoint(modelID: "paid", key: "synthetic", label: "Paid")
        let request = try LocalDirectClient.buildURLRequest(endpoint: cloud, messages: [], maxTokens: 21, priceLimit: CloudPriceLimit(TestInference.price))
        let body = try #require(request.httpBody)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        let provider = try #require(json["provider"] as? [String: Any])
        #expect((provider["max_price"] as? [String: Double])?["request"] == 0)
        #expect(provider["allow_fallbacks"] as? Bool == false)
    }

    @Test func ollamaAliasesMustBeLocalEvenWhenNamesLookLocal() {
        let tags = Data(#"{"models":[{"name":"local"},{"name":"alias","remote_host":"https://example.invalid"},{"name":"alias2","remote_model":"paid"}]}"#.utf8)
        let engine = EngineStatus(descriptor: .descriptor(for: .ollama), isInstalled: true, state: .running,
                                  availableModelIDs: ["local", "alias", "alias2"])
        #expect(LocalAPIModel.localModels([engine]).isEmpty)
        let models = LocalAPIModel.localModels([engine], localOllamaIDs: DesktopInferenceService.localTags(tags))
        #expect(models.map(\.id) == ["local"])
    }

    @Test func memoryAdmissionAndPresentationPrivacy() throws {
        let memory = UnifiedMemoryCoordinator()
        try memory.beginAPIChat()
        #expect(memory.reserve(bytes: 1, available: 10, activeLLM: false) != nil)
        memory.endAPIChat()
        #expect(memory.reserve(bytes: 1, available: 10, activeLLM: false) == nil)
        #expect(throws: LocalAPIError.self) { try memory.beginAPIChat() }
        for mode in [PresentationPrivacy.broadcast, .recording] {
            #expect(mode.diagnostic("Bearer maia_local_synthetic1234") == "Bearer ••••")
        }
    }
}

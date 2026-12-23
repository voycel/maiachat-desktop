import Foundation
import ImageIO
import Network
import Observation

public struct LocalAPIRequestLog: Identifiable, Sendable {
    public let id = UUID()
    public let method: String
    public let path: String
    public let status: Int
    public let keyLabel: String
    public let milliseconds: Int
}

@MainActor @Observable public final class LocalAPIServer {
    public let keys: LocalAPIKeys
    public private(set) var binding: LocalAPIBinding?
    public private(set) var listening = false
    public private(set) var failure: String?
    public private(set) var recent: [LocalAPIRequestLog] = []
    private let inference: LocalAPIInference
    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var clients: [UUID: (NWConnection, Task<Void, Never>)] = [:]
    @ObservationIgnored private var owners: [UUID: UUID] = [:]
    @ObservationIgnored private var assets: [UUID: (owner: UUID, data: Data, expires: Date)] = [:]

    public init(keys: LocalAPIKeys, inference: LocalAPIInference) {
        self.keys = keys
        self.inference = inference
    }

    public func start(_ address: LocalAPIBinding) throws {
        guard listener == nil else { return }
        let next = try address.makeListener()
        failure = nil
        binding = address
        listener = next
        next.stateUpdateHandler = { [weak self, weak next] state in
            Task { @MainActor in
                guard let self, let next, self.listener === next else { return }
                switch state {
                case .ready: self.listening = true
                case .failed, .waiting:
                    self.stop()
                    self.failure = "Cannot listen on this address. Check the network or choose a different port."
                default: break
                }
            }
        }
        next.newConnectionHandler = { [weak self, weak next] connection in
            Task { @MainActor in
                guard let self, let next, self.listener === next, self.clients.count < 32 else {
                    connection.cancel()
                    return
                }
                self.accept(connection)
            }
        }
        next.start(queue: .global(qos: .userInitiated))
    }

    public func stop() {
        listener?.cancel()
        listener = nil
        for (connection, task) in clients.values { task.cancel(); connection.cancel() }
        clients.removeAll()
        owners.removeAll()
        assets.removeAll()
        binding = nil
        listening = false
    }

    public func revoke(_ id: UUID) throws {
        try keys.revoke(id)
        if let queue = inference.videoQueue {
            for job in queue.jobs where job.owner == id { queue.cancel(job.id) }
        }
        for (client, owner) in owners where owner == id {
            clients[client]?.1.cancel()
            clients[client]?.0.cancel()
        }
        assets = assets.filter { $0.value.owner != id }
    }

    private func accept(_ connection: NWConnection) {
        let id = UUID()
        let task = Task {
            let timeout = Task {
                try await Task.sleep(for: .seconds(15))
                connection.cancel()
            }
            defer {
                timeout.cancel()
                connection.stateUpdateHandler = nil
                connection.cancel()
                clients[id] = nil
                owners[id] = nil
            }
            let response = LocalHTTPResponse(connection)
            let start = ContinuousClock.now
            var label = "—"
            var method = "—"
            var path = "Unknown route"
            do {
                let request = try await LocalHTTPRequest.read(connection)
                timeout.cancel()
                try Task.checkCancellation()
                let route = Route(request)
                method = ["GET", "POST", "PUT", "DELETE", "OPTIONS", "PATCH", "HEAD"].contains(request.method) ? request.method : "Other"
                path = route.logPath
                let key = try keys.authenticate(request.bearer)
                label = key.label
                owners[id] = key.id
                try keys.countRequest(key)
                try await serve(route, request.body, key, response)
            } catch is CancellationError {
                return
            } catch {
                await response.fail(error as? LocalAPIError ?? .unavailable)
            }
            guard method != "—", !Task.isCancelled else { return }
            let duration = start.duration(to: .now).components
            let ms = Int(duration.seconds * 1000 + duration.attoseconds / 1_000_000_000_000_000)
            recent.insert(LocalAPIRequestLog(method: method, path: path, status: response.status, keyLabel: label, milliseconds: ms), at: 0)
            if recent.count > 50 { recent.removeLast() }
        }
        connection.stateUpdateHandler = { state in
            if case .failed = state { task.cancel() }
        }
        clients[id] = (connection, task)
        connection.start(queue: .global(qos: .userInitiated))
    }

    /// Log only canonical route names. Even an untrusted path or query can contain a credential.
    private enum Route {
        case models, chat, image, asset(UUID), video, videoStatus(UUID), videoContent(UUID), videoCancel(UUID), unknown
        init(_ request: LocalHTTPRequest) {
            switch (request.method, request.path) {
            case ("GET", "/v1/models"): self = .models
            case ("POST", "/v1/chat/completions"): self = .chat
            case ("POST", "/v1/images/generations"): self = .image
            case ("POST", "/v1/videos"): self = .video
            default:
                let parts = request.path.split(separator: "/", omittingEmptySubsequences: false)
                guard parts.count >= 4, parts[1] == "v1" else { self = .unknown; return }
                if request.method == "GET", parts.count == 5, parts[2] == "images", parts[3] == "assets",
                   let id = UUID(uuidString: String(parts[4])) {
                    self = .asset(id)
                } else if parts[2] == "videos", let id = UUID(uuidString: String(parts[3])) {
                    switch (request.method, parts.count, parts.last) {
                    case ("GET", 4, _): self = .videoStatus(id)
                    case ("GET", 5, "content"): self = .videoContent(id)
                    case ("POST", 5, "cancel"): self = .videoCancel(id)
                    default: self = .unknown
                    }
                } else { self = .unknown }
            }
        }

        var logPath: String {
            switch self {
            case .models: "/v1/models"
            case .chat: "/v1/chat/completions"
            case .image: "/v1/images/generations"
            case .asset: "/v1/images/assets/{id}"
            case .video: "/v1/videos"
            case .videoStatus: "/v1/videos/{id}"
            case .videoContent: "/v1/videos/{id}/content"
            case .videoCancel: "/v1/videos/{id}/cancel"
            case .unknown: "Unknown route"
            }
        }

        var scope: LocalAPIScope? {
            switch self {
            case .models, .unknown: nil
            case .chat: .chat
            case .image, .asset: .images
            case .video, .videoStatus, .videoContent, .videoCancel: .videos
            }
        }
    }

    private func serve(_ route: Route, _ body: Data, _ key: LocalAPIKey, _ response: LocalHTTPResponse) async throws {
        if let scope = route.scope, !key.scopes.contains(scope) {
            throw LocalAPIError(403, "insufficient_scope", "This key requires the \(scope.rawValue) scope.")
        }
        switch route {
        case .models:
            let catalog = await inference.models(for: key.scopes, includeCloud: key.cloudCapMicros != nil)
            try Task.checkCancellation()
            let rows = catalog.filter(key.allows).map { model -> [String: Any] in
                ["id": model.id, "object": "model", "created": 0, "owned_by": model.isCloud ? "openrouter" : "local",
                 "modality": model.scope.rawValue, "status": model.status]
            }
            try await response.json(["object": "list", "data": rows])
        case .chat: try await chat(body, key, response)
        case .image: try await image(body, key, response)
        case .asset(let id):
            guard let asset = assets[id], asset.owner == key.id, asset.expires > Date() else {
                throw LocalAPIError(404, "asset_not_found", "Image not found or expired.")
            }
            try await response.png(asset.data)
        case .video:
            try await submitVideo(body, key, response)
        case .videoStatus(let id), .videoContent(let id), .videoCancel(let id):
            guard let queue = inference.videoQueue,
                  let i = queue.jobs.firstIndex(where: { $0.id == id && $0.owner == key.id && $0.request.settings.video != nil }),
                  key.models?.contains(queue.jobs[i].request.model.name) ?? true else {
                throw LocalAPIError(404, "video_not_found", "Video not found.")
            }
            if case .videoContent = route {
                guard queue.jobs[i].state == .completed, queue.assets.contains(where: { $0.id == id }) else {
                    throw LocalAPIError(409, "video_not_ready", "Video is not ready.")
                }
                try await response.mp4(queue.library.movie(id))
            } else {
                if case .videoCancel = route { queue.cancel(id) }
                try await response.json(queue.jobs[i].apiVideo)
            }
        case .unknown: throw LocalAPIError(404, "not_found", "Unknown inference endpoint.")
        }
    }

    private func authorized(_ id: String, _ scope: LocalAPIScope, _ key: LocalAPIKey) async throws -> LocalAPIModel {
        let catalog = await inference.models(for: [scope], includeCloud: key.cloudCapMicros != nil)
        try Task.checkCancellation()
        guard let model = catalog.first(where: { $0.id == id && $0.scope == scope }),
              key.allows(model) else { throw LocalAPIError.forbidden }
        return model
    }

    private struct VideoBody: Decodable {
        let model: String
        let prompt: String
        let size, resolution, preset, input_reference, negative_prompt: String?
        let seconds, duration, fps, steps: Int?
        let seed: UInt32?
        let guidance: Double?
        let tiled_vae: Bool?
    }

    private func submitVideo(_ body: Data, _ key: LocalAPIKey, _ response: LocalHTTPResponse) async throws {
        let fields: Set<String> = ["model", "prompt", "size", "resolution", "preset", "input_reference", "seconds",
                                   "duration", "fps", "steps", "seed", "guidance", "negative_prompt", "tiled_vae"]
        guard let input = try? JSONDecoder().decode(VideoBody.self, from: body),
              let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any], Set(json.keys).isSubset(of: fields),
              input.prompt.utf8.count <= 8192, !input.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !input.prompt.contains("\0"), (input.negative_prompt ?? "").utf8.count <= 8192,
              [input.size, input.resolution, input.preset].compactMap({ $0 }).count <= 1,
              input.seconds == nil || input.duration == nil,
              let preset = VideoPreset.parse(input.size ?? input.resolution ?? input.preset ?? "360p") else {
            throw LocalAPIError.badRequest
        }
        let route = try await authorized(input.model, .videos, key)
        guard case .video = route.route, let queue = inference.videoQueue,
              let (model, commands) = inference.videoModel(route.id), model.status == .ready,
              model.name == route.id, queue.persistenceError == nil else { throw LocalAPIError.unavailable }
        if model.wanFP16 && input.input_reference == nil && preset == .draft &&
            (input.size != nil || input.resolution != nil || input.preset != nil) {
            throw LocalAPIError(400, "unsafe_wan_draft", "Wan FP16 text drafts can show colour breakup. Use 480p or a first frame.")
        }
        var settings = MediaSettings.videoDefaults(model.family)
        settings.prompt = input.prompt
        settings.negative = input.negative_prompt ?? ""
        settings.seed = input.seed
        settings.guidance = input.guidance ?? settings.guidance
        settings.steps = input.steps ?? settings.steps
        var video = VideoSettings()
        video.preset = preset
        video.fps = input.fps ?? (model.family == .h3 ? 24 : 16)
        video.seconds = input.seconds ?? input.duration ?? 1
        video.tiled = input.tiled_vae ?? true
        settings.video = video
        guard video.valid, VideoPreset.supported(by: model.compatibleEngines.first).contains(preset),
              model.family != .h3 || video.fps == 24, (1...100).contains(settings.steps),
              (0...30).contains(settings.guidance), !settings.negative.contains("\0") else { throw LocalAPIError.badRequest }
        if let reference = input.input_reference {
            // No client paths, URLs, file lookups or remote downloads. Re-encode pixels without metadata.
            let value = ["data:image/png;base64,", "data:image/jpeg;base64,"].first(where: { reference.hasPrefix($0) })
                .map { String(reference.dropFirst($0.count)) } ?? reference
            guard let bytes = Data(base64Encoded: value),
                  bytes.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) || bytes.starts(with: [255, 216, 255]) else {
                throw LocalAPIError.badRequest
            }
            let dir = queue.library.root.appending(path: ".references")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let url = dir.appending(path: UUID().uuidString + ".png")
            do { try VideoReference.write(source: CGImageSourceCreateWithData(bytes as CFData, nil), to: url) }
            catch { throw LocalAPIError.badRequest }
            settings.reference = url
        }
        let request = try MediaRequest(model: model, settings: settings, commands: commands)
        let id = queue.enqueue(request, owner: key.id)
        guard queue.persistenceError == nil, let job = queue.jobs.last, job.id == id else { throw LocalAPIError.unavailable }
        try await response.json(job.apiVideo, code: 202)
    }

    private struct ChatBody: Decodable {
        struct Message: Decodable { let role: String; let content: String }
        let model: String
        let messages: [Message]
        let stream: Bool?
        let max_tokens: Int?
        let max_completion_tokens: Int?
        let temperature: Double?
        let n: Int?
    }

    private func chat(_ body: Data, _ key: LocalAPIKey, _ response: LocalHTTPResponse) async throws {
        guard let input = try? JSONDecoder().decode(ChatBody.self, from: body), !input.messages.isEmpty,
              input.messages.count <= 512, input.n ?? 1 == 1, (0...2).contains(input.temperature ?? 1),
              let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              json["tools"] == nil, json["functions"] == nil, json["tool_choice"] == nil else { throw LocalAPIError.badRequest }
        let model = try await authorized(input.model, .chat, key)
        let messages = try input.messages.map { message -> LocalChatMessage in
            guard let role = LocalChatMessage.Role(rawValue: message.role == "developer" ? "system" : message.role),
                  role != .tool else { throw LocalAPIError.badRequest }
            return LocalChatMessage(role: role, content: message.content)
        }
        let limit = input.max_completion_tokens ?? input.max_tokens ?? 2048
        guard (1...32768).contains(limit) else { throw LocalAPIError.badRequest }
        var price: CloudPriceLimit?
        var reserved = 0
        if case .openRouter(let route) = model.route {
            guard let quote = CloudPriceLimit(route) else { throw LocalAPIError.forbidden }
            price = quote
            reserved = quote.reservation(maxTokens: limit)
            try keys.reserve(reserved, for: key.id)
        }
        let local = !model.isCloud
        if local { try UnifiedMemoryCoordinator.shared.beginAPIChat() }
        defer { if local { UnifiedMemoryCoordinator.shared.endAPIChat() } }
        let job = LocalAPIChat(model: model, messages: messages, temperature: input.temperature, maxTokens: limit, priceLimit: price)
        let events = try await inference.stream(job)
        let id = "chatcmpl-" + UUID().uuidString
        let created = Int(Date().timeIntervalSince1970)
        var text = ""
        var finish = "stop"
        var usage = LocalStreamTelemetry()
        var sent = false
        func chunk(_ delta: [String: String], reason: String? = nil) -> [String: Any] {
            ["id": id, "object": "chat.completion.chunk", "created": created, "model": model.id,
             "choices": [["index": 0, "delta": delta, "finish_reason": reason as Any] as [String: Any]]]
        }
        for try await event in events {
            try Task.checkCancellation()
            switch event {
            case .textDelta(let part):
                if input.stream == true {
                    if !sent { try await response.event(chunk(["role": "assistant"])) }
                    try await response.event(chunk(["content": part]))
                } else { text += part }
                sent = true
            case .finished(let reason, let telemetry):
                finish = reason ?? "stop"
                usage = telemetry
            case .error: throw LocalAPIError.unavailable
            default: break
            }
        }
        try Task.checkCancellation()
        if reserved > 0 { try keys.settle(reserved, actualUSD: usage.costUSD, for: key.id) }
        guard sent else { throw LocalAPIError.unavailable }
        if input.stream == true {
            try await response.event(chunk([:], reason: finish))
            try await response.event(nil)
        } else {
            try await response.json([
                "id": id, "object": "chat.completion", "created": created, "model": model.id,
                "choices": [["index": 0, "message": ["role": "assistant", "content": text], "finish_reason": finish] as [String: Any]],
                "usage": ["prompt_tokens": usage.promptTokens, "completion_tokens": usage.completionTokens, "total_tokens": usage.totalTokens]
            ])
        }
    }

    private struct ImageBody: Decodable {
        let model: String
        let prompt: String
        let size: String?
        let steps: Int?
        let seed: UInt32?
        let n: Int?
        let response_format: String?
    }

    private func image(_ body: Data, _ key: LocalAPIKey, _ response: LocalHTTPResponse) async throws {
        guard let input = try? JSONDecoder().decode(ImageBody.self, from: body), input.n ?? 1 == 1,
              let fields = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              Set(fields.keys).isDisjoint(with: ["reference", "image", "image_path", "output_path", "executable", "command"]),
              ["url", "b64_json"].contains(input.response_format ?? "b64_json"), input.prompt.utf8.count <= 8192,
              !input.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !input.prompt.contains("\0"),
              (1...100).contains(input.steps ?? 4), let size = MediaSettings.Size.allCases.first(where: {
                  let (w, h) = $0.dimensions
                  return "\(w)x\(h)" == (input.size ?? "512x512")
              }) else { throw LocalAPIError.badRequest }
        let model = try await authorized(input.model, .images, key)
        var settings = MediaSettings()
        settings.prompt = input.prompt
        settings.steps = input.steps ?? (model.id.lowercased().contains("turbo") ? 4 : 20)
        settings.size = size
        settings.seed = input.seed
        let data = try await inference.image(model: model.id, settings: settings)
        try Task.checkCancellation()
        let result: [String: String]
        if input.response_format == "url", let binding {
            let id = UUID()
            assets = assets.filter { $0.value.expires > Date() }
            if assets.count >= 16, let oldest = assets.min(by: { $0.value.expires < $1.value.expires }) {
                assets[oldest.key] = nil
            }
            assets[id] = (key.id, data, Date().addingTimeInterval(3600))
            result = ["url": "\(binding.baseURL)/images/assets/\(id.uuidString)"]
        } else { result = ["b64_json": data.base64EncodedString()] }
        try await response.json(["created": Int(Date().timeIntervalSince1970), "data": [result]])
    }
}

extension MediaJob {
    var apiVideo: [String: Any] {
        guard let video = request.settings.video else { return [:] }
        let (width, height) = video.preset.dimensions()
        var json: [String: Any] = [
            "id": id.uuidString, "object": "video", "model": request.model.name, "engine": request.engine.rawValue,
            "created_at": Int(created.timeIntervalSince1970), "status": state == .running ? "in_progress" : state.rawValue,
            "progress": Int(progress * 100), "size": "\(width)x\(height)", "fps": video.fps, "seconds": video.seconds,
            "frames": video.frames, "seed": request.settings.seed ?? 0, "steps": request.settings.steps,
            "mode": request.settings.reference == nil ? "t2v" : "i2v"
        ]
        if let started { json["started_at"] = Int(started.timeIntervalSince1970) }
        if let finished { json[state == .completed ? "completed_at" : "finished_at"] = Int(finished.timeIntervalSince1970) }
        if state == .failed { json["error"] = ["code": "render_failed", "message": message] }
        return json
    }
}

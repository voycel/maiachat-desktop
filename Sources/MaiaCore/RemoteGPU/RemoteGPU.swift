import CryptoKit
import Foundation

public struct RemoteGPUConfiguration: Sendable, Equatable {
    public let baseURL: URL
    public let plaintextLAN: Bool
    public var credentialID: String {
        SHA256.hash(data: Data(baseURL.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    public init(endpoint: String, enabled: Bool = false, allowPrivateHTTP: Bool = false) throws {
        guard enabled else { throw MediaFailure("Enable Remote GPU first.") }
        let input = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.contains(where: { $0.isWhitespace || "%\\?#@".contains($0) }),
              var parts = URLComponents(string: input), let host = parts.host?.lowercased(), !host.isEmpty,
              let scheme = parts.scheme?.lowercased(), ["https", "http"].contains(scheme),
              parts.user == nil, parts.password == nil, (1...65535).contains(parts.port ?? 443),
              ["", "/", "/v1", "/v1/"].contains(parts.path) else {
            throw MediaFailure("Enter a server URL with an optional port and /v1. Keep credentials in the token field.")
        }
        let octets = host.split(separator: ".", omittingEmptySubsequences: false).compactMap { UInt8($0) }
        let ipv4 = octets.count == 4 && octets.map(String.init).joined(separator: ".") == host
        let loopback = host == "localhost" || host == "[::1]" || (ipv4 && octets[0] == 127)
        let lan = ipv4 && (octets[0] == 10 || (octets[0] == 172 && (16...31).contains(octets[1])) ||
                           (octets[0] == 192 && octets[1] == 168))
        guard scheme == "https" || loopback || (allowPrivateHTTP && lan) else {
            throw MediaFailure("Use HTTPS. Plain HTTP requires a trusted private IPv4 address and explicit permission.")
        }
        parts.scheme = scheme
        parts.host = scheme == "http" && host == "localhost" ? "127.0.0.1" : host
        parts.path = "/v1"
        guard let url = parts.url else { throw MediaFailure("Invalid GPU server address.") }
        baseURL = url
        plaintextLAN = scheme == "http" && !loopback
    }
}

public struct RemoteGPUModel: Hashable, Sendable, Identifiable {
    public let id: String
    public let capabilities: Set<LocalAPIScope>
    public let ready: Bool

    public static func parse(_ data: Data) throws -> [Self] {
        struct Response: Decodable {
            struct Row: Decodable {
                let id: String
                let modality, status: String?
                let capabilities: [String]?
            }
            let data: [Row]
        }
        guard let response = try? JSONDecoder().decode(Response.self, from: data), response.data.count <= 4096 else {
            throw MediaFailure("The server did not return an OpenAI-compatible model list.")
        }
        var seen = Set<String>()
        return response.data.compactMap { row in
            let id = row.id
            guard (1...256).contains(id.utf8.count), !id.hasPrefix("/"), !id.hasPrefix("~"),
                  !id.contains("://"), !id.contains(".."), !id.contains("\\"),
                  !id.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
                  PresentationPrivacy.recording.diagnostic(id) == id, seen.insert(id).inserted else { return nil }
            let fallback = LocalModelEntry.isChatCapableModelID(id) ? ["chat"] : []
            let declared = row.capabilities ?? row.modality.map { [$0] } ?? fallback
            let scopes = Set(declared.compactMap { name -> LocalAPIScope? in
                switch name.lowercased() {
                case "chat", "text", "chat.completions": .chat
                case "image", "images", "images.generations": .images
                case "video", "videos": .videos
                default: nil
                }
            })
            guard !scopes.isEmpty else { return nil }
            return Self(id: id, capabilities: scopes, ready: row.status == nil || row.status?.lowercased() == "ready")
        }
    }
}

/// No shared cookies, credential cache, redirects or server-supplied download URLs.
public final class RemoteGPUClient: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let configuration: RemoteGPUConfiguration
    private let token: String
    private let session: URLSession
    public var description: String { "Remote GPU (credentials hidden)" }
    public var debugDescription: String { description }

    private final class ResponsePolicy: NSObject, URLSessionDownloadDelegate {
        let limit: Int64
        init(limit: Int) { self.limit = Int64(limit) }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                        didFinishDownloadingTo location: URL) {}

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                        didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
            if totalBytesWritten > limit || totalBytesExpectedToWrite > limit { downloadTask.cancel() }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    public init(configuration: RemoteGPUConfiguration, token: String) throws {
        guard token.utf8.count <= 4096, token.utf8.allSatisfy({ (33...126).contains($0) }),
              !token.isEmpty || (configuration.baseURL.scheme == "http" && !configuration.plaintextLAN) else {
            throw MediaFailure("Enter the GPU server’s bearer token without spaces.")
        }
        self.configuration = configuration
        self.token = token
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.connectionProxyDictionary = [:]
        session = URLSession(configuration: config)
    }

    deinit { session.invalidateAndCancel() }
    public func disconnect() { session.invalidateAndCancel() }

    public func containsCredential(_ value: String) -> Bool {
        !token.isEmpty && value.contains(token)
    }

    private func call(_ path: String, body: [String: Any]? = nil, timeout: TimeInterval = 15,
                      limit: Int = 4_000_000) async throws -> Data {
        var request = URLRequest(url: configuration.baseURL.appending(path: path), timeoutInterval: timeout)
        if !token.isEmpty { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        do {
            try Task.checkCancellation()
            let (file, response) = try await session.download(for: request, delegate: ResponsePolicy(limit: limit))
            defer { try? FileManager.default.removeItem(at: file) }
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                throw MediaFailure([401, 403].contains(code) ? "Access denied. Check the token and model permissions." :
                    "GPU server returned HTTP \(code). Check the service and endpoint.")
            }
            guard let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= limit else {
                throw MediaFailure("The GPU server response is too large.")
            }
            return try Data(contentsOf: file, options: .mappedIfSafe)
        } catch let error as MediaFailure { throw error }
        catch {
            try Task.checkCancellation()
            throw MediaFailure("Could not reach the GPU server. Check its address, certificate and firewall.")
        }
    }

    public func discover() async throws -> [RemoteGPUModel] {
        let models = try RemoteGPUModel.parse(try await call("models"))
        return models.filter { !containsCredential($0.id) }
    }

    public struct Message: Sendable, Identifiable {
        public let id = UUID()
        public let text: String
        public let user: Bool
        public init(text: String, user: Bool) { self.text = text; self.user = user }
    }

    public func chat(model: RemoteGPUModel, messages: [Message]) async throws -> Message {
        guard model.ready, model.capabilities.contains(.chat) else { throw MediaFailure("Select a ready chat model.") }
        let turns = messages.map { ["role": $0.user ? "user" : "assistant", "content": $0.text] }
        let data = try await call("chat/completions", body: ["model": model.id, "messages": turns, "stream": false], timeout: 300)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = obj["choices"] as? [[String: Any]], let message = choices.first?["message"] as? [String: Any],
              let text = message["content"] as? String else { throw MediaFailure("No chat reply received.") }
        return Message(text: token.isEmpty ? text : text.replacingOccurrences(of: token, with: "••••"), user: false)
    }

    public func render(_ request: MediaRequest, to output: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard request.engine == .remote, request.model.url.host == configuration.credentialID,
              let model = request.model.remoteID else { throw MediaFailure("Reconnect the selected GPU server.") }
        let settings = request.settings
        let (w, h) = settings.video?.preset.dimensions() ?? settings.size.dimensions
        var body: [String: Any] = ["model": model, "prompt": settings.prompt, "size": "\(w)x\(h)"]
        if let video = settings.video {
            body["seconds"] = video.seconds
            body["fps"] = video.fps
            struct Job: Decodable { let id, status: String; let progress: Double? }
            let decoder = JSONDecoder()
            let submission = try await call("videos", body: body, timeout: 60)
            guard var job = try? decoder.decode(Job.self, from: submission),
                  job.id.wholeMatch(of: /[A-Za-z0-9_-]{1,128}/) != nil else { throw MediaFailure("Video submission failed. Check the remote queue before retrying.") }
            let path = "videos/" + job.id
            let deadline = ContinuousClock.now + .seconds(7200)
            do {
                while ["queued", "in_progress", "running"].contains(job.status) {
                    guard ContinuousClock.now < deadline else { throw MediaFailure("Remote video timed out.") }
                    progress((job.progress ?? 0) / 100)
                    try await Task.sleep(for: .seconds(2))
                    let next = try decoder.decode(Job.self, from: try await call(path))
                    guard next.id == job.id else { throw MediaFailure("Unexpected remote video ID.") }
                    job = next
                }
                guard job.status == "completed" else { throw MediaFailure("The remote video job did not complete.") }
                let bytes = try await call(path + "/content", timeout: 300, limit: 512_000_000)
                try Task.checkCancellation()
                try bytes.write(to: output, options: .atomic)
            } catch {
                if Task.isCancelled {
                    _ = await Task.detached { try? await self.call(path + "/cancel", body: [:], timeout: 3) }.value
                }
                throw error
            }
        } else {
            body["response_format"] = "b64_json"
            let data = try await call("images/generations", body: body, timeout: 600, limit: 64_000_000)
            guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let rows = obj["data"] as? [[String: Any]], let value = rows.first?["b64_json"] as? String,
                  let bytes = Data(base64Encoded: value), bytes.starts(with: [137,80,78,71,13,10,26,10]) else {
                throw MediaFailure("The server must return a base64 PNG at the selected size.")
            }
            try Task.checkCancellation()
            try bytes.write(to: output, options: .atomic)
        }
    }
}

extension RemoteGPUModel {
    public func mediaModels(
        on config: RemoteGPUConfiguration,
        labelPrefix: String = "Remote GPU · ",
        detail: String = "Only your prompt and output settings go to the GPU server."
    ) -> [MediaModelDescriptor] {
        [MediaModelDescriptor.Modality.image, .video].compactMap { modality in
            guard ready, capabilities.contains(modality == .image ? .images : .videos) else { return nil }
            let digest = SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined()
            let url = URL(string: "maia-remote://\(config.credentialID)/\(modality.rawValue)/\(digest)")!
            return MediaModelDescriptor(url: url, name: labelPrefix + id, modality: modality, family: .unknown,
                format: labelPrefix.contains("Colab") ? "Colab GPU" : "Remote",
                requiredComponents: [], estimatedBytes: 0, compatibleEngines: [.remote],
                status: .ready, detail: detail,
                mfluxBase: nil, remoteID: id)
        }
    }
}

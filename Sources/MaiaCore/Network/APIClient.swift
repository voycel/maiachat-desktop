import CryptoKit
import Foundation

/// The app's only network client. Every request carries the session cookie and the server's own
/// Origin, which is what better-auth and the same-origin checks on mutations expect.
@MainActor
public final class APIClient {
    public let baseURL: URL
    public private(set) var session: NativeSession?
    /// True while screens show saved copies because the network failed.
    public private(set) var offline = false
    /// Called when the server says the session is gone, so the UI returns to sign-in.
    public var onSessionLost: (() -> Void)?

    /// Explicitly ephemeral launches keep the session in process memory only.
    private let store: KeychainStore?
    private let userAgent: String
    private let urlSession: URLSession
    private let streamSession: URLSession
    private let cacheDirectory: URL
    private let decoder = JSONDecoder()

    /// The sign-in server field as a base URL: https anywhere, plain http only on this Mac.
    /// A trailing slash is dropped so the same server always compares equal.
    public nonisolated static func serverURL(from text: String) -> URL? {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        guard let url = URL(string: trimmed), let host = url.host(), let scheme = url.scheme?.lowercased() else { return nil }
        let local = ["localhost", "127.0.0.1", "::1"].contains(host)
        return scheme == "https" || (scheme == "http" && local) ? url : nil
    }

    public init(baseURL: URL, store: KeychainStore?, userAgent: String, cacheDirectory: URL) {
        self.baseURL = baseURL
        self.store = store
        self.userAgent = userAgent
        self.cacheDirectory = cacheDirectory
        session = store?.load()

        // The cookie is sent by hand, so the system cookie jar never sees it.
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 90 // "Run now" on a routine waits up to 60 s server-side.
        urlSession = URLSession(configuration: config)

        // Agent replies can pause for minutes between chunks while tools run.
        let streamConfig = config.copy() as? URLSessionConfiguration ?? config
        streamConfig.timeoutIntervalForRequest = 900
        streamConfig.timeoutIntervalForResource = 6 * 60 * 60
        streamSession = URLSession(configuration: streamConfig)
    }

    public var signedIn: Bool { session != nil }

    // MARK: Sign-in

    public func signIn(email: String, password: String) async throws {
        let body: [String: Any] = ["email": email.trimmingCharacters(in: .whitespaces), "password": password, "rememberMe": true]
        let (data, http) = try await perform(request("/api/auth/sign-in/email", method: "POST", body: body))
        guard (200..<300).contains(http.statusCode) else {
            throw APIError(status: http.statusCode, message: APIError.message(status: http.statusCode, body: data))
        }
        let headers = http.allHeaderFields.reduce(into: [String: String]()) { result, field in
            if let key = field.key as? String, let value = field.value as? String { result[key] = value }
        }
        guard let url = http.url,
              let cookie = HTTPCookie.cookies(withResponseHeaderFields: headers, for: url).first(where: { $0.name.hasSuffix("session_token") })
        else { throw APIError(status: http.statusCode, message: "The server did not start a session.") }
        let user = (try? decoder.decode(SignInReply.self, from: data))?.user
        try keep(NativeSession(cookieName: cookie.name, cookieValue: cookie.value, user: user))
    }

    public func googleStartURL(challenge: String) -> URL? {
        URL(string: "/api/native/v1/auth/google/start?challenge=\(challenge)", relativeTo: baseURL)?.absoluteURL
    }

    public func exchangeGoogleCode(_ code: String, verifier: String) async throws {
        let session: NativeSession = try await send("POST", "/api/native/v1/auth/exchange", body: ["code": code, "verifier": verifier])
        try keep(session)
    }

    public func signOut() async {
        _ = try? await sendRaw("POST", "/api/auth/sign-out", body: [:])
        forget()
    }

    /// Drops the local session and every cached response.
    public func forget() {
        session = nil
        store?.clear()
        try? FileManager.default.removeItem(at: cacheDirectory)
    }

    private func keep(_ newSession: NativeSession) throws {
        // Always establish the live in-memory session first; Keychain ACL mismatch on ad-hoc rebuilds
        // should never silently discard a valid Google OAuth sign-in.
        session = newSession
        do {
            try store?.save(newSession)
        } catch {
            // Keep active session in memory even if Login Keychain refuses overwrite under ad-hoc signing.
        }
    }

    // MARK: JSON calls

    /// GET; with `cache`, a network failure falls back to the last good copy.
    public func get<T: Decodable>(_ path: String, cache: Bool = false) async throws -> T {
        do {
            let data = try await checked(request(path))
            if cache { saveCache(data, for: path) }
            offline = false
            return try decoder.decode(T.self, from: data)
        } catch let error as URLError where cache {
            guard let saved = try? Data(contentsOf: cacheFile(for: path)) else { throw error }
            offline = true
            return try decoder.decode(T.self, from: saved)
        }
    }

    public func send<T: Decodable>(_ method: String, _ path: String, body: [String: Any]? = nil) async throws -> T {
        try decoder.decode(T.self, from: try await sendRaw(method, path, body: body))
    }

    @discardableResult
    public func sendRaw(_ method: String, _ path: String, body: [String: Any]? = nil) async throws -> Data {
        let data = try await checked(request(path, method: method, body: body))
        offline = false
        return data
    }

    @discardableResult
    public func delete(_ path: String, body: [String: Any]? = nil) async throws -> Data {
        try await sendRaw("DELETE", path, body: body)
    }

    // MARK: MaiaChat Cloud Credits & ZDR Gateway

    /// Fetches the signed-in user's MaiaChat Cloud Credit wallet (`GET /api/billing/wallet`).
    public func fetchCloudWallet() async throws -> CloudWalletSummary {
        let envelope: CloudWalletEnvelope = try await get("/api/billing/wallet", cache: false)
        return envelope.wallet
    }

    /// Fetches the MaiaChat Cloud `/api/v1/models` catalog (frontier, open-weight, and uncensored ZDR models).
    /// Note: `/api/v1/models` is an API-key-authenticated gateway endpoint, so a `401` here must NEVER
    /// invalidate the user's Better Auth login session cookie.
    public func fetchCloudGatewayModels(apiKey: String? = nil) async throws -> [CloudGatewayModel] {
        var req = try request("/api/v1/models")
        if let apiKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines), !apiKey.isEmpty {
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        let data = try await checked(req, checkSessionLoss: false)
        offline = false
        let response = try decoder.decode(CloudGatewayModelsResponse.self, from: data)
        return response.cloudModels
    }

    // MARK: MaiaChat External / Personal API Keys

    /// Lists MaiaChat external API keys (`GET /api/external-api-keys`).
    public func listExternalAPIKeys() async throws -> [ExternalAPIKeyRecord] {
        let page: ExternalAPIKeyListPage = try await get("/api/external-api-keys", cache: false)
        return page.apiKeys
    }

    /// Creates a new MaiaChat external API key (`POST /api/external-api-keys`).
    /// Pass `scopes: nil` to issue default inference scopes (`models:read`, `capabilities:read`, `chat:write`, `responses:write`).
    public func createExternalAPIKey(
        name: String,
        scopes: [String]? = nil,
        expiresAt: String? = nil
    ) async throws -> CreatedExternalAPIKey {
        var body: [String: Any] = ["name": name.trimmingCharacters(in: .whitespacesAndNewlines)]
        if let scopes, !scopes.isEmpty {
            body["scopes"] = scopes
        }
        if let expiresAt, !expiresAt.isEmpty {
            body["expiresAt"] = expiresAt
        }
        let envelope: CreatedExternalAPIKeyEnvelope = try await send("POST", "/api/external-api-keys", body: body)
        return envelope.apiKey
    }

    /// Revokes an active MaiaChat external API key (`DELETE /api/external-api-keys`).
    public func revokeExternalAPIKey(id: String) async throws {
        _ = try await delete("/api/external-api-keys", body: ["id": id])
    }

    // MARK: Cloud Autonomous Tasks

    /// Lists recent cloud autonomous tasks (`GET /api/task/autonomous?limit=...&status=...`).
    public func listAutonomousTasks(limit: Int = 25, status: String? = nil) async throws -> [CloudAutonomousTask] {
        let clampedLimit = min(max(limit, 1), 100)
        var queryParts = ["limit=\(clampedLimit)"]
        if let status = status?.trimmingCharacters(in: .whitespacesAndNewlines), !status.isEmpty {
            queryParts.append("status=\(Self.encodeQueryValue(status))")
        }
        let path = "/api/task/autonomous?\(queryParts.joined(separator: "&"))"
        let envelope: CloudAutonomousTask.ListEnvelope = try await get(path, cache: false)
        return envelope.tasks ?? []
    }

    /// Fetches a specific cloud autonomous task by key (`GET /api/task/autonomous?taskKey=...`).
    public func getAutonomousTask(taskKey: String) async throws -> CloudAutonomousTask {
        let encoded = Self.encodeQueryValue(taskKey)
        let envelope: CloudAutonomousTask.DetailEnvelope = try await get("/api/task/autonomous?taskKey=\(encoded)", cache: false)
        guard let task = envelope.task else {
            throw APIError(status: 404, message: "Task not found.", code: "NOT_FOUND")
        }
        return task
    }

    /// Starts a cloud autonomous task on MaiaChat Cloud and returns its NDJSON byte stream (`POST /api/task/autonomous`).
    public func startAutonomousTaskStream(_ req: StartCloudAutonomousTaskRequest) async throws -> URLSession.AsyncBytes {
        try await textStream("/api/task/autonomous", body: req.toRequestBody())
    }

    /// Queues a live steering message into a running cloud autonomous task (`POST /api/task/autonomous/<taskKey>/steer`).
    public func steerAutonomousTask(taskKey: String, message: String) async throws {
        let encoded = Self.encodePathSegment(taskKey)
        _ = try await sendRaw("POST", "/api/task/autonomous/\(encoded)/steer", body: ["message": message])
    }

    /// Aborts a running or paused cloud autonomous task (`DELETE /api/task/autonomous?taskKey=<encoded>`).
    public func abortAutonomousTask(taskKey: String) async throws {
        let encoded = Self.encodeQueryValue(taskKey)
        _ = try await delete("/api/task/autonomous?taskKey=\(encoded)")
    }

    private nonisolated static func encodeQueryValue(_ value: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    private nonisolated static func encodePathSegment(_ value: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    /// Raw bytes (screenshots, bridge script downloads); nil for 204 No Content.
    public func bytes(_ path: String) async throws -> Data? {
        let (data, http) = try await perform(request(path))
        if http.statusCode == 204 { return nil }
        guard (200..<300).contains(http.statusCode) else {
            throw APIError(status: http.statusCode, message: APIError.message(status: http.statusCode, body: data),
                           code: APIError.code(from: data))
        }
        offline = false
        return data
    }

    /// POST /api/chat; the caller reads the server-sent events line by line and cancels its task to stop.
    public func chatStream(_ body: [String: Any]) async throws -> URLSession.AsyncBytes {
        try await rawStream("/api/chat", body: body, accept: "text/event-stream")
    }

    /// POST /api/chat/side-chat; streams plain UTF-8 text deltas without saving to the main conversation.
    public func textStream(_ path: String, body: [String: Any]) async throws -> URLSession.AsyncBytes {
        try await rawStream(path, body: body, accept: "text/plain")
    }

    private func rawStream(_ path: String, body: [String: Any], accept: String) async throws -> URLSession.AsyncBytes {
        var request = try request(path, method: "POST", body: body)
        request.setValue(accept, forHTTPHeaderField: "Accept")
        let (bytes, response) = try await streamSession.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw APIError(status: 0, message: "No response from MaiaChat.") }
        guard (200..<300).contains(http.statusCode) else {
            var data = Data()
            for try await byte in bytes {
                data.append(byte)
                if data.count > 64_000 { break }
            }
            checkAuth(status: http.statusCode, body: data)
            throw APIError(status: http.statusCode, message: APIError.message(status: http.statusCode, body: data),
                           code: APIError.code(from: data))
        }
        offline = false
        return bytes
    }

    /// True when pointed at a local development server (localhost / loopback).
    public var isLocalServer: Bool {
        guard let host = baseURL.host()?.lowercased() else { return false }
        return ["localhost", "127.0.0.1", "::1"].contains(host)
    }

    /// Short display label for the server host (e.g. "localhost:3100", "[::1]:3099", or "maiachat.com").
    public var serverLabel: String {
        guard let host = baseURL.host() else { return baseURL.absoluteString }
        let formattedHost = Self.formatHost(host)
        return baseURL.port.map { "\(formattedHost):\($0)" } ?? formattedHost
    }

    /// Formats the HTTP `Origin` header value, bracketing IPv6 literals (`http://[::1]:3099`).
    public nonisolated static func originHeader(for url: URL) -> String {
        guard let scheme = url.scheme, let host = url.host() else { return url.absoluteString }
        let formattedHost = formatHost(host)
        return url.port.map { "\(scheme)://\(formattedHost):\($0)" } ?? "\(scheme)://\(formattedHost)"
    }

    private nonisolated static func formatHost(_ host: String) -> String {
        if host.contains(":") && !(host.hasPrefix("[") && host.hasSuffix("]")) {
            return "[\(host)]"
        }
        return host
    }

    // MARK: Plumbing

    private var origin: String {
        Self.originHeader(for: baseURL)
    }

    private func request(_ path: String, method: String = "GET", body: [String: Any]? = nil) throws -> URLRequest {
        guard let url = URL(string: path, relativeTo: baseURL)?.absoluteURL else {
            throw APIError(status: 0, message: "That address isn't valid.")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue(origin, forHTTPHeaderField: "Origin")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if let session { request.setValue("\(session.cookieName)=\(session.cookieValue)", forHTTPHeaderField: "Cookie") }
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    private func perform(_ request: URLRequest, checkSessionLoss: Bool = true) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await urlSession.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw APIError(status: 0, message: "No response from MaiaChat.") }
        if checkSessionLoss {
            checkAuth(status: http.statusCode, body: data)
        }
        return (data, http)
    }

    private func checked(_ request: URLRequest, checkSessionLoss: Bool = true) async throws -> Data {
        let (data, http) = try await perform(request, checkSessionLoss: checkSessionLoss)
        guard (200..<300).contains(http.statusCode) else {
            throw APIError(status: http.statusCode, message: APIError.message(status: http.statusCode, body: data),
                           code: APIError.code(from: data))
        }
        return data
    }

    private func checkAuth(status: Int, body: Data) {
        guard session != nil, APIError.isSessionLoss(status: status, body: body) else { return }
        forget()
        onSessionLost?()
    }

    private func cacheFile(for path: String) -> URL {
        let digest = SHA256.hash(data: Data((baseURL.absoluteString + path).utf8))
        return cacheDirectory.appending(path: digest.map { String(format: "%02x", $0) }.joined() + ".json")
    }

    private func saveCache(_ data: Data, for path: String) {
        try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        try? data.write(to: cacheFile(for: path), options: .atomic)
    }

    private struct SignInReply: Decodable {
        let user: User?
    }
}

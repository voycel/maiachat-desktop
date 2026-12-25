import Foundation
import Network
import Testing
@testable import MaiaCore

/// Spins up a tiny localhost HTTP server on an ephemeral port to verify APIClient
/// headers, error codes, session loss detection, DELETE, and plain-text streaming.
@MainActor
struct APIClientIntegrationTests {
    private final class StubHTTPServer: @unchecked Sendable {
        let port: UInt16
        private let listener: NWListener
        private let queue = DispatchQueue(label: "StubHTTPServer")
        private let handler: @Sendable (String, String, String) -> (Int, String, String)

        init(handler: @escaping @Sendable (String, String, String) -> (Int, String, String)) throws {
            self.handler = handler
            listener = try NWListener(using: .tcp, on: .any)
            let ready = DispatchSemaphore(value: 0)

            listener.stateUpdateHandler = { state in
                if case .ready = state {
                    ready.signal()
                }
            }
            listener.newConnectionHandler = { [handler, queue] conn in
                conn.start(queue: queue)
                @Sendable func readMore(accumulated: Data) {
                    conn.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, isComplete, _ in
                        var buf = accumulated
                        if let data { buf.append(data) }
                        let raw = String(decoding: buf, as: UTF8.self)
                        if let sep = raw.range(of: "\r\n\r\n") {
                            let headerPart = String(raw[..<sep.lowerBound])
                            let bodyPart = String(raw[sep.upperBound...])
                            let contentLength = headerPart
                                .components(separatedBy: "\r\n")
                                .first { $0.lowercased().hasPrefix("content-length:") }
                                .flatMap { Int($0.split(separator: ":", maxSplits: 1).last?.trimmingCharacters(in: .whitespaces) ?? "") } ?? 0
                            if bodyPart.utf8.count >= contentLength || isComplete {
                                let firstLine = headerPart.split(separator: "\r\n", maxSplits: 1).first.map(String.init) ?? ""
                                let parts = firstLine.split(separator: " ")
                                let method = parts.count > 0 ? String(parts[0]) : "GET"
                                let path = parts.count > 1 ? String(parts[1]) : "/"
                                let (status, contentType, payload) = handler(method, path, bodyPart)
                                let payloadData = Data(payload.utf8)
                                let response = "HTTP/1.1 \(status) OK\r\nContent-Type: \(contentType)\r\nContent-Length: \(payloadData.count)\r\nConnection: close\r\n\r\n"
                                var out = Data(response.utf8)
                                out.append(payloadData)
                                conn.send(content: out, completion: .contentProcessed { _ in conn.cancel() })
                                return
                            }
                        }
                        if !isComplete {
                            readMore(accumulated: buf)
                        } else {
                            conn.cancel()
                        }
                    }
                }
                readMore(accumulated: Data())
            }
            listener.start(queue: queue)
            _ = ready.wait(timeout: .now() + 5)
            port = listener.port?.rawValue ?? 0
        }

        func stop() { listener.cancel() }
    }

    @Test func shouldDecodeEndpointsAndTriggerSessionLossOnLowercaseUnauthorized() async throws {
        let server = try StubHTTPServer { method, path, _ in
            switch (method, path) {
            case ("GET", "/api/native/v1/me"):
                return (401, "application/json", #"{"error":"Unauthorized","code":"unauthorized"}"#)
            case ("POST", "/api/bots"):
                return (201, "application/json", #"{"bot":{"id":"b1","conversationId":"c1","name":"Forge","role":"coder","profile":{"emoji":"🔧","color":"slate","presetKey":"forge"}}}"#)
            case ("DELETE", "/api/api-keys?id=k1"):
                return (200, "application/json", #"{"success":true}"#)
            case ("POST", "/api/chat/side-chat"):
                return (200, "text/plain; charset=utf-8", "Quick side answer.")
            default:
                return (404, "application/json", #"{"error":"Not found"}"#)
            }
        }
        defer { server.stop() }

        let base = URL(string: "http://127.0.0.1:\(server.port)")!
        let tmpCache = FileManager.default.temporaryDirectory.appending(path: "maia-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpCache) }

        let store = KeychainStore(service: "com.maiachat.mac.test.\(UUID().uuidString)")
        defer { store.clear() }
        try store.save(NativeSession(cookieName: "better-auth.session_token", cookieValue: "tok", user: nil))

        let client = APIClient(baseURL: base, store: store, userAgent: "MaiaChat-test/1", cacheDirectory: tmpCache)
        #expect(client.isLocalServer)
        #expect(client.signedIn)

        // 1. Hire bot returns Bot.Envelope cleanly
        let hired: Bot.Envelope = try await client.send("POST", "/api/bots", body: ["name": "Forge", "presetKey": "forge"])
        #expect(hired.bot.id == "b1")
        #expect(hired.bot.name == "Forge")

        // 2. DELETE API key succeeds
        _ = try await client.delete("/api/api-keys?id=k1")

        // 3. Side-chat plain-text streaming works
        let stream = try await client.textStream("/api/chat/side-chat", body: ["seed": ["quotedText": "hi"], "turns": [["role": "user", "content": "explain"]]])
        var received = Data()
        for try await byte in stream { received.append(byte) }
        #expect(String(data: received, encoding: .utf8) == "Quick side answer.")

        // 4. Lowercase "unauthorized" 401 triggers onSessionLost
        var lost = false
        client.onSessionLost = { lost = true }
        do {
            let _: Me = try await client.get("/api/native/v1/me")
            Issue.record("Expected 401 to throw")
        } catch let error as APIError {
            #expect(error.status == 401)
            #expect(error.code == "unauthorized")
        }
        #expect(lost)
        #expect(!client.signedIn)
    }

    @Test func shouldListCreateAndRevokeExternalAPIKeysAndGenerateCLISnippets() async throws {
        let server = try StubHTTPServer { method, path, body in
            switch (method, path) {
            case ("GET", "/api/external-api-keys"):
                return (200, "application/json", #"{"success":true,"apiKeys":[{"id":"11111111-1111-1111-1111-111111111111","name":"Claude Code","keyHint":"9f2a","scopes":["models:read","chat:write"],"isActive":true,"lastUsedAt":null,"expiresAt":null,"createdAt":"2026-12-08T19:00:00.000Z"}]}"#)
            case ("POST", "/api/external-api-keys"):
                #expect(body.contains("Claude Code"))
                return (201, "application/json", #"{"success":true,"apiKey":{"id":"22222222-2222-2222-2222-222222222222","name":"Claude Code","key":"maia_sk_live_demo_secret","keyHint":"cret","scopes":["models:read","capabilities:read","chat:write","responses:write"]}}"#)
            case ("DELETE", "/api/external-api-keys"):
                #expect(body.contains("22222222-2222-2222-2222-222222222222"))
                return (200, "application/json", #"{"success":true}"#)
            default:
                return (404, "application/json", #"{"error":"Not found"}"#)
            }
        }
        defer { server.stop() }

        let base = URL(string: "http://127.0.0.1:\(server.port)")!
        let tmpCache = FileManager.default.temporaryDirectory.appending(path: "maia-extkey-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpCache) }
        let store = KeychainStore(service: "com.maiachat.mac.test.extkey.\(UUID().uuidString)")
        defer { store.clear() }
        try store.save(NativeSession(cookieName: "better-auth.session_token", cookieValue: "tok", user: nil))

        let client = APIClient(baseURL: base, store: store, userAgent: "MaiaChat-test/1", cacheDirectory: tmpCache)

        let listed = try await client.listExternalAPIKeys()
        #expect(listed.count == 1)
        #expect(listed.first?.maskedKey == "maia_sk_••••9f2a")

        let created = try await client.createExternalAPIKey(name: "Claude Code")
        #expect(created.key == "maia_sk_live_demo_secret")
        #expect(created.scopes.contains("chat:write"))

        let claudeSnippet = created.claudeCodeSnippet(serverBaseURL: URL(string: "https://maiachat.com")!)
        #expect(claudeSnippet.contains(#"ANTHROPIC_BASE_URL="https://maiachat.com/api""#))
        #expect(claudeSnippet.contains("maia_sk_live_demo_secret"))
        let openAISnippet = created.openAIClientSnippet(serverBaseURL: URL(string: "https://maiachat.com")!)
        #expect(openAISnippet.contains(#"OPENAI_BASE_URL="https://maiachat.com/api/v1""#))

        try await client.revokeExternalAPIKey(id: created.id)
    }

    @Test func shouldPreserveGoogleSessionWhenCloudGatewayModelsReturns401MissingAPIKey() async throws {
        let server = try StubHTTPServer { method, path, _ in
            switch (method, path) {
            case ("POST", "/api/native/v1/auth/exchange"):
                return (200, "application/json", #"{"cookieName":"__Secure-better-auth.session_token","cookieValue":"signed_tok_123","user":{"id":"u1","email":"alex@example.com","name":"Alex"}}"#)
            case ("GET", "/api/native/v1/me"):
                return (200, "application/json", #"{"user":{"id":"u1","email":"alex@example.com","name":"Alex"}}"#)
            case ("GET", "/api/billing/wallet"):
                return (404, "application/json", #"{"error":"Not found"}"#)
            case ("GET", "/api/v1/models"):
                return (401, "application/json", #"{"error":{"message":"Missing API key. Provide it as a Bearer token or x-api-key header.","type":"authentication_error","code":"missing_api_key"}}"#)
            case ("GET", "/api/bots"):
                return (200, "application/json", #"{"bots":[]}"#)
            default:
                return (404, "application/json", #"{"error":"Not found"}"#)
            }
        }
        defer { server.stop() }

        let base = URL(string: "http://127.0.0.1:\(server.port)")!
        let tmpCache = FileManager.default.temporaryDirectory.appending(path: "maia-google-regression-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpCache) }
        let store = KeychainStore(service: "com.maiachat.mac.test.google.\(UUID().uuidString)")
        defer { store.clear() }

        let client = APIClient(baseURL: base, store: store, userAgent: "MaiaChat-test/1", cacheDirectory: tmpCache)
        var sessionLostCalled = false
        client.onSessionLost = { sessionLostCalled = true }

        // 1. Complete Google PKCE exchange
        try await client.exchangeGoogleCode("code123", verifier: "verifier123")
        #expect(client.signedIn)

        // 2. Verify /api/native/v1/me succeeds
        let me: Me = try await client.get("/api/native/v1/me", cache: false)
        #expect(me.user.email == "alex@example.com")

        // 3. Call /api/v1/models without an external API key (returns 401 missing_api_key)
        _ = try? await client.fetchCloudGatewayModels(apiKey: nil)

        // 4. Session MUST remain intact — never logged out!
        #expect(!sessionLostCalled)
        #expect(client.signedIn)

        // 5. Subsequent authenticated endpoints still succeed with the session cookie
        let botsPage: Bot.Page = try await client.get("/api/bots", cache: false)
        #expect(botsPage.bots.isEmpty)
        #expect(!sessionLostCalled)
        #expect(client.signedIn)
    }
}

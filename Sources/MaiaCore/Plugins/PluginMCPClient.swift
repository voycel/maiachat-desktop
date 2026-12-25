import Foundation

/// Tool descriptor returned by an MCP server (`tools/list`).
public struct PluginMCPToolDescriptor: Identifiable, Hashable, Sendable {
    public var id: String { "\(serverName)::\(name)" }
    public let serverName: String
    public let name: String
    public let description: String

    public init(serverName: String, name: String, description: String) {
        self.serverName = serverName
        self.name = name
        self.description = description
    }
}

public enum PluginMCPError: LocalizedError, Sendable {
    case invalidEndpoint(String)
    case transportError(String)
    case protocolError(String)

    public var errorDescription: String? {
        switch self {
        case .invalidEndpoint(let msg): "MCP endpoint rejected: \(msg)"
        case .transportError(let msg): "MCP transport error: \(msg)"
        case .protocolError(let msg): "MCP protocol error: \(msg)"
        }
    }
}

/// Safe JSON-RPC 2.0 MCP client supporting Streamable HTTP/HTTPS and loopback stdio servers
/// declared by trusted & enabled plugins.
public enum PluginMCPClient {
    /// Validates an HTTP MCP server URL (allows `https://` anywhere and `http://` strictly on loopback).
    public static func validateHTTPURL(_ raw: String) throws -> URL {
        guard let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(),
              let host = url.host?.lowercased() else {
            throw PluginMCPError.invalidEndpoint(raw)
        }
        let isLoopback = host == "127.0.0.1" || host == "localhost" || host == "::1"
        guard scheme == "https" || (scheme == "http" && isLoopback) else {
            throw PluginMCPError.invalidEndpoint("Use https:// or loopback http://127.0.0.1 for MCP servers.")
        }
        return url
    }

    /// Dispatches `tools/list` over Streamable HTTP or newline-delimited stdio JSON-RPC 2.0.
    public static func listTools(
        spec: PluginMCPServerSpec,
        session: URLSession = .shared
    ) async throws -> [PluginMCPToolDescriptor] {
        if spec.isHTTP {
            return try await listToolsHTTP(spec: spec, session: session)
        }
        if spec.isStdio {
            return try await listToolsStdio(spec: spec)
        }
        throw PluginMCPError.invalidEndpoint("MCP server '\(spec.name)' specifies neither url nor command.")
    }

    /// Dispatches `tools/call` over Streamable HTTP or newline-delimited stdio JSON-RPC 2.0.
    public static func callTool(
        spec: PluginMCPServerSpec,
        toolName: String,
        arguments: [String: Any],
        session: URLSession = .shared
    ) async throws -> String {
        if spec.isHTTP {
            return try await callToolHTTP(spec: spec, toolName: toolName, arguments: arguments, session: session)
        }
        if spec.isStdio {
            return try await callToolStdio(spec: spec, toolName: toolName, arguments: arguments)
        }
        throw PluginMCPError.invalidEndpoint("MCP server '\(spec.name)' specifies neither url nor command.")
    }

    /// Queries `tools/list` on a stdio MCP server (short-lived JSON-RPC session with strict timeout).
    public static func listToolsStdio(
        spec: PluginMCPServerSpec,
        timeoutSeconds: TimeInterval = 15
    ) async throws -> [PluginMCPToolDescriptor] {
        let responseData = try await runStdioRPC(
            spec: spec,
            method: "tools/list",
            params: [:],
            requestID: 2,
            timeoutSeconds: timeoutSeconds
        )
        return try parseToolsListResponse(data: responseData, serverName: spec.name)
    }

    /// Invokes `tools/call` on a stdio MCP server (short-lived JSON-RPC session with strict timeout).
    public static func callToolStdio(
        spec: PluginMCPServerSpec,
        toolName: String,
        arguments: [String: Any],
        timeoutSeconds: TimeInterval = 30
    ) async throws -> String {
        let responseData = try await runStdioRPC(
            spec: spec,
            method: "tools/call",
            params: ["name": toolName, "arguments": arguments],
            requestID: 2,
            timeoutSeconds: timeoutSeconds
        )
        return try parseToolCallResponse(data: responseData)
    }

    private static func runStdioRPC(
        spec: PluginMCPServerSpec,
        method: String,
        params: [String: Any],
        requestID: Int,
        timeoutSeconds: TimeInterval
    ) async throws -> Data {
        guard let rawCommand = spec.command?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawCommand.isEmpty else {
            throw PluginMCPError.invalidEndpoint("Missing command on stdio MCP server '\(spec.name)'.")
        }

        let initMsg: [String: Any] = [
            "jsonrpc": "2.0",
            "id": 1,
            "method": "initialize",
            "params": [
                "protocolVersion": "2024-11-05",
                "capabilities": [:],
                "clientInfo": ["name": "MaiaChat", "version": "2.3.0"],
            ],
        ]
        let initializedNote: [String: Any] = [
            "jsonrpc": "2.0",
            "method": "notifications/initialized",
        ]
        let requestMsg: [String: Any] = [
            "jsonrpc": "2.0",
            "id": requestID,
            "method": method,
            "params": params,
        ]

        let wireLines = try [initMsg, initializedNote, requestMsg].map { msg -> Data in
            var line = try JSONSerialization.data(withJSONObject: msg, options: [.withoutEscapingSlashes])
            line.append(0x0A)
            return line
        }
        let stdinPayload = wireLines.reduce(into: Data()) { $0.append($1) }
        let args = spec.args
        let extraEnv = spec.env
        let serverName = spec.name

        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                if rawCommand.hasPrefix("/") {
                    proc.executableURL = URL(fileURLWithPath: rawCommand)
                    proc.arguments = args
                } else {
                    proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
                    proc.arguments = [rawCommand] + args
                }
                var env = ProcessInfo.processInfo.environment
                for (k, v) in extraEnv { env[k] = v }
                proc.environment = env

                let stdinPipe = Pipe()
                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                proc.standardInput = stdinPipe
                proc.standardOutput = stdoutPipe
                proc.standardError = stderrPipe

                let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
                timer.schedule(deadline: .now() + timeoutSeconds)
                timer.setEventHandler {
                    if proc.isRunning {
                        proc.terminate()
                    }
                }
                timer.resume()

                defer {
                    timer.cancel()
                    if proc.isRunning {
                        proc.terminate()
                    }
                }

                do {
                    try proc.run()
                    stdinPipe.fileHandleForWriting.write(stdinPayload)
                    try? stdinPipe.fileHandleForWriting.close()
                    let outData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                    proc.waitUntilExit()

                    let text = String(decoding: outData, as: UTF8.self)
                    for rawLine in text.components(separatedBy: .newlines) {
                        let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard trimmed.hasPrefix("{"), let lineData = trimmed.data(using: .utf8),
                              let json = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                            continue
                        }
                        if let respID = json["id"] as? Int, respID == requestID {
                            if let err = json["error"] as? [String: Any] {
                                let msg = (err["message"] as? String) ?? "Unknown JSON-RPC error"
                                continuation.resume(throwing: PluginMCPError.protocolError("\(serverName): \(msg)"))
                                return
                            }
                            continuation.resume(returning: lineData)
                            return
                        }
                    }

                    let errText = String(decoding: stderrPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    continuation.resume(
                        throwing: PluginMCPError.transportError(
                            errText.isEmpty
                                ? "Stdio MCP server '\(serverName)' closed without returning response id \(requestID)."
                                : "Stdio MCP server '\(serverName)' failed: \(String(errText.prefix(280)))"
                        )
                    )
                } catch {
                    continuation.resume(throwing: PluginMCPError.transportError(error.localizedDescription))
                }
            }
        }
    }

    /// Queries `tools/list` on a Streamable HTTP MCP server.
    public static func listToolsHTTP(
        spec: PluginMCPServerSpec,
        session: URLSession = .shared
    ) async throws -> [PluginMCPToolDescriptor] {
        guard let rawURL = spec.url else {
            throw PluginMCPError.invalidEndpoint("Missing HTTP URL on MCP server '\(spec.name)'.")
        }
        let url = try validateHTTPURL(rawURL)
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 15
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        for (k, v) in spec.headers {
            req.setValue(v, forHTTPHeaderField: k)
        }

        let payload: [String: Any] = [
            "jsonrpc": "2.0",
            "id": 1,
            "method": "tools/list",
            "params": [:],
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: payload, options: [.withoutEscapingSlashes])

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw PluginMCPError.transportError("MCP server '\(spec.name)' returned non-2xx response.")
        }

        return try parseToolsListResponse(data: data, serverName: spec.name)
    }

    /// Invokes `tools/call` on a Streamable HTTP MCP server.
    public static func callToolHTTP(
        spec: PluginMCPServerSpec,
        toolName: String,
        arguments: [String: Any],
        session: URLSession = .shared
    ) async throws -> String {
        guard let rawURL = spec.url else {
            throw PluginMCPError.invalidEndpoint("Missing HTTP URL on MCP server '\(spec.name)'.")
        }
        let url = try validateHTTPURL(rawURL)
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 30
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        for (k, v) in spec.headers {
            req.setValue(v, forHTTPHeaderField: k)
        }

        let payload: [String: Any] = [
            "jsonrpc": "2.0",
            "id": 2,
            "method": "tools/call",
            "params": [
                "name": toolName,
                "arguments": arguments,
            ],
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: payload, options: [.withoutEscapingSlashes])

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw PluginMCPError.transportError("MCP tool call failed on '\(spec.name)'.")
        }

        return try parseToolCallResponse(data: data)
    }

    public static func parseToolsListResponse(data: Data, serverName: String) throws -> [PluginMCPToolDescriptor] {
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = obj["result"] as? [String: Any],
              let tools = result["tools"] as? [[String: Any]] else {
            throw PluginMCPError.protocolError("Malformed tools/list response from '\(serverName)'.")
        }
        return tools.compactMap { item in
            guard let name = item["name"] as? String, !name.isEmpty else { return nil }
            let desc = (item["description"] as? String) ?? ""
            return PluginMCPToolDescriptor(serverName: serverName, name: name, description: desc)
        }
    }

    public static func parseToolCallResponse(data: Data) throws -> String {
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = obj["result"] as? [String: Any] else {
            throw PluginMCPError.protocolError("Malformed tools/call JSON-RPC response.")
        }
        if let content = result["content"] as? [[String: Any]] {
            let texts = content.compactMap { $0["text"] as? String }
            if !texts.isEmpty {
                return texts.joined(separator: "\n")
            }
        }
        let fallback = try JSONSerialization.data(withJSONObject: result)
        return String(data: fallback, encoding: .utf8) ?? "{}"
    }
}

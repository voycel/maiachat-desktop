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
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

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
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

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

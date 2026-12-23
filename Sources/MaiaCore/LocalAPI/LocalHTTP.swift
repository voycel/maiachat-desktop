import Foundation
import Network
import Security

public struct LocalAPIBinding {
    public static let defaultPort = 18765
    public let host: String
    public let port: Int
    public let lan: Bool
    let identity: SecIdentity?
    public var baseURL: String { "\(lan ? "https" : "http")://\(host):\(port)/v1" }

    public init(port: Int = Self.defaultPort, lanAddress: String? = nil, identity: SecIdentity? = nil) throws {
        guard (1024...65535).contains(port), !(1244...1299).contains(port), !ComfyRender.ports.contains(port),
              !EngineDescriptor.all.contains(where: { $0.defaultPort == port || $0.managedPort == port }) else {
            throw LocalAPIError(400, "invalid_port", "Choose a port from 1024 to 65535 that is not reserved for a local engine.")
        }
        if let lanAddress {
            guard identity != nil else {
                throw LocalAPIError(400, "tls_required", "LAN access requires a TLS certificate with its private key in Keychain.")
            }
            guard let address = IPv4Address(lanAddress) else { throw Self.invalidAddress }
            let octets = Array(address.rawValue)
            guard octets[0] == 10 || (octets[0] == 172 && (16...31).contains(octets[1]))
                    || (octets[0] == 192 && octets[1] == 168) else { throw Self.invalidAddress }
        }
        host = lanAddress ?? "127.0.0.1"
        lan = lanAddress != nil
        self.port = port
        self.identity = identity
    }

    private static let invalidAddress = LocalAPIError(400, "invalid_address", "Enter this Mac’s private LAN IPv4 address.")

    func makeListener() throws -> NWListener {
        let parameters: NWParameters
        if lan {
            guard let identity, let tlsIdentity = sec_identity_create(identity) else { throw LocalAPIError.unavailable }
            let tls = NWProtocolTLS.Options()
            sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
            sec_protocol_options_set_local_identity(tls.securityProtocolOptions, tlsIdentity)
            parameters = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
        } else {
            parameters = .tcp
            parameters.requiredInterfaceType = .loopback
        }
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(IPv4Address(host)!), port: NWEndpoint.Port(rawValue: UInt16(port))!)
        return try NWListener(using: parameters)
    }
}

/// One bounded request per connection. No pipelining, forwarded hosts, cookies,
/// request compression, cross-origin access or client-controlled response headers.
struct LocalHTTPRequest: Sendable {
    let method: String
    let path: String
    let bearer: String?
    let body: Data

    static func read(_ connection: NWConnection) async throws -> Self {
        var buffer = Data()
        let delimiter = Data("\r\n\r\n".utf8)
        while buffer.range(of: delimiter) == nil {
            guard buffer.count < 16384 else { throw LocalAPIError.badRequest }
            buffer.append(try await receive(connection))
        }
        guard let end = buffer.range(of: delimiter), end.lowerBound <= 16384,
              let header = String(data: buffer[..<end.lowerBound], encoding: .utf8) else { throw LocalAPIError.badRequest }
        var lines = header.components(separatedBy: "\r\n")
        let parts = lines.removeFirst().split(separator: " ")
        guard parts.count == 3, ["HTTP/1.1", "HTTP/1.0"].contains(parts[2]), parts[1].hasPrefix("/") else {
            throw LocalAPIError.badRequest
        }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { throw LocalAPIError.badRequest }
            let name = line[..<colon].lowercased()
            guard !name.isEmpty, !name.contains(where: \.isWhitespace), headers[name] == nil else { throw LocalAPIError.badRequest }
            headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        guard headers["transfer-encoding"] == nil, headers["content-encoding"] == nil,
              let length = Int(headers["content-length"] ?? "0"), length >= 0 else { throw LocalAPIError.badRequest }
        guard length <= 1_048_576 else { throw LocalAPIError(413, "payload_too_large", "Request body exceeds 1 MiB.") }
        var body = Data(buffer[end.upperBound...])
        while body.count < length { body.append(try await receive(connection)) }
        guard body.count == length else { throw LocalAPIError.badRequest }
        let auth = headers["authorization"]?.split(separator: " ") ?? []
        let bearer = auth.count == 2 && auth[0].lowercased() == "bearer" ? String(auth[1]) : nil
        return Self(method: String(parts[0]), path: String(parts[1].prefix(while: { $0 != "?" })), bearer: bearer, body: body)
    }

    private static func receive(_ connection: NWConnection) async throws -> Data {
        try await withCheckedThrowingContinuation { reply in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { bytes, _, _, error in
                if let bytes, !bytes.isEmpty { reply.resume(returning: bytes) }
                else if let error { reply.resume(throwing: error) }
                else { reply.resume(throwing: LocalAPIError.badRequest) }
            }
        }
    }
}

@MainActor final class LocalHTTPResponse {
    private let connection: NWConnection
    private(set) var status = 0
    private var streaming = false

    init(_ connection: NWConnection) { self.connection = connection }

    private func send(_ bytes: Data) async throws {
        try Task.checkCancellation()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: bytes, completion: .contentProcessed { error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            })
        }
    }

    private func start(_ code: Int, type: String, count: Int? = nil) async throws {
        status = code
        var header = "HTTP/1.1 \(code) \(HTTPURLResponse.localizedString(forStatusCode: code))\r\n"
        header += "Content-Type: \(type)\r\nConnection: close\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\n"
        if let count { header += "Content-Length: \(count)\r\n" }
        try await send(Data((header + "\r\n").utf8))
    }

    func json(_ object: [String: Any], code: Int = 200) async throws {
        let body = try JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes])
        try await start(code, type: "application/json", count: body.count)
        try await send(body)
    }

    func png(_ data: Data) async throws {
        try await start(200, type: "image/png", count: data.count)
        try await send(data)
    }

    func mp4(_ file: URL) async throws {
        let stream = try FileHandle(forReadingFrom: file)
        defer { try? stream.close() }
        let count = try stream.seekToEnd()
        try stream.seek(toOffset: 0)
        try await start(200, type: "video/mp4", count: Int(count))
        while let bytes = try stream.read(upToCount: 256 * 1024), !bytes.isEmpty {
            try await send(bytes)
        }
    }

    func event(_ object: [String: Any]?) async throws {
        if !streaming {
            streaming = true
            try await start(200, type: "text/event-stream")
        }
        var data = Data("data: ".utf8)
        if let object { data.append(try JSONSerialization.data(withJSONObject: object)) }
        else { data.append(Data("[DONE]".utf8)) }
        data.append(Data("\n\n".utf8))
        try await send(data)
    }

    func fail(_ failure: LocalAPIError) async {
        let type = switch failure.status {
        case 401: "authentication_error"
        case 403: "permission_error"
        case 429: "rate_limit_error"
        case 500...599: "server_error"
        default: "invalid_request_error"
        }
        let error = ["error": ["message": failure.message, "type": type, "code": failure.code]]
        if streaming {
            try? await event(error)
            try? await event(nil)
        } else if status == 0 {
            try? await json(error, code: failure.status)
        }
    }
}

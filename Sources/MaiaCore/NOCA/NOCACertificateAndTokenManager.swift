import Foundation
import Security

/// Paths and active bearer token for strictly-local NOCA loopback HTTPS transport.
public struct NOCAServiceCredentials: Equatable, Sendable {
    public let tlsDirectory: URL
    public let caCertFile: URL
    public let serverCertFile: URL
    public let serverKeyFile: URL
    public let authTokenFile: URL
    public let authToken: String

    public init(
        tlsDirectory: URL,
        caCertFile: URL,
        serverCertFile: URL,
        serverKeyFile: URL,
        authTokenFile: URL,
        authToken: String
    ) {
        self.tlsDirectory = tlsDirectory
        self.caCertFile = caCertFile
        self.serverCertFile = serverCertFile
        self.serverKeyFile = serverKeyFile
        self.authTokenFile = authTokenFile
        self.authToken = authToken
    }
}

public enum NOCACredentialError: LocalizedError, Sendable {
    case opensslNotFound
    case opensslFailed(String)
    case randomBytesFailed
    case invalidCACertificate(String)

    public var errorDescription: String? {
        switch self {
        case .opensslNotFound:
            "OpenSSL executable not found (needed to generate local loopback TLS certificates for NOCA)."
        case .opensslFailed(let detail):
            "Failed to generate local NOCA TLS certificates: \(detail)"
        case .randomBytesFailed:
            "Failed to generate cryptographically secure bearer token bytes."
        case .invalidCACertificate(let detail):
            "Could not parse local NOCA CA certificate: \(detail)"
        }
    }
}

/// Manages strictly-local self-signed CA + localhost server TLS certificates and `0600` bearer tokens
/// required by NOCA's `service_transport.py` and `http_auth` / `computer_controller/api/auth.py`.
public enum NOCACertificateAndTokenManager {
    public static func detectOpenSSLExecutable(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL? {
        let fm = FileManager.default
        var candidates: [String] = [
            "/opt/homebrew/bin/openssl",
            "/usr/local/bin/openssl",
            "/usr/bin/openssl",
        ]
        if let pathEnv = environment["PATH"] {
            for dir in pathEnv.split(separator: ":") {
                candidates.append(String(dir) + "/openssl")
            }
        }
        var seen = Set<String>()
        for path in candidates where seen.insert(path).inserted {
            if fm.isExecutableFile(atPath: path) {
                return URL(fileURLWithPath: path)
            }
        }
        return nil
    }

    /// Ensures `<runtimeDir>/service-tls/{ca.pem,server-cert.pem,server-key.pem}` and
    /// `<runtimeDir>/service-auth-token` (POSIX `0600`) exist and are valid.
    public static func ensureCredentials(in runtimeDir: URL) throws -> NOCAServiceCredentials {
        let fm = FileManager.default
        let tlsDir = runtimeDir.appending(path: "service-tls", directoryHint: .isDirectory)
        try fm.createDirectory(at: tlsDir, withIntermediateDirectories: true)
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: runtimeDir.path)
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: tlsDir.path)

        let caKey = tlsDir.appending(path: "ca-key.pem")
        let caCert = tlsDir.appending(path: "ca.pem")
        let serverKey = tlsDir.appending(path: "server-key.pem")
        let serverCert = tlsDir.appending(path: "server-cert.pem")
        let tokenFile = runtimeDir.appending(path: "service-auth-token")

        let token = try ensureAuthToken(at: tokenFile)

        let certsExist = fm.fileExists(atPath: caCert.path)
            && fm.fileExists(atPath: serverCert.path)
            && fm.fileExists(atPath: serverKey.path)

        if !certsExist || (try? loadSecCertificate(fromPEMFile: caCert)) == nil {
            try generateLocalhostCertificates(
                tlsDir: tlsDir,
                caKey: caKey,
                caCert: caCert,
                serverKey: serverKey,
                serverCert: serverCert
            )
        }

        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: serverKey.path)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: caKey.path)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tokenFile.path)

        return NOCAServiceCredentials(
            tlsDirectory: tlsDir,
            caCertFile: caCert,
            serverCertFile: serverCert,
            serverKeyFile: serverKey,
            authTokenFile: tokenFile,
            authToken: token
        )
    }

    /// Generates or loads a 256-bit (64 hex character) bearer token persisted with POSIX `0600`
    /// and NO trailing newline (required by `noca_agent/credentials.py` header validation).
    public static func ensureAuthToken(at tokenFile: URL) throws -> String {
        let fm = FileManager.default
        if fm.fileExists(atPath: tokenFile.path),
           let raw = try? String(contentsOf: tokenFile, encoding: .utf8),
           let existing = raw
            .split(whereSeparator: \.isNewline)
            .first
            .map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }),
           existing.count >= 32
        {
            if raw != existing {
                try Data(existing.utf8).write(to: tokenFile, options: [.atomic])
            }
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tokenFile.path)
            return existing
        }

        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard status == errSecSuccess else {
            throw NOCACredentialError.randomBytesFailed
        }
        let hex = bytes.map { String(format: "%02x", $0) }.joined()
        let parent = tokenFile.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        try Data(hex.utf8).write(to: tokenFile, options: [.atomic])
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tokenFile.path)
        return hex
    }

    /// Parses the first `-----BEGIN CERTIFICATE-----` PEM block into a `SecCertificate`.
    public static func loadSecCertificate(fromPEMFile url: URL) throws -> SecCertificate {
        let pem = try String(contentsOf: url, encoding: .utf8)
        return try loadSecCertificate(fromPEMString: pem)
    }

    public static func loadSecCertificate(fromPEMString pem: String) throws -> SecCertificate {
        let beginMarker = "-----BEGIN CERTIFICATE-----"
        let endMarker = "-----END CERTIFICATE-----"
        guard let startRange = pem.range(of: beginMarker),
              let endRange = pem.range(of: endMarker, range: startRange.upperBound..<pem.endIndex)
        else {
            throw NOCACredentialError.invalidCACertificate("Missing PEM certificate markers")
        }
        let base64 = pem[startRange.upperBound..<endRange.lowerBound]
            .components(separatedBy: .whitespacesAndNewlines)
            .joined()
        guard let der = Data(base64Encoded: base64),
              let cert = SecCertificateCreateWithData(nil, der as CFData)
        else {
            throw NOCACredentialError.invalidCACertificate("Invalid base64/DER certificate payload")
        }
        return cert
    }

    /// Creates a `URLSession` pinned strictly to the local generated NOCA CA certificate.
    public static func makePinnedSession(
        caCertFile: URL,
        timeoutInterval: TimeInterval = 30
    ) throws -> URLSession {
        let caCert = try loadSecCertificate(fromPEMFile: caCertFile)
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeoutInterval
        config.timeoutIntervalForResource = max(timeoutInterval, 60)
        config.connectionProxyDictionary = [:]
        let delegate = NOCAPinnedTLSSessionDelegate(anchorCertificate: caCert)
        return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }

    // MARK: - OpenSSL Certificate Generation

    private static func generateLocalhostCertificates(
        tlsDir: URL,
        caKey: URL,
        caCert: URL,
        serverKey: URL,
        serverCert: URL
    ) throws {
        guard let openssl = detectOpenSSLExecutable() else {
            throw NOCACredentialError.opensslNotFound
        }

        let csrFile = tlsDir.appending(path: "server.csr")
        let caConfigFile = tlsDir.appending(path: "ca.cnf")
        let serverExtFile = tlsDir.appending(path: "server.ext")
        let serialFile = tlsDir.appending(path: "ca.srl")
        defer {
            try? FileManager.default.removeItem(at: csrFile)
            try? FileManager.default.removeItem(at: caConfigFile)
            try? FileManager.default.removeItem(at: serverExtFile)
            try? FileManager.default.removeItem(at: serialFile)
        }

        let caConfig = """
        [req]
        distinguished_name = dn
        x509_extensions = v3_ca
        prompt = no

        [dn]
        CN = MaiaChat NOCA Local CA

        [v3_ca]
        basicConstraints = critical, CA:TRUE, pathlen:0
        keyUsage = critical, keyCertSign, cRLSign
        subjectKeyIdentifier = hash
        authorityKeyIdentifier = keyid:always,issuer
        """
        let serverExt = """
        [v3_req]
        basicConstraints = critical, CA:FALSE
        keyUsage = critical, digitalSignature, keyEncipherment
        extendedKeyUsage = serverAuth
        subjectAltName = DNS:localhost, IP:127.0.0.1
        subjectKeyIdentifier = hash
        authorityKeyIdentifier = keyid,issuer
        """
        try caConfig.write(to: caConfigFile, atomically: true, encoding: .utf8)
        try serverExt.write(to: serverExtFile, atomically: true, encoding: .utf8)

        // 1. Self-signed Local NOCA CA (compatible across LibreSSL, OpenSSL 3.x, and OpenSSL 4.x)
        try runOpenSSL(openssl, args: [
            "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-sha256",
            "-days", "365",
            "-config", caConfigFile.path,
            "-extensions", "v3_ca",
            "-keyout", caKey.path,
            "-out", caCert.path,
        ])

        // 2. Server key + CSR for 127.0.0.1 / localhost
        try runOpenSSL(openssl, args: [
            "req", "-newkey", "rsa:2048", "-nodes", "-sha256",
            "-subj", "/CN=127.0.0.1",
            "-keyout", serverKey.path,
            "-out", csrFile.path,
        ])

        // 3. Sign server certificate with local CA
        try runOpenSSL(openssl, args: [
            "x509", "-req", "-sha256",
            "-days", "365",
            "-in", csrFile.path,
            "-CA", caCert.path,
            "-CAkey", caKey.path,
            "-CAcreateserial",
            "-CAserial", serialFile.path,
            "-out", serverCert.path,
            "-extfile", serverExtFile.path,
            "-extensions", "v3_req",
        ])
    }

    private static func runOpenSSL(_ executable: URL, args: [String]) throws {
        let process = Process()
        process.executableURL = executable
        process.arguments = args
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice

        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            throw NOCACredentialError.opensslFailed(error.localizedDescription)
        }

        if process.terminationStatus != 0 {
            let errData = pipe.fileHandleForReading.readDataToEndOfFile()
            let detail = String(decoding: errData, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw NOCACredentialError.opensslFailed("exit \(process.terminationStatus): \(detail.suffix(300))")
        }
    }
}

/// Strict `URLSessionDelegate` pinning server trust solely to the local generated NOCA CA certificate.
final class NOCAPinnedTLSSessionDelegate: NSObject, URLSessionDelegate, @unchecked Sendable {
    private let anchorCertificate: SecCertificate

    init(anchorCertificate: SecCertificate) {
        self.anchorCertificate = anchorCertificate
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              NOCAConfig.isLoopbackHost(challenge.protectionSpace.host)
        else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }

        SecTrustSetAnchorCertificates(trust, [anchorCertificate] as CFArray)
        SecTrustSetAnchorCertificatesOnly(trust, true)

        var cfError: CFError?
        if SecTrustEvaluateWithError(trust, &cfError) {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }
}

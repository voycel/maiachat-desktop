import CryptoKit
import Foundation

public struct MediaFailure: LocalizedError, Sendable {
    public let errorDescription: String?
    public init(_ message: String) { errorDescription = message }
}

/// Only this type can mint an installable release. A network response is never a command,
/// an executable path, a package specifier or a source of trusted public keys.
public struct MediaEngineCatalog: Sendable {
    public struct Release: Codable, Sendable {
        public let engine: MediaEngine
        public let platform: String
        public let version: String
        public let rollback: String?
        let url: URL?
        let sha256: String?
        let lockSHA256: String?

        var lockName: String { engine == .mlxVideo ? "mlx-video.txt" : engine.rawValue + "-" + version + ".txt" }
        var identity: String { engine.rawValue + "/" + version }
    }
    private struct Document: Codable {
        let schema: Int
        let releases: [Release]
    }

    // Rotate via an app release. The envelope can select a compiled key, never add one.
    static let trustedKeys = ["media-2026-12": Data(base64Encoded: "8RgKpJNs0wFhobcEU6+VHdEq6h+C6kn6T8rOHmEpdAU=")!]
    public let keyID: String
    private let releases: [Release]
    private let locks: [String: Data]

    public init(directory: URL) throws {
        try self.init(directory: directory, keys: Self.trustedKeys)
    }

    init(directory: URL, keys: [String: Data]) throws {
        let payload = try Data(contentsOf: directory.appending(path: "catalog.json"))
        let envelope = try Data(contentsOf: directory.appending(path: "catalog.sig"))
        guard envelope.count < 1024, let fields = try? JSONDecoder().decode([String: String].self, from: envelope),
              fields.count == 3, let id = fields["keyID"], let key = keys[id],
              let hash = fields["sha256"], Self.verify(payload, sha256: hash),
              let encoded = fields["signature"], let signature = Data(base64Encoded: encoded),
              signature.base64EncodedString() == encoded else {
            throw MediaFailure("Unknown signing key or invalid media catalogue digest.")
        }
        try self.init(payload: payload, signature: signature, directory: directory, trustedKey: key, keyID: id)
    }

    init(payload: Data, signature: Data, directory: URL, trustedKey: Data, keyID: String = "test") throws {
        let invalid = MediaFailure("The media engine catalogue could not be verified.")
        guard payload.count < 256_000, signature.count == 64, trustedKey.count == 32,
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: trustedKey),
              key.isValidSignature(signature, for: payload) else { throw invalid }
        self.keyID = keyID
        guard let doc = try? JSONDecoder().decode(Document.self, from: payload) else { throw invalid }
        // Codable ignores extra keys, including nested command fields. Fail closed on schema drift.
        let input = try JSONSerialization.jsonObject(with: payload) as? NSDictionary
        let typed = try JSONSerialization.jsonObject(with: JSONEncoder().encode(doc)) as? NSDictionary
        guard input == typed, doc.schema == 1, !doc.releases.isEmpty,
              Set(doc.releases.map(\.identity)).count == doc.releases.count,
              Dictionary(grouping: doc.releases, by: \.engine).values.allSatisfy({
                  $0.count == 2 && $0.filter { $0.rollback != nil }.count == 1
              }) else { throw invalid }
        var verified = [String: Data]()
        for pin in doc.releases {
            let isSD = pin.engine == .sd
            let versionPattern = isSD ? #"^master-[0-9]{1,9}-[a-f0-9]{7,40}$"# : #"^v?[0-9]+\.[0-9]+\.[0-9]+$"#
            guard pin.engine != .remote, pin.platform == "macOS-arm64", pin.version.range(of: versionPattern, options: .regularExpression) != nil, !pin.version.contains(where: \.isWhitespace) else { throw invalid }
            if let rollback = pin.rollback {
                guard let previous = doc.releases.first(where: { $0.engine == pin.engine && $0.version == rollback }),
                      previous.rollback == nil, EngineUpdateChecker.isNewerMediaVersion(pin.version, than: rollback) else { throw invalid }
            }
            if pin.engine == .mlxVideo {
                guard let url = pin.url, url.absoluteString.range(of: #"^https://codeload\.github\.com/Blaizzy/mlx-video/zip/[a-f0-9]{40}$"#, options: .regularExpression) != nil,
                      pin.sha256?.wholeMatch(of: /[a-f0-9]{64}/) != nil else { throw invalid }
            } else if isSD || pin.engine == .comfy {
                let prefix = isSD ? "https://github.com/leejet/stable-diffusion.cpp/releases/download/\(pin.version)/"
                    : "https://codeload.github.com/Comfy-Org/ComfyUI/zip/refs/tags/\(pin.version)"
                guard let url = pin.url, url.query == nil, url.fragment == nil,
                      isSD ? (url.absoluteString == prefix + url.lastPathComponent &&
                              url.lastPathComponent.wholeMatch(of: /sd-[a-zA-Z0-9._-]+-arm64\.zip/) != nil)
                           : url.absoluteString == prefix,
                      url.standardized == url, pin.sha256?.wholeMatch(of: /[a-f0-9]{64}/) != nil else { throw invalid }
            } else if pin.url != nil || pin.sha256 != nil { throw invalid }
            if !isSD {
                let data = try Data(contentsOf: directory.appending(path: pin.lockName))
                guard let digest = pin.lockSHA256, Self.verify(data, sha256: digest),
                      let text = String(data: data, encoding: .utf8), !text.isEmpty,
                      text.split(separator: "\n").allSatisfy({
                          $0.range(of: #"^[a-zA-Z0-9][a-zA-Z0-9._-]*==[a-zA-Z0-9.]+( --hash=sha256:[0-9a-f]{64})+$"#, options: .regularExpression) != nil
                      }) else { throw invalid }
                if pin.engine != .comfy && pin.engine != .mlxVideo && !text.contains("\(pin.engine.rawValue.lowercased())==\(pin.version) ") { throw invalid }
                verified[pin.identity] = data
            } else if pin.lockSHA256 != nil { throw invalid }
        }
        self.locks = verified
        self.releases = doc.releases
    }

    public static func verify(_ data: Data, sha256: String) -> Bool {
        guard sha256.utf8.count == 64, sha256.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return false }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == sha256
    }

    public func current(_ engine: MediaEngine) -> Release? {
        releases.first { $0.engine == engine && $0.rollback != nil }
    }

    public func rollback(_ engine: MediaEngine, from version: String) -> Release? {
        guard let target = releases.first(where: { $0.engine == engine && $0.version == version })?.rollback else { return nil }
        return releases.first { $0.engine == engine && $0.version == target }
    }

    func resolve(_ engine: MediaEngine, version: String) throws -> (Release, Data?) {
        guard let pin = releases.first(where: { $0.engine == engine && $0.version == version }) else {
            throw MediaFailure("This engine version is not pinned.")
        }
        return (pin, locks[pin.identity])
    }
}

extension EngineUpdateChecker {
    public static func isNewerMediaVersion(_ version: String, than installed: String) -> Bool {
        func numeric(_ tag: String) -> String {
            tag.hasPrefix("master-") ? String(tag.split(separator: "-").dropFirst().first ?? "") : tag
        }
        return isUpdateAvailable(installed: numeric(installed), latest: numeric(version))
    }

    /// Advisory only. New upstream builds cannot override the signed install targets.
    public func latestMediaVersion(_ engine: MediaEngine) async throws -> String {
        let source = switch engine {
        case .remote: throw MediaFailure("Updates are managed on the GPU server.")
        case .mflux: "https://pypi.org/pypi/mflux/json"
        case .diffusers: "https://pypi.org/pypi/diffusers/json"
        case .mlxVideo: "https://api.github.com/repos/Blaizzy/mlx-video/commits/main"
        case .comfy: "https://api.github.com/repos/Comfy-Org/ComfyUI/releases/latest"
        case .sd: "https://api.github.com/repos/leejet/stable-diffusion.cpp/releases/latest"
        }
        let (data, response) = try await URLSession.shared.data(from: URL(string: source)!)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let value = json?["tag_name"] as? String ?? json?["sha"] as? String ?? (json?["info"] as? [String: Any])?["version"] as? String,
              value.range(of: #"^[a-zA-Z0-9.-]{1,60}$"#, options: .regularExpression) != nil else {
            throw MediaFailure("Version unavailable")
        }
        return value
    }
}

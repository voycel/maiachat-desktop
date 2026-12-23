import CryptoKit
import Foundation
import Observation
import Security

public struct LocalAPIError: LocalizedError, Sendable, Equatable {
    public let status: Int
    public let code: String
    public let message: String
    public var errorDescription: String? { message }

    public init(_ status: Int, _ code: String, _ message: String) {
        self.status = status
        self.code = code
        self.message = message
    }

    static let unauthorized = Self(401, "invalid_api_key", "A valid, unexpired local API key is required.")
    static let forbidden = Self(403, "model_not_allowed", "This key cannot use that model.")
    static let badRequest = Self(400, "invalid_request", "Check the request fields and try again.")
    public static let unavailable = Self(503, "unavailable", "The selected engine is unavailable. Check Local Engines or Media Studio.")
    static let storage = Self(503, "key_storage_error", "Cannot access local key storage. Check disk permissions and free space.")
}

public enum LocalAPIScope: String, CaseIterable, Codable, Sendable {
    case chat, images, videos
}

public struct LocalAPIKey: Identifiable, Codable, Sendable {
    public let id: UUID
    public let label: String
    fileprivate let digest: Data
    public let scopes: Set<LocalAPIScope>
    public let expires: Date?
    public let rpm: Int
    public let models: Set<String>?
    // A missing cap is a hard denial. Only explicit positive caps enable cloud requests.
    public let cloudCapMicros: Int?
    public fileprivate(set) var spentMicros = 0
    public fileprivate(set) var revoked = false

    func active(at now: Date) -> Bool { !revoked && (expires.map { $0 > now } ?? true) }

    func allows(_ model: LocalAPIModel) -> Bool {
        scopes.contains(model.scope) && (models?.contains(model.id) ?? true)
            && (!model.isCloud || (cloudCapMicros ?? 0) > 0)
    }
}

@MainActor @Observable public final class LocalAPIKeys {
    public private(set) var records: [LocalAPIKey]
    private let file: URL
    @ObservationIgnored private var requests: [UUID: [Date]] = [:]

    public init(file: URL) throws {
        self.file = file
        do {
            records = FileManager.default.fileExists(atPath: file.path)
                ? try JSONDecoder().decode([LocalAPIKey].self, from: Data(contentsOf: file)) : []
        } catch { throw LocalAPIError.storage }
    }

    private func save(_ updated: [LocalAPIKey]) throws {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(updated).write(to: file, options: .atomic)
            records = updated
        } catch { throw LocalAPIError.storage }
    }

    public func create(label: String, scopes: Set<LocalAPIScope>, expires: Date? = nil, rpm: Int = 60,
                       models: Set<String>? = nil, cloudCapMicros: Int? = nil) throws -> (id: UUID, secret: String) {
        let label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty, label.count <= 48, !scopes.isEmpty, (1...600).contains(rpm),
              expires.map({ $0 > Date() }) ?? true, models?.isEmpty != true,
              cloudCapMicros.map({ scopes.contains(.chat) && (1...1_000_000_000).contains($0) }) ?? true,
              ([label] + Array(models ?? [])).allSatisfy({ value in
                  !value.isEmpty && value.utf8.count <= 256 && !value.localizedCaseInsensitiveContains("maia_local_")
                      && !value.localizedCaseInsensitiveContains("bearer ") && !value.contains(where: \.isNewline)
              }) else { throw LocalAPIError.badRequest }
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw LocalAPIError(500, "randomness_error", "Could not generate a secure key.")
        }
        let secret = "maia_local_" + Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        let key = LocalAPIKey(id: UUID(), label: label, digest: Self.digest(secret), scopes: scopes,
                              expires: expires, rpm: rpm, models: models, cloudCapMicros: cloudCapMicros)
        try save(records + [key])
        return (key.id, secret)
    }

    private static func digest(_ secret: String) -> Data { Data(SHA256.hash(data: Data(secret.utf8))) }

    public func revoke(_ id: UUID) throws {
        guard let i = records.firstIndex(where: { $0.id == id }) else { return }
        var updated = records
        updated[i].revoked = true
        try save(updated)
        requests[id] = nil
    }

    func authenticate(_ bearer: String?, now: Date = Date()) throws -> LocalAPIKey {
        guard let bearer, bearer.hasPrefix("maia_local_") else { throw LocalAPIError.unauthorized }
        let digest = Self.digest(bearer)
        guard let key = records.first(where: { $0.digest == digest }), key.active(at: now) else {
            throw LocalAPIError.unauthorized
        }
        return key
    }

    func countRequest(_ key: LocalAPIKey, now: Date = Date()) throws {
        var recent = requests[key.id, default: []].filter { now.timeIntervalSince($0) < 60 }
        guard recent.count < key.rpm else {
            throw LocalAPIError(429, "rate_limit_exceeded", "This key has reached its requests-per-minute limit.")
        }
        recent.append(now)
        requests[key.id] = recent
    }

    /// Persist the full reservation before the first await. Concurrent requests and restarts
    /// see the debit. An interrupted request without provider accounting retains its reservation.
    func reserve(_ micros: Int, for id: UUID) throws {
        guard let i = records.firstIndex(where: { $0.id == id }), records[i].active(at: Date()) else {
            throw LocalAPIError.unauthorized
        }
        guard let cap = records[i].cloudCapMicros, cap > 0, micros > 0 else { throw LocalAPIError.forbidden }
        guard micros <= cap - records[i].spentMicros else {
            throw LocalAPIError(429, "spend_cap_exceeded", "This request would exceed the key’s cloud spending limit.")
        }
        var updated = records
        updated[i].spentMicros += micros
        try save(updated)
    }

    func settle(_ reserved: Int, actualUSD: Double?, for id: UUID) throws {
        guard let actualUSD, actualUSD.isFinite, actualUSD >= 0, actualUSD < 1_000_000,
              let i = records.firstIndex(where: { $0.id == id }) else { return }
        var updated = records
        updated[i].spentMicros += Int(ceil(actualUSD * 1_000_000)) - reserved
        try save(updated)
    }
}

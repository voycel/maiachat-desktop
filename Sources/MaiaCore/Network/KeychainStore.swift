import Darwin
import Foundation
import LocalAuthentication
import Security

/// Outcome of a non-blocking Keychain session lookup.
public enum KeychainReadResult: Sendable {
    case found(NativeSession)
    case notFound
    case interactionRequired
}

/// Process-wide lock-guarded wrapper that suppresses macOS legacy Login Keychain `SecurityAgent` prompts
/// during passive startup reads (in addition to `LAContext.interactionNotAllowed` for Data Protection Keychain).
internal enum KeychainInteractionGuard {
    private static let lock = NSLock()

    // Dynamically resolved C functions from Security.framework so we avoid deprecation warnings
    // while reliably suppressing legacy file-based Login Keychain `SecurityAgent` modals.
    private typealias GetFn = @convention(c) (UnsafeMutablePointer<DarwinBoolean>) -> OSStatus
    private typealias SetFn = @convention(c) (DarwinBoolean) -> OSStatus

    private static let getUserInteractionAllowed: GetFn? = {
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "SecKeychainGetUserInteractionAllowed") else {
            return nil
        }
        return unsafeBitCast(sym, to: GetFn.self)
    }()

    private static let setUserInteractionAllowed: SetFn? = {
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "SecKeychainSetUserInteractionAllowed") else {
            return nil
        }
        return unsafeBitCast(sym, to: SetFn.self)
    }()

    static func withUserInteractionDisabled<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }

        var previous: DarwinBoolean = true
        let hadPrevious = (getUserInteractionAllowed?(&previous) == errSecSuccess)
        _ = setUserInteractionAllowed?(false)
        defer {
            if hadPrevious {
                _ = setUserInteractionAllowed?(previous)
            } else {
                _ = setUserInteractionAllowed?(true)
            }
        }
        return body()
    }
}

/// Keeps the session cookie in the login keychain, never in defaults or files.
/// Passive reads suppress blocking `SecurityAgent` prompts on BOTH legacy Login Keychain
/// (`SecKeychainSetUserInteractionAllowed(false)`) and Data Protection Keychain (`LAContext`),
/// so ad-hoc rebuilds and Local Studio launches never freeze startup.
public struct KeychainStore: Sendable {
    public static let defaultService = "com.maiachat.mac.session"
    public let service: String

    public init(service: String) {
        if service == Self.defaultService,
           let override = ProcessInfo.processInfo.environment["MAIACHAT_KEYCHAIN_SERVICE"]?
               .trimmingCharacters(in: .whitespacesAndNewlines),
           !override.isEmpty {
            self.service = override
        } else {
            self.service = service
        }
    }

    public func load(allowInteraction: Bool = false) -> NativeSession? {
        switch loadDetailed(allowInteraction: allowInteraction) {
        case .found(let session): return session
        case .notFound, .interactionRequired: return nil
        }
    }

    public func loadDetailed(allowInteraction: Bool = false) -> KeychainReadResult {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        if !allowInteraction {
            let context = LAContext()
            context.interactionNotAllowed = true
            query[kSecUseAuthenticationContext as String] = context
        }

        var item: CFTypeRef?
        let status: OSStatus
        if allowInteraction {
            status = SecItemCopyMatching(query as CFDictionary, &item)
        } else {
            status = KeychainInteractionGuard.withUserInteractionDisabled {
                SecItemCopyMatching(query as CFDictionary, &item)
            }
        }

        if status == errSecInteractionNotAllowed || status == errSecAuthFailed {
            return .interactionRequired
        }
        guard status == errSecSuccess,
              let data = item as? Data,
              let session = try? JSONDecoder().decode(NativeSession.self, from: data) else {
            return .notFound
        }
        return .found(session)
    }

    public func save(_ session: NativeSession) throws {
        let data = try JSONEncoder().encode(session)
        let delStatus = SecItemDelete(baseQuery as CFDictionary)
        var item = baseQuery
        item[kSecValueData as String] = data
        var status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecDuplicateItem {
            status = SecItemUpdate(baseQuery as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        }
        _ = delStatus
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }

    public func clear() {
        SecItemDelete(baseQuery as CFDictionary)
    }

    private var baseQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "session"]
    }
}

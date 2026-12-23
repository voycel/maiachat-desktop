import Foundation

/// A failed request, with a message fit to show the user.
public struct APIError: LocalizedError, Sendable {
    public let status: Int
    public let message: String
    public let code: String?

    public init(status: Int, message: String, code: String? = nil) {
        self.status = status
        self.message = message
        self.code = code
    }

    public var errorDescription: String? { message }

    /// True when the server rejected a chat/model run because no API key or subscription is connected.
    public var isCredentialIssue: Bool {
        if let upper = code?.uppercased(),
           ["CREDENTIAL_MISSING", "ACCOUNT_NOT_CONNECTED", "NO_API_KEY", "PROVIDER_NOT_CONFIGURED"].contains(upper) {
            return true
        }
        return Self.isCredentialMessage(message)
    }

    public static func isCredentialMessage(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("api key") || lower.contains("no valid key")
            || lower.contains("not connected") || lower.contains("credential_missing")
            || lower.contains("add a key") || lower.contains("model key")
    }

    /// Extracts the server's structured `code` field if present.
    public static func code(from body: Data) -> String? {
        ((try? JSONSerialization.jsonObject(with: body)) as? [String: Any])?["code"] as? String
    }

    /// The server's own message when it sent one, otherwise a plain explanation of the status.
    public static func message(status: Int, body: Data) -> String {
        let parsed = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        for key in ["message", "error"] {
            if let text = parsed?[key] as? String, !text.trimmingCharacters(in: .whitespaces).isEmpty { return text }
        }
        switch status {
        case 401: return "Please sign in again."
        case 403: return "You don't have access to this."
        case 404: return "Not found."
        case 428: return "Please verify your account to continue."
        case 429: return "Too many requests. Try again in a minute."
        case 500...599: return "MaiaChat had a problem. Try again shortly."
        default: return "Request failed (\(status))."
        }
    }

    /// The server also answers 401 when a model provider has no key (code CREDENTIAL_MISSING,
    /// ACCOUNT_NOT_CONNECTED); only a bare 401 or code UNAUTHORIZED (any casing) means the session is gone.
    public static func isSessionLoss(status: Int, body: Data) -> Bool {
        guard status == 401 else { return false }
        let code = self.code(from: body)?.uppercased()
        return code == nil || code == "UNAUTHORIZED"
    }
}

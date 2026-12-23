import Foundation

/// Metadata for a MaiaChat Personal / External API key returned by `GET /api/external-api-keys`.
public struct ExternalAPIKeyRecord: Decodable, Hashable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let keyHint: String
    public let scopes: [String]
    public let isActive: Bool
    public let lastUsedAt: String?
    public let expiresAt: String?
    public let createdAt: String
    public let updatedAt: String?

    public init(
        id: String,
        name: String,
        keyHint: String,
        scopes: [String],
        isActive: Bool,
        lastUsedAt: String? = nil,
        expiresAt: String? = nil,
        createdAt: String,
        updatedAt: String? = nil
    ) {
        self.id = id
        self.name = name
        self.keyHint = keyHint
        self.scopes = scopes
        self.isActive = isActive
        self.lastUsedAt = lastUsedAt
        self.expiresAt = expiresAt
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var maskedKey: String {
        "maia_sk_••••\(keyHint)"
    }

    /// Default non-MCP inference scopes matching `DEFAULT_EXTERNAL_API_KEY_SCOPES` on the backend.
    public static let defaultInferenceScopes: [String] = [
        "models:read",
        "capabilities:read",
        "chat:write",
        "responses:write",
    ]
}

/// Newly minted MaiaChat External API key returned once by `POST /api/external-api-keys`.
public struct CreatedExternalAPIKey: Decodable, Hashable, Identifiable, Sendable {
    public let id: String
    public let name: String
    /// Full plaintext secret (`maia_sk_...`). Shown once on creation; never returned again by GET.
    public let key: String
    public let keyHint: String
    public let scopes: [String]
    public let isActive: Bool?
    public let expiresAt: String?
    public let createdAt: String?

    public init(
        id: String,
        name: String,
        key: String,
        keyHint: String,
        scopes: [String],
        isActive: Bool? = true,
        expiresAt: String? = nil,
        createdAt: String? = nil
    ) {
        self.id = id
        self.name = name
        self.key = key
        self.keyHint = keyHint
        self.scopes = scopes
        self.isActive = isActive
        self.expiresAt = expiresAt
        self.createdAt = createdAt
    }

    /// Ready-to-copy shell snippet wiring Claude Code directly to MaiaChat's `/api/v1/messages` endpoint.
    public func claudeCodeSnippet(serverBaseURL: URL) -> String {
        let base = serverBaseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return """
        export ANTHROPIC_BASE_URL="\(base)/api"
        export ANTHROPIC_API_KEY="\(key)"
        export ANTHROPIC_AUTH_TOKEN="\(key)"
        claude
        """
    }

    /// Ready-to-copy shell snippet wiring OpenAI-compatible tools (Codex, OpenCode, curl) to MaiaChat.
    public func openAIClientSnippet(serverBaseURL: URL) -> String {
        let base = serverBaseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return """
        export OPENAI_BASE_URL="\(base)/api/v1"
        export OPENAI_API_KEY="\(key)"
        """
    }
}

/// Envelope returned by `GET /api/external-api-keys`.
public struct ExternalAPIKeyListPage: Decodable, Sendable {
    public let success: Bool?
    public let apiKeys: [ExternalAPIKeyRecord]

    public init(success: Bool? = true, apiKeys: [ExternalAPIKeyRecord] = []) {
        self.success = success
        self.apiKeys = apiKeys
    }
}

/// Envelope returned by `POST /api/external-api-keys`.
public struct CreatedExternalAPIKeyEnvelope: Decodable, Sendable {
    public let success: Bool?
    public let apiKey: CreatedExternalAPIKey

    public init(success: Bool? = true, apiKey: CreatedExternalAPIKey) {
        self.success = success
        self.apiKey = apiKey
    }
}

/// Confirmation is valid only for this key in this privacy mode. No secret is stored here.
public struct APIKeyDisclosure: Sendable {
    private var confirmedID: String?
    private var confirmedPrivacy: PresentationPrivacy?

    public init() {}

    public mutating func confirm(id: String, privacy: PresentationPrivacy) {
        confirmedID = id
        confirmedPrivacy = privacy
    }

    public mutating func hide() { self = Self() }

    public func isRevealed(id: String, privacy: PresentationPrivacy) -> Bool {
        confirmedID == id && confirmedPrivacy == privacy
    }
}

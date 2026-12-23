import Foundation

/// GET /api/provider-connections: subscription connections (GitHub Copilot, Codex, Claude Code,
/// Grok, Kimi, Qwen, OpenCode, MiniMax, LM Studio / LM Link, MLX-LM, oMLX, Unsloth Studio).
public struct ProviderConnectionsPage: Decodable, Sendable {
    public let providers: [ProviderDefinition]
    public let accounts: [ProviderAccount]

    public init(providers: [ProviderDefinition] = [], accounts: [ProviderAccount] = []) {
        self.providers = providers
        self.accounts = accounts
    }
}

public struct ProviderDefinition: Decodable, Hashable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let description: String
    public let modes: [String]
    public let available: Bool
    public let policyNote: String?
    public let oauthConfigured: Bool?
    public let runtime: String?
    public let profile: String?

    public var supportsLocalRuntime: Bool { modes.contains("local_runtime") }
    public var supportsOAuth: Bool { modes.contains("oauth") }

    public static let pairedLocalRuntimeProfileIDs: Set<String> = [
        "omlx", "mlx-serve", "ollama", "mlx-lm", "unsloth-studio", "splash", "strata",
        "dankattn", "sushi", "tensorfold", "qwegn", "rapid-mlx", "magnitude",
        "llama-cpp", "custom-openai",
    ]

    /// The model ID expected by POST /api/provider-connections/runtime for status/test checks.
    public var runtimeModelId: String {
        switch id {
        case "codex": return "codex-subscription"
        case "grok": return "grok-build-subscription"
        case "kimi": return "kimi-code-subscription"
        case "qwen": return "qwen-code-subscription"
        case "claude": return "claude-code-subscription"
        case "copilot": return "copilot-cli-subscription"
        case "opencode": return "opencode-runtime"
        case "minimax": return "minimax-subscription"
        case "lmstudio-link": return "lmstudio-link/status"
        default:
            if Self.pairedLocalRuntimeProfileIDs.contains(id) {
                return "paired-local-runtime/\(id)/status"
            }
            if (runtime == "paired-openai-compatible" || runtime == "paired_local_runtime"),
               let profile, !profile.isEmpty {
                return "paired-local-runtime/\(profile)/status"
            }
            return "provider-runtime:\(id)"
        }
    }

    public var supportsSmokeTest: Bool {
        ["codex", "grok", "kimi", "qwen", "claude", "copilot", "opencode", "minimax"].contains(id)
    }
}

public struct ProviderAccount: Decodable, Hashable, Identifiable, Sendable {
    public struct Metadata: Decodable, Hashable, Sendable {
        public let runtime: String?
        public let profile: String?
        public let deviceId: String?
        public let verificationRequired: Bool?
        public let verifiedAt: String?
        public let lastVerificationError: String?
        public let statusOutput: String?
    }

    public let id: String
    public let provider: String
    public let connectionType: String
    public let accountRef: String?
    public let displayName: String?
    public let email: String?
    public let status: String
    public let metadata: Metadata?
    public let updatedAt: String?

    public var isConnected: Bool {
        status == "connected" && metadata?.verificationRequired != true
    }

    public var isDisconnected: Bool {
        status == "disconnected" || status == "revoked"
    }

    public var isActiveRecord: Bool {
        !isDisconnected
    }
}

/// POST /api/provider-connections/runtime response.
public struct ProviderRuntimeResponse: Decodable, Sendable {
    public let status: String?
    public let commandId: String?
    public let error: String?
}

/// GET /api/provider-usage response.
public struct ProviderUsagePage: Decodable, Sendable {
    public struct Meter: Decodable, Hashable, Identifiable, Sendable {
        public let provider: String
        public let keyCount: Int?
        public let activeCount: Int?
        public let cooldownCount: Int?
        public let totalUsage: Int?
        public let totalFailures: Int?
        public let status: String?
        public let nextResetAt: String?

        public var id: String { provider }
    }

    public let meters: [Meter]?
    public let pendingRetryCount: Int?
}

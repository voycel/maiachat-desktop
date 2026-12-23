import Foundation

/// A masked API key returned by GET /api/api-keys.
public struct APIKeyRecord: Decodable, Hashable, Identifiable, Sendable {
    public struct Page: Decodable, Sendable {
        public let apiKeys: [APIKeyRecord]
    }

    public struct ValidationReply: Decodable, Sendable {
        public let valid: Bool?
        public let error: String?
        public let message: String?
        public let code: String?
    }

    public let id: String
    public let provider: String
    public let label: String?
    public let keyHint: String?
    public let isActive: Bool?
    public let validationCode: String?
    public let lastError: String?
    public let usageCount: Int?
    public let failureCount: Int?
    public let cooldownUntil: String?
    public let lastUsedAt: String?

    public var active: Bool { isActive ?? true }
}

/// Static catalog of API-key providers supported by POST /api/api-keys.
public struct APIKeyProvider: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let subtitle: String
    public let placeholder: String
    public let docsURL: String

    public static let all: [APIKeyProvider] = [
        APIKeyProvider(id: "openrouter", name: "OpenRouter",
                       subtitle: "Access 200+ models from OpenAI, Anthropic, Google, DeepSeek, Qwen and more with one key.",
                       placeholder: "sk-or-v1-…", docsURL: "https://openrouter.ai/keys"),
        APIKeyProvider(id: "ollama-cloud", name: "Ollama Cloud",
                       subtitle: "Hosted cloud Ollama models with thinking controls — validated directly against ollama.com.",
                       placeholder: "Ollama Cloud API key", docsURL: "https://ollama.com/settings/keys"),
        APIKeyProvider(id: "openai", name: "OpenAI",
                       subtitle: "GPT and reasoning models directly via OpenAI API.",
                       placeholder: "sk-…", docsURL: "https://platform.openai.com/api-keys"),
        APIKeyProvider(id: "anthropic", name: "Anthropic",
                       subtitle: "Claude models directly via Anthropic API.",
                       placeholder: "sk-ant-…", docsURL: "https://console.anthropic.com/settings/keys"),
        APIKeyProvider(id: "google", name: "Google Gemini",
                       subtitle: "Gemini models directly via Google AI Studio.",
                       placeholder: "AIza…", docsURL: "https://aistudio.google.com/app/apikey"),
        APIKeyProvider(id: "xai", name: "xAI (Grok)",
                       subtitle: "Grok models directly via xAI API.",
                       placeholder: "xai-…", docsURL: "https://console.x.ai/"),
        APIKeyProvider(id: "minimax", name: "MiniMax",
                       subtitle: "MiniMax API models.",
                       placeholder: "MiniMax API key", docsURL: "https://platform.minimax.io/"),
        APIKeyProvider(id: "perplexity", name: "Perplexity",
                       subtitle: "Sonar search-grounded models.",
                       placeholder: "pplx-…", docsURL: "https://www.perplexity.ai/settings/api"),
        APIKeyProvider(id: "deepgram", name: "Deepgram",
                       subtitle: "Speech-to-text transcription.",
                       placeholder: "Deepgram API key", docsURL: "https://console.deepgram.com/"),
    ]

    public static func entry(for id: String) -> APIKeyProvider? {
        all.first { $0.id == id.lowercased() }
    }
}

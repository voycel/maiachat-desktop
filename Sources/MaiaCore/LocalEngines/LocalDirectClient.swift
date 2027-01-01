import Foundation
import LocalAuthentication
import os
import Security

/// Supported reasoning effort levels for Claude Code CLI (`--effort <level>`).
public enum ClaudeEffortLevel: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case low
    case medium
    case high
    case xhigh
    case max

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .low: "Low"
        case .medium: "Medium"
        case .high: "High"
        case .xhigh: "XHigh"
        case .max: "Max"
        }
    }

    public static func normalized(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !trimmed.isEmpty,
              let level = Self(rawValue: trimmed) else {
            return nil
        }
        return level.rawValue
    }
}

/// Configurable thinking / reasoning effort budget for local Apple Silicon inference engines
/// (oMLX, LM Studio, Ollama, Splash, Sushi, llama.cpp, etc.).
public enum LocalThinkingEffort: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case auto
    case off
    case low
    case medium
    case high
    case max

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .auto: "Auto"
        case .off: "Off"
        case .low: "Low"
        case .medium: "Med"
        case .high: "High"
        case .max: "Max"
        }
    }
}

/// Live token throughput, latency, cost, and speculative/burst decoding metrics computed per streamed reply.
public struct LocalStreamTelemetry: Codable, Hashable, Sendable {
    public var ttftMs: Double?
    public var decodeTokensPerSecond: Double?
    public var promptTokensPerSecond: Double?
    public var promptTokens: Int
    public var completionTokens: Int
    public var totalTokens: Int
    public var cachedTokens: Int?
    public var cacheCreationTokens: Int?
    public var costUSD: Double?
    public var speculativeAcceptanceRatio: Double?
    public var speculativeSpeedup: Double?
    public var burstAcceptedTokens: Int?
    public var elapsedSeconds: Double
    public var engineID: EngineID?
    public var modelID: String?

    public init(
        ttftMs: Double? = nil,
        decodeTokensPerSecond: Double? = nil,
        promptTokensPerSecond: Double? = nil,
        promptTokens: Int = 0,
        completionTokens: Int = 0,
        totalTokens: Int = 0,
        cachedTokens: Int? = nil,
        cacheCreationTokens: Int? = nil,
        costUSD: Double? = nil,
        speculativeAcceptanceRatio: Double? = nil,
        speculativeSpeedup: Double? = nil,
        burstAcceptedTokens: Int? = nil,
        elapsedSeconds: Double = 0,
        engineID: EngineID? = nil,
        modelID: String? = nil
    ) {
        self.ttftMs = ttftMs
        self.decodeTokensPerSecond = decodeTokensPerSecond
        self.promptTokensPerSecond = promptTokensPerSecond
        self.promptTokens = promptTokens
        self.completionTokens = completionTokens
        self.totalTokens = totalTokens
        self.cachedTokens = cachedTokens
        self.cacheCreationTokens = cacheCreationTokens
        self.costUSD = costUSD
        self.speculativeAcceptanceRatio = speculativeAcceptanceRatio
        self.speculativeSpeedup = speculativeSpeedup
        self.burstAcceptedTokens = burstAcceptedTokens
        self.elapsedSeconds = elapsedSeconds
        self.engineID = engineID
        self.modelID = modelID
    }

    private enum CodingKeys: String, CodingKey {
        case ttftMs
        case decodeTokensPerSecond
        case promptTokensPerSecond
        case promptTokens
        case completionTokens
        case totalTokens
        case cachedTokens
        case cacheCreationTokens
        case costUSD
        case speculativeAcceptanceRatio
        case speculativeSpeedup
        case burstAcceptedTokens
        case elapsedSeconds
        case engineID
        case modelID
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.ttftMs = try container.decodeIfPresent(Double.self, forKey: .ttftMs)
        self.decodeTokensPerSecond = try container.decodeIfPresent(Double.self, forKey: .decodeTokensPerSecond)
        self.promptTokensPerSecond = try container.decodeIfPresent(Double.self, forKey: .promptTokensPerSecond)
        self.promptTokens = try container.decodeIfPresent(Int.self, forKey: .promptTokens) ?? 0
        self.completionTokens = try container.decodeIfPresent(Int.self, forKey: .completionTokens) ?? 0
        self.totalTokens = try container.decodeIfPresent(Int.self, forKey: .totalTokens) ?? 0
        self.cachedTokens = try container.decodeIfPresent(Int.self, forKey: .cachedTokens)
        self.cacheCreationTokens = try container.decodeIfPresent(Int.self, forKey: .cacheCreationTokens)
        self.costUSD = try container.decodeIfPresent(Double.self, forKey: .costUSD)
        self.speculativeAcceptanceRatio = try container.decodeIfPresent(Double.self, forKey: .speculativeAcceptanceRatio)
        self.speculativeSpeedup = try container.decodeIfPresent(Double.self, forKey: .speculativeSpeedup)
        self.burstAcceptedTokens = try container.decodeIfPresent(Int.self, forKey: .burstAcceptedTokens)
        self.elapsedSeconds = try container.decodeIfPresent(Double.self, forKey: .elapsedSeconds) ?? 0
        self.engineID = try container.decodeIfPresent(EngineID.self, forKey: .engineID)
        self.modelID = try container.decodeIfPresent(String.self, forKey: .modelID)
    }

    /// Broadcast-ready single-line summary, e.g. `"238.4 tok/s · TTFT 0.41s · 310 tok · $0.04"`.
    public var formattedSummary: String {
        var parts: [String] = []
        if let tps = decodeTokensPerSecond, tps > 0 {
            parts.append(String(format: "%.1f tok/s", tps))
        }
        if let ttft = ttftMs, ttft > 0 {
            if ttft >= 1000 {
                parts.append(String(format: "TTFT %.2fs", ttft / 1000.0))
            } else {
                parts.append(String(format: "TTFT %.0fms", ttft))
            }
        }
        if let speedup = speculativeSpeedup, speedup > 1.0 {
            parts.append(String(format: "Spec %.2fx", speedup))
        } else if let ratio = speculativeAcceptanceRatio, ratio > 0 {
            parts.append(String(format: "Accept %.0f%%", ratio * 100.0))
        }
        if let burst = burstAcceptedTokens, burst > 0 {
            parts.append("Burst +\(burst)")
        }
        if completionTokens > 0 {
            parts.append("\(completionTokens) tok")
        }
        if let cost = costUSD, cost > 0 {
            parts.append(Self.formatUSD(cost))
        }
        return parts.joined(separator: " · ")
    }

    /// Compact currency formatting for telemetry chips and ledgers (`$0.00`, `$0.004`, `$0.18`).
    public static func formatUSD(_ amount: Double) -> String {
        guard amount.isFinite, amount > 0 else { return "$0.00" }
        if amount < 0.001 {
            return String(format: "$%.4f", amount)
        }
        if amount < 0.01 {
            return String(format: "$%.3f", amount)
        }
        return String(format: "$%.2f", amount)
    }
}

/// One tool invocation requested by a local or cloud model.
public struct LocalToolCall: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let argumentsJSON: String

    public init(id: String, name: String, argumentsJSON: String) {
        self.id = id
        self.name = name
        self.argumentsJSON = argumentsJSON
    }

    public func decodedArguments() -> [String: Any] {
        guard let data = argumentsJSON.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return [:]
        }
        return obj
    }
}

/// Chat message stored in offline local sessions and sent directly to local/cloud endpoints.
public struct LocalChatMessage: Codable, Hashable, Identifiable, Sendable {
    public enum Role: String, Codable, Hashable, Sendable {
        case system
        case user
        case assistant
        case tool
    }

    public let id: String
    public let role: Role
    public var content: String
    public var reasoning: String?
    public var toolCalls: [LocalToolCall]?
    public var toolCallID: String?
    public var toolName: String?
    public var authorLabel: String?
    public var telemetry: LocalStreamTelemetry?
    public let createdAt: Date

    public init(
        id: String = UUID().uuidString,
        role: Role,
        content: String,
        reasoning: String? = nil,
        toolCalls: [LocalToolCall]? = nil,
        toolCallID: String? = nil,
        toolName: String? = nil,
        authorLabel: String? = nil,
        telemetry: LocalStreamTelemetry? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.reasoning = reasoning
        self.toolCalls = toolCalls
        self.toolCallID = toolCallID
        self.toolName = toolName
        self.authorLabel = authorLabel
        self.telemetry = telemetry
        self.createdAt = createdAt
    }
}

/// Tool schema definition passed to OpenAI `/v1/chat/completions` or Anthropic `/v1/messages`.
public struct LocalToolDefinition: Codable, Hashable, Sendable {
    public let name: String
    public let description: String
    /// Valid JSON Schema object string (e.g. `{"type":"object","properties":{...}}`).
    public let parametersJSON: String

    public init(name: String, description: String, parametersJSON: String) {
        self.name = name
        self.description = description
        self.parametersJSON = parametersJSON
    }
}

/// Connection configuration for a direct local (or OpenAI/Anthropic-compatible cloud) inference endpoint.
public struct LocalEndpointConfig: Hashable, Codable, Sendable {
    public let engineID: EngineID?
    public let baseURL: URL
    public let dialect: EngineAPIDialect
    public let apiKey: String?
    public let modelID: String
    public let label: String?
    public let effort: String?
    public let thinkingEffort: LocalThinkingEffort?

    public init(
        engineID: EngineID? = nil,
        baseURL: URL,
        dialect: EngineAPIDialect = .openAI,
        apiKey: String? = nil,
        modelID: String,
        label: String? = nil,
        effort: String? = nil,
        thinkingEffort: LocalThinkingEffort? = nil
    ) {
        self.engineID = engineID
        self.baseURL = baseURL
        self.dialect = dialect
        self.apiKey = apiKey
        self.modelID = modelID
        self.label = label
        self.effort = effort
        self.thinkingEffort = thinkingEffort
    }

    private enum CodingKeys: String, CodingKey {
        case engineID
        case baseURL
        case dialect
        case apiKey
        case modelID
        case label
        case effort
        case thinkingEffort
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.engineID = try container.decodeIfPresent(EngineID.self, forKey: .engineID)
        self.baseURL = try container.decode(URL.self, forKey: .baseURL)
        self.dialect = try container.decodeIfPresent(EngineAPIDialect.self, forKey: .dialect) ?? .openAI
        self.apiKey = try container.decodeIfPresent(String.self, forKey: .apiKey)
        self.modelID = try container.decode(String.self, forKey: .modelID)
        self.label = try container.decodeIfPresent(String.self, forKey: .label)
        self.effort = try container.decodeIfPresent(String.self, forKey: .effort)
        self.thinkingEffort = try container.decodeIfPresent(LocalThinkingEffort.self, forKey: .thinkingEffort)
    }

    /// Convenience builder from a live `EngineStatus` and selected model ID.
    public init(
        engine: EngineStatus,
        modelID: String,
        preferAnthropicDialect: Bool = false,
        apiKey: String? = nil,
        thinkingEffort: LocalThinkingEffort? = nil,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) {
        let dialect: EngineAPIDialect
        if preferAnthropicDialect && engine.descriptor.capabilities.contains(.anthropicAPI) {
            dialect = .anthropic
        } else if engine.descriptor.apiDialect == .ollama {
            // Ollama natively speaks OpenAI-compatible /v1/chat/completions with tool calls + stream_options.
            dialect = .openAI
        } else {
            dialect = engine.descriptor.apiDialect
        }
        let resolvedKey = apiKey
            ?? (engine.descriptor.id == .omlx ? LocalEngineScanner.readOMLXAPIKey(homeDirectory: homeDirectory) : nil)
            ?? (engine.descriptor.id == .unsloth ? LocalEngineScanner.readUnslothAuthToken(homeDirectory: homeDirectory) : nil)
        self.engineID = engine.descriptor.id
        self.baseURL = engine.baseURL
        self.dialect = dialect
        self.apiKey = resolvedKey
        self.modelID = modelID
        self.label = "\(engine.descriptor.displayName) · \(modelID)"
        self.effort = nil
        self.thinkingEffort = thinkingEffort
    }

    /// Standard OpenRouter OpenAI-compatible API v1 base URL.
    public static let openRouterBaseURL = URL(string: "https://openrouter.ai/api/v1")!

    /// Convenience factory targeting OpenRouter directly (`https://openrouter.ai/api/v1/chat/completions`)
    /// so standalone Local Studio mode can mix local Apple Silicon engines and OpenRouter models.
    public static func openRouter(
        modelID: String,
        apiKey: String,
        label: String? = nil,
        effort: String? = nil
    ) -> LocalEndpointConfig {
        LocalEndpointConfig(
            engineID: nil,
            baseURL: openRouterBaseURL,
            dialect: .openAI,
            apiKey: apiKey.trimmingCharacters(in: .whitespacesAndNewlines),
            modelID: modelID,
            label: label ?? "OpenRouter · \(modelID)",
            effort: effort
        )
    }

    public var isOpenRouter: Bool {
        baseURL.host()?.lowercased() == "openrouter.ai"
    }

    /// True when this endpoint routes through MaiaChat's OpenAI-compatible `/api/v1/chat/completions` gateway:
    /// either via a Bearer API key (`maia_sk_...` / `mc_live_...`) or when targeting a `maiachat/*` Cloud Credit model.
    public var usesMaiaExternalAPIKey: Bool {
        guard dialect == .maiaCloudChat else { return false }
        let trimmed = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.hasPrefix("maia_sk_") || trimmed.hasPrefix("mc_live_") {
            return true
        }
        return modelID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("maiachat/")
    }

    /// True when this endpoint invokes a local CLI transport (`claude`, `codex`, or `gemini-api`) instead of HTTP.
    public var isCLITransport: Bool {
        dialect == .claudeCLI || dialect == .codexCLI || dialect == .geminiAPICLI
    }

    /// True when this endpoint targets a local Apple Silicon inference server (rather than OpenRouter,
    /// MaiaChat Cloud, or a subscription CLI).
    public var isLocalEndpoint: Bool {
        if engineID != nil { return true }
        guard !isOpenRouter, !isCLITransport, dialect != .maiaCloudChat else { return false }
        let host = baseURL.host()?.lowercased() ?? ""
        return host == "127.0.0.1" || host == "localhost" || host == "::1" || host == "0.0.0.0"
    }

    /// Convenience factory targeting the local Claude Code CLI (`claude -p`) using the user's real subscription.
    public static func claudeCLI(
        modelID: String = "",
        label: String? = nil,
        executableURL: URL? = nil,
        effort: String? = nil
    ) -> LocalEndpointConfig {
        let trimmed = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        return LocalEndpointConfig(
            engineID: nil,
            baseURL: executableURL ?? URL(string: "cli://claude")!,
            dialect: .claudeCLI,
            apiKey: nil,
            modelID: trimmed,
            label: label ?? (trimmed.isEmpty ? "Claude Code" : "Claude Code · \(trimmed)"),
            effort: effort
        )
    }

    /// Convenience factory targeting the local OpenAI Codex CLI (`codex exec --json`) using the user's real subscription.
    public static func codexCLI(
        modelID: String = "",
        label: String? = nil,
        executableURL: URL? = nil
    ) -> LocalEndpointConfig {
        let trimmed = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        return LocalEndpointConfig(
            engineID: nil,
            baseURL: executableURL ?? URL(string: "cli://codex")!,
            dialect: .codexCLI,
            apiKey: nil,
            modelID: trimmed,
            label: label ?? (trimmed.isEmpty ? "Codex CLI" : "Codex CLI · \(trimmed)")
        )
    }

    /// Convenience factory targeting the official Google `gemini-api` CLI (`gemini-api generate`)
    /// using the user's configured Google Gemini API key (100% paid/standard API compliant).
    public static func geminiAPICLI(
        modelID: String = "gemini-4-neon",
        label: String? = nil,
        executableURL: URL? = nil,
        effort: String? = nil
    ) -> LocalEndpointConfig {
        let trimmed = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedModel = trimmed.isEmpty ? "gemini-4-neon" : trimmed
        return LocalEndpointConfig(
            engineID: nil,
            baseURL: executableURL ?? URL(string: "cli://gemini-api")!,
            dialect: .geminiAPICLI,
            apiKey: nil,
            modelID: resolvedModel,
            label: label ?? "Gemini API · \(resolvedModel)",
            effort: effort
        )
    }

    /// Convenience factory targeting an authenticated MaiaChat Cloud server.
    /// Uses `maia_sk_...` via `/api/v1/chat/completions` (full tool-calling) when supplied,
    /// otherwise falls back to signed-in session auth over `/api/chat`.
    public static func maiaCloud(
        baseURL: URL,
        modelID: String,
        apiKey: String? = nil,
        session: NativeSession? = nil,
        label: String? = nil
    ) -> LocalEndpointConfig {
        let explicitKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedAuth: String?
        if let explicitKey, !explicitKey.isEmpty {
            resolvedAuth = explicitKey
        } else if let session {
            resolvedAuth = "\(session.cookieName)=\(session.cookieValue)"
        } else {
            resolvedAuth = nil
        }
        return LocalEndpointConfig(
            engineID: nil,
            baseURL: baseURL,
            dialect: .maiaCloudChat,
            apiKey: resolvedAuth,
            modelID: modelID,
            label: label ?? "MaiaChat Cloud · \(modelID)"
        )
    }
}

/// Live model metadata returned by `GET https://openrouter.ai/api/v1/models`.
public struct OpenRouterModel: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let created: Int?
    public let contextLength: Int?
    public let promptPricePerMillion: Double?
    public let completionPricePerMillion: Double?

    public init(
        id: String,
        name: String,
        created: Int? = nil,
        contextLength: Int? = nil,
        promptPricePerMillion: Double? = nil,
        completionPricePerMillion: Double? = nil
    ) {
        self.id = id
        self.name = name
        self.created = created
        self.contextLength = contextLength
        self.promptPricePerMillion = promptPricePerMillion
        self.completionPricePerMillion = completionPricePerMillion
    }

    public var isFree: Bool {
        (promptPricePerMillion ?? 0) == 0 && (completionPricePerMillion ?? 0) == 0
    }

    public var formattedPricing: String {
        if isFree { return "Free" }
        let p = promptPricePerMillion ?? 0
        let c = completionPricePerMillion ?? 0
        return String(format: "$%.2f / $%.2f per 1M", p, c)
    }
}

/// Outcome of a non-blocking Keychain secret lookup, distinguishing a missing secret from one
/// that exists in Keychain but requires macOS ACL approval/unlock after an ad-hoc rebuild.
public enum SecretLoadResult: Equatable, Sendable {
    case found(String)
    case notFound
    case interactionRequired

    internal static func classify(status: OSStatus, item: CFTypeRef?) -> SecretLoadResult {
        if status == errSecInteractionNotAllowed || status == errSecAuthFailed {
            return .interactionRequired
        }
        guard status == errSecSuccess, let data = item as? Data else {
            return .notFound
        }
        let key = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return key.isEmpty ? .notFound : .found(key)
    }
}

/// Login Keychain storage for an optional standalone OpenRouter API key (used in offline/Local Studio mode).
/// Passive reads suppress blocking `SecurityAgent` prompts so ad-hoc rebuilds never freeze startup.
public struct OpenRouterKeyStore: Sendable {
    public static let defaultService = "com.maiachat.mac.openrouter"
    public let service: String
    public let account: String

    public init(service: String = OpenRouterKeyStore.defaultService, account: String = "api-key") {
        if service == Self.defaultService,
           let override = ProcessInfo.processInfo.environment["MAIACHAT_KEYCHAIN_SERVICE"]?
               .trimmingCharacters(in: .whitespacesAndNewlines),
           !override.isEmpty {
            self.service = "\(override).openrouter"
        } else {
            self.service = service
        }
        self.account = account
    }

    public var hasKey: Bool {
        if case .found = loadDetailed(allowInteraction: false) { return true }
        return false
    }

    public var needsUnlock: Bool {
        loadDetailed(allowInteraction: false) == .interactionRequired
    }

    public func load(allowInteraction: Bool = false) -> String? {
        switch loadDetailed(allowInteraction: allowInteraction) {
        case .found(let key): return key
        case .notFound, .interactionRequired: return nil
        }
    }

    public func loadDetailed(allowInteraction: Bool = false) -> SecretLoadResult {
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
        return SecretLoadResult.classify(status: status, item: item)
    }

    /// Replace only after testing the candidate. A failed update preserves the old item.
    public func replaceVerifiedToken(_ token: String) throws {
        guard !token.isEmpty else { throw MediaFailure("Token is empty.") }
        let update = [kSecValueData as String: Data(token.utf8)]
        var status = SecItemUpdate(baseQuery as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            let item = baseQuery.merging(update) { _, new in new }
            // A missing login keychain can otherwise show a system-wide reset prompt.
            status = KeychainInteractionGuard.withUserInteractionDisabled {
                SecItemAdd(item as CFDictionary, nil)
            }
        }
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }

    public func removeVerifiedToken() throws {
        let status = SecItemDelete(baseQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }

    public func save(_ apiKey: String) throws {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        SecItemDelete(baseQuery as CFDictionary)
        guard !trimmed.isEmpty else { return }
        var item = baseQuery
        item[kSecValueData as String] = Data(trimmed.utf8)
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }

    public func clear() {
        SecItemDelete(baseQuery as CFDictionary)
    }

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}

/// Login Keychain storage for a dedicated MaiaChat Code Studio API key (`maia_sk_...`)
/// enabling full OpenAI-compatible tool calling across all MaiaChat Cloud providers & subscriptions.
/// Passive reads suppress blocking `SecurityAgent` prompts via `KeychainInteractionGuard`.
public struct MaiaStudioKeyStore: Sendable {
    public static let defaultService = "com.maiachat.mac.studio_apikey"
    public let service: String
    public let account: String

    public init(service: String = MaiaStudioKeyStore.defaultService, account: String = "studio-api-key") {
        if service == Self.defaultService,
           let override = ProcessInfo.processInfo.environment["MAIACHAT_KEYCHAIN_SERVICE"]?
               .trimmingCharacters(in: .whitespacesAndNewlines),
           !override.isEmpty {
            self.service = "\(override).studio_apikey"
        } else {
            self.service = service
        }
        self.account = account
    }

    public var hasKey: Bool {
        if case .found = loadDetailed(allowInteraction: false) { return true }
        return false
    }

    public var needsUnlock: Bool {
        loadDetailed(allowInteraction: false) == .interactionRequired
    }

    public func load(allowInteraction: Bool = false) -> String? {
        switch loadDetailed(allowInteraction: allowInteraction) {
        case .found(let key): return key
        case .notFound, .interactionRequired: return nil
        }
    }

    public func loadDetailed(allowInteraction: Bool = false) -> SecretLoadResult {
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
        return SecretLoadResult.classify(status: status, item: item)
    }

    public func save(_ apiKey: String) throws {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        SecItemDelete(baseQuery as CFDictionary)
        guard !trimmed.isEmpty else { return }
        var item = baseQuery
        item[kSecValueData as String] = Data(trimmed.utf8)
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }

    public func clear() {
        SecItemDelete(baseQuery as CFDictionary)
    }

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}

/// Resolved subprocess invocation for `.claudeCLI` or `.codexCLI` streaming turns (pure & unit-testable).
public struct CLIProcessInvocation: Hashable, Sendable {
    public let executable: String
    public let arguments: [String]
    public let environment: [String: String]
    public let stdinPrompt: String
    public let workingDirectory: URL?

    public init(
        executable: String,
        arguments: [String],
        environment: [String: String],
        stdinPrompt: String,
        workingDirectory: URL? = nil
    ) {
        self.executable = executable
        self.arguments = arguments
        self.environment = environment
        self.stdinPrompt = stdinPrompt
        self.workingDirectory = workingDirectory
    }
}

/// Real-time events emitted while streaming directly from a local (or cloud) model endpoint.
public enum LocalStreamEvent: Equatable, Sendable {
    case textDelta(String)
    case reasoningDelta(String)
    case toolCallDelta(index: Int, id: String?, name: String?, argumentsFragment: String)
    case toolCallCompleted(LocalToolCall)
    case telemetry(LocalStreamTelemetry)
    case finished(finishReason: String?, telemetry: LocalStreamTelemetry)
    case error(String)
}

public enum LocalDirectClientError: LocalizedError, Sendable {
    case invalidEndpoint(String)
    case httpError(status: Int, message: String)
    case cliNotInstalled(String)
    case cliProcessFailed(exitCode: Int32, message: String)

    public var errorDescription: String? {
        switch self {
        case .invalidEndpoint(let msg): return msg
        case .httpError(let status, let msg): return "Local engine HTTP \(status): \(msg)"
        case .cliNotInstalled(let msg): return msg
        case .cliProcessFailed(let code, let msg):
            return msg.isEmpty ? "CLI process exited with status \(code)." : "CLI exited \(code): \(msg)"
        }
    }
}

/// Parsed payload from a single OpenAI or Anthropic SSE frame (pure & unit-testable).
public struct ParsedSSEFrame: Equatable, Sendable {
    public struct ToolDelta: Equatable, Sendable {
        public let index: Int
        public let id: String?
        public let name: String?
        public let argumentsFragment: String
    }

    public struct UsageUpdate: Equatable, Sendable {
        public var promptTokens: Int?
        public var completionTokens: Int?
        public var totalTokens: Int?
        public var cachedTokens: Int?
        public var cacheCreationTokens: Int?
        public var costUSD: Double?
        public var ttftMs: Double?
        public var decodeTPS: Double?
        public var promptTPS: Double?
        public var speculativeAcceptanceRatio: Double?
        public var speculativeSpeedup: Double?
        public var burstAcceptedTokens: Int?
    }

    public var textDelta: String?
    public var reasoningDelta: String?
    public var toolDeltas: [ToolDelta] = []
    public var completedToolIndex: Int?
    public var finishReason: String?
    public var usage: UsageUpdate?
    public var isDone: Bool = false
    public var errorMessage: String?

    public init() {}
}

/// Streaming tag splitter that routes inline `<think>...</think>` blocks emitted in `delta.content`
/// (by Ollama, LM Studio, Splash, llama.cpp) cleanly into `.reasoningDelta`, even when tags split across chunks.
public struct InlineThinkTagSplitter: Sendable {
    private static let openTag = "<think>"
    private static let closeTag = "</think>"

    private var insideThink = false
    private var buffer = ""

    public init() {}

    public mutating func push(_ chunk: String) -> (text: String, reasoning: String) {
        buffer += chunk
        var textOut = ""
        var reasoningOut = ""

        while !buffer.isEmpty {
            let target = insideThink ? Self.closeTag : Self.openTag
            if let range = buffer.range(of: target) {
                let prefix = String(buffer[..<range.lowerBound])
                if insideThink {
                    reasoningOut += prefix
                } else {
                    textOut += prefix
                }
                buffer.removeSubrange(buffer.startIndex..<range.upperBound)
                insideThink.toggle()
            } else {
                // Keep any trailing partial prefix of target (`<`, `<t`, `</thi`, ...) for the next chunk.
                let holdback = Self.partialSuffixLength(buffer: buffer, tag: target)
                let safeCount = buffer.count - holdback
                if safeCount > 0 {
                    let splitIdx = buffer.index(buffer.startIndex, offsetBy: safeCount)
                    let emitted = String(buffer[..<splitIdx])
                    buffer.removeSubrange(buffer.startIndex..<splitIdx)
                    if insideThink {
                        reasoningOut += emitted
                    } else {
                        textOut += emitted
                    }
                }
                break
            }
        }
        return (textOut, reasoningOut)
    }

    public mutating func flush() -> (text: String, reasoning: String) {
        guard !buffer.isEmpty else { return ("", "") }
        let tail = buffer
        buffer = ""
        return insideThink ? ("", tail) : (tail, "")
    }

    private static func partialSuffixLength(buffer: String, tag: String) -> Int {
        let maxLen = min(buffer.count, tag.count - 1)
        guard maxLen > 0 else { return 0 }
        for len in stride(from: maxLen, through: 1, by: -1) {
            if buffer.hasSuffix(String(tag.prefix(len))) {
                return len
            }
        }
        return 0
    }
}

/// Pure SSE line parser for OpenAI `/v1/chat/completions` and Anthropic `/v1/messages` streams.
public enum LocalSSEParser {
    /// Parses one `data: ...` line from an OpenAI-compatible SSE stream (including DankAttn/llama.cpp/Sushi metrics).
    public static func parseOpenAILine(_ line: String) -> ParsedSSEFrame? {
        guard line.hasPrefix("data:") else { return nil }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if payload.isEmpty { return nil }
        if payload == "[DONE]" {
            var frame = ParsedSSEFrame()
            frame.isDone = true
            return frame
        }
        guard let json = (try? JSONSerialization.jsonObject(with: Data(payload.utf8))) as? [String: Any] else {
            return nil
        }

        var frame = ParsedSSEFrame()
        if let err = json["error"] as? [String: Any], let msg = err["message"] as? String {
            frame.errorMessage = msg
            return frame
        }
        if let errStr = json["error"] as? String {
            frame.errorMessage = errStr
            return frame
        }

        if let choices = json["choices"] as? [[String: Any]], let first = choices.first {
            if let finish = first["finish_reason"] as? String, !finish.isEmpty {
                frame.finishReason = finish
            }
            if let delta = first["delta"] as? [String: Any] {
                if let content = delta["content"] as? String, !content.isEmpty {
                    frame.textDelta = content
                }
                if let reasoning = (delta["reasoning_content"] as? String) ?? (delta["reasoning"] as? String),
                   !reasoning.isEmpty {
                    frame.reasoningDelta = reasoning
                }
                if let toolCalls = delta["tool_calls"] as? [[String: Any]] {
                    for tc in toolCalls {
                        let idx = tc["index"] as? Int ?? 0
                        let id = tc["id"] as? String
                        let fn = tc["function"] as? [String: Any]
                        let name = fn?["name"] as? String
                        let args = fn?["arguments"] as? String ?? ""
                        frame.toolDeltas.append(.init(index: idx, id: id, name: name, argumentsFragment: args))
                    }
                }
            }
        }

        if let usage = extractUsageUpdate(from: json) {
            frame.usage = usage
        }
        return frame
    }

    /// Parses one `data: ...` line from an Anthropic `/v1/messages` SSE stream given the preceding `event:` name.
    public static func parseAnthropicLine(_ line: String, eventName: String?) -> ParsedSSEFrame? {
        guard line.hasPrefix("data:") else { return nil }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        guard !payload.isEmpty,
              let json = (try? JSONSerialization.jsonObject(with: Data(payload.utf8))) as? [String: Any] else {
            return nil
        }

        let kind = (json["type"] as? String) ?? eventName ?? ""
        var frame = ParsedSSEFrame()

        switch kind {
        case "message_start":
            if let message = json["message"] as? [String: Any],
               let usage = extractUsageUpdate(from: message) {
                frame.usage = usage
            }
            return frame

        case "content_block_start":
            let idx = json["index"] as? Int ?? 0
            if let block = json["content_block"] as? [String: Any],
               (block["type"] as? String) == "tool_use" {
                let id = block["id"] as? String
                let name = block["name"] as? String
                frame.toolDeltas.append(.init(index: idx, id: id, name: name, argumentsFragment: ""))
            }
            return frame

        case "content_block_delta":
            let idx = json["index"] as? Int ?? 0
            if let delta = json["delta"] as? [String: Any] {
                switch delta["type"] as? String {
                case "text_delta":
                    frame.textDelta = delta["text"] as? String
                case "thinking_delta":
                    frame.reasoningDelta = delta["thinking"] as? String
                case "input_json_delta":
                    let partial = delta["partial_json"] as? String ?? ""
                    frame.toolDeltas.append(.init(index: idx, id: nil, name: nil, argumentsFragment: partial))
                default:
                    break
                }
            }
            return frame

        case "content_block_stop":
            frame.completedToolIndex = json["index"] as? Int
            return frame

        case "message_delta":
            if let delta = json["delta"] as? [String: Any],
               let reason = delta["stop_reason"] as? String {
                frame.finishReason = reason
            }
            frame.usage = extractUsageUpdate(from: json)
            return frame

        case "message_stop":
            frame.isDone = true
            return frame

        case "error":
            if let err = json["error"] as? [String: Any], let msg = err["message"] as? String {
                frame.errorMessage = msg
            } else {
                frame.errorMessage = "Anthropic stream error"
            }
            return frame

        default:
            return nil
        }
    }

    /// Extracts token counts, cost, throughput, and speculative/burst ratios from `usage`, `usage.dankattn`,
    /// `timings`, `metrics`, `total_cost_usd`, and `modelUsage`.
    public static func extractUsageUpdate(from root: [String: Any]) -> ParsedSSEFrame.UsageUpdate? {
        var u = ParsedSSEFrame.UsageUpdate()
        var found = false

        if let usage = root["usage"] as? [String: Any] {
            if let v = (usage["prompt_tokens"] as? Int) ?? (usage["input_tokens"] as? Int) {
                u.promptTokens = v; found = true
            }
            if let v = (usage["completion_tokens"] as? Int) ?? (usage["output_tokens"] as? Int) {
                u.completionTokens = v; found = true
            }
            if let v = usage["total_tokens"] as? Int {
                u.totalTokens = v; found = true
            }
            if let details = usage["prompt_tokens_details"] as? [String: Any],
               let cached = details["cached_tokens"] as? Int {
                u.cachedTokens = cached; found = true
            } else if let cached = usage["cache_read_input_tokens"] as? Int {
                u.cachedTokens = cached; found = true
            }
            if let cacheCreation = usage["cache_creation_input_tokens"] as? Int {
                u.cacheCreationTokens = cacheCreation; found = true
            }
            // oMLX / OpenAI-extension inline throughput and TTFT inside `usage`
            if let tps = doubleValue(usage["generation_tokens_per_second"])
                ?? doubleValue(usage["decode_tps"])
                ?? doubleValue(usage["generation_tps"]) {
                u.decodeTPS = tps; found = true
            }
            if let ptps = doubleValue(usage["prompt_tokens_per_second"])
                ?? doubleValue(usage["prefill_tps"])
                ?? doubleValue(usage["prompt_tps"]) {
                u.promptTPS = ptps; found = true
            }
            if let ttftMs = doubleValue(usage["time_to_first_token_ms"]) ?? doubleValue(usage["ttft_ms"]), ttftMs > 0 {
                u.ttftMs = ttftMs; found = true
            } else if let ttftSec = doubleValue(usage["time_to_first_token"]), ttftSec > 0 {
                // oMLX returns `time_to_first_token` in seconds (e.g. `0.14`).
                u.ttftMs = ttftSec * 1000.0; found = true
            }
            if let usageCost = doubleValue(usage["cost_usd"])
                ?? doubleValue(usage["total_cost_usd"])
                ?? doubleValue(usage["cost"]) {
                u.costUSD = usageCost; found = true
            }

            // DankAttn speculative / Burst Edit v2 telemetry inside `usage.dankattn`
            if let dank = usage["dankattn"] as? [String: Any] {
                if let rate = doubleValue(dank["acceptance_rate"]) ?? doubleValue(dank["acceptance_ratio"]) ?? doubleValue(dank["spec_accept_ratio"]) {
                    u.speculativeAcceptanceRatio = rate; found = true
                }
                if let speedup = doubleValue(dank["speedup"]) ?? doubleValue(dank["tokens_per_step"]) ?? doubleValue(dank["avg_accepted_tokens"]) {
                    u.speculativeSpeedup = speedup; found = true
                }
                if let burst = (dank["burst_accepted_tokens"] as? Int) ?? (dank["burst_accepted"] as? Int) ?? (dank["burst_tokens"] as? Int) {
                    u.burstAcceptedTokens = burst; found = true
                }
                if let tps = doubleValue(dank["decode_tps"]) ?? doubleValue(dank["generation_tps"]) {
                    u.decodeTPS = tps; found = true
                }
                if let ptps = doubleValue(dank["prefill_tps"]) ?? doubleValue(dank["prompt_tps"]) {
                    u.promptTPS = ptps; found = true
                }
            }
        }

        // Claude CLI `total_cost_usd` & `modelUsage[*].costUSD` fallback
        let topLevelCost = doubleValue(root["total_cost_usd"]) ?? doubleValue(root["cost_usd"])
        if let topLevelCost {
            u.costUSD = topLevelCost; found = true
        }
        if let modelUsage = root["modelUsage"] as? [String: Any] {
            var sumCost = 0.0
            var foundModelCost = false
            var sumInput = 0
            var foundInput = false
            var sumOutput = 0
            var foundOutput = false
            var sumCacheRead = 0
            var foundCacheRead = false
            var sumCacheWrite = 0
            var foundCacheWrite = false

            for value in modelUsage.values {
                guard let entry = value as? [String: Any] else { continue }
                if let c = doubleValue(entry["costUSD"]) ?? doubleValue(entry["cost_usd"]) {
                    sumCost += c; foundModelCost = true
                }
                if let v = (entry["inputTokens"] as? Int) ?? (entry["input_tokens"] as? Int) {
                    sumInput += v; foundInput = true
                }
                if let v = (entry["outputTokens"] as? Int) ?? (entry["output_tokens"] as? Int) {
                    sumOutput += v; foundOutput = true
                }
                if let v = (entry["cacheReadInputTokens"] as? Int) ?? (entry["cache_read_input_tokens"] as? Int) {
                    sumCacheRead += v; foundCacheRead = true
                }
                if let v = (entry["cacheCreationInputTokens"] as? Int) ?? (entry["cache_creation_input_tokens"] as? Int) {
                    sumCacheWrite += v; foundCacheWrite = true
                }
            }

            if foundModelCost && (u.costUSD == nil || (u.costUSD == 0 && sumCost > 0)) {
                u.costUSD = sumCost; found = true
            }
            if u.promptTokens == nil && foundInput { u.promptTokens = sumInput; found = true }
            if u.completionTokens == nil && foundOutput { u.completionTokens = sumOutput; found = true }
            if u.cachedTokens == nil && foundCacheRead { u.cachedTokens = sumCacheRead; found = true }
            if u.cacheCreationTokens == nil && foundCacheWrite { u.cacheCreationTokens = sumCacheWrite; found = true }
        }

        // llama.cpp / Qwegn / TensorFold / Splash `timings` object
        if let timings = root["timings"] as? [String: Any] {
            if let tps = doubleValue(timings["predicted_per_second"]) ?? doubleValue(timings["decode_tps"]) {
                u.decodeTPS = tps; found = true
            }
            if let ptps = doubleValue(timings["prompt_per_second"]) ?? doubleValue(timings["prefill_tps"]) {
                u.promptTPS = ptps; found = true
            }
            if let pn = timings["prompt_n"] as? Int { u.promptTokens = pn; found = true }
            if let cn = timings["predicted_n"] as? Int { u.completionTokens = cn; found = true }
            if let rate = doubleValue(timings["speculative_acceptance_rate"]) ?? doubleValue(timings["acceptance_ratio"]) {
                u.speculativeAcceptanceRatio = rate; found = true
            } else if let draftN = doubleValue(timings["draft_n"]), draftN > 0,
                      let accepted = doubleValue(timings["draft_n_accepted"]) {
                u.speculativeAcceptanceRatio = accepted / draftN; found = true
            }
            if let speedup = doubleValue(timings["speculative_speedup"]) ?? doubleValue(timings["tokens_per_step"]) {
                u.speculativeSpeedup = speedup; found = true
            }
        }

        // Sushi / oMLX `metrics` object
        if let metrics = root["metrics"] as? [String: Any] {
            if let tps = doubleValue(metrics["decode_tps"])
                ?? doubleValue(metrics["generation_tps"])
                ?? doubleValue(metrics["generation_tokens_per_second"])
                ?? doubleValue(metrics["tokens_per_second"]) {
                u.decodeTPS = tps; found = true
            }
            if let ptps = doubleValue(metrics["prefill_tps"])
                ?? doubleValue(metrics["prompt_tps"])
                ?? doubleValue(metrics["prompt_tokens_per_second"]) {
                u.promptTPS = ptps; found = true
            }
            if let ttftMs = doubleValue(metrics["time_to_first_token_ms"]) ?? doubleValue(metrics["ttft_ms"]), ttftMs > 0 {
                u.ttftMs = ttftMs; found = true
            } else if let ttftSec = doubleValue(metrics["time_to_first_token"]), ttftSec > 0 {
                u.ttftMs = ttftSec * 1000.0; found = true
            }
            if let rate = doubleValue(metrics["acceptance_rate"]) ?? doubleValue(metrics["speculative_acceptance_ratio"]) {
                u.speculativeAcceptanceRatio = rate; found = true
            }
            if let speedup = doubleValue(metrics["speculative_speedup"]) ?? doubleValue(metrics["mean_accepted_tokens"]) {
                u.speculativeSpeedup = speedup; found = true
            }
            if let burst = (metrics["burst_accepted_tokens"] as? Int) ?? (metrics["burst_accepted"] as? Int) {
                u.burstAcceptedTokens = burst; found = true
            }
        }

        return found ? u : nil
    }

    /// Parsed event from one NDJSON line emitted by `claude -p --output-format stream-json --verbose`.
    public enum ClaudeCLIStreamChunk: Equatable, Sendable {
        case textDelta(String)
        case reasoningDelta(String)
        case assembledAssistant(text: String?, reasoning: String?, usage: ParsedSSEFrame.UsageUpdate?)
        case result(text: String?, isError: Bool, usage: ParsedSSEFrame.UsageUpdate?)
        case usage(ParsedSSEFrame.UsageUpdate)
        case error(String)
    }

    /// Parsed event from one JSONL line emitted by `codex exec --json`.
    public enum CodexCLIStreamChunk: Equatable, Sendable {
        case itemTextUpdate(itemID: String, text: String, isFinal: Bool)
        case textDelta(String)
        case reasoning(String)
        case turnCompleted(usage: ParsedSSEFrame.UsageUpdate?)
        case error(String)
    }

    /// Parses one NDJSON line from `claude -p --output-format stream-json --verbose [--include-partial-messages]`.
    public static func parseClaudeStreamJSONLine(_ line: String) -> ClaudeCLIStreamChunk? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let json = (try? JSONSerialization.jsonObject(with: Data(trimmed.utf8))) as? [String: Any],
              let kind = json["type"] as? String else {
            return nil
        }

        switch kind {
        case "stream_event":
            guard let event = json["event"] as? [String: Any] else { return nil }
            let eventType = event["type"] as? String ?? ""
            if eventType == "content_block_delta", let delta = event["delta"] as? [String: Any] {
                if (delta["type"] as? String) == "text_delta", let text = delta["text"] as? String, !text.isEmpty {
                    return .textDelta(text)
                }
                if (delta["type"] as? String) == "thinking_delta", let thinking = delta["thinking"] as? String, !thinking.isEmpty {
                    return .reasoningDelta(thinking)
                }
            }
            if eventType == "message_start",
               let message = event["message"] as? [String: Any],
               let usage = extractUsageUpdate(from: message) {
                return .usage(usage)
            }
            if eventType == "message_delta", let usage = extractUsageUpdate(from: event) {
                return .usage(usage)
            }
            return nil

        case "assistant":
            guard let message = json["message"] as? [String: Any] else { return nil }
            var textParts: [String] = []
            var thinkingParts: [String] = []
            if let content = message["content"] as? [[String: Any]] {
                for block in content {
                    switch block["type"] as? String {
                    case "text":
                        if let t = block["text"] as? String, !t.isEmpty { textParts.append(t) }
                    case "thinking":
                        if let t = block["thinking"] as? String, !t.isEmpty { thinkingParts.append(t) }
                    default:
                        break
                    }
                }
            } else if let text = message["content"] as? String, !text.isEmpty {
                textParts.append(text)
            }
            let usage = extractUsageUpdate(from: message) ?? extractUsageUpdate(from: json)
            let joinedText = textParts.isEmpty ? nil : textParts.joined()
            let joinedThinking = thinkingParts.isEmpty ? nil : thinkingParts.joined()
            if joinedText == nil && joinedThinking == nil && usage == nil { return nil }
            return .assembledAssistant(text: joinedText, reasoning: joinedThinking, usage: usage)

        case "result":
            let isError = (json["is_error"] as? Bool) ?? ((json["subtype"] as? String) == "error")
            let resultText = (json["result"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let usage = extractUsageUpdate(from: json)
            return .result(text: resultText, isError: isError, usage: usage)

        case "error":
            if let err = json["error"] as? [String: Any], let msg = err["message"] as? String {
                return .error(msg)
            }
            if let msg = json["message"] as? String {
                return .error(msg)
            }
            return .error("Claude CLI error.")

        default:
            return nil
        }
    }

    /// Parses one JSONL line from `codex exec --json`.
    public static func parseCodexJSONLLine(_ line: String) -> CodexCLIStreamChunk? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let json = (try? JSONSerialization.jsonObject(with: Data(trimmed.utf8))) as? [String: Any],
              let kind = json["type"] as? String else {
            return nil
        }

        switch kind {
        case "turn.completed":
            var usageUpdate = extractUsageUpdate(from: json)
            if let usage = json["usage"] as? [String: Any],
               let cached = usage["cached_input_tokens"] as? Int {
                var u = usageUpdate ?? ParsedSSEFrame.UsageUpdate()
                u.cachedTokens = cached
                usageUpdate = u
            }
            return .turnCompleted(usage: usageUpdate)

        case "turn.failed", "error":
            if let err = json["error"] as? [String: Any], let msg = err["message"] as? String {
                return .error(msg)
            }
            if let msg = json["message"] as? String {
                return .error(msg)
            }
            return .error("Codex CLI turn failed.")

        case "item.delta", "agent_message_delta":
            if let delta = json["delta"] as? String, !delta.isEmpty {
                return .textDelta(delta)
            }
            return nil

        case "item.updated", "item.completed":
            guard let item = json["item"] as? [String: Any],
                  let itemType = item["type"] as? String else {
                return nil
            }
            let itemID = (item["id"] as? String) ?? "codex-item"
            if itemType == "agent_message", let text = item["text"] as? String, !text.isEmpty {
                return .itemTextUpdate(itemID: itemID, text: text, isFinal: kind == "item.completed")
            }
            if itemType == "reasoning", kind == "item.completed",
               let text = item["text"] as? String, !text.isEmpty {
                return .reasoning(text)
            }
            return nil

        default:
            return nil
        }
    }

    /// Parses one SSE line from MaiaChat Cloud `POST /api/chat` UI stream (`ChatStream.parse`),
    /// falling back to OpenAI SSE if the server returns OpenAI delta chunks.
    public static func parseMaiaChatUILine(_ line: String) -> ParsedSSEFrame? {
        if let event = ChatStream.parse(line) {
            var frame = ParsedSSEFrame()
            switch event {
            case .text(let delta):
                frame.textDelta = delta
                return frame
            case .reasoning(let delta):
                frame.reasoningDelta = delta
                return frame
            case .failed(let msg):
                frame.errorMessage = msg
                return frame
            case .done:
                frame.isDone = true
                return frame
            default:
                return nil
            }
        }
        return parseOpenAILine(line)
    }

    private static func doubleValue(_ raw: Any?) -> Double? {
        if let d = raw as? Double { return d }
        if let i = raw as? Int { return Double(i) }
        if let n = raw as? NSNumber { return n.doubleValue }
        return nil
    }
}

/// Direct zero-latency HTTP SSE client for local Apple Silicon engines (OpenAI & Anthropic dialects).
public actor LocalDirectClient {
    private let session: URLSession

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 600
            config.timeoutIntervalForResource = 6 * 60 * 60
            config.httpShouldSetCookies = false
            config.urlCache = nil
            self.session = URLSession(configuration: config)
        }
    }

    /// Streams a chat completion directly from a local engine, OpenAI/Anthropic cloud API,
    /// MaiaChat Cloud server (`.maiaCloudChat`), or local subscription CLI (`.claudeCLI`, `.codexCLI`),
    /// emitting text/reasoning/tool-call deltas and live `tok/s` + TTFT telemetry on every chunk.
    public func streamChat(
        endpoint: LocalEndpointConfig,
        messages: [LocalChatMessage],
        tools: [LocalToolDefinition] = [],
        temperature: Double? = nil,
        maxTokens: Int? = nil,
        systemPrompt: String? = nil,
        workingDirectory: URL? = nil,
        allowCLIFullAccess: Bool = false,
        thinkingEffort: LocalThinkingEffort? = nil,
        priceLimit: CloudPriceLimit? = nil
    ) -> AsyncThrowingStream<LocalStreamEvent, Error> {
        switch endpoint.dialect {
        case .claudeCLI:
            return streamClaudeCLI(
                endpoint: endpoint,
                messages: messages,
                tools: tools,
                systemPrompt: systemPrompt,
                workingDirectory: workingDirectory,
                allowFullAccess: allowCLIFullAccess
            )
        case .codexCLI:
            return streamCodexCLI(
                endpoint: endpoint,
                messages: messages,
                tools: tools,
                systemPrompt: systemPrompt,
                workingDirectory: workingDirectory,
                allowFullAccess: allowCLIFullAccess
            )
        case .geminiAPICLI:
            return streamGeminiAPICLI(
                endpoint: endpoint,
                messages: messages,
                systemPrompt: systemPrompt,
                workingDirectory: workingDirectory
            )
        case .openAI, .ollama, .anthropic, .maiaCloudChat:
            break
        }

        let session = self.session
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let initialRequest = try Self.buildURLRequest(
                        endpoint: endpoint,
                        messages: messages,
                        tools: tools,
                        temperature: temperature,
                        maxTokens: maxTokens,
                        systemPrompt: systemPrompt,
                        thinkingEffort: thinkingEffort,
                        priceLimit: priceLimit
                    )
                    let startTime = CFAbsoluteTimeGetCurrent()
                    var (bytes, response) = try await session.bytes(for: initialRequest)
                    guard var http = response as? HTTPURLResponse else {
                        throw LocalDirectClientError.httpError(status: 0, message: "No HTTP response.")
                    }
                    if !(200..<300).contains(http.statusCode) {
                        var body = Data()
                        for try await byte in bytes {
                            body.append(byte)
                            if body.count > 32_768 { break }
                        }
                        let msg = String(decoding: body, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)

                        // Auto-recover from local chat-template reasoning_effort mismatches (e.g. "high" rejected
                        // when a template supports "low, medium, xhigh") with one clean retry before failing.
                        let resolvedThinking = thinkingEffort ?? endpoint.thinkingEffort ?? .auto
                        if http.statusCode == 400,
                           endpoint.isLocalEndpoint,
                           let sentEffort = Self.normalizedLocalReasoningEffort(resolvedThinking, forModelID: endpoint.modelID),
                           let fallbackEffort = Self.supportedReasoningEffortFallback(fromErrorMessage: msg, requested: sentEffort),
                           fallbackEffort != sentEffort {
                            let retryRequest = try Self.buildURLRequest(
                                endpoint: endpoint,
                                messages: messages,
                                tools: tools,
                                temperature: temperature,
                                maxTokens: maxTokens,
                                systemPrompt: systemPrompt,
                                thinkingEffort: thinkingEffort,
                                priceLimit: priceLimit,
                                reasoningEffortOverride: fallbackEffort
                            )
                            let (retryBytes, retryResp) = try await session.bytes(for: retryRequest)
                            guard let retryHTTP = retryResp as? HTTPURLResponse else {
                                throw LocalDirectClientError.httpError(status: 0, message: "No HTTP response.")
                            }
                            if (200..<300).contains(retryHTTP.statusCode) {
                                bytes = retryBytes
                                http = retryHTTP
                            } else {
                                var retryBody = Data()
                                for try await byte in retryBytes {
                                    retryBody.append(byte)
                                    if retryBody.count > 32_768 { break }
                                }
                                let retryMsg = String(decoding: retryBody, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                                throw LocalDirectClientError.httpError(
                                    status: retryHTTP.statusCode,
                                    message: retryMsg.isEmpty ? HTTPURLResponse.localizedString(forStatusCode: retryHTTP.statusCode) : retryMsg
                                )
                            }
                        } else {
                            throw LocalDirectClientError.httpError(
                                status: http.statusCode,
                                message: msg.isEmpty ? HTTPURLResponse.localizedString(forStatusCode: http.statusCode) : msg
                            )
                        }
                    }

                    var firstTokenTime: CFAbsoluteTime?
                    var streamedCharCount = 0
                    var streamedChunkCount = 0
                    var reportedCompletionTokens: Int?
                    var hasReportedTotalTokens = false
                    var hasEngineReportedDecodeTPS = false
                    var hasEngineReportedPromptTPS = false
                    var finishReason: String?
                    var currentAnthropicEvent: String?
                    var thinkSplitter = InlineThinkTagSplitter()
                    var pendingTools: [Int: (id: String, name: String, args: String)] = [:]
                    var emittedTools = Set<Int>()

                    var telemetry = LocalStreamTelemetry(
                        engineID: endpoint.engineID,
                        modelID: endpoint.modelID
                    )

                    func noteFirstToken(_ now: CFAbsoluteTime) {
                        if firstTokenTime == nil {
                            firstTokenTime = now
                            telemetry.ttftMs = max(1.0, (now - startTime) * 1000.0)
                        }
                    }

                    func updateLiveTelemetry(_ now: CFAbsoluteTime, usage: ParsedSSEFrame.UsageUpdate?) {
                        telemetry.elapsedSeconds = max(0.001, now - startTime)
                        if let usage {
                            if let p = usage.promptTokens { telemetry.promptTokens = p }
                            if let c = usage.completionTokens {
                                reportedCompletionTokens = c
                                telemetry.completionTokens = c
                            }
                            if let t = usage.totalTokens {
                                telemetry.totalTokens = t
                                hasReportedTotalTokens = true
                            }
                            if let cached = usage.cachedTokens { telemetry.cachedTokens = cached }
                            if let cacheWrite = usage.cacheCreationTokens { telemetry.cacheCreationTokens = cacheWrite }
                            if let cost = usage.costUSD { telemetry.costUSD = cost }
                            if let ttft = usage.ttftMs, ttft > 0 { telemetry.ttftMs = ttft }
                            if let rate = usage.speculativeAcceptanceRatio { telemetry.speculativeAcceptanceRatio = rate }
                            if let speed = usage.speculativeSpeedup { telemetry.speculativeSpeedup = speed }
                            if let burst = usage.burstAcceptedTokens { telemetry.burstAcceptedTokens = burst }
                            if let ptps = usage.promptTPS {
                                telemetry.promptTokensPerSecond = ptps
                                hasEngineReportedPromptTPS = true
                            }
                            if let dtps = usage.decodeTPS {
                                telemetry.decodeTokensPerSecond = dtps
                                hasEngineReportedDecodeTPS = true
                            }
                        }
                        if reportedCompletionTokens == nil {
                            // Live subword estimator (~3.8 chars/token, floor at streamedChunkCount) until engine sends final usage.
                            let estimated = max(streamedChunkCount, Int(Double(streamedCharCount) / 3.8))
                            telemetry.completionTokens = estimated
                        }
                        if !hasReportedTotalTokens {
                            telemetry.totalTokens = telemetry.promptTokens + telemetry.completionTokens
                        }
                        if let first = firstTokenTime, telemetry.completionTokens > 0 {
                            let decodeElapsed = now - first
                            if !hasEngineReportedDecodeTPS {
                                // Gate live client-side TPS to prevent bogus 100 tok/s spikes on chunk 1 (`now == first`).
                                if telemetry.completionTokens >= 2 && decodeElapsed >= 0.05 {
                                    telemetry.decodeTokensPerSecond = Double(telemetry.completionTokens) / decodeElapsed
                                }
                            }
                            if telemetry.promptTokens > 0 && !hasEngineReportedPromptTPS,
                               let ttftMs = telemetry.ttftMs, ttftMs > 0 {
                                telemetry.promptTokensPerSecond = Double(telemetry.promptTokens) / (ttftMs / 1000.0)
                            }
                        }
                    }

                    for try await line in bytes.lines {
                        if Task.isCancelled { break }
                        if endpoint.dialect == .anthropic, line.hasPrefix("event:") {
                            currentAnthropicEvent = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
                            continue
                        }
                        let frame: ParsedSSEFrame? = switch endpoint.dialect {
                        case .anthropic:
                            LocalSSEParser.parseAnthropicLine(line, eventName: currentAnthropicEvent)
                        case .openAI, .ollama:
                            LocalSSEParser.parseOpenAILine(line)
                        case .maiaCloudChat:
                            endpoint.usesMaiaExternalAPIKey
                                ? LocalSSEParser.parseOpenAILine(line)
                                : LocalSSEParser.parseMaiaChatUILine(line)
                        case .claudeCLI, .codexCLI, .geminiAPICLI:
                            nil
                        }
                        guard let frame else { continue }

                        if let err = frame.errorMessage {
                            continuation.yield(.error(err))
                            break
                        }

                        let now = CFAbsoluteTimeGetCurrent()

                        if let text = frame.textDelta, !text.isEmpty {
                            noteFirstToken(now)
                            streamedChunkCount += 1
                            streamedCharCount += text.count
                            let split = thinkSplitter.push(text)
                            if !split.reasoning.isEmpty {
                                continuation.yield(.reasoningDelta(split.reasoning))
                            }
                            if !split.text.isEmpty {
                                continuation.yield(.textDelta(split.text))
                            }
                        }

                        if let reasoning = frame.reasoningDelta, !reasoning.isEmpty {
                            noteFirstToken(now)
                            streamedChunkCount += 1
                            streamedCharCount += reasoning.count
                            continuation.yield(.reasoningDelta(reasoning))
                        }

                        for td in frame.toolDeltas {
                            noteFirstToken(now)
                            streamedChunkCount += 1
                            streamedCharCount += td.argumentsFragment.count
                            var existing = pendingTools[td.index] ?? (id: td.id ?? "call_\(td.index)", name: td.name ?? "", args: "")
                            if let id = td.id, !id.isEmpty { existing.id = id }
                            if let name = td.name, !name.isEmpty { existing.name = name }
                            existing.args += td.argumentsFragment
                            pendingTools[td.index] = existing
                            continuation.yield(.toolCallDelta(
                                index: td.index,
                                id: td.id,
                                name: td.name,
                                argumentsFragment: td.argumentsFragment
                            ))
                        }

                        if let completedIdx = frame.completedToolIndex,
                           let pending = pendingTools[completedIdx],
                           !pending.name.isEmpty,
                           emittedTools.insert(completedIdx).inserted {
                            continuation.yield(.toolCallCompleted(LocalToolCall(
                                id: pending.id,
                                name: pending.name,
                                argumentsJSON: pending.args.isEmpty ? "{}" : pending.args
                            )))
                        }

                        if let fr = frame.finishReason {
                            finishReason = fr
                        }

                        updateLiveTelemetry(now, usage: frame.usage)
                        if frame.textDelta != nil || frame.reasoningDelta != nil || frame.usage != nil {
                            continuation.yield(.telemetry(telemetry))
                        }

                        if frame.isDone {
                            break
                        }
                    }

                    let flushed = thinkSplitter.flush()
                    if !flushed.reasoning.isEmpty {
                        continuation.yield(.reasoningDelta(flushed.reasoning))
                    }
                    if !flushed.text.isEmpty {
                        continuation.yield(.textDelta(flushed.text))
                    }

                    // Emit any remaining tool calls accumulated across OpenAI stream deltas.
                    for idx in pendingTools.keys.sorted() where !emittedTools.contains(idx) {
                        if let pending = pendingTools[idx], !pending.name.isEmpty {
                            continuation.yield(.toolCallCompleted(LocalToolCall(
                                id: pending.id,
                                name: pending.name,
                                argumentsJSON: pending.args.isEmpty ? "{}" : pending.args
                            )))
                        }
                    }

                    updateLiveTelemetry(CFAbsoluteTimeGetCurrent(), usage: nil)
                    continuation.yield(.finished(finishReason: finishReason, telemetry: telemetry))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }

            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    /// Fetches live OpenRouter model catalog (`GET https://openrouter.ai/api/v1/models`), sorted newest-first.
    public func fetchOpenRouterModels(
        apiKey: String? = nil,
        modelsURL: URL = URL(string: "https://openrouter.ai/api/v1/models")!
    ) async throws -> [OpenRouterModel] {
        var req = URLRequest(url: modelsURL)
        req.httpMethod = "GET"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("https://maiachat.com", forHTTPHeaderField: "HTTP-Referer")
        req.setValue("MaiaChat macOS", forHTTPHeaderField: "X-Title")
        if let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty {
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw LocalDirectClientError.httpError(status: 0, message: "No HTTP response from OpenRouter.")
        }
        guard (200..<300).contains(http.statusCode) else {
            let msg = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw LocalDirectClientError.httpError(status: http.statusCode, message: msg.isEmpty ? "OpenRouter request failed" : msg)
        }
        return Self.parseOpenRouterModelsJSON(data)
    }

    /// Pure parser for `GET https://openrouter.ai/api/v1/models` payload, sorted newest (`created` desc) first.
    public static func parseOpenRouterModelsJSON(_ data: Data) -> [OpenRouterModel] {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let list = obj["data"] as? [[String: Any]] else {
            return []
        }
        let parsed: [OpenRouterModel] = list.compactMap { item in
            guard let id = item["id"] as? String, !id.isEmpty else { return nil }
            let name = (item["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? id
            let created = item["created"] as? Int
            let context = (item["context_length"] as? Int)
                ?? ((item["top_provider"] as? [String: Any])?["context_length"] as? Int)
            let pricing = item["pricing"] as? [String: Any]
            let promptPerToken = parsePrice(pricing?["prompt"])
            let completionPerToken = parsePrice(pricing?["completion"])
            return OpenRouterModel(
                id: id,
                name: name,
                created: created,
                contextLength: context,
                promptPricePerMillion: promptPerToken.map { $0 * 1_000_000.0 },
                completionPricePerMillion: completionPerToken.map { $0 * 1_000_000.0 }
            )
        }
        return parsed.sorted { lhs, rhs in
            let lc = lhs.created ?? 0
            let rc = rhs.created ?? 0
            if lc != rc { return lc > rc }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    private static func parsePrice(_ raw: Any?) -> Double? {
        if let s = raw as? String { return Double(s) }
        if let d = raw as? Double { return d }
        if let n = raw as? NSNumber { return n.doubleValue }
        return nil
    }

    // MARK: - Local Subscription CLI Transports (`.claudeCLI` & `.codexCLI`)

    private struct CLIStreamTracker: Sendable {
        let startTime: CFAbsoluteTime
        var firstTokenTime: CFAbsoluteTime?
        var charCount = 0
        var chunkCount = 0
        var hasReportedCompletionTokens = false
        var hasReportedTotalTokens = false
        var hasReportedDecodeTPS = false
        var sawPartialTextForTurn = false
        var sawPartialReasoningForTurn = false
        var sawAnyText = false
        var trailingNewlineCount = 0
        var needsTurnSeparator = false
        var sawError = false
        var streamedByItem: [String: String] = [:]
        var telemetry: LocalStreamTelemetry

        init(startTime: CFAbsoluteTime, modelID: String) {
            self.startTime = startTime
            self.telemetry = LocalStreamTelemetry(engineID: nil, modelID: modelID)
        }

        mutating func prepareTextToEmit(_ incoming: String) -> String {
            var output = incoming
            if needsTurnSeparator {
                needsTurnSeparator = false
                if sawAnyText {
                    let leadingNewlines = incoming.prefix(while: { $0 == "\n" }).count
                    let needed = max(0, 2 - (trailingNewlineCount + leadingNewlines))
                    if needed > 0 {
                        output = String(repeating: "\n", count: needed) + incoming
                    }
                }
            }
            var trailing = 0
            for ch in output.reversed() {
                if ch == "\n" {
                    trailing += 1
                } else {
                    break
                }
            }
            if trailing == output.count {
                trailingNewlineCount = min(2, trailingNewlineCount + trailing)
            } else {
                trailingNewlineCount = min(2, trailing)
            }
            sawAnyText = true
            return output
        }

        mutating func noteContent(chars: Int, now: CFAbsoluteTime) {
            if firstTokenTime == nil {
                firstTokenTime = now
                telemetry.ttftMs = max(1.0, (now - startTime) * 1000.0)
            }
            chunkCount += 1
            charCount += chars
        }

        mutating func updateTelemetry(now: CFAbsoluteTime, usage: ParsedSSEFrame.UsageUpdate?) -> LocalStreamTelemetry {
            telemetry.elapsedSeconds = max(0.001, now - startTime)
            if let usage {
                if let p = usage.promptTokens { telemetry.promptTokens = p }
                if let c = usage.completionTokens {
                    telemetry.completionTokens = c
                    hasReportedCompletionTokens = true
                }
                if let t = usage.totalTokens {
                    telemetry.totalTokens = t
                    hasReportedTotalTokens = true
                }
                if let cached = usage.cachedTokens { telemetry.cachedTokens = cached }
                if let cacheWrite = usage.cacheCreationTokens { telemetry.cacheCreationTokens = cacheWrite }
                if let cost = usage.costUSD { telemetry.costUSD = cost }
                if let ptps = usage.promptTPS { telemetry.promptTokensPerSecond = ptps }
                if let dtps = usage.decodeTPS {
                    telemetry.decodeTokensPerSecond = dtps
                    hasReportedDecodeTPS = true
                }
                if let ttft = usage.ttftMs, ttft > 0 { telemetry.ttftMs = ttft }
            }
            if !hasReportedCompletionTokens && charCount > 0 {
                telemetry.completionTokens = max(chunkCount, Int(Double(charCount) / 3.8))
            }
            if !hasReportedTotalTokens {
                telemetry.totalTokens = telemetry.promptTokens + telemetry.completionTokens
            }
            if !hasReportedDecodeTPS, let first = firstTokenTime, telemetry.completionTokens >= 2 {
                let elapsed = now - first
                if elapsed >= 0.05 {
                    telemetry.decodeTokensPerSecond = Double(telemetry.completionTokens) / elapsed
                }
            }
            return telemetry
        }
    }

    private func streamClaudeCLI(
        endpoint: LocalEndpointConfig,
        messages: [LocalChatMessage],
        tools: [LocalToolDefinition],
        systemPrompt: String?,
        workingDirectory: URL?,
        allowFullAccess: Bool
    ) -> AsyncThrowingStream<LocalStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let processBox = OSAllocatedUnfairLock<Process?>(initialState: nil)
            let worker = Task.detached(priority: .userInitiated) {
                do {
                    let invocation = try Self.buildClaudeCLIInvocation(
                        endpoint: endpoint,
                        messages: messages,
                        tools: tools,
                        systemPrompt: systemPrompt,
                        workingDirectory: workingDirectory,
                        allowFullAccess: allowFullAccess
                    )
                    let trackerBox = OSAllocatedUnfairLock<CLIStreamTracker>(
                        initialState: CLIStreamTracker(
                            startTime: CFAbsoluteTimeGetCurrent(),
                            modelID: endpoint.modelID.isEmpty ? "claude-code" : endpoint.modelID
                        )
                    )

                    let (exitCode, stderrText) = try Self.runStreamingCLIProcess(
                        invocation: invocation,
                        processBox: processBox
                    ) { line in
                        guard let chunk = LocalSSEParser.parseClaudeStreamJSONLine(line) else { return }
                        let now = CFAbsoluteTimeGetCurrent()
                        let eventsToYield: [LocalStreamEvent] = trackerBox.withLock { tracker in
                            var out: [LocalStreamEvent] = []
                            switch chunk {
                            case .textDelta(let delta):
                                let emitted = tracker.prepareTextToEmit(delta)
                                tracker.noteContent(chars: emitted.count, now: now)
                                tracker.sawPartialTextForTurn = true
                                out.append(.textDelta(emitted))
                                out.append(.telemetry(tracker.updateTelemetry(now: now, usage: nil)))

                            case .reasoningDelta(let delta):
                                tracker.noteContent(chars: delta.count, now: now)
                                tracker.sawPartialReasoningForTurn = true
                                out.append(.reasoningDelta(delta))
                                out.append(.telemetry(tracker.updateTelemetry(now: now, usage: nil)))

                            case .assembledAssistant(let text, let reasoning, let usage):
                                if !tracker.sawPartialReasoningForTurn, let reasoning, !reasoning.isEmpty {
                                    tracker.noteContent(chars: reasoning.count, now: now)
                                    out.append(.reasoningDelta(reasoning))
                                }
                                if !tracker.sawPartialTextForTurn, let text, !text.isEmpty {
                                    let emitted = tracker.prepareTextToEmit(text)
                                    tracker.noteContent(chars: emitted.count, now: now)
                                    out.append(.textDelta(emitted))
                                }
                                if tracker.sawAnyText {
                                    tracker.needsTurnSeparator = true
                                }
                                tracker.sawPartialTextForTurn = false
                                tracker.sawPartialReasoningForTurn = false
                                out.append(.telemetry(tracker.updateTelemetry(now: now, usage: usage)))

                            case .result(let text, let isError, let usage):
                                if isError {
                                    tracker.sawError = true
                                    out.append(.error(text ?? "Claude CLI returned an error."))
                                } else if !tracker.sawAnyText, let text, !text.isEmpty {
                                    tracker.noteContent(chars: text.count, now: now)
                                    tracker.sawAnyText = true
                                    out.append(.textDelta(text))
                                }
                                out.append(.telemetry(tracker.updateTelemetry(now: now, usage: usage)))

                            case .usage(let usage):
                                out.append(.telemetry(tracker.updateTelemetry(now: now, usage: usage)))

                            case .error(let msg):
                                tracker.sawError = true
                                out.append(.error(msg))
                            }
                            return out
                        }
                        for ev in eventsToYield {
                            continuation.yield(ev)
                        }
                    }

                    let (sawError, finalTelemetry) = trackerBox.withLock { tracker in
                        (tracker.sawError, tracker.updateTelemetry(now: CFAbsoluteTimeGetCurrent(), usage: nil))
                    }
                    if exitCode != 0 && !Task.isCancelled && !sawError {
                        let detail = stderrText.trimmingCharacters(in: .whitespacesAndNewlines)
                        throw LocalDirectClientError.cliProcessFailed(exitCode: exitCode, message: detail)
                    }
                    continuation.yield(.finished(finishReason: sawError ? "error" : "stop", telemetry: finalTelemetry))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }

            continuation.onTermination = { _ in
                worker.cancel()
                processBox.withLock { proc in
                    if let proc, proc.isRunning { proc.terminate() }
                }
            }
        }
    }

    private func streamCodexCLI(
        endpoint: LocalEndpointConfig,
        messages: [LocalChatMessage],
        tools: [LocalToolDefinition],
        systemPrompt: String?,
        workingDirectory: URL?,
        allowFullAccess: Bool
    ) -> AsyncThrowingStream<LocalStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let processBox = OSAllocatedUnfairLock<Process?>(initialState: nil)
            let worker = Task.detached(priority: .userInitiated) {
                do {
                    let invocation = try Self.buildCodexCLIInvocation(
                        endpoint: endpoint,
                        messages: messages,
                        tools: tools,
                        systemPrompt: systemPrompt,
                        workingDirectory: workingDirectory,
                        allowFullAccess: allowFullAccess
                    )
                    let trackerBox = OSAllocatedUnfairLock<CLIStreamTracker>(
                        initialState: CLIStreamTracker(
                            startTime: CFAbsoluteTimeGetCurrent(),
                            modelID: endpoint.modelID.isEmpty ? "codex-cli" : endpoint.modelID
                        )
                    )

                    let (exitCode, stderrText) = try Self.runStreamingCLIProcess(
                        invocation: invocation,
                        processBox: processBox
                    ) { line in
                        guard let chunk = LocalSSEParser.parseCodexJSONLLine(line) else { return }
                        let now = CFAbsoluteTimeGetCurrent()
                        let eventsToYield: [LocalStreamEvent] = trackerBox.withLock { tracker in
                            var out: [LocalStreamEvent] = []
                            switch chunk {
                            case .textDelta(let delta):
                                tracker.noteContent(chars: delta.count, now: now)
                                out.append(.textDelta(delta))
                                out.append(.telemetry(tracker.updateTelemetry(now: now, usage: nil)))

                            case .itemTextUpdate(let itemID, let fullText, let isFinal):
                                let previous = tracker.streamedByItem[itemID] ?? ""
                                let delta: String
                                if fullText == previous {
                                    delta = ""
                                } else if fullText.hasPrefix(previous) {
                                    delta = String(fullText.dropFirst(previous.count))
                                } else if isFinal && previous.isEmpty {
                                    delta = fullText
                                } else {
                                    delta = ""
                                }
                                tracker.streamedByItem[itemID] = fullText
                                if !delta.isEmpty {
                                    tracker.noteContent(chars: delta.count, now: now)
                                    out.append(.textDelta(delta))
                                    out.append(.telemetry(tracker.updateTelemetry(now: now, usage: nil)))
                                }

                            case .reasoning(let text):
                                tracker.noteContent(chars: text.count, now: now)
                                out.append(.reasoningDelta(text))
                                out.append(.telemetry(tracker.updateTelemetry(now: now, usage: nil)))

                            case .turnCompleted(let usage):
                                out.append(.telemetry(tracker.updateTelemetry(now: now, usage: usage)))

                            case .error(let msg):
                                tracker.sawError = true
                                out.append(.error(msg))
                            }
                            return out
                        }
                        for ev in eventsToYield {
                            continuation.yield(ev)
                        }
                    }

                    let (sawError, finalTelemetry) = trackerBox.withLock { tracker in
                        (tracker.sawError, tracker.updateTelemetry(now: CFAbsoluteTimeGetCurrent(), usage: nil))
                    }
                    if exitCode != 0 && !Task.isCancelled && !sawError {
                        let detail = stderrText.trimmingCharacters(in: .whitespacesAndNewlines)
                        throw LocalDirectClientError.cliProcessFailed(exitCode: exitCode, message: detail)
                    }
                    continuation.yield(.finished(finishReason: sawError ? "error" : "stop", telemetry: finalTelemetry))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }

            continuation.onTermination = { _ in
                worker.cancel()
                processBox.withLock { proc in
                    if let proc, proc.isRunning { proc.terminate() }
                }
            }
        }
    }

    public static func resolveGeminiAPICLIExecutable(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> String? {
        let candidates = [
            homeDirectory.appending(path: ".local/bin/gemini-api").path,
            "/opt/homebrew/bin/gemini-api",
            "/usr/local/bin/gemini-api",
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    /// Builds a clean `gemini-api generate` invocation using the user's official Gemini API key.
    public static func buildGeminiAPICLIInvocation(
        endpoint: LocalEndpointConfig,
        messages: [LocalChatMessage],
        systemPrompt: String? = nil,
        workingDirectory: URL? = nil,
        baseEnvironment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) throws -> CLIProcessInvocation {
        let executable: String
        if endpoint.baseURL.isFileURL {
            executable = endpoint.baseURL.path
        } else if let found = resolveGeminiAPICLIExecutable(homeDirectory: homeDirectory) {
            executable = found
        } else {
            throw LocalDirectClientError.cliNotInstalled("Google `gemini-api` CLI was not found in ~/.local/bin or PATH.")
        }

        var env = baseEnvironment
        let home = homeDirectory.path
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:\(home)/.local/bin:\(home)/.local/node/bin:" + (env["PATH"] ?? "/usr/bin:/bin")
        env["NO_COLOR"] = "1"

        let model = endpoint.modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedModel = model.isEmpty ? "gemini-4-neon" : model
        let rawEffort = ClaudeEffortLevel.normalized(endpoint.effort) ?? "high"
        let thinkingLevel = (rawEffort == "max" || rawEffort == "xhigh") ? "high" : rawEffort
        let genCfg: [String: Any] = [
            "generation_config": [
                "thinking_level": thinkingLevel,
                "temperature": 0.2,
                "max_output_tokens": 16384,
            ]
        ]
        let bodyData = try JSONSerialization.data(withJSONObject: genCfg)
        let bodyJSON = String(decoding: bodyData, as: UTF8.self)

        var args = [
            "generate",
            "-m", resolvedModel,
            "--stream=false",
            "--output-format", "json",
            "--stdin",
            "--body", bodyJSON,
        ]
        if let sys = systemPrompt?.trimmingCharacters(in: .whitespacesAndNewlines), !sys.isEmpty {
            args += ["--system", sys]
        }
        let prompt = formatConversationForCLI(messages: messages, systemPrompt: nil)
        return CLIProcessInvocation(
            executable: executable,
            arguments: args,
            environment: env,
            stdinPrompt: prompt,
            workingDirectory: workingDirectory
        )
    }

    private func streamGeminiAPICLI(
        endpoint: LocalEndpointConfig,
        messages: [LocalChatMessage],
        systemPrompt: String?,
        workingDirectory: URL?
    ) -> AsyncThrowingStream<LocalStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let processBox = OSAllocatedUnfairLock<Process?>(initialState: nil)
            let worker = Task.detached(priority: .userInitiated) {
                do {
                    let invocation = try Self.buildGeminiAPICLIInvocation(
                        endpoint: endpoint,
                        messages: messages,
                        systemPrompt: systemPrompt,
                        workingDirectory: workingDirectory
                    )
                    let startTime = CFAbsoluteTimeGetCurrent()
                    let collectedBox = OSAllocatedUnfairLock<[String]>(initialState: [])
                    let (exitCode, stderrText) = try Self.runStreamingCLIProcess(
                        invocation: invocation,
                        processBox: processBox
                    ) { line in
                        collectedBox.withLock { $0.append(line) }
                    }

                    let elapsed = max(0.001, CFAbsoluteTimeGetCurrent() - startTime)
                    let rawJSON = collectedBox.withLock { $0.joined(separator: "\n") }.trimmingCharacters(in: .whitespacesAndNewlines)
                    if exitCode != 0 && !Task.isCancelled {
                        let detail = stderrText.trimmingCharacters(in: .whitespacesAndNewlines)
                        let fallback = detail.isEmpty ? String(rawJSON.prefix(400)) : detail
                        throw LocalDirectClientError.cliProcessFailed(exitCode: exitCode, message: fallback)
                    }

                    var outputText = ""
                    var promptTokens = 0
                    var outputTokens = 0
                    var thoughtTokens = 0
                    var cachedTokens = 0
                    if let data = rawJSON.data(using: .utf8),
                       let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                        if let steps = root["steps"] as? [[String: Any]] {
                            for step in steps where (step["type"] as? String) == "model_output" {
                                if let contents = step["content"] as? [[String: Any]] {
                                    for part in contents where (part["type"] as? String) == "text" {
                                        if let txt = part["text"] as? String { outputText += txt }
                                    }
                                }
                            }
                        }
                        if let usage = root["usage"] as? [String: Any] {
                            promptTokens = (usage["total_input_tokens"] as? Int) ?? 0
                            outputTokens = (usage["total_output_tokens"] as? Int) ?? 0
                            thoughtTokens = (usage["total_thought_tokens"] as? Int) ?? 0
                            cachedTokens = (usage["total_cached_tokens"] as? Int) ?? 0
                        }
                    }

                    if !outputText.isEmpty {
                        continuation.yield(.textDelta(outputText))
                    }
                    let billableOut = outputTokens + thoughtTokens
                    let rates = StudioModelPricing.rates(forModelID: endpoint.modelID, label: endpoint.label) ?? StudioModelPricing.gemini4Neon
                    let costUSD = rates.costUSD(
                        promptTokens: max(0, promptTokens - cachedTokens),
                        outputTokens: billableOut,
                        cacheReadTokens: cachedTokens
                    )
                    let telemetry = LocalStreamTelemetry(
                        ttftMs: elapsed * 1000.0,
                        decodeTokensPerSecond: billableOut > 0 ? Double(billableOut) / elapsed : nil,
                        promptTokens: promptTokens,
                        completionTokens: billableOut,
                        totalTokens: promptTokens + billableOut,
                        cachedTokens: cachedTokens,
                        costUSD: costUSD,
                        elapsedSeconds: elapsed,
                        engineID: nil,
                        modelID: endpoint.modelID
                    )
                    continuation.yield(.telemetry(telemetry))
                    continuation.yield(.finished(finishReason: "stop", telemetry: telemetry))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                worker.cancel()
                processBox.withLock { proc in
                    if let proc, proc.isRunning { proc.terminate() }
                }
            }
        }
    }

    private static func runStreamingCLIProcess(
        invocation: CLIProcessInvocation,
        processBox: OSAllocatedUnfairLock<Process?>,
        onStdoutLine: @escaping @Sendable (String) -> Void
    ) throws -> (exitCode: Int32, stderr: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: invocation.executable)
        process.arguments = invocation.arguments
        process.environment = invocation.environment
        if let dir = invocation.workingDirectory {
            process.currentDirectoryURL = dir
        }

        let inPipe = Pipe()
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardInput = inPipe
        process.standardOutput = outPipe
        process.standardError = errPipe

        let stdoutBuffer = OSAllocatedUnfairLock<String>(initialState: "")
        let stderrBuffer = OSAllocatedUnfairLock<String>(initialState: "")
        let outGroup = DispatchGroup()
        let errGroup = DispatchGroup()
        let outFinished = OSAllocatedUnfairLock<Bool>(initialState: false)
        let errFinished = OSAllocatedUnfairLock<Bool>(initialState: false)
        let outQueue = DispatchQueue(label: "com.maiachat.cli-stdout")

        outGroup.enter()
        errGroup.enter()

        let finishOut: @Sendable () -> Void = {
            let shouldLeave = outFinished.withLock { done -> Bool in
                guard !done else { return false }
                done = true
                return true
            }
            if shouldLeave {
                outGroup.leave()
            }
        }

        let finishErr: @Sendable () -> Void = {
            let shouldLeave = errFinished.withLock { done -> Bool in
                guard !done else { return false }
                done = true
                return true
            }
            if shouldLeave {
                errGroup.leave()
            }
        }

        outPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                outQueue.async {
                    let trailing = stdoutBuffer.withLock { buf -> [String] in
                        let all = buf
                        buf = ""
                        guard !all.isEmpty else { return [] }
                        return all.components(separatedBy: "\n")
                    }
                    for line in trailing where !line.isEmpty {
                        onStdoutLine(line.hasSuffix("\r") ? String(line.dropLast()) : line)
                    }
                    finishOut()
                }
                return
            }
            let chunk = String(decoding: data, as: UTF8.self)
            outQueue.async {
                let lines = stdoutBuffer.withLock { buf -> [String] in
                    buf += chunk
                    let parts = buf.components(separatedBy: "\n")
                    guard parts.count > 1 else { return [] }
                    buf = parts.last ?? ""
                    return Array(parts.dropLast())
                }
                for line in lines {
                    onStdoutLine(line.hasSuffix("\r") ? String(line.dropLast()) : line)
                }
            }
        }

        errPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                finishErr()
                return
            }
            let chunk = String(decoding: data, as: UTF8.self)
            stderrBuffer.withLock { buf in
                if buf.count < 16_384 {
                    buf += chunk
                }
            }
        }

        processBox.withLock { $0 = process }
        defer {
            outPipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil
            finishOut()
            finishErr()
            processBox.withLock { $0 = nil }
        }

        try process.run()
        if !invocation.stdinPrompt.isEmpty {
            inPipe.fileHandleForWriting.write(Data(invocation.stdinPrompt.utf8))
        }
        try? inPipe.fileHandleForWriting.close()

        process.waitUntilExit()
        // Wait for kernel EOF on both pipes so every in-flight stdout/stderr line finishes before returning.
        _ = outGroup.wait(timeout: .now() + .seconds(5))
        _ = errGroup.wait(timeout: .now() + .seconds(2))
        outPipe.fileHandleForReading.readabilityHandler = nil
        errPipe.fileHandleForReading.readabilityHandler = nil
        outQueue.sync {
            let tailOut = outPipe.fileHandleForReading.readDataToEndOfFile()
            let tailText = tailOut.isEmpty ? "" : String(decoding: tailOut, as: UTF8.self)
            let remainingLines = stdoutBuffer.withLock { buf -> [String] in
                buf += tailText
                let all = buf
                buf = ""
                guard !all.isEmpty else { return [] }
                return all.components(separatedBy: "\n")
            }
            for line in remainingLines where !line.isEmpty {
                onStdoutLine(line.hasSuffix("\r") ? String(line.dropLast()) : line)
            }
        }

        let tailErr = errPipe.fileHandleForReading.readDataToEndOfFile()
        let errText = stderrBuffer.withLock { buf -> String in
            if !tailErr.isEmpty && buf.count < 16_384 {
                buf += String(decoding: tailErr, as: UTF8.self)
            }
            return buf
        }
        return (process.terminationStatus, errText)
    }

    /// Builds a clean `claude -p --output-format stream-json --verbose` invocation using the user's real Claude Code subscription
    /// (explicitly stripping `ANTHROPIC_BASE_URL`, `ANTHROPIC_AUTH_TOKEN`, and `ANTHROPIC_API_KEY`).
    public static func buildClaudeCLIInvocation(
        endpoint: LocalEndpointConfig,
        messages: [LocalChatMessage],
        tools: [LocalToolDefinition] = [],
        systemPrompt: String? = nil,
        workingDirectory: URL? = nil,
        allowFullAccess: Bool = false,
        baseEnvironment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) throws -> CLIProcessInvocation {
        let executable: String
        if endpoint.baseURL.isFileURL {
            executable = endpoint.baseURL.path
        } else if let found = LocalEngineController.resolveCLIExecutable(.claude, homeDirectory: homeDirectory) {
            executable = found
        } else {
            throw LocalDirectClientError.cliNotInstalled("Claude Code (`claude`) was not found in PATH.")
        }

        var env = baseEnvironment
        let home = homeDirectory.path
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:\(home)/.local/bin:\(home)/.local/node/bin:\(home)/.bun/bin:" + (env["PATH"] ?? "/usr/bin:/bin")
        env.removeValue(forKey: "ANTHROPIC_BASE_URL")
        env.removeValue(forKey: "ANTHROPIC_AUTH_TOKEN")
        env.removeValue(forKey: "ANTHROPIC_API_KEY")
        env.removeValue(forKey: "CLAUDE_CODE_USE_BEDROCK")
        env.removeValue(forKey: "CLAUDE_CODE_USE_VERTEX")
        env["NO_COLOR"] = "1"

        var args = [
            "-p",
            "--output-format", "stream-json",
            "--verbose",
            "--include-partial-messages",
            "--no-session-persistence",
            "--disable-slash-commands",
            "--strict-mcp-config",
            "--settings", #"{"disableAllHooks":true}"#,
        ]
        let model = endpoint.modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        if !model.isEmpty && model != "default" && model != "claude-code-subscription" {
            args += ["--model", model]
        }
        if let effort = ClaudeEffortLevel.normalized(endpoint.effort) {
            args += ["--effort", effort]
        }
        if let sys = systemPrompt?.trimmingCharacters(in: .whitespacesAndNewlines), !sys.isEmpty {
            args += ["--system-prompt", sys]
        }

        if tools.isEmpty {
            args += ["--tools", ""]
        } else if tools.allSatisfy({ !LocalAgentLoopRunner.isMutatingTool($0.name) }) {
            args += ["--tools", "Read,Glob,Grep", "--max-turns", "5"]
        } else if allowFullAccess {
            args.append("--dangerously-skip-permissions")
        } else {
            args += ["--permission-mode", "acceptEdits", "--permission-prompts", "none"]
        }

        let prompt = formatConversationForCLI(messages: messages, systemPrompt: nil)
        return CLIProcessInvocation(
            executable: executable,
            arguments: args,
            environment: env,
            stdinPrompt: prompt,
            workingDirectory: workingDirectory
        )
    }

    /// Builds a clean `codex exec --json` invocation using the user's real OpenAI Codex subscription.
    public static func buildCodexCLIInvocation(
        endpoint: LocalEndpointConfig,
        messages: [LocalChatMessage],
        tools: [LocalToolDefinition] = [],
        systemPrompt: String? = nil,
        workingDirectory: URL? = nil,
        allowFullAccess: Bool = false,
        baseEnvironment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) throws -> CLIProcessInvocation {
        let executable: String
        if endpoint.baseURL.isFileURL {
            executable = endpoint.baseURL.path
        } else if let found = LocalEngineController.resolveCLIExecutable(.codex, homeDirectory: homeDirectory) {
            executable = found
        } else {
            throw LocalDirectClientError.cliNotInstalled("Codex CLI (`codex`) was not found in PATH.")
        }

        var env = baseEnvironment
        let home = homeDirectory.path
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:\(home)/.local/bin:\(home)/.local/node/bin:\(home)/.bun/bin:" + (env["PATH"] ?? "/usr/bin:/bin")
        env.removeValue(forKey: "OPENAI_BASE_URL")
        env.removeValue(forKey: "OPENAI_API_KEY")
        env["NO_COLOR"] = "1"

        var args = ["exec", "--json", "--skip-git-repo-check", "--ephemeral"]
        let model = endpoint.modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        if !model.isEmpty && model != "default" && model != "codex-subscription" {
            args += ["-m", model]
        }
        if let dir = workingDirectory {
            args += ["-C", dir.path]
        }
        if tools.isEmpty || tools.allSatisfy({ !LocalAgentLoopRunner.isMutatingTool($0.name) }) {
            args += ["--sandbox", "read-only"]
        } else if allowFullAccess {
            args += ["--sandbox", "workspace-write", "-c", "approval_policy=\"never\""]
        } else {
            args += ["--sandbox", "workspace-write"]
        }
        args.append("-")

        let prompt = formatConversationForCLI(messages: messages, systemPrompt: systemPrompt)
        return CLIProcessInvocation(
            executable: executable,
            arguments: args,
            environment: env,
            stdinPrompt: prompt,
            workingDirectory: workingDirectory
        )
    }

    private static func formatConversationForCLI(messages: [LocalChatMessage], systemPrompt: String?) -> String {
        var sections: [String] = []
        if let sys = systemPrompt?.trimmingCharacters(in: .whitespacesAndNewlines), !sys.isEmpty {
            sections.append("System instructions:\n\(sys)")
        }
        if messages.count == 1, let only = messages.first, only.role == .user {
            sections.append(only.content)
        } else {
            let formatted = messages.map { msg -> String in
                switch msg.role {
                case .system: return "System:\n\(msg.content)"
                case .user: return "User:\n\(msg.content)"
                case .assistant: return "Assistant:\n\(msg.content)"
                case .tool: return "Tool (\(msg.toolName ?? "tool")):\n\(msg.content)"
                }
            }.joined(separator: "\n\n")
            if !formatted.isEmpty {
                sections.append(formatted)
            }
        }
        return sections.joined(separator: "\n\n")
    }

    // MARK: - Request Builders (Unit-Testable)

    public static func buildURLRequest(
        endpoint: LocalEndpointConfig,
        messages: [LocalChatMessage],
        tools: [LocalToolDefinition] = [],
        temperature: Double? = nil,
        maxTokens: Int? = nil,
        systemPrompt: String? = nil,
        thinkingEffort: LocalThinkingEffort? = nil,
        priceLimit: CloudPriceLimit? = nil,
        reasoningEffortOverride: String? = nil
    ) throws -> URLRequest {
        switch endpoint.dialect {
        case .anthropic:
            return try buildAnthropicRequest(
                endpoint: endpoint,
                messages: messages,
                tools: tools,
                temperature: temperature,
                maxTokens: maxTokens,
                systemPrompt: systemPrompt
            )
        case .openAI, .ollama:
            return try buildOpenAIRequest(
                endpoint: endpoint,
                messages: messages,
                tools: tools,
                temperature: temperature,
                maxTokens: maxTokens,
                systemPrompt: systemPrompt,
                thinkingEffort: thinkingEffort,
                priceLimit: priceLimit,
                reasoningEffortOverride: reasoningEffortOverride
            )
        case .maiaCloudChat:
            if endpoint.usesMaiaExternalAPIKey {
                return try buildMaiaCloudExternalAPIRequest(
                    endpoint: endpoint,
                    messages: messages,
                    tools: tools,
                    temperature: temperature,
                    maxTokens: maxTokens,
                    systemPrompt: systemPrompt
                )
            }
            return try buildMaiaCloudUIChatRequest(
                endpoint: endpoint,
                messages: messages,
                temperature: temperature,
                maxTokens: maxTokens,
                systemPrompt: systemPrompt
            )
        case .claudeCLI, .codexCLI, .geminiAPICLI:
            throw LocalDirectClientError.invalidEndpoint("CLI dialect \(endpoint.dialect.rawValue) executes via local subprocess, not HTTP URLRequest.")
        }
    }

    private static func buildMaiaCloudExternalAPIRequest(
        endpoint: LocalEndpointConfig,
        messages: [LocalChatMessage],
        tools: [LocalToolDefinition],
        temperature: Double?,
        maxTokens: Int?,
        systemPrompt: String?
    ) throws -> URLRequest {
        let baseStr = endpoint.baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let urlStr: String
        if baseStr.hasSuffix("/api/v1") {
            urlStr = "\(baseStr)/chat/completions"
        } else if baseStr.hasSuffix("/api") {
            urlStr = "\(baseStr)/v1/chat/completions"
        } else {
            urlStr = "\(baseStr)/api/v1/chat/completions"
        }
        guard let url = URL(string: urlStr) else {
            throw LocalDirectClientError.invalidEndpoint("Invalid MaiaChat API endpoint URL: \(urlStr)")
        }

        // Reuse OpenAI request schema (full tool-calling + stream_options) over MaiaChat /api/v1/chat/completions.
        let trimmedAuth = endpoint.apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let isBearerToken = trimmedAuth.hasPrefix("maia_sk_") || trimmedAuth.hasPrefix("mc_live_")
        let openAIEndpoint = LocalEndpointConfig(
            engineID: nil,
            baseURL: url.deletingLastPathComponent(),
            dialect: .openAI,
            apiKey: isBearerToken ? trimmedAuth : nil,
            modelID: endpoint.modelID,
            label: endpoint.label
        )
        var req = try buildOpenAIRequest(
            endpoint: openAIEndpoint,
            messages: messages,
            tools: tools,
            temperature: temperature,
            maxTokens: maxTokens,
            systemPrompt: systemPrompt
        )
        req.url = url
        req.setValue(nil, forHTTPHeaderField: "x-api-key")
        if !isBearerToken, !trimmedAuth.isEmpty {
            if trimmedAuth.contains("=") {
                req.setValue(trimmedAuth, forHTTPHeaderField: "Cookie")
                req.setValue(APIClient.originHeader(for: endpoint.baseURL), forHTTPHeaderField: "Origin")
            } else {
                req.setValue("Bearer \(trimmedAuth)", forHTTPHeaderField: "Authorization")
            }
        }
        return req
    }

    private static func buildMaiaCloudUIChatRequest(
        endpoint: LocalEndpointConfig,
        messages: [LocalChatMessage],
        temperature: Double?,
        maxTokens: Int?,
        systemPrompt: String?
    ) throws -> URLRequest {
        let baseStr = endpoint.baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let urlStr = baseStr.hasSuffix("/api") ? "\(baseStr)/chat" : "\(baseStr)/api/chat"
        guard let url = URL(string: urlStr) else {
            throw LocalDirectClientError.invalidEndpoint("Invalid MaiaChat UI chat URL: \(urlStr)")
        }

        var uiMessages: [[String: Any]] = []
        var pendingSystem = systemPrompt?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        for msg in messages {
            switch msg.role {
            case .system:
                if !msg.content.isEmpty {
                    pendingSystem = pendingSystem.isEmpty ? msg.content : "\(pendingSystem)\n\n\(msg.content)"
                }
            case .user:
                var text = msg.content
                if !pendingSystem.isEmpty {
                    text = "\(pendingSystem)\n\n---\n\n\(text)"
                    pendingSystem = ""
                }
                uiMessages.append([
                    "id": msg.id,
                    "role": "user",
                    "parts": [["type": "text", "text": text]],
                ])
            case .assistant:
                if !msg.content.isEmpty {
                    uiMessages.append([
                        "id": msg.id,
                        "role": "assistant",
                        "parts": [["type": "text", "text": msg.content]],
                    ])
                }
            case .tool:
                let toolSummary = "[Tool \(msg.toolName ?? "tool") output]\n\(msg.content)"
                uiMessages.append([
                    "id": msg.id,
                    "role": "user",
                    "parts": [["type": "text", "text": toolSummary]],
                ])
            }
        }
        if uiMessages.isEmpty {
            uiMessages.append([
                "id": UUID().uuidString,
                "role": "user",
                "parts": [["type": "text", "text": pendingSystem.isEmpty ? "Hello" : pendingSystem]],
            ])
        }

        var body: [String: Any] = [
            "messages": uiMessages,
            "model": endpoint.modelID,
            "chatRequestId": UUID().uuidString,
            "chatMode": "chat",
            "interactionMode": "chat",
            "continuationPolicy": "foreground",
            "toolsEnabled": false,
            "skillsEnabled": false,
            "memoryEnabled": false,
        ]
        if let temperature { body["temperature"] = temperature }
        if let maxTokens { body["maxTokens"] = maxTokens }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        req.setValue(APIClient.originHeader(for: endpoint.baseURL), forHTTPHeaderField: "Origin")
        if let key = endpoint.apiKey?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty {
            if key.contains("=") {
                req.setValue(key, forHTTPHeaderField: "Cookie")
            } else {
                req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            }
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        return req
    }

    /// Maps MaiaChat's UI thinking effort to the wire `reasoning_effort` string supported by a local model.
    /// Agnes 3.1 Pro's Jinja chat template strictly accepts `low`, `medium`, or `xhigh` (rejecting `high`/`max`).
    public static func normalizedLocalReasoningEffort(
        _ effort: LocalThinkingEffort,
        forModelID modelID: String
    ) -> String? {
        switch effort {
        case .auto, .off:
            return nil
        case .low, .medium, .high, .max:
            let lower = modelID.lowercased()
            if lower.contains("agnes") {
                switch effort {
                case .low: return "low"
                case .medium: return "medium"
                case .high, .max: return "xhigh"
                case .auto, .off: return nil
                }
            }
            return effort.rawValue
        }
    }

    /// Parses a local server's HTTP 400 message advertising supported `reasoning_effort` levels
    /// (e.g. `supported levels: low, medium, xhigh`) and selects the closest valid fallback.
    public static func supportedReasoningEffortFallback(
        fromErrorMessage message: String,
        requested: String
    ) -> String? {
        let lower = message.lowercased()
        guard lower.contains("reasoning_effort"),
              let range = lower.range(of: "supported levels:") ?? lower.range(of: "supported types are") else {
            return nil
        }
        let tail = String(lower[range.upperBound...])
        let stopIndex = tail.firstIndex(where: { $0 == "\"" || $0 == "}" || $0 == "\n" || $0 == "." }) ?? tail.endIndex
        let rawList = String(tail[..<stopIndex])
        let allowed = rawList
            .replacingOccurrences(of: " and ", with: ",")
            .split(separator: ",")
            .map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: "(default)", with: "")
                    .trimmingCharacters(in: CharacterSet(charactersIn: " '\"`()"))
            }
            .filter { !$0.isEmpty }
        guard !allowed.isEmpty else { return nil }

        let req = requested.lowercased()
        let preferenceOrder: [String]
        switch req {
        case "max", "xhigh":
            preferenceOrder = ["xhigh", "max", "high", "medium", "low"]
        case "high":
            preferenceOrder = ["xhigh", "high", "max", "medium", "low"]
        case "medium":
            preferenceOrder = ["medium", "low", "high", "xhigh"]
        case "low":
            preferenceOrder = ["low", "medium", "high", "xhigh"]
        default:
            preferenceOrder = ["medium", "low", "high", "xhigh"]
        }
        for candidate in preferenceOrder where allowed.contains(candidate) {
            return candidate
        }
        return allowed.first
    }

    private static func buildOpenAIRequest(
        endpoint: LocalEndpointConfig,
        messages: [LocalChatMessage],
        tools: [LocalToolDefinition],
        temperature: Double?,
        maxTokens: Int?,
        systemPrompt: String?,
        thinkingEffort: LocalThinkingEffort? = nil,
        priceLimit: CloudPriceLimit? = nil,
        reasoningEffortOverride: String? = nil
    ) throws -> URLRequest {
        let baseStr = endpoint.baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let urlStr = baseStr.hasSuffix("/v1") ? "\(baseStr)/chat/completions" : "\(baseStr)/v1/chat/completions"
        guard let url = URL(string: urlStr) else {
            throw LocalDirectClientError.invalidEndpoint("Invalid OpenAI endpoint URL: \(urlStr)")
        }

        var wireMessages: [[String: Any]] = []
        if let systemPrompt, !systemPrompt.isEmpty {
            wireMessages.append(["role": "system", "content": systemPrompt])
        }
        for msg in messages {
            switch msg.role {
            case .system, .user:
                wireMessages.append(["role": msg.role.rawValue, "content": msg.content])
            case .assistant:
                var obj: [String: Any] = ["role": "assistant"]
                obj["content"] = msg.content
                if let calls = msg.toolCalls, !calls.isEmpty {
                    obj["tool_calls"] = calls.map { call in
                        [
                            "id": call.id,
                            "type": "function",
                            "function": [
                                "name": call.name,
                                "arguments": call.argumentsJSON,
                            ],
                        ] as [String: Any]
                    }
                }
                wireMessages.append(obj)
            case .tool:
                var obj: [String: Any] = ["role": "tool", "content": msg.content]
                if let id = msg.toolCallID { obj["tool_call_id"] = id }
                if let name = msg.toolName { obj["name"] = name }
                wireMessages.append(obj)
            }
        }

        var body: [String: Any] = [
            "model": endpoint.modelID,
            "messages": wireMessages,
            "stream": true,
            "stream_options": ["include_usage": true],
        ]
        if let priceLimit {
            guard endpoint.isOpenRouter else { throw LocalAPIError.forbidden }
            body["provider"] = [
                "max_price": ["prompt": priceLimit.prompt, "completion": priceLimit.completion, "request": 0, "image": 0],
                "require_parameters": true, "allow_fallbacks": false,
            ] as [String: Any]
        }
        if let temperature { body["temperature"] = temperature }
        // Omit `max_tokens` when nil so local engines (oMLX, LM Studio, Ollama, Splash, DankAttn)
        // unlock the model's full available output context instead of artificially clipping tool calls.
        if let maxTokens {
            body["max_tokens"] = maxTokens
        }
        let resolvedThinking = thinkingEffort ?? endpoint.thinkingEffort ?? .auto
        if endpoint.isOpenRouter,
           let effortRaw = ClaudeEffortLevel.normalized(endpoint.effort) {
            body["reasoning"] = ["effort": effortRaw]
        } else if resolvedThinking != .auto && (endpoint.isLocalEndpoint || endpoint.dialect == .ollama) {
            let isOllama = endpoint.engineID == .ollama || endpoint.dialect == .ollama
            switch resolvedThinking {
            case .auto:
                break
            case .off:
                body["chat_template_kwargs"] = ["enable_thinking": false]
                if isOllama { body["think"] = false }
            case .low, .medium, .high, .max:
                if let wireEffort = reasoningEffortOverride
                    ?? Self.normalizedLocalReasoningEffort(resolvedThinking, forModelID: endpoint.modelID) {
                    body["reasoning_effort"] = wireEffort
                }
                body["chat_template_kwargs"] = ["enable_thinking": true]
                if isOllama { body["think"] = true }
            }
        }
        if !tools.isEmpty {
            body["tools"] = tools.map { tool -> [String: Any] in
                let paramsObj = (try? JSONSerialization.jsonObject(with: Data(tool.parametersJSON.utf8))) as? [String: Any]
                    ?? ["type": "object", "properties": [:]]
                return [
                    "type": "function",
                    "function": [
                        "name": tool.name,
                        "description": tool.description,
                        "parameters": paramsObj,
                    ],
                ]
            }
        }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        if let key = endpoint.apiKey, !key.isEmpty {
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            if !endpoint.isOpenRouter {
                req.setValue(key, forHTTPHeaderField: "x-api-key")
            }
        }
        if endpoint.isOpenRouter {
            req.setValue("https://maiachat.com", forHTTPHeaderField: "HTTP-Referer")
            req.setValue("MaiaChat macOS", forHTTPHeaderField: "X-Title")
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        return req
    }

    private static func buildAnthropicRequest(
        endpoint: LocalEndpointConfig,
        messages: [LocalChatMessage],
        tools: [LocalToolDefinition],
        temperature: Double?,
        maxTokens: Int?,
        systemPrompt: String?
    ) throws -> URLRequest {
        let baseStr = endpoint.baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let urlStr = baseStr.hasSuffix("/v1") ? "\(baseStr)/messages" : "\(baseStr)/v1/messages"
        guard let url = URL(string: urlStr) else {
            throw LocalDirectClientError.invalidEndpoint("Invalid Anthropic endpoint URL: \(urlStr)")
        }

        var combinedSystemParts: [String] = []
        if let systemPrompt, !systemPrompt.isEmpty { combinedSystemParts.append(systemPrompt) }

        var wireMessages: [[String: Any]] = []
        for msg in messages {
            switch msg.role {
            case .system:
                if !msg.content.isEmpty { combinedSystemParts.append(msg.content) }
            case .user:
                wireMessages.append(["role": "user", "content": msg.content])
            case .assistant:
                if let calls = msg.toolCalls, !calls.isEmpty {
                    var blocks: [[String: Any]] = []
                    if !msg.content.isEmpty {
                        blocks.append(["type": "text", "text": msg.content])
                    }
                    for call in calls {
                        let inputObj = call.decodedArguments()
                        blocks.append([
                            "type": "tool_use",
                            "id": call.id,
                            "name": call.name,
                            "input": inputObj,
                        ])
                    }
                    wireMessages.append(["role": "assistant", "content": blocks])
                } else {
                    wireMessages.append(["role": "assistant", "content": msg.content])
                }
            case .tool:
                let block: [String: Any] = [
                    "type": "tool_result",
                    "tool_use_id": msg.toolCallID ?? "tool_call",
                    "content": msg.content,
                ]
                wireMessages.append(["role": "user", "content": [block]])
            }
        }

        var body: [String: Any] = [
            "model": endpoint.modelID,
            "max_tokens": maxTokens ?? 65_536,
            "stream": true,
            "messages": wireMessages,
        ]
        if !combinedSystemParts.isEmpty {
            body["system"] = combinedSystemParts.joined(separator: "\n\n")
        }
        if let temperature { body["temperature"] = temperature }
        if !tools.isEmpty {
            body["tools"] = tools.map { tool -> [String: Any] in
                let schema = (try? JSONSerialization.jsonObject(with: Data(tool.parametersJSON.utf8))) as? [String: Any]
                    ?? ["type": "object", "properties": [:]]
                return [
                    "name": tool.name,
                    "description": tool.description,
                    "input_schema": schema,
                ]
            }
        }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        let key = (endpoint.apiKey?.isEmpty == false) ? endpoint.apiKey! : "maia-local"
        req.setValue(key, forHTTPHeaderField: "x-api-key")
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        return req
    }
}

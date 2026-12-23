import Foundation

/// GET /api/models. Supports API-key models (OpenRouter, Ollama Cloud, OpenAI, Anthropic, Google, xAI, …),
/// Subscription models (Codex, Copilot, Claude Code, Grok, Kimi, Qwen, …), and paired/local models.
public struct ModelCatalog: Decodable, Sendable {
    public struct RouteEntry: Decodable, Hashable, Sendable {
        public let modelId: String
        public let provider: String?
        public let routeKind: String?
        public let runtime: String?
        public let costBasis: String?

        public init(modelId: String, provider: String? = nil, routeKind: String? = nil, runtime: String? = nil, costBasis: String? = nil) {
            self.modelId = modelId
            self.provider = provider
            self.routeKind = routeKind
            self.runtime = runtime
            self.costBasis = costBasis
        }
    }

    public enum Category: String, CaseIterable, Identifiable, Sendable {
        case all = "All"
        case subscription = "Subscriptions"
        case openrouter = "OpenRouter"
        case ollamaCloud = "Ollama Cloud"
        case api = "API Keys"
        case local = "Local"

        public var id: String { rawValue }
    }

    public struct ProviderSection: Identifiable, Hashable, Sendable {
        public let id: String
        public let title: String
        public let models: [Model]

        public init(id: String, title: String, models: [Model]) {
            self.id = id
            self.title = title
            self.models = models
        }
    }

    public struct Model: Decodable, Hashable, Identifiable, Sendable {
        public let id: String
        public let name: String?
        public let provider: String?
        public let needsKey: Bool?
        public let deprecated: Bool?

        public init(id: String, name: String?, provider: String? = nil, needsKey: Bool? = nil, deprecated: Bool? = nil) {
            self.id = id
            self.name = name
            self.provider = provider
            self.needsKey = needsKey
            self.deprecated = deprecated
        }

        public var displayName: String { name.flatMap { $0.isEmpty ? nil : $0 } ?? id }

        public var isUsable: Bool { needsKey != true && deprecated != true }

        public var providerKey: String { (provider ?? "").lowercased() }

        public var isSubscription: Bool {
            let lower = id.lowercased()
            return lower.contains("-subscription") || lower == "github-copilot" || lower == "opencode-runtime"
                || lower.hasPrefix("codex-subscription") || lower.hasPrefix("copilot-")
        }

        public var isLocal: Bool {
            if isSubscription { return false }
            let key = providerKey
            if Self.localProviderKeys.contains(key) { return true }
            let lower = id.lowercased()
            return Self.localIDPrefixes.contains(where: { lower.hasPrefix($0) })
        }

        private static let localProviderKeys: Set<String> = [
            "ollama", "lmstudio", "omlx", "mlx-serve", "splash", "dankattn", "sushi", "strata",
            "qwegn", "tensorfold", "unsloth", "unsloth-studio", "rapid-mlx", "mlx-lm",
            "magnitude", "llama-cpp", "llama.cpp",
        ]

        private static let localIDPrefixes: [String] = [
            "ollama/", "lmstudio/", "lmstudio-link/", "paired-local-runtime/",
            "omlx/", "mlx-serve/", "splash/", "dankattn/", "sushi/", "strata/", "qwegn/",
            "tensorfold/", "unsloth/", "rapid-mlx/", "mlx-lm/", "magnitude/", "llama-cpp/",
        ]

        public var providerDisplayName: String {
            if isSubscription { return "Subscription" }
            switch providerKey {
            case "openrouter": return "OpenRouter"
            case "ollama-cloud": return "Ollama Cloud"
            case "openai": return "OpenAI"
            case "anthropic": return "Anthropic"
            case "google": return "Google Gemini"
            case "xai": return "xAI Grok"
            case "minimax": return "MiniMax"
            case "perplexity": return "Perplexity"
            case "ollama": return "Ollama (Local)"
            case "lmstudio": return id.lowercased().hasPrefix("lmstudio-link/") || id.lowercased().hasPrefix("paired-local-runtime/")
                ? "Paired Local" : "LM Studio (Local)"
            case "omlx": return "oMLX (Local)"
            case "mlx-serve": return "MLX-Serve (Local)"
            case "splash": return "Splash (Local)"
            case "dankattn": return "DankAttn (Local)"
            case "sushi": return "Sushi (Local)"
            case "strata": return "Strata (Local)"
            case "qwegn": return "Qwegn (Local)"
            case "tensorfold": return "TensorFold (Local)"
            case "unsloth", "unsloth-studio": return "Unsloth Studio (Local)"
            case "rapid-mlx", "mlx-lm": return "Rapid-MLX (Local)"
            case "magnitude": return "Magnitude (Local)"
            case "llama-cpp", "llama.cpp": return "llama.cpp (Local)"
            default:
                let key = providerKey
                return key.isEmpty ? "Other" : key.prefix(1).uppercased() + key.dropFirst()
            }
        }
    }

    public let models: [Model]
    public let recommendedModelId: String?
    public let configuredProviders: [String]?
    public let routeManifest: [RouteEntry]?

    public init(
        models: [Model] = [],
        recommendedModelId: String? = nil,
        configuredProviders: [String]? = nil,
        routeManifest: [RouteEntry]? = nil
    ) {
        self.models = models
        self.recommendedModelId = recommendedModelId
        self.configuredProviders = configuredProviders
        self.routeManifest = routeManifest
    }

    public var usable: [Model] { models.filter(\.isUsable) }
    public var defaultModel: Model? { usable.first { $0.id == recommendedModelId } ?? usable.first }

    public func route(for modelId: String) -> RouteEntry? {
        routeManifest?.first { $0.modelId == modelId }
    }

    public func isSubscriptionModel(_ model: Model) -> Bool {
        if let kind = route(for: model.id)?.routeKind {
            return kind.contains("subscription")
        }
        return model.isSubscription
    }

    public func isLocalModel(_ model: Model) -> Bool {
        if let kind = route(for: model.id)?.routeKind {
            return kind == "local-ollama" || kind == "local-lmstudio"
                || kind == "lmstudio-link" || kind == "paired-local-runtime"
        }
        return model.isLocal
    }

    public func providerTitle(for model: Model) -> String {
        if isSubscriptionModel(model) { return "Subscriptions" }
        return model.providerDisplayName
    }

    public func matches(category: Category, model: Model) -> Bool {
        switch category {
        case .all: return true
        case .subscription: return isSubscriptionModel(model)
        case .openrouter: return model.providerKey == "openrouter"
        case .ollamaCloud: return model.providerKey == "ollama-cloud"
        case .api: return !isSubscriptionModel(model) && !isLocalModel(model)
            && model.providerKey != "openrouter" && model.providerKey != "ollama-cloud"
        case .local: return isLocalModel(model)
        }
    }

    /// Normal: the recommended model and the last few used. Advanced: every usable model.
    public func picker(advanced: Bool, recent: [String]) -> [Model] {
        if advanced { return usable }
        let recentModels = recent.compactMap { id in usable.first { $0.id == id } }
        var seen = Set<String>()
        let unique = ([defaultModel].compactMap { $0 } + recentModels).filter { seen.insert($0.id).inserted }
        return Array(unique.prefix(5))
    }

    /// Grouped and searchable view of usable models for the popover picker.
    public func sections(
        query: String = "",
        category: Category = .all,
        recent: [String] = [],
        includeLocked: Bool = false
    ) -> [ProviderSection] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let pool = (includeLocked ? models.filter { $0.deprecated != true } : usable).filter { model in
            guard matches(category: category, model: model) else { return false }
            guard !trimmed.isEmpty else { return true }
            return model.displayName.lowercased().contains(trimmed)
                || model.id.lowercased().contains(trimmed)
                || providerTitle(for: model).lowercased().contains(trimmed)
                || model.providerKey.contains(trimmed)
        }

        var result: [ProviderSection] = []

        // Put Recommended + Recent on top when not searching and viewing All.
        if trimmed.isEmpty && category == .all && !includeLocked {
            var seen = Set<String>()
            let top = ([defaultModel].compactMap { $0 } + recent.compactMap { id in pool.first { $0.id == id } })
                .filter { seen.insert($0.id).inserted }
            if !top.isEmpty {
                result.append(ProviderSection(id: "_recommended", title: "Recommended & Recent", models: Array(top.prefix(6))))
            }
        }

        // Preferred ordering so Subscriptions, OpenRouter, Ollama Cloud and direct API providers stand out.
        let priority = [
            "Subscriptions", "OpenRouter", "Ollama Cloud",
            "OpenAI", "Anthropic", "Google Gemini", "xAI Grok", "MiniMax", "Perplexity",
            "Paired Local", "LM Studio (Local)", "Ollama (Local)",
        ]
        var buckets: [String: [Model]] = [:]
        for model in pool {
            let group = providerTitle(for: model)
            buckets[group, default: []].append(model)
        }
        let sortedKeys = buckets.keys.sorted { lhs, rhs in
            let li = priority.firstIndex(of: lhs) ?? Int.max
            let ri = priority.firstIndex(of: rhs) ?? Int.max
            if li != ri { return li < ri }
            return lhs.localizedCaseInsensitiveCompare(rhs) == .orderedAscending
        }
        for key in sortedKeys {
            if let list = buckets[key], !list.isEmpty {
                result.append(ProviderSection(id: key, title: key, models: list))
            }
        }
        return result
    }
}

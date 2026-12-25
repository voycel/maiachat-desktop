import Foundation

/// Summary of a user's MaiaChat Cloud Credit wallet returned by `GET /api/billing/wallet`.
public struct CloudWalletSummary: Codable, Hashable, Sendable {
    public let userId: String?
    public let planTier: String
    public let planStatus: String
    public let balanceCredits: Double
    public let monthlyIncludedCredits: Double
    public let topupCredits: Double
    public let balanceUsd: Double
    public let hasPurchasedCredits: Bool
    public let acceptedUncensoredTermsAt: String?
    public let uncensoredPaidEligible: Bool
    public let uncensoredUnlocked: Bool

    public init(
        userId: String? = nil,
        planTier: String = "free",
        planStatus: String = "inactive",
        balanceCredits: Double = 0,
        monthlyIncludedCredits: Double = 0,
        topupCredits: Double = 0,
        balanceUsd: Double = 0,
        hasPurchasedCredits: Bool = false,
        acceptedUncensoredTermsAt: String? = nil,
        uncensoredPaidEligible: Bool = false,
        uncensoredUnlocked: Bool = false
    ) {
        self.userId = userId
        self.planTier = planTier
        self.planStatus = planStatus
        self.balanceCredits = balanceCredits
        self.monthlyIncludedCredits = monthlyIncludedCredits
        self.topupCredits = topupCredits
        self.balanceUsd = balanceUsd
        self.hasPurchasedCredits = hasPurchasedCredits
        self.acceptedUncensoredTermsAt = acceptedUncensoredTermsAt
        self.uncensoredPaidEligible = uncensoredPaidEligible
        self.uncensoredUnlocked = uncensoredUnlocked
    }

    public var planDisplayName: String {
        switch planTier.lowercased() {
        case "pro": return "Pro"
        case "team": return "Team"
        case "founder": return "Founder"
        default: return "Local"
        }
    }

    /// Compact tabular display such as `"10,000 cr · $10.00"`.
    public var formattedBalance: String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        let cr = formatter.string(from: NSNumber(value: Int(balanceCredits.rounded()))) ?? "\(Int(balanceCredits.rounded()))"
        return String(format: "%@ cr · $%.2f", cr, balanceUsd)
    }

    /// Builds the browser top-up URL (defaults to `https://maiachat.com/pricing?topup=10`).
    public static func topUpURL(baseURL: URL, amountUSD: Int = 10) -> URL {
        let clamped = [10, 25, 50].contains(amountUSD) ? amountUSD : 10
        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        components?.path = "/pricing"
        components?.queryItems = [URLQueryItem(name: "topup", value: "\(clamped)")]
        return components?.url ?? URL(string: "https://maiachat.com/pricing?topup=\(clamped)")!
    }
}

public struct CloudWalletEnvelope: Decodable, Sendable {
    public let success: Bool?
    public let wallet: CloudWalletSummary
}

/// Model category served by the MaiaChat Cloud `/api/v1/models` catalog.
public enum CloudGatewayModelCategory: String, Codable, Hashable, Sendable {
    case frontier
    case openWeight = "open-weight"
    case uncensored
    case image
    case video
    case unknown

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = CloudGatewayModelCategory(rawValue: raw) ?? .unknown
    }
}

/// Public MaiaChat Cloud model entry decoded from `GET /api/v1/models`.
public struct CloudGatewayModel: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let description: String
    public let category: CloudGatewayModelCategory
    public let contextWindow: Int
    public let supportsVision: Bool
    public let supportsTools: Bool
    public let supportsReasoning: Bool
    public let zdr: Bool
    public let requiresUncensoredGate: Bool
    public let recommendedLocalRamGb: Int?
    public let inputCreditsPer1M: Double
    public let outputCreditsPer1M: Double
    public let inputUsdPer1M: Double
    public let outputUsdPer1M: Double

    public init(
        id: String,
        name: String,
        description: String = "",
        category: CloudGatewayModelCategory,
        contextWindow: Int,
        supportsVision: Bool = false,
        supportsTools: Bool = true,
        supportsReasoning: Bool = false,
        zdr: Bool = true,
        requiresUncensoredGate: Bool = false,
        recommendedLocalRamGb: Int? = nil,
        inputCreditsPer1M: Double,
        outputCreditsPer1M: Double,
        inputUsdPer1M: Double,
        outputUsdPer1M: Double
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.category = category
        self.contextWindow = contextWindow
        self.supportsVision = supportsVision
        self.supportsTools = supportsTools
        self.supportsReasoning = supportsReasoning
        self.zdr = zdr
        self.requiresUncensoredGate = requiresUncensoredGate
        self.recommendedLocalRamGb = recommendedLocalRamGb
        self.inputCreditsPer1M = inputCreditsPer1M
        self.outputCreditsPer1M = outputCreditsPer1M
        self.inputUsdPer1M = inputUsdPer1M
        self.outputUsdPer1M = outputUsdPer1M
    }

    public var isChatCapable: Bool {
        category == .frontier || category == .openWeight || category == .uncensored
    }

    public var isUncensored: Bool {
        category == .uncensored || requiresUncensoredGate
    }

    /// Concise badge such as `"ZDR · 94 cr/1M"` or `"Uncensored · 94 cr/1M"`.
    public var formattedRateBadge: String {
        let rateText: String
        if inputCreditsPer1M >= 1_000 {
            rateText = String(format: "%.1fk cr/1M", inputCreditsPer1M / 1_000.0)
        } else {
            rateText = "\(Int(inputCreditsPer1M.rounded())) cr/1M"
        }
        return isUncensored ? "Uncensored · \(rateText)" : "ZDR · \(rateText)"
    }
}

/// OpenAI-compatible list envelope returned by `GET /api/v1/models`.
public struct CloudGatewayModelsResponse: Decodable, Sendable {
    public struct RawItem: Decodable, Sendable {
        public struct MaiaMeta: Decodable, Sendable {
            public struct Capabilities: Decodable, Sendable {
                public let vision: Bool?
                public let tools: Bool?
                public let reasoning: Bool?
            }

            public struct Pricing: Decodable, Sendable {
                public let inputCreditsPer1M: Double?
                public let outputCreditsPer1M: Double?
                public let inputUsdPer1M: Double?
                public let outputUsdPer1M: Double?

                enum CodingKeys: String, CodingKey {
                    case inputCreditsPer1M = "input_credits_per_1m_tokens"
                    case outputCreditsPer1M = "output_credits_per_1m_tokens"
                    case inputUsdPer1M = "input_usd_per_1m_tokens"
                    case outputUsdPer1M = "output_usd_per_1m_tokens"
                }
            }

            public let name: String?
            public let description: String?
            public let category: CloudGatewayModelCategory?
            public let contextWindow: Int?
            public let capabilities: Capabilities?
            public let zdr: Bool?
            public let requiresUncensoredGate: Bool?
            public let recommendedLocalRamGb: Int?
            public let pricing: Pricing?

            enum CodingKeys: String, CodingKey {
                case name, description, category, capabilities, zdr, pricing
                case contextWindow = "context_window"
                case requiresUncensoredGate = "requires_uncensored_gate"
                case recommendedLocalRamGb = "recommended_local_ram_gb"
            }
        }

        public let id: String
        public let ownedBy: String?
        public let maiachat: MaiaMeta?

        enum CodingKeys: String, CodingKey {
            case id, maiachat
            case ownedBy = "owned_by"
        }
    }

    public let data: [RawItem]

    public var cloudModels: [CloudGatewayModel] {
        data.compactMap { item in
            guard let meta = item.maiachat else { return nil }
            return CloudGatewayModel(
                id: item.id,
                name: meta.name ?? item.id,
                description: meta.description ?? "",
                category: meta.category ?? .unknown,
                contextWindow: meta.contextWindow ?? 128_000,
                supportsVision: meta.capabilities?.vision ?? false,
                supportsTools: meta.capabilities?.tools ?? false,
                supportsReasoning: meta.capabilities?.reasoning ?? false,
                zdr: meta.zdr ?? true,
                requiresUncensoredGate: meta.requiresUncensoredGate ?? false,
                recommendedLocalRamGb: meta.recommendedLocalRamGb,
                inputCreditsPer1M: meta.pricing?.inputCreditsPer1M ?? 0,
                outputCreditsPer1M: meta.pricing?.outputCreditsPer1M ?? 0,
                inputUsdPer1M: meta.pricing?.inputUsdPer1M ?? 0,
                outputUsdPer1M: meta.pricing?.outputUsdPer1M ?? 0
            )
        }
    }
}

/// Estimates local unified memory requirements for Hugging Face model IDs and suggests
/// bursting to MaiaChat Cloud when a giant model exceeds this Mac's RAM.
public struct LocalModelMemoryAdvice: Hashable, Sendable {
    public let estimatedRamGB: Int
    public let exceedsLocalMemory: Bool
    public let suggestedCloudModelID: String
    public let suggestedCloudModelName: String

    public init(
        estimatedRamGB: Int,
        exceedsLocalMemory: Bool,
        suggestedCloudModelID: String,
        suggestedCloudModelName: String
    ) {
        self.estimatedRamGB = estimatedRamGB
        self.exceedsLocalMemory = exceedsLocalMemory
        self.suggestedCloudModelID = suggestedCloudModelID
        self.suggestedCloudModelName = suggestedCloudModelName
    }
}

public enum LocalModelMemoryAdvisor {
    /// Parses parameter scale (`7B`, `70B`, `235B`, `405B`, `671B`, `1T`, `2T`) and quantization
    /// hints (`4bit`, `Q4`, `8bit`, `Q8`, `bf16`, `fp16`) from a model repo ID.
    public static func estimatedRamGB(for repoID: String) -> Int? {
        let lower = repoID.lowercased()

        // Match parameter count like "671b", "405b", "235b", "70b", "1.5t", "2t"
        guard let regex = try? NSRegularExpression(pattern: #"(?:^|[-_/\.])(\d+(?:\.\d+)?)(t|b)(?:$|[-_/\.])"#) else {
            return nil
        }
        let range = NSRange(lower.startIndex..., in: lower)
        let matches = regex.matches(in: lower, range: range)
        guard !matches.isEmpty else { return nil }

        // Choose the largest parameter token (handles MoE names like "Qwen3-235B-A22B" -> 235B total weights)
        var maxBillions: Double = 0
        for match in matches {
            guard match.numberOfRanges >= 3,
                  let numRange = Range(match.range(at: 1), in: lower),
                  let unitRange = Range(match.range(at: 2), in: lower),
                  let value = Double(lower[numRange])
            else { continue }
            let unit = lower[unitRange]
            let billions = unit == "t" ? value * 1_000.0 : value
            if billions > maxBillions {
                maxBillions = billions
            }
        }
        guard maxBillions > 0 else { return nil }

        let bytesPerParam: Double
        if lower.contains("fp16") || lower.contains("bf16") || lower.contains("f16") {
            bytesPerParam = 2.0
        } else if lower.contains("8bit") || lower.contains("q8") || lower.contains("fp8") || lower.contains("int8") {
            bytesPerParam = 1.05
        } else if lower.contains("6bit") || lower.contains("q6") {
            bytesPerParam = 0.80
        } else if lower.contains("3bit") || lower.contains("q3") || lower.contains("2bit") || lower.contains("q2") {
            bytesPerParam = 0.45
        } else {
            // Default assumption for 4-bit MLX / Q4 GGUF + KV cache overhead
            bytesPerParam = 0.62
        }

        // Add ~15% runtime & KV-cache headroom
        let rawGB = maxBillions * bytesPerParam * 1.15
        return max(1, Int(rawGB.rounded(.up)))
    }

    /// Evaluates whether a Hugging Face model is too big for local RAM and recommends a matching MaiaChat Cloud model.
    public static func evaluate(repoID: String, totalMemoryGB: Double) -> LocalModelMemoryAdvice? {
        guard let estGB = estimatedRamGB(for: repoID) else { return nil }
        // Apple Silicon reserves ~15-20% of unified memory for macOS + window server
        let safeLocalBudgetGB = max(8.0, totalMemoryGB * 0.82)
        let exceeds = Double(estGB) > safeLocalBudgetGB

        let lower = repoID.lowercased()
        let (cloudID, cloudName): (String, String)
        if lower.contains("uncensored") || lower.contains("abliterat") || lower.contains("heretic") || lower.contains("dolphin") {
            cloudID = "maiachat/deepseek-v4.1-flash-unrestricted"
            cloudName = "DeepSeek V4.1 Flash Unrestricted"
        } else if lower.contains("qwen") {
            cloudID = "maiachat/qwen-4-max"
            cloudName = "Qwen 4 Max (ZDR)"
        } else if lower.contains("glm") {
            cloudID = "maiachat/glm-5.3-flash-uncensored"
            cloudName = "GLM 5.3 Flash Uncensored"
        } else {
            cloudID = "maiachat/deepseek-v4.1-flash"
            cloudName = "DeepSeek V4.1 Flash (ZDR)"
        }

        return LocalModelMemoryAdvice(
            estimatedRamGB: estGB,
            exceedsLocalMemory: exceeds,
            suggestedCloudModelID: cloudID,
            suggestedCloudModelName: cloudName
        )
    }
}

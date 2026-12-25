import Foundation
import Testing
@testable import MaiaCore

struct CloudCreditsTests {
    @Test func decodesCloudWalletEnvelopeAndFormatsBalance() throws {
        let json = """
        {
          "success": true,
          "wallet": {
            "userId": "user-123",
            "planTier": "pro",
            "planStatus": "active",
            "balanceCredits": 40000,
            "monthlyIncludedCredits": 30000,
            "topupCredits": 10000,
            "balanceUsd": 40.0,
            "hasPurchasedCredits": true,
            "acceptedUncensoredTermsAt": "2026-12-24T10:00:00.000Z",
            "uncensoredPaidEligible": true,
            "uncensoredUnlocked": true
          }
        }
        """

        let envelope = try JSONDecoder().decode(CloudWalletEnvelope.self, from: Data(json.utf8))
        let wallet = envelope.wallet
        let unlocked = wallet.uncensoredUnlocked
        #expect(wallet.planDisplayName == "Pro")
        #expect(wallet.balanceCredits == 40_000)
        #expect(wallet.topupCredits == 10_000)
        #expect(unlocked == true)
        #expect(wallet.formattedBalance.contains("40"))
        #expect(wallet.formattedBalance.contains("$40.00"))

        let topUp = CloudWalletSummary.topUpURL(baseURL: URL(string: "https://maiachat.com")!, amountUSD: 10)
        #expect(topUp.absoluteString == "https://maiachat.com/pricing?topup=10")

        let clampedTopUp = CloudWalletSummary.topUpURL(baseURL: URL(string: "https://maiachat.com")!, amountUSD: 999)
        #expect(clampedTopUp.absoluteString == "https://maiachat.com/pricing?topup=10")
    }

    @Test func decodesCloudGatewayModelsCatalogFromOpenAIListShape() throws {
        let json = """
        {
          "object": "list",
          "data": [
            {
              "id": "maiachat/deepseek-v4.1-flash-unrestricted",
              "object": "model",
              "owned_by": "maiachat-cloud",
              "maiachat": {
                "name": "DeepSeek V4.1 Flash Unrestricted",
                "description": "1M context zero-refusal model",
                "category": "uncensored",
                "context_window": 1000000,
                "capabilities": { "vision": false, "tools": true, "reasoning": true },
                "zdr": true,
                "requires_uncensored_gate": true,
                "recommended_local_ram_gb": 384,
                "pricing": {
                  "input_credits_per_1m_tokens": 93.8,
                  "output_credits_per_1m_tokens": 375,
                  "input_usd_per_1m_tokens": 0.0938,
                  "output_usd_per_1m_tokens": 0.375
                }
              }
            },
            {
              "id": "maiachat/flux-2-pro",
              "object": "model",
              "owned_by": "maiachat-cloud",
              "maiachat": {
                "name": "FLUX.2 Pro",
                "category": "image",
                "context_window": 4096,
                "zdr": true,
                "requires_uncensored_gate": false
              }
            }
          ]
        }
        """

        let response = try JSONDecoder().decode(CloudGatewayModelsResponse.self, from: Data(json.utf8))
        let allModels = response.cloudModels
        let chatModels = allModels.filter(\.isChatCapable)
        #expect(allModels.count == 2)
        #expect(chatModels.count == 1)

        let model = try #require(chatModels.first)
        let isUncensored = model.isUncensored
        let supportsTools = model.supportsTools
        #expect(model.id == "maiachat/deepseek-v4.1-flash-unrestricted")
        #expect(isUncensored == true)
        #expect(supportsTools == true)
        #expect(model.contextWindow == 1_000_000)
        #expect(model.recommendedLocalRamGb == 384)
        #expect(model.formattedRateBadge == "Uncensored · 94 cr/1M")
    }

    @Test func advisesCloudBurstWhenHuggingFaceModelExceedsLocalUnifiedMemory() throws {
        // 671B 4-bit model needs ~479 GB -> exceeds a 64 GB Mac
        let huge = try #require(
            LocalModelMemoryAdvisor.evaluate(
                repoID: "mlx-community/DeepSeek-V3-671B-4bit",
                totalMemoryGB: 64
            )
        )
        let hugeExceeds = huge.exceedsLocalMemory
        #expect(hugeExceeds == true)
        #expect(huge.estimatedRamGB > 300)
        #expect(huge.suggestedCloudModelID == "maiachat/deepseek-v4.1-flash")

        // Uncensored giant model maps to the uncensored ZDR model
        let uncensoredHuge = try #require(
            LocalModelMemoryAdvisor.evaluate(
                repoID: "community/Qwen-405B-abliterated-4bit",
                totalMemoryGB: 128
            )
        )
        let uncensoredExceeds = uncensoredHuge.exceedsLocalMemory
        #expect(uncensoredExceeds == true)
        #expect(uncensoredHuge.suggestedCloudModelID == "maiachat/deepseek-v4.1-flash-unrestricted")

        // Compact 7B 4-bit model fits easily inside 32 GB Mac
        let small = try #require(
            LocalModelMemoryAdvisor.evaluate(
                repoID: "mlx-community/Qwen2.5-Coder-7B-Instruct-4bit",
                totalMemoryGB: 32
            )
        )
        let smallExceeds = small.exceedsLocalMemory
        #expect(smallExceeds == false)
        #expect(small.estimatedRamGB <= 10)
    }

    @Test func routesMaiaCloudCreditModelsAndInferenceKeysToOpenAIGateway() throws {
        let baseURL = URL(string: "https://maiachat.com")!

        // 1. mc_live_ Inference API key routes to /api/v1/chat/completions with Bearer header
        let mcEndpoint = LocalEndpointConfig.maiaCloud(
            baseURL: baseURL,
            modelID: "maiachat/deepseek-v4.1-flash",
            apiKey: "mc_live_test_key_12345"
        )
        #expect(mcEndpoint.usesMaiaExternalAPIKey == true)
        let mcReq = try LocalDirectClient.buildURLRequest(
            endpoint: mcEndpoint,
            messages: [LocalChatMessage(role: .user, content: "ping")]
        )
        #expect(mcReq.url?.absoluteString == "https://maiachat.com/api/v1/chat/completions")
        #expect(mcReq.value(forHTTPHeaderField: "Authorization") == "Bearer mc_live_test_key_12345")
        #expect(mcReq.value(forHTTPHeaderField: "Cookie") == nil)

        // 2. Signed-in Desktop session cookie targeting maiachat/* Cloud Credit model ALSO routes to /api/v1/chat/completions with Cookie + Origin
        let cookieEndpoint = LocalEndpointConfig.maiaCloud(
            baseURL: baseURL,
            modelID: "maiachat/deepseek-v4.1-flash-unrestricted",
            apiKey: nil,
            session: NativeSession(cookieName: "better-auth.session_token", cookieValue: "sess_abc123", user: nil)
        )
        #expect(cookieEndpoint.usesMaiaExternalAPIKey == true)
        let cookieReq = try LocalDirectClient.buildURLRequest(
            endpoint: cookieEndpoint,
            messages: [LocalChatMessage(role: .user, content: "hello")]
        )
        #expect(cookieReq.url?.absoluteString == "https://maiachat.com/api/v1/chat/completions")
        #expect(cookieReq.value(forHTTPHeaderField: "Cookie") == "better-auth.session_token=sess_abc123")
        #expect(cookieReq.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(cookieReq.value(forHTTPHeaderField: "Origin") == "https://maiachat.com")

        // 3. Non-maiachat model with cookie only still uses legacy /api/chat UI fallback
        let legacyEndpoint = LocalEndpointConfig.maiaCloud(
            baseURL: baseURL,
            modelID: "anthropic/claude-sonnet-4",
            apiKey: nil,
            session: NativeSession(cookieName: "better-auth.session_token", cookieValue: "sess_abc123", user: nil)
        )
        #expect(legacyEndpoint.usesMaiaExternalAPIKey == false)
        let legacyReq = try LocalDirectClient.buildURLRequest(
            endpoint: legacyEndpoint,
            messages: [LocalChatMessage(role: .user, content: "hello")]
        )
        #expect(legacyReq.url?.absoluteString == "https://maiachat.com/api/chat")
    }
}

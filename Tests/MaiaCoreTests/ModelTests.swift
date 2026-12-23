import Foundation
import Testing
@testable import MaiaCore

struct ModelTests {
    @Test func shouldFindChatWhenNotificationLinksToOne() {
        // Arrange
        let link = AppNotification(id: "n1", title: nil, body: nil, link: "/chat/0b6c1c2e-8f7a-4c1e-9a43-2f1f3a9b7d10?from=routine", isRead: false)
        let other = AppNotification(id: "n2", title: nil, body: nil, link: "/settings", isRead: nil)
        // Act / Assert
        #expect(link.chatId == "0b6c1c2e-8f7a-4c1e-9a43-2f1f3a9b7d10")
        #expect(other.chatId == nil)
        #expect(!other.read)
    }

    @Test func shouldReportFailedRunWhenApprovedCommandErrored() throws {
        // Arrange
        let json = Data(#"{"success":false,"approval":{"id":"a1","status":"failed","error":"exit 1"}}"#.utf8)
        // Act
        let decision = try JSONDecoder().decode(ApprovalDecision.self, from: json)
        // Assert
        #expect(decision.notice(approve: true) == "Approved, but the command didn't run: exit 1")
        #expect(decision.notice(approve: false) == "Denied.")
    }

    @Test func shouldOfferDefaultAndRecentModelsWhenExperienceIsNormal() {
        // Arrange
        let catalog = ModelCatalog(models: [
            .init(id: "a", name: "A"), .init(id: "b", name: "B"), .init(id: "c", name: "C", needsKey: true),
            .init(id: "d", name: "D"),
        ], recommendedModelId: "b")
        // Act
        let normal = catalog.picker(advanced: false, recent: ["d", "b", "c", "gone"])
        let advanced = catalog.picker(advanced: true, recent: [])
        // Assert
        #expect(normal.map(\.id) == ["b", "d"])
        #expect(advanced.map(\.id) == ["a", "b", "d"])
    }

    @Test func shouldStillShowMessagesWhenMetadataHasUnexpectedShape() throws {
        // Arrange
        let json = Data(#"{"conversation":{"id":"c1","title":"T","messages":[{"id":"m1","role":"assistant","content":"Hi","metadata":{"computerSteps":"oops"}}]}}"#.utf8)
        // Act
        let detail = try JSONDecoder().decode(ConversationDetail.Envelope.self, from: json).conversation
        // Assert
        #expect(detail.messages.first?.content == "Hi")
        #expect(detail.messages.first?.metadata == nil)
    }

    @Test func shouldTitleImageOnlyMessageWhenTextIsEmpty() {
        // Arrange
        let image = ChatRequest.Image(uploaded: UploadedImage(url: "https://x/y.jpg", s3Key: "k"), filename: "y.jpg")
        // Act
        let message = ChatRequest.userMessage(id: "m1", text: "", images: [image])
        let body = ChatRequest.body(message: message, conversationId: "c1", model: nil, chatRequestId: "r1", images: [image])
        // Assert
        #expect(ChatRequest.text(of: message) == "Describe this image")
        #expect((message["parts"] as? [[String: Any]])?.count == 2)
        #expect(body["model"] == nil)
        #expect((body["imageS3Keys"] as? [[String: Any]])?.first?["s3Key"] as? String == "k")
    }

    @Test func shouldGroupAndFilterOpenRouterOllamaCloudSubscriptionsAndLocalModels() {
        let catalog = ModelCatalog(
            models: [
                .init(id: "openrouter/anthropic/claude-sonnet-4.6", name: "Claude Sonnet 4.6", provider: "openrouter"),
                .init(id: "ollama-cloud/qwen3.8:72b", name: "Qwen 3.8 72B", provider: "ollama-cloud"),
                .init(id: "codex-subscription", name: "Codex Subscription", provider: "openai"),
                .init(id: "gpt-5.6", name: "GPT-5.6", provider: "openai", needsKey: true),
                .init(id: "lmstudio/qwen3.8-27b@4bit", name: "Qwen3.8 27B (Local)", provider: "lmstudio"),
            ],
            recommendedModelId: "openrouter/anthropic/claude-sonnet-4.6",
            routeManifest: [
                .init(modelId: "codex-subscription", provider: "openai", routeKind: "codex-subscription", runtime: "codex", costBasis: "subscription"),
                .init(modelId: "lmstudio/qwen3.8-27b@4bit", provider: "lmstudio", routeKind: "local-lmstudio", runtime: "lmstudio", costBasis: "local-compute"),
            ]
        )

        #expect(catalog.usable.count == 4)
        #expect(catalog.sections(category: .openrouter).first?.title == "OpenRouter")
        #expect(catalog.sections(category: .ollamaCloud).first?.title == "Ollama Cloud")
        #expect(catalog.sections(category: .subscription).first?.title == "Subscriptions")
        #expect(catalog.sections(category: .local).first?.title == "LM Studio (Local)")

        let lockedSearch = catalog.sections(query: "gpt-5.6", includeLocked: true)
        #expect(lockedSearch.first?.models.first?.id == "gpt-5.6")
        #expect(catalog.sections(query: "gpt-5.6", includeLocked: false).isEmpty)

        // Priority ordering puts Subscriptions before OpenRouter before Ollama Cloud before Local
        let allTitles = catalog.sections().map(\.title)
        #expect(allTitles == ["Recommended & Recent", "Subscriptions", "OpenRouter", "Ollama Cloud", "LM Studio (Local)"])
    }

    @Test func shouldDecodeRoomsActiveCardsAndHarnessPayloads() throws {
        let botsJson = Data(#"{"bots":[],"rooms":[{"conversationId":"r1","name":"Launch","room":{"emoji":"🚀","color":"teal","routing":"auto"},"members":[{"id":"b1","name":"Forge","handle":"forge"}]}],"presets":[]}"#.utf8)
        let page = try JSONDecoder().decode(Bot.Page.self, from: botsJson)
        #expect(page.rooms?.first?.name == "Launch")
        #expect(page.rooms?.first?.members?.first?.handle == "forge")

        let qJson = Data(#"{"questions":[{"id":"q1","status":"pending","questions":[{"id":"item1","prompt":"Pick one","multiSelect":false,"allowOther":true,"options":[{"id":"o1","label":"A"},{"id":"o2","label":"B"}]}]}]}"#.utf8)
        let qPage = try JSONDecoder().decode(QuestionCard.Page.self, from: qJson)
        #expect(qPage.questions.first?.isPending == true)
        #expect(qPage.questions.first?.questions.first?.options.count == 2)

        let hJson = Data(#"{"harnesses":[{"id":"codex","name":"Codex","protocol":"acp"}],"sessions":[{"sessionId":"s1","harness":"codex","workspace":"/repo","state":"active","queuedCount":1}]}"#.utf8)
        let hPage = try JSONDecoder().decode(HarnessCatalogPage.self, from: hJson)
        #expect(hPage.harnesses.first?.protocolName == "acp")
        #expect(hPage.sessions.first?.state == "active")
    }
}

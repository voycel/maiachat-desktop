import Foundation
import MaiaCore

/// A narrow adapter over the running Studio stores. No account, workspace runner,
/// device bridge, or user-provided executable/endpoint is accepted by this interface.
@MainActor final class StudioAPIInference: LocalAPIInference {
    private let engines: LocalEngineStore
    private let media: MediaStudioStore
    private let studio: WorkspaceStudioStore
    private let cloudCatalog: () -> [OpenRouterModel]

    init(engines: LocalEngineStore, media: MediaStudioStore, studio: WorkspaceStudioStore,
         cloudCatalog: @escaping () -> [OpenRouterModel]) {
        self.engines = engines
        self.media = media
        self.studio = studio
        self.cloudCatalog = cloudCatalog
    }

    func models(for scopes: Set<LocalAPIScope>, includeCloud: Bool) async -> [LocalAPIModel] {
        var models = scopes.contains(.chat) ? await DesktopInferenceService.chatModels(engines.liveEngines) : []
        if scopes.contains(.images) || scopes.contains(.videos) { await media.waitForScan() }
        var seen = Set(models.map(\.id))
        for item in media.models where scopes.contains(item.modality == .image ? .images : .videos)
            && seen.insert(item.name).inserted {
            models.append(.init(id: item.name, route: item.modality == .image ? .image : .video, status: item.status.rawValue))
        }
        guard includeCloud && scopes.contains(.chat) else { return models }
        for item in cloudCatalog() where CloudPriceLimit(item) != nil {
            let id = "openrouter/" + item.id
            if seen.insert(id).inserted { models.append(.init(id: id, route: .openRouter(item))) }
        }
        return models
    }

    func stream(_ chat: LocalAPIChat) async throws -> AsyncThrowingStream<LocalStreamEvent, Error> {
        let endpoint: LocalEndpointConfig
        switch chat.model.route {
        case .local(let id):
            endpoint = try DesktopInferenceService.localEndpoint(
                engine: engines.status(for: id), id: id, modelID: chat.model.id, fallback: chat.model.id,
                preferAnthropic: studio.preferAnthropicDialect, thinking: studio.localThinkingEffort
            )
        case .openRouter(let item):
            endpoint = try DesktopInferenceService.openRouterEndpoint(
                modelID: item.id, key: OpenRouterKeyStore().load(allowInteraction: false), label: item.name
            )
        default: throw LocalAPIError.unavailable
        }
        return try await DesktopInferenceService.stream(chat, endpoint: endpoint)
    }

    var videoQueue: MediaJobQueue? { media.queue }

    func videoModel(_ name: String) -> (MediaModelDescriptor, [String: URL])? {
        guard let model = media.models.first(where: { $0.modality == .video && $0.name == name }) else { return nil }
        return (model, media.commands)
    }

    func image(model: String, settings: MediaSettings) async throws -> Data {
        guard let item = media.models.first(where: { $0.modality == .image && $0.name == model }) else { throw LocalAPIError.unavailable }
        let request = try MediaRequest(model: item, settings: settings, commands: media.commands)
        return try await media.queue.renderForAPI(request)
    }
}

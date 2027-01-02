import Foundation

/// The API only receives catalogued HTTP inference routes. Agent runners, subscription
/// transports, private file URLs and provider credentials never enter its model list.
public struct LocalAPIModel: Sendable, Identifiable {
    public enum Route: Sendable {
        case local(EngineID), openRouter(OpenRouterModel), image, video
    }
    public let id: String
    public let route: Route
    public let status: String
    public init(id: String, route: Route, status: String = "Ready") {
        self.id = id
        self.route = route
        self.status = status
    }
    public var scope: LocalAPIScope {
        switch route {
        case .local, .openRouter: .chat
        case .image: .images
        case .video: .videos
        }
    }
    public var isCloud: Bool {
        if case .openRouter = route { return true }
        return false
    }

    public static func localModels(_ engines: [EngineStatus], localOllamaIDs: Set<String> = []) -> [LocalAPIModel] {
        var seen = Set<String>()
        var result = [LocalAPIModel]()
        for engine in engines where engine.isLive {
            for id in engine.loadedModelIDs + engine.availableModelIDs {
                guard engine.id != .ollama || localOllamaIDs.contains(id),
                      LocalModelEntry.isChatCapableModelID(id), !id.hasPrefix("/"), !id.hasPrefix("~"),
                      !id.hasPrefix("openrouter/"), !id.contains("://"), !id.contains(".."),
                      !id.lowercased().contains("cloud"), seen.insert(id).inserted else { continue }
                result.append(Self(id: id, route: .local(engine.id)))
            }
        }
        return result
    }
}

/// Bound the whole context, including template tokens, rather than guessing a tokenizer.
/// Prices are USD per million tokens, so multiplying by tokens yields microdollars.
public struct CloudPriceLimit: Sendable {
    let prompt: Double
    let completion: Double
    let context: Int

    public init?(_ model: OpenRouterModel) {
        guard let p = model.promptPricePerMillion, let c = model.completionPricePerMillion,
              let n = model.contextLength, (1...100_000_000).contains(n),
              (0...1_000_000).contains(p), (0...1_000_000).contains(c) else { return nil }
        prompt = p
        completion = c
        context = n
    }

    func reservation(maxTokens: Int) -> Int {
        max(1, Int(ceil(Double(context) * prompt + Double(maxTokens) * completion)))
    }
}

public struct LocalAPIChat: Sendable {
    public let model: LocalAPIModel
    public let messages: [LocalChatMessage]
    public let temperature: Double?
    public let maxTokens: Int
    public let priceLimit: CloudPriceLimit?
}

@MainActor public protocol LocalAPIInference: AnyObject {
    func models(for scopes: Set<LocalAPIScope>, includeCloud: Bool) async -> [LocalAPIModel]
    func stream(_ chat: LocalAPIChat) async throws -> AsyncThrowingStream<LocalStreamEvent, Error>
    func image(model: String, settings: MediaSettings) async throws -> Data
    var videoQueue: MediaJobQueue? { get }
    func videoModel(_ name: String) -> (MediaModelDescriptor, [String: URL])?
}

/// Both Studio and the API select from the same engine status and use the same
/// LocalDirectClient builders and streaming parser. API transports refuse redirects.
public enum DesktopInferenceService {
    public static func localEndpoint(engine: EngineStatus?, id: EngineID, modelID: String,
                                     fallback: @autoclosure () -> String,
                                     preferAnthropic: Bool, thinking: LocalThinkingEffort) throws -> LocalEndpointConfig {
        guard let engine, engine.id == id, engine.isLive else {
            let name = EngineDescriptor.descriptor(for: id).displayName
            let targetHint = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
            if !targetHint.isEmpty {
                throw LocalDirectClientError.invalidEndpoint("\(name) is not running. Click Load on '\(targetHint)' in the Model Picker or Local Engines to start it.")
            }
            throw LocalDirectClientError.invalidEndpoint("\(name) is not running. Start it in Local Engines or pick another model.")
        }
        let chosen = modelID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? fallback() : modelID
        // Catalog-backed multi-model daemons strictly serve models registered in their own catalog.
        // Fail fast with an actionable message instead of sending an invalid ID that returns HTTP 404.
        if id == .ollama || id == .omlx || id == .lmstudio {
            let catalogIDs = engine.loadedModelIDs + engine.availableModelIDs
            let mustValidate = (id == .ollama) || !catalogIDs.isEmpty
            if mustValidate {
                let needle = chosen.lowercased()
                let matched = catalogIDs.contains { candidate in
                    let lower = candidate.lowercased()
                    if lower == needle { return true }
                    if id == .ollama && !needle.contains(":") && lower == "\(needle):latest" { return true }
                    return false
                }
                if !matched {
                    let name = engine.descriptor.displayName
                    if catalogIDs.isEmpty {
                        throw LocalDirectClientError.invalidEndpoint(
                            "\(name) has no models installed. Load '\(chosen)' on its compatible engine (such as llama.cpp for GGUF) or pick another model."
                        )
                    }
                    throw LocalDirectClientError.invalidEndpoint(
                        "Model '\(chosen)' is not installed in \(name). Pick an installed model or load it on its compatible engine (such as llama.cpp for GGUF)."
                    )
                }
            }
        }
        return LocalEndpointConfig(engine: engine, modelID: chosen, preferAnthropicDialect: preferAnthropic,
                                   thinkingEffort: thinking)
    }

    public static func openRouterEndpoint(modelID: String, key: String?, label: String, effort: String? = nil) throws -> LocalEndpointConfig {
        guard let key, !key.isEmpty else {
            throw LocalDirectClientError.invalidEndpoint("Add an OpenRouter API key in Settings › API Keys to run OpenRouter directly.")
        }
        return .openRouter(modelID: modelID, apiKey: key, label: "OpenRouter · \(label)", effort: effort)
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 300
        return URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
    }()

    private static let client = LocalDirectClient(session: session)

    /// An Ollama tag can alias a remote model without "cloud" in its name. Only
    /// explicitly local tags can use the zero-cost route. Fail closed on a stale scan.
    static func localTags(_ data: Data) -> Set<String> {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = json["models"] as? [[String: Any]] else { return [] }
        return Set(rows.compactMap { row in
            guard row["remote_host"] == nil, row["remote_model"] == nil else { return nil }
            return row["name"] as? String ?? row["model"] as? String
        })
    }

    public static func chatModels(_ engines: [EngineStatus]) async -> [LocalAPIModel] {
        var tags = Set<String>()
        if let ollama = engines.first(where: { $0.isLive && $0.id == .ollama && !$0.availableModelIDs.isEmpty }) {
            let request = URLRequest(url: ollama.baseURL.appending(path: "api/tags"), timeoutInterval: 2)
            if let (data, response) = try? await session.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 {
                tags = localTags(data)
            }
        }
        return LocalAPIModel.localModels(engines, localOllamaIDs: tags)
    }

    public static func stream(_ chat: LocalAPIChat, endpoint: LocalEndpointConfig) async throws -> AsyncThrowingStream<LocalStreamEvent, Error> {
        switch chat.model.route {
        case .local(let id):
            guard endpoint.engineID == id, endpoint.baseURL.host == "127.0.0.1", endpoint.baseURL.scheme == "http",
                  [.openAI, .anthropic, .ollama].contains(endpoint.dialect), endpoint.modelID == chat.model.id else {
                throw LocalAPIError.forbidden
            }
        case .openRouter(let model):
            guard chat.priceLimit != nil, endpoint.baseURL == LocalEndpointConfig.openRouterBaseURL,
                  endpoint.modelID == model.id, endpoint.dialect == .openAI else { throw LocalAPIError.forbidden }
        default: throw LocalAPIError.forbidden
        }
        return await client.streamChat(endpoint: endpoint, messages: chat.messages, temperature: chat.temperature,
                                       maxTokens: chat.maxTokens, priceLimit: chat.priceLimit)
    }
}

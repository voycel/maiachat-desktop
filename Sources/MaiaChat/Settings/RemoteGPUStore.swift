import Foundation
import MaiaCore
import Observation

/// The owner explicitly connects once per app session. No background discovery or forwarding.
@MainActor @Observable final class RemoteGPUStore {
    var endpoint = UserDefaults.standard.string(forKey: "remoteGPUAddress") ?? ""
    var enabled = false
    var allowHTTP = false
    var testing = false
    var failure: String?
    private(set) var models = [RemoteGPUModel]()
    private let queue: MediaJobQueue
    @ObservationIgnored private var pending: Task<Void, Never>?

    init(queue: MediaJobQueue) { self.queue = queue }
    var client: RemoteGPUClient? { queue.remoteClient }
    var chatModels: [RemoteGPUModel] { models.filter { $0.ready && $0.capabilities.contains(.chat) } }
    var media: [MediaModelDescriptor] {
        guard let client else { return [] }
        return models.flatMap { $0.mediaModels(on: client.configuration) }
    }
    var hasToken: Bool {
        access(keyPath: \.hasToken)
        guard let config = try? configuration() else { return false }
        return defaults.bool(forKey: "remoteGPUCredential." + config.credentialID)
    }

    private let defaults = UserDefaults.standard
    private func configuration() throws -> RemoteGPUConfiguration {
        try .init(endpoint: endpoint, enabled: enabled, allowPrivateHTTP: allowHTTP)
    }
    private func keys(_ config: RemoteGPUConfiguration) -> OpenRouterKeyStore {
        let service = ProcessInfo.processInfo.environment["MAIACHAT_KEYCHAIN_SERVICE"] ?? "com.maiachat.mac"
        return .init(service: service + ".remote-gpu", account: config.credentialID)
    }

    func forgetToken() {
        guard let config = try? configuration(), hasToken else { return }
        do {
            try keys(config).removeVerifiedToken()
            withMutation(keyPath: \.hasToken) {
                defaults.removeObject(forKey: "remoteGPUCredential." + config.credentialID)
            }
            failure = nil
        } catch { failure = "Could not remove the token from Keychain." }
    }

    func clearAddress() {
        guard client == nil, !testing, !hasToken else { return }
        defaults.removeObject(forKey: "remoteGPUAddress")
        endpoint = ""
        allowHTTP = false
        failure = nil
    }

    func disconnect() {
        pending?.cancel()
        pending = nil
        testing = false
        client?.disconnect()
        queue.remoteClient = nil
        models = []
        failure = nil
    }

    func connect(token: String, remember: Bool) {
        disconnect()
        testing = true
        pending = Task {
            defer { if !Task.isCancelled { testing = false; pending = nil } }
            do {
                let config = try configuration()
                let stored = token.isEmpty && hasToken
                let value = stored ? keys(config).load(allowInteraction: true) : token
                guard let value else { throw MediaFailure("Unlock Keychain or enter a replacement token.") }
                let candidate = try RemoteGPUClient(configuration: config, token: value)
                let discovered = try await candidate.discover()
                try Task.checkCancellation()
                if !stored && remember && !value.isEmpty {
                    try keys(config).replaceVerifiedToken(value)
                    withMutation(keyPath: \.hasToken) {
                        defaults.set(true, forKey: "remoteGPUCredential." + config.credentialID)
                    }
                }
                defaults.set(config.baseURL.absoluteString, forKey: "remoteGPUAddress")
                endpoint = config.baseURL.absoluteString
                models = discovered
                queue.remoteClient = candidate
            } catch {
                if !Task.isCancelled {
                    failure = (error as? MediaFailure)?.errorDescription ??
                        "Could not save the token. Unlock Keychain or turn off Save token in Keychain and re-enter it for this session."
                }
            }
        }
    }
}

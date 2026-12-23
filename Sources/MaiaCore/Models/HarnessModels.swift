import Foundation

/// GET /api/coding-sessions/harnesses
public struct HarnessCatalogPage: Decodable, Sendable {
    public let harnesses: [HarnessDefinition]
    public let sessions: [HarnessSession]

    public init(harnesses: [HarnessDefinition] = [], sessions: [HarnessSession] = []) {
        self.harnesses = harnesses
        self.sessions = sessions
    }
}

public struct HarnessDefinition: Decodable, Hashable, Identifiable, Sendable {
    public let id: String
    public let name: String?
    public let label: String?
    public let protocolName: String?
    public let description: String?

    enum CodingKeys: String, CodingKey {
        case id, name, label, description
        case protocolName = "protocol"
    }

    public var displayName: String { name ?? label ?? id }
}

public struct HarnessSession: Decodable, Hashable, Identifiable, Sendable {
    public let sessionId: String
    public let harness: String
    public let workspace: String
    public let model: String?
    public let state: String
    public let queuedCount: Int?
    public let lastSequence: Int?

    public var id: String { sessionId }
}

/// GET /api/director and PUT /api/director
public struct DirectorState: Decodable, Hashable, Sendable {
    public struct Envelope: Decodable, Sendable {
        public let director: DirectorState
    }

    public struct RunResult: Decodable, Sendable {
        public let action: String?
        public let reason: String?
        public let message: String?
    }

    public let enabled: Bool
    public let intervalMinutes: Int
    public let modelId: String?
    public let lastPingAt: String?
    public let lastAction: String?

    public init(enabled: Bool = false, intervalMinutes: Int = 60, modelId: String? = nil, lastPingAt: String? = nil, lastAction: String? = nil) {
        self.enabled = enabled
        self.intervalMinutes = intervalMinutes
        self.modelId = modelId
        self.lastPingAt = lastPingAt
        self.lastAction = lastAction
    }
}

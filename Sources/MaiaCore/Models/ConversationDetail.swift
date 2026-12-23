/// GET /api/conversations/{id}: the saved messages of one chat.
public struct ConversationDetail: Decodable, Sendable {
    public struct Envelope: Decodable, Sendable {
        public let conversation: ConversationDetail
    }

    public struct Ref: Decodable, Sendable {
        public let id: String?
        public let name: String?
    }

    public struct ComputerStep: Decodable, Sendable {
        public let computer: Ref?
        public let screenshot: Ref?
    }

    public struct Metadata: Decodable, Sendable {
        public let agentName: String?
        public let computerSteps: [ComputerStep]?
    }

    public struct Message: Decodable, Sendable {
        public let id: String
        public let role: String
        public let content: String?
        public let metadata: Metadata?

        enum CodingKeys: String, CodingKey { case id, role, content, metadata }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(String.self, forKey: .id)
            role = try container.decode(String.self, forKey: .role)
            content = try container.decodeIfPresent(String.self, forKey: .content)
            // Metadata is free-form JSON; an unexpected shape must not hide the whole chat.
            metadata = try? container.decodeIfPresent(Metadata.self, forKey: .metadata)
        }
    }

    public let id: String
    public let title: String?
    public let messages: [Message]
}

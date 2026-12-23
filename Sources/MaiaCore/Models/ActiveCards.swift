import Foundation

/// GET /api/chat/questions?conversationId=...&pending=true
public struct QuestionCard: Decodable, Hashable, Identifiable, Sendable {
    public struct Page: Decodable, Sendable {
        public let questions: [QuestionCard]
    }

    public struct Option: Decodable, Hashable, Identifiable, Sendable {
        public let id: String
        public let label: String
        public let description: String?
        public let preview: String?
    }

    public struct Item: Decodable, Hashable, Identifiable, Sendable {
        public let id: String
        public let prompt: String
        public let multiSelect: Bool
        public let allowOther: Bool
        public let options: [Option]
    }

    public struct AnswerReply: Decodable, Sendable {
        public let status: String?
        public let formattedReply: String?
    }

    public let id: String
    public let conversationId: String?
    public let questions: [Item]
    public let status: String
    public let expiresAt: String?

    public var isPending: Bool { status == "pending" }
}

/// GET /api/secrets/requests?conversationId=...&pending=true
public struct SecretRequestItem: Decodable, Hashable, Identifiable, Sendable {
    public struct Page: Decodable, Sendable {
        public let requests: [SecretRequestItem]
    }

    public struct Variable: Decodable, Hashable, Identifiable, Sendable {
        public let name: String
        public let description: String?

        public var id: String { name }
    }

    public struct Outcome: Decodable, Hashable, Sendable {
        public let destination: String?
        public let targetPath: String?
        public let added: [String]?
        public let updated: [String]?
        public let unchanged: [String]?
    }

    public struct SubmitReply: Decodable, Sendable {
        public let status: String?
        public let outcome: Outcome?
    }

    public let id: String
    public let purpose: String
    public let destination: String
    public let targetPath: String?
    public let variables: [Variable]
    public let status: String
    public let expiresAt: String?

    public var isPending: Bool { status == "pending" }
    public var destinationLabel: String {
        if destination == "dotenv", let targetPath, !targetPath.isEmpty { return targetPath }
        return "Encrypted MaiaChat Vault"
    }
}

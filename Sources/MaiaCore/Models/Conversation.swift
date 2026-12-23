/// A row of GET /api/conversations.
public struct Conversation: Decodable, Hashable, Identifiable, Sendable {
    public struct Page: Decodable, Sendable {
        public let conversations: [Conversation]
    }

    public let id: String
    public let title: String?
    public let updatedAt: String?
    public let isFavorite: Bool?
    public let preview: String?

    public var pinned: Bool { isFavorite == true }

    public init(id: String, title: String?, updatedAt: String?, isFavorite: Bool? = nil, preview: String? = nil) {
        self.id = id
        self.title = title
        self.updatedAt = updatedAt
        self.isFavorite = isFavorite
        self.preview = preview
    }
}

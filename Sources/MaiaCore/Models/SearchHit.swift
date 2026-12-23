/// A row of GET /api/conversations/search.
public struct SearchHit: Decodable, Hashable, Identifiable, Sendable {
    public struct Page: Decodable, Sendable {
        public let results: [SearchHit]
    }

    public let id: String
    public let title: String?
    public let snippet: String?
    public let updatedAt: String?
}

/// A row of GET /api/notifications: routine results and agent updates.
public struct AppNotification: Decodable, Hashable, Identifiable, Sendable {
    public struct Page: Decodable, Sendable {
        public let notifications: [AppNotification]
        public let unreadCount: Int?
    }

    public let id: String
    public let type: String?
    public let title: String?
    public let body: String?
    public let link: String?
    public let isRead: Bool?
    public let createdAt: String?

    public init(id: String, title: String?, body: String?, link: String?, isRead: Bool?, createdAt: String? = nil, type: String? = nil) {
        self.id = id
        self.type = type
        self.title = title
        self.body = body
        self.link = link
        self.isRead = isRead
        self.createdAt = createdAt
    }

    public var read: Bool { isRead ?? false }

    /// Links are web paths like /chat/<uuid>; the app opens those chats natively.
    public var chatId: String? {
        guard let link, let match = link.firstMatch(of: /^\/chat\/([0-9a-fA-F-]{36})/) else { return nil }
        return String(match.1)
    }
}

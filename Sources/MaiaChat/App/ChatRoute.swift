/// A chat opened in its own window: an agent's thread or a plain conversation.
struct ChatRoute: Hashable, Codable {
    var conversationId: String?
    var botId: String?
}

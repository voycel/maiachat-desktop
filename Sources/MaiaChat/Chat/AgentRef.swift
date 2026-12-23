/// Who a chat is with: Maia (the plain chat), one of the user's bots, or a multi-agent room.
struct AgentRef: Hashable {
    let name: String
    let emoji: String?
    let color: String?
    let botId: String?
    let isRoom: Bool

    init(name: String, emoji: String?, color: String?, botId: String?, isRoom: Bool = false) {
        self.name = name
        self.emoji = emoji
        self.color = color
        self.botId = botId
        self.isRoom = isRoom
    }

    static let maia = AgentRef(name: "Maia", emoji: "🦉", color: "violet", botId: nil)
}

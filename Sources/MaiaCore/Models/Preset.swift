/// An agent the user can hire, from GET /api/bots `presets`.
public struct Preset: Decodable, Hashable, Identifiable, Sendable {
    public let key: String
    public let name: String
    public let emoji: String?
    public let color: String?
    public let tagline: String?
    public let starters: [String]?

    public var id: String { key }
}

/// GET /api/native/v1/me: who is signed in and which experience they chose.
public struct Me: Decodable, Sendable {
    public let user: User
    public let experience: String?
    public let maiaComputerId: String?

    public var advanced: Bool { experience == "advanced" }
}

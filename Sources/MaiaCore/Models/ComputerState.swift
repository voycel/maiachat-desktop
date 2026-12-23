/// GET /api/bots/{id}/computer: the agent's cloud computer.
public struct ComputerState: Decodable, Sendable {
    public struct Envelope: Decodable, Sendable {
        public let computer: ComputerState?
    }

    public let running: Bool?
    public let url: String?
    public let title: String?
    /// "bot" while the agent drives it, "user" after Take over.
    public let controller: String?

    public var isRunning: Bool { running ?? false }
    public var userHasControl: Bool { controller == "user" }
}

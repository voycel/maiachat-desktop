/// A command an agent wants to run, from GET /api/command-approvals?status=pending.
public struct Approval: Decodable, Hashable, Identifiable, Sendable {
    public struct Page: Decodable, Sendable {
        public let approvals: [Approval]
    }

    public let id: String
    public let conversationId: String?
    public let status: String?
    public let commandPreview: String?
    public let command: String?
    public let cwd: String?
    public let riskCategory: String?
    public let riskReason: String?
    public let error: String?

    public var fullCommand: String { command ?? commandPreview ?? "" }
}

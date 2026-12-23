/// A scheduled prompt, from GET /api/scheduled-tasks.
public struct Routine: Decodable, Hashable, Identifiable, Sendable {
    public struct Page: Decodable, Sendable {
        public let tasks: [Routine]
    }

    public let id: String
    public let name: String
    public let prompt: String?
    public let cron: String?
    public let timezone: String?
    public let modelId: String?
    public let isEnabled: Bool?
    public let lastRunAt: String?
    public let nextRunAt: String?
    public let lastError: String?
    public let lastOutput: String?

    public var enabled: Bool { isEnabled ?? true }
}

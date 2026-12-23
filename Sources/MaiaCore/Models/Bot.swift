/// One of the user's agents, from GET /api/bots. Each bot has its own conversation.
public struct Bot: Decodable, Hashable, Identifiable, Sendable {
    public struct Profile: Decodable, Hashable, Sendable {
        public let handle: String?
        public let emoji: String?
        public let color: String?
        public let tagline: String?
        public let mode: String?
        public let tools: [String]?
        public let memory: Bool?
        public let pinned: Bool?
        public let teamKey: String?
        public let presetKey: String?

        public init(
            handle: String? = nil, emoji: String? = nil, color: String? = nil, tagline: String? = nil,
            mode: String? = nil, tools: [String]? = nil, memory: Bool? = nil, pinned: Bool? = nil,
            teamKey: String? = nil, presetKey: String? = nil
        ) {
            self.handle = handle
            self.emoji = emoji
            self.color = color
            self.tagline = tagline
            self.mode = mode
            self.tools = tools
            self.memory = memory
            self.pinned = pinned
            self.teamKey = teamKey
            self.presetKey = presetKey
        }
    }

    public struct LastMessage: Decodable, Hashable, Sendable {
        public let role: String?
        public let preview: String?
        public let at: String?
        public let botName: String?
    }

    public struct Envelope: Decodable, Sendable {
        public let bot: Bot
    }

    public struct Page: Decodable, Sendable {
        public let bots: [Bot]
        public let rooms: [Room]?
        public let presets: [Preset]?
        public let teams: [TeamTemplate]?

        public init(bots: [Bot] = [], rooms: [Room]? = nil, presets: [Preset]? = nil, teams: [TeamTemplate]? = nil) {
            self.bots = bots
            self.rooms = rooms
            self.presets = presets
            self.teams = teams
        }
    }

    public let id: String
    public let conversationId: String
    public let name: String
    public let role: String?
    public let modelId: String?
    public let provider: String?
    public let personality: String?
    public let profile: Profile?
    public let lastMessage: LastMessage?
    public let unreadCount: Int?
    public let routineCount: Int?

    /// Maia is the plain chat, unless the user hired the "chief" preset as a bot.
    public var isMaia: Bool { profile?.presetKey == "chief" }
    public var isPinned: Bool { profile?.pinned == true }
    public var handleLabel: String? { profile?.handle.map { "@\($0)" } }
}

/// A multi-agent group chat room, from GET /api/bots `rooms`.
public struct Room: Decodable, Hashable, Identifiable, Sendable {
    public struct Metadata: Decodable, Hashable, Sendable {
        public let emoji: String?
        public let color: String?
        public let memberAgentIds: [String]?
        public let leadAgentId: String?
        public let routing: String?
        public let pinned: Bool?
        public let teamKey: String?
    }

    public struct Member: Decodable, Hashable, Identifiable, Sendable {
        public let id: String
        public let name: String
        public let emoji: String?
        public let color: String?
        public let handle: String?
    }

    public let conversationId: String
    public let name: String
    public let room: Metadata?
    public let members: [Member]?
    public let lastMessage: Bot.LastMessage?
    public let unreadCount: Int?
    public let updatedAt: String?

    public var id: String { conversationId }
    public var isPinned: Bool { room?.pinned == true }
    public var emoji: String { room?.emoji ?? "💬" }
    public var color: String? { room?.color }
}

/// A starter multi-agent team pack, from GET /api/bots `teams`.
public struct TeamTemplate: Decodable, Hashable, Identifiable, Sendable {
    public struct MemberSummary: Decodable, Hashable, Sendable {
        public let name: String
        public let emoji: String?
        public let tagline: String?
    }

    public let key: String
    public let name: String
    public let emoji: String?
    public let description: String?
    public let outcome: String?
    public let category: String?
    public let bots: [MemberSummary]?
    public let routines: Int?

    public var id: String { key }
}

/// Built-in agent capabilities that can be granted per bot.
public enum BotToolCatalog {
    public struct Tool: Identifiable, Hashable, Sendable {
        public let id: String
        public let label: String
        public let detail: String
    }

    public static let common: [Tool] = [
        Tool(id: "computer", label: "Cloud Computer", detail: "Browse the web interactively on its own cloud screen"),
        Tool(id: "web_search", label: "Web Search", detail: "Search live web sources"),
        Tool(id: "url_fetch", label: "Read Web Pages", detail: "Fetch and read URLs"),
        Tool(id: "code_executor", label: "Code Sandbox", detail: "Run code in an isolated container"),
        Tool(id: "file_read", label: "Read Files", detail: "Read project files"),
        Tool(id: "file_write", label: "Edit Files", detail: "Write and modify files"),
        Tool(id: "shell_exec", label: "Shell Commands", detail: "Run terminal commands (with approvals)"),
        Tool(id: "device_control", label: "Paired Mac Access", detail: "Use your paired Mac bridge when enabled"),
        Tool(id: "memory", label: "Memory", detail: "Remember facts and preferences across chats"),
        Tool(id: "scheduled_task", label: "Routines", detail: "Create and manage scheduled routines"),
        Tool(id: "bot_team", label: "Agent Team", detail: "Consult or delegate to other hired agents"),
        Tool(id: "connected_apps", label: "Connected Apps", detail: "Use Notion, Linear, Zapier and connected apps"),
        Tool(id: "github_integration", label: "GitHub", detail: "Inspect repositories, PRs and issues"),
        Tool(id: "email", label: "Email", detail: "Read and draft email"),
        Tool(id: "google_calendar", label: "Calendar", detail: "Inspect and create events"),
        Tool(id: "google_drive", label: "Google Drive", detail: "Search and read Drive documents"),
    ]

    public static let colors = ["violet", "blue", "teal", "green", "amber", "orange", "rose", "slate"]
    public static let roles = ["assistant", "coder", "researcher", "analyst", "writer", "architect", "coordinator", "reviewer", "custom"]
}

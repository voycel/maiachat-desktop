import Foundation

/// A standalone offline chat or coding agent thread persisted locally on macOS.
public struct LocalSession: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public var title: String
    public var engineID: EngineID?
    public var modelID: String?
    public var mode: CodingAgentMode
    public var workspacePath: String?
    public var executionTarget: StudioExecutionTarget?
    public var cloudProjectID: String?
    public var cloudTaskKey: String?
    public var messages: [LocalChatMessage]
    public var pinned: Bool
    public var archived: Bool
    public var hasUnread: Bool
    public var lastStoppedAt: Date?
    public var lastError: String?
    public var lastStatus: WatchedSessionStatus?
    public var lastSenderIsArchon: Bool
    public var startedByArchon: Bool
    public var routeEndpointID: String?
    public var routeProvider: String?
    public var routeLabel: String?
    public let createdAt: Date
    public var updatedAt: Date

    public init(
        id: String = UUID().uuidString,
        title: String = "New Local Chat",
        engineID: EngineID? = nil,
        modelID: String? = nil,
        mode: CodingAgentMode = .agent,
        workspacePath: String? = nil,
        executionTarget: StudioExecutionTarget? = nil,
        cloudProjectID: String? = nil,
        cloudTaskKey: String? = nil,
        messages: [LocalChatMessage] = [],
        pinned: Bool = false,
        archived: Bool = false,
        hasUnread: Bool = false,
        lastStoppedAt: Date? = nil,
        lastError: String? = nil,
        lastStatus: WatchedSessionStatus? = nil,
        lastSenderIsArchon: Bool = false,
        startedByArchon: Bool = false,
        routeEndpointID: String? = nil,
        routeProvider: String? = nil,
        routeLabel: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.engineID = engineID
        self.modelID = modelID
        self.mode = mode
        self.workspacePath = workspacePath
        self.executionTarget = executionTarget
        self.cloudProjectID = cloudProjectID
        self.cloudTaskKey = cloudTaskKey
        self.messages = messages
        self.pinned = pinned
        self.archived = archived
        self.hasUnread = hasUnread
        self.lastStoppedAt = lastStoppedAt
        self.lastError = lastError
        self.lastStatus = lastStatus
        self.lastSenderIsArchon = lastSenderIsArchon
        self.startedByArchon = startedByArchon
        self.routeEndpointID = routeEndpointID
        self.routeProvider = routeProvider
        self.routeLabel = routeLabel
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, engineID, modelID, mode, workspacePath, executionTarget
        case cloudProjectID, cloudTaskKey, messages, pinned, archived, hasUnread, lastStoppedAt, lastError
        case lastStatus, lastSenderIsArchon, startedByArchon, routeEndpointID
        case routeProvider, routeLabel, createdAt, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.title = try c.decodeIfPresent(String.self, forKey: .title) ?? "New Local Chat"
        self.engineID = try c.decodeIfPresent(EngineID.self, forKey: .engineID)
        self.modelID = try c.decodeIfPresent(String.self, forKey: .modelID)
        self.mode = try c.decodeIfPresent(CodingAgentMode.self, forKey: .mode) ?? .agent
        self.workspacePath = try c.decodeIfPresent(String.self, forKey: .workspacePath)
        self.executionTarget = try c.decodeIfPresent(StudioExecutionTarget.self, forKey: .executionTarget)
        self.cloudProjectID = try c.decodeIfPresent(String.self, forKey: .cloudProjectID)
        self.cloudTaskKey = try c.decodeIfPresent(String.self, forKey: .cloudTaskKey)
        self.messages = try c.decodeIfPresent([LocalChatMessage].self, forKey: .messages) ?? []
        self.pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        self.archived = try c.decodeIfPresent(Bool.self, forKey: .archived) ?? false
        self.hasUnread = try c.decodeIfPresent(Bool.self, forKey: .hasUnread) ?? false
        self.lastStoppedAt = try c.decodeIfPresent(Date.self, forKey: .lastStoppedAt)
        self.lastError = try c.decodeIfPresent(String.self, forKey: .lastError)
        self.lastStatus = try c.decodeIfPresent(WatchedSessionStatus.self, forKey: .lastStatus)
        self.lastSenderIsArchon = try c.decodeIfPresent(Bool.self, forKey: .lastSenderIsArchon) ?? false
        self.startedByArchon = try c.decodeIfPresent(Bool.self, forKey: .startedByArchon) ?? false
        self.routeEndpointID = try c.decodeIfPresent(String.self, forKey: .routeEndpointID)
        self.routeProvider = try c.decodeIfPresent(String.self, forKey: .routeProvider)
        self.routeLabel = try c.decodeIfPresent(String.self, forKey: .routeLabel)
        self.createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        self.updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? self.createdAt
    }

    /// Last non-empty user or assistant snippet for sidebar previews.
    public var previewText: String {
        guard let last = messages.last(where: { !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
            return "No messages yet"
        }
        let collapsed = last.content.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return collapsed.count > 100 ? String(collapsed.prefix(99)) + "…" : collapsed
    }
}

/// Lightweight atomic JSON persistence for offline local chats & coding agent sessions
/// (`~/Library/Application Support/MaiaChat/local-sessions.json`).
public actor LocalSessionStore {
    private struct Envelope: Codable {
        var version: Int = 1
        var sessions: [LocalSession]
    }

    public let fileURL: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private var cached: [LocalSession]?

    public static var defaultFileURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support", directoryHint: .isDirectory)
        return appSupport
            .appending(path: "MaiaChat", directoryHint: .isDirectory)
            .appending(path: "local-sessions.json")
    }

    public init(fileURL: URL = LocalSessionStore.defaultFileURL) {
        self.fileURL = fileURL
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        self.encoder = enc

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        self.decoder = dec
    }

    /// Loads all saved local sessions sorted most-recently-updated first.
    public func loadAll() -> [LocalSession] {
        if let cached { return sort(cached) }
        guard let data = try? Data(contentsOf: fileURL),
              let envelope = try? decoder.decode(Envelope.self, from: data) else {
            cached = []
            return []
        }
        let sorted = sort(envelope.sessions)
        cached = sorted
        return sorted
    }

    public func session(id: String) -> LocalSession? {
        loadAll().first { $0.id == id }
    }

    @discardableResult
    public func createSession(
        title: String = "New Local Chat",
        engineID: EngineID? = nil,
        modelID: String? = nil,
        mode: CodingAgentMode = .agent,
        workspacePath: String? = nil,
        executionTarget: StudioExecutionTarget? = nil,
        cloudProjectID: String? = nil,
        cloudTaskKey: String? = nil,
        pinned: Bool = false,
        startedByArchon: Bool = false
    ) throws -> LocalSession {
        let session = LocalSession(
            title: title,
            engineID: engineID,
            modelID: modelID,
            mode: mode,
            workspacePath: workspacePath,
            executionTarget: executionTarget,
            cloudProjectID: cloudProjectID,
            cloudTaskKey: cloudTaskKey,
            pinned: pinned,
            startedByArchon: startedByArchon
        )
        try upsert(session)
        return session
    }

    public func upsert(_ session: LocalSession) throws {
        var all = loadAll()
        var updated = session
        updated.updatedAt = Date()
        if let idx = all.firstIndex(where: { $0.id == updated.id }) {
            all[idx] = updated
        } else {
            all.insert(updated, at: 0)
        }
        try persist(sort(all))
    }

    @discardableResult
    public func appendMessage(_ message: LocalChatMessage, toSessionID id: String) throws -> LocalSession {
        var all = loadAll()
        if let idx = all.firstIndex(where: { $0.id == id }) {
            var session = all[idx]
            session.messages.append(message)
            if session.title == "New Local Chat", message.role == .user {
                let firstLine = message.content.split(whereSeparator: \.isNewline).first.map(String.init) ?? message.content
                let trimmed = firstLine.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    session.title = trimmed.count > 48 ? String(trimmed.prefix(47)) + "…" : trimmed
                }
            }
            session.updatedAt = Date()
            all[idx] = session
            try persist(sort(all))
            return session
        } else {
            var session = LocalSession(id: id, messages: [message])
            if message.role == .user {
                let trimmed = message.content.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    session.title = trimmed.count > 48 ? String(trimmed.prefix(47)) + "…" : trimmed
                }
            }
            all.insert(session, at: 0)
            try persist(sort(all))
            return session
        }
    }

    public func deleteSession(id: String) throws {
        var all = loadAll()
        all.removeAll { $0.id == id }
        try persist(all)
    }

    public func clearAll() throws {
        try persist([])
    }

    private func sort(_ list: [LocalSession]) -> [LocalSession] {
        list.sorted { $0.updatedAt > $1.updatedAt }
    }

    private func persist(_ sessions: [LocalSession]) throws {
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try encoder.encode(Envelope(sessions: sessions))
        try data.write(to: fileURL, options: .atomic)
        cached = sessions
    }
}

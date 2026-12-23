import Foundation

/// Complete persisted bundle for Archon stored atomically under
/// `~/Library/Application Support/MaiaChat/archon/archon-store.json` (or an isolated test directory).
public struct ArchonStoreSnapshot: Codable, Sendable {
    public var version: Int = 1
    public var config: ArchonConfig
    public var runtime: ArchonRuntimeState
    public var learned: ArchonLearnedState
    public var logs: [ArchonLogEntry]
    public var messages: [ArchonChatMessage]
    public var proposals: [ArchonProposal]
    public var scans: [ArchonScanCard]
    public var upskill: ArchonUpskillState

    public init(
        config: ArchonConfig = ArchonConfig(),
        runtime: ArchonRuntimeState = ArchonRuntimeState(),
        learned: ArchonLearnedState = ArchonLearnedState(),
        logs: [ArchonLogEntry] = [],
        messages: [ArchonChatMessage] = [],
        proposals: [ArchonProposal] = [],
        scans: [ArchonScanCard] = [],
        upskill: ArchonUpskillState = ArchonUpskillState()
    ) {
        self.config = config
        self.runtime = runtime
        self.learned = learned
        self.logs = logs
        self.messages = messages
        self.proposals = proposals
        self.scans = scans
        self.upskill = upskill
    }
}

/// Atomic disk persistence & external CLI transcript reader (read-only) for Archon.
public actor ArchonPersistenceStore {
    public static let maxStoredLogs = 500
    public static let maxStoredMessages = 300
    public static let maxStoredProposals = 100
    public static let maxStoredScans = 12

    public let fileURL: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public static var defaultFileURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support", directoryHint: .isDirectory)
        return appSupport
            .appending(path: "MaiaChat/archon", directoryHint: .isDirectory)
            .appending(path: "archon-store.json")
    }

    public init(fileURL: URL = ArchonPersistenceStore.defaultFileURL) {
        self.fileURL = fileURL
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        self.encoder = enc

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        self.decoder = dec
    }

    public func load() -> ArchonStoreSnapshot {
        guard let data = try? Data(contentsOf: fileURL),
              let snapshot = try? decoder.decode(ArchonStoreSnapshot.self, from: data) else {
            return ArchonStoreSnapshot()
        }
        return snapshot
    }

    public func save(_ snapshot: ArchonStoreSnapshot) throws {
        var trimmed = snapshot
        if trimmed.logs.count > Self.maxStoredLogs {
            trimmed.logs = Array(trimmed.logs.prefix(Self.maxStoredLogs))
        }
        if trimmed.messages.count > Self.maxStoredMessages {
            trimmed.messages = Array(trimmed.messages.suffix(Self.maxStoredMessages))
        }
        if trimmed.proposals.count > Self.maxStoredProposals {
            trimmed.proposals = Array(trimmed.proposals.prefix(Self.maxStoredProposals))
        }
        if trimmed.scans.count > Self.maxStoredScans {
            trimmed.scans = Array(trimmed.scans.prefix(Self.maxStoredScans))
        }
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try encoder.encode(trimmed)
        try data.write(to: fileURL, options: .atomic)
    }

    /// Builds a compact digest of recent real user prompts across MaiaChat local sessions
    /// (plus optional read-only excerpts from local Claude Code / Codex transcripts if present).
    public static func buildHistoryScanDigest(
        localSessions: [LocalSession],
        includeExternalCLITranscripts: Bool = true,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> (digest: String, scannedSessions: Int, projectNames: [String]) {
        struct ThreadRow {
            let project: String
            let title: String
            let updatedAt: Date
            let userMessages: [String]
        }

        var rows: [ThreadRow] = []
        for session in localSessions.sorted(by: { $0.updatedAt > $1.updatedAt }).prefix(40) {
            let humanPrompts = session.messages.compactMap { msg -> String? in
                guard msg.role == .user else { return nil }
                if let author = msg.authorLabel, author.localizedCaseInsensitiveContains("archon") {
                    return nil
                }
                let cleaned = ArchonPromptBuilder.oneLine(msg.content)
                guard !ArchonPromptBuilder.isFillerMessage(cleaned) else { return nil }
                return cleaned.count > 240 ? String(cleaned.prefix(239)) + "…" : cleaned
            }
            guard !humanPrompts.isEmpty else { continue }
            let projectName = session.workspacePath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Workspace"
            let kept: [String] = humanPrompts.count <= 7
                ? humanPrompts
                : [humanPrompts[0]] + Array(humanPrompts.suffix(6))
            rows.append(ThreadRow(
                project: projectName,
                title: ArchonPromptBuilder.oneLine(session.title),
                updatedAt: session.updatedAt,
                userMessages: kept
            ))
        }

        if includeExternalCLITranscripts {
            let external = readExternalCLISteeringSamples(homeDirectory: homeDirectory, maxSessions: 12)
            for ext in external {
                rows.append(ThreadRow(
                    project: ext.project,
                    title: ext.title,
                    updatedAt: ext.updatedAt,
                    userMessages: ext.messages
                ))
            }
        }

        // Promote repeated prompts across threads so recurring workflows jump out immediately.
        var freq: [String: (count: Int, sample: String)] = [:]
        for row in rows {
            for msg in row.userMessages {
                let key = msg.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
                guard key.count >= 12 else { continue }
                if let existing = freq[key] {
                    freq[key] = (existing.count + 1, existing.sample)
                } else {
                    freq[key] = (1, msg)
                }
            }
        }
        let repeated = freq.values.filter { $0.count >= 2 }.sorted { $0.count > $1.count }.prefix(12)
        var sections: [String] = []
        if !repeated.isEmpty {
            let lines = repeated.map { "- (×\($0.count)) \($0.sample)" }.joined(separator: "\n")
            sections.append("Repeated user prompts:\n\(lines)")
        }

        var charBudget = 10_000
        var projects: Set<String> = []
        var includedCount = 0
        for row in rows.sorted(by: { $0.updatedAt > $1.updatedAt }) {
            let numbered = row.userMessages.enumerated().map { "  \($0.offset + 1). \($0.element)" }.joined(separator: "\n")
            let block = "[\(row.project)] \"\(row.title)\"\n\(numbered)"
            if block.count > charBudget && includedCount >= 3 { break }
            sections.append(block)
            projects.insert(row.project)
            charBudget -= block.count
            includedCount += 1
        }

        return (sections.joined(separator: "\n\n"), includedCount, projects.sorted())
    }

    /// Best-effort read-only scan of recent `~/.codex/sessions` or `~/.claude/projects` JSONL transcripts
    /// so new MaiaChat users can bootstrap Archon learnings from existing local agent history.
    private static func readExternalCLISteeringSamples(
        homeDirectory: URL,
        maxSessions: Int
    ) -> [(project: String, title: String, updatedAt: Date, messages: [String])] {
        let fm = FileManager.default
        let roots: [(source: String, url: URL)] = [
            ("Claude Code", homeDirectory.appending(path: ".claude/projects", directoryHint: .isDirectory)),
            ("Codex", homeDirectory.appending(path: ".codex/sessions", directoryHint: .isDirectory)),
        ]
        var jsonlFiles: [(source: String, url: URL, mtime: Date)] = []
        for root in roots {
            guard fm.fileExists(atPath: root.url.path),
                  let enumerator = fm.enumerator(
                    at: root.url,
                    includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
                    options: [.skipsHiddenFiles]
                  ) else {
                continue
            }
            var inspected = 0
            while let fileURL = enumerator.nextObject() as? URL, inspected < 300 {
                inspected += 1
                guard fileURL.pathExtension.lowercased() == "jsonl" else { continue }
                let values = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
                let size = values?.fileSize ?? 0
                guard size > 200 && size < 4_000_000 else { continue }
                jsonlFiles.append((root.source, fileURL, values?.contentModificationDate ?? .distantPast))
            }
        }

        var out: [(project: String, title: String, updatedAt: Date, messages: [String])] = []
        for entry in jsonlFiles.sorted(by: { $0.mtime > $1.mtime }).prefix(maxSessions) {
            guard let text = try? String(contentsOf: entry.url, encoding: .utf8) else { continue }
            var extracted: [String] = []
            for rawLine in text.split(whereSeparator: \.isNewline).prefix(400) {
                guard let data = rawLine.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    continue
                }
                if let msgText = extractUserTextFromExternalJSONL(obj),
                   !ArchonPromptBuilder.isFillerMessage(msgText) {
                    let clipped = msgText.count > 220 ? String(msgText.prefix(219)) + "…" : msgText
                    extracted.append(clipped)
                    if extracted.count >= 6 { break }
                }
            }
            if !extracted.isEmpty {
                let title = String(extracted[0].prefix(48))
                out.append((entry.source, title, entry.mtime, extracted))
            }
        }
        return out
    }

    private static func extractUserTextFromExternalJSONL(_ obj: [String: Any]) -> String? {
        // Claude Code format: { "type": "user", "message": { "role": "user", "content": "..." | [...] } }
        if (obj["type"] as? String) == "user",
           let message = obj["message"] as? [String: Any] {
            if let str = message["content"] as? String {
                let line = ArchonPromptBuilder.oneLine(str)
                return line.hasPrefix("<") ? nil : line
            }
            if let parts = message["content"] as? [[String: Any]] {
                let joined = parts.compactMap { ($0["type"] as? String) == "text" ? ($0["text"] as? String) : nil }.joined(separator: " ")
                let line = ArchonPromptBuilder.oneLine(joined)
                return line.isEmpty || line.hasPrefix("<") ? nil : line
            }
        }
        // Codex format: { "type": "response_item", "payload": { "role": "user", "content": [...] } }
        if let payload = obj["payload"] as? [String: Any],
           (payload["role"] as? String) == "user",
           let parts = payload["content"] as? [[String: Any]] {
            let joined = parts.compactMap { $0["text"] as? String }.joined(separator: " ")
            let line = ArchonPromptBuilder.oneLine(joined)
            return line.isEmpty || line.hasPrefix("<") ? nil : line
        }
        return nil
    }
}

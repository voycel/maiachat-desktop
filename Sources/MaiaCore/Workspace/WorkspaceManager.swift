import Foundation
import os

/// Persisted recent local workspace directory bookmark.
public struct WorkspaceBookmark: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let path: String
    public var lastOpenedAt: Date

    public init(id: String? = nil, name: String? = nil, path: String, lastOpenedAt: Date = Date()) {
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
        self.id = id ?? standardized
        self.path = standardized
        self.name = name ?? URL(fileURLWithPath: standardized).lastPathComponent
        self.lastOpenedAt = lastOpenedAt
    }

    public var url: URL { URL(fileURLWithPath: path, isDirectory: true) }
}

/// Tree node representing a file or directory inside a workspace.
public struct WorkspaceFileNode: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let name: String
    public let relativePath: String
    public let fullPath: String
    public let isDirectory: Bool
    public let sizeBytes: Int64?
    public let children: [WorkspaceFileNode]?

    public init(
        relativePath: String,
        fullPath: String,
        name: String,
        isDirectory: Bool,
        sizeBytes: Int64? = nil,
        children: [WorkspaceFileNode]? = nil
    ) {
        self.id = relativePath
        self.name = name
        self.relativePath = relativePath
        self.fullPath = fullPath
        self.isDirectory = isDirectory
        self.sizeBytes = sizeBytes
        self.children = children
    }
}

/// Semantic change classification parsed from `git status --porcelain=v1`.
public enum GitFileChangeKind: String, Codable, Hashable, Sendable {
    case modified
    case added
    case deleted
    case renamed
    case copied
    case untracked
    case conflicted
}

/// One changed path reported by `git status --porcelain=v1`.
public struct GitFileStatus: Identifiable, Hashable, Codable, Sendable {
    public var id: String { path }
    public let path: String
    public let originalPath: String?
    public let indexStatus: String
    public let workTreeStatus: String
    public let kind: GitFileChangeKind

    public init(
        path: String,
        originalPath: String? = nil,
        indexStatus: String,
        workTreeStatus: String,
        kind: GitFileChangeKind
    ) {
        self.path = path
        self.originalPath = originalPath
        self.indexStatus = indexStatus
        self.workTreeStatus = workTreeStatus
        self.kind = kind
    }

    public var isStaged: Bool {
        indexStatus != " " && indexStatus != "?" && !indexStatus.isEmpty
    }

    public var isUnstaged: Bool {
        workTreeStatus != " " && !workTreeStatus.isEmpty
    }
}

/// One worktree parsed from `git worktree list --porcelain`.
public struct GitWorktree: Identifiable, Hashable, Codable, Sendable {
    public var id: String { path }
    public let path: String
    public let head: String?
    public let branch: String?
    public let isBare: Bool
    public let isDetached: Bool
    public let isMain: Bool

    public init(
        path: String,
        head: String? = nil,
        branch: String? = nil,
        isBare: Bool = false,
        isDetached: Bool = false,
        isMain: Bool = false
    ) {
        self.path = path
        self.head = head
        self.branch = branch
        self.isBare = isBare
        self.isDetached = isDetached
        self.isMain = isMain
    }

    public var displayName: String {
        branch ?? URL(fileURLWithPath: path).lastPathComponent
    }
}

/// Combined git branch, dirty file list, and worktree inventory for a local workspace.
public struct GitStatusSnapshot: Hashable, Codable, Sendable {
    public let isGitRepository: Bool
    public let branch: String?
    public let files: [GitFileStatus]
    public let worktrees: [GitWorktree]

    public init(
        isGitRepository: Bool,
        branch: String? = nil,
        files: [GitFileStatus] = [],
        worktrees: [GitWorktree] = []
    ) {
        self.isGitRepository = isGitRepository
        self.branch = branch
        self.files = files
        self.worktrees = worktrees
    }

    public var dirtyCount: Int { files.count }
    public var isClean: Bool { files.isEmpty }
}

/// Diff summary counts extracted from unified git diff text.
public struct GitDiffSummary: Hashable, Codable, Sendable {
    public let filesChanged: Int
    public let insertions: Int
    public let deletions: Int

    public init(filesChanged: Int, insertions: Int, deletions: Int) {
        self.filesChanged = filesChanged
        self.insertions = insertions
        self.deletions = deletions
    }
}

public enum WorkspaceError: LocalizedError, Sendable {
    case directoryNotFound(String)
    case invalidProjectName(String)
    case gitFailed(String)
    case fileTooLarge(String, Int)
    case commandFailed(exitCode: Int32, message: String)

    public var errorDescription: String? {
        switch self {
        case .directoryNotFound(let path):
            return "Workspace folder not found: \(path)"
        case .invalidProjectName(let name):
            return "Invalid project name: \(name)"
        case .gitFailed(let msg):
            return "Git error: \(msg)"
        case .fileTooLarge(let path, let bytes):
            return "File \(path) exceeds read limit (\(bytes) bytes)."
        case .commandFailed(let code, let msg):
            return "Command exited with status \(code)\(msg.isEmpty ? "" : ": \(msg)")"
        }
    }
}

/// Pure parsers for git porcelain & diff outputs (unit-testable offline).
public enum GitOutputParser {
    /// Parses `git status --porcelain=v1` output into typed `[GitFileStatus]`.
    public static func parsePorcelainV1Status(_ output: String) -> [GitFileStatus] {
        var results: [GitFileStatus] = []
        for rawLine in output.components(separatedBy: .newlines) {
            guard rawLine.count >= 4 else { continue }
            let chars = Array(rawLine)
            let x = String(chars[0])
            let y = String(chars[1])
            guard chars[2] == " " else { continue }

            let rest = String(chars[3...])
            var path = unquoteGitPath(rest)
            var originalPath: String?

            if (x == "R" || x == "C" || y == "R" || y == "C"),
               let arrowRange = rest.range(of: " -> ") {
                originalPath = unquoteGitPath(String(rest[..<arrowRange.lowerBound]))
                path = unquoteGitPath(String(rest[arrowRange.upperBound...]))
            }

            let kind = classify(index: x, workTree: y)
            results.append(GitFileStatus(
                path: path,
                originalPath: originalPath,
                indexStatus: x,
                workTreeStatus: y,
                kind: kind
            ))
        }
        return results
    }

    /// Parses `git worktree list --porcelain` output into `[GitWorktree]`.
    public static func parseWorktreeListPorcelain(_ output: String) -> [GitWorktree] {
        let blocks = output
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var worktrees: [GitWorktree] = []
        for (idx, block) in blocks.enumerated() {
            var path: String?
            var head: String?
            var branch: String?
            var isBare = false
            var isDetached = false

            for line in block.components(separatedBy: .newlines) {
                if line.hasPrefix("worktree ") {
                    path = String(line.dropFirst("worktree ".count))
                } else if line.hasPrefix("HEAD ") {
                    head = String(line.dropFirst("HEAD ".count))
                } else if line.hasPrefix("branch ") {
                    let ref = String(line.dropFirst("branch ".count))
                    branch = ref.hasPrefix("refs/heads/") ? String(ref.dropFirst("refs/heads/".count)) : ref
                } else if line == "bare" {
                    isBare = true
                } else if line == "detached" {
                    isDetached = true
                }
            }

            if let path {
                worktrees.append(GitWorktree(
                    path: path,
                    head: head,
                    branch: branch,
                    isBare: isBare,
                    isDetached: isDetached,
                    isMain: idx == 0
                ))
            }
        }
        return worktrees
    }

    /// Computes files changed, insertions, and deletions from unified `git diff` output.
    public static func parseDiffSummary(_ diff: String) -> GitDiffSummary {
        var files = 0
        var insertions = 0
        var deletions = 0
        for line in diff.components(separatedBy: .newlines) {
            if line.hasPrefix("diff --git ") {
                files += 1
            } else if line.hasPrefix("+") && !line.hasPrefix("+++") {
                insertions += 1
            } else if line.hasPrefix("-") && !line.hasPrefix("---") {
                deletions += 1
            }
        }
        return GitDiffSummary(filesChanged: files, insertions: insertions, deletions: deletions)
    }

    private static func classify(index x: String, workTree y: String) -> GitFileChangeKind {
        let pair = x + y
        if pair == "??" { return .untracked }
        if pair == "UU" || pair == "AA" || pair == "DD" || x == "U" || y == "U" { return .conflicted }
        if x == "R" || y == "R" { return .renamed }
        if x == "C" || y == "C" { return .copied }
        if x == "D" || y == "D" { return .deleted }
        if x == "A" || y == "A" { return .added }
        return .modified
    }

    private static func unquoteGitPath(_ raw: String) -> String {
        guard raw.hasPrefix("\""), raw.hasSuffix("\""), raw.count >= 2 else { return raw }
        let inner = String(raw.dropFirst().dropLast())
        return inner
            .replacingOccurrences(of: "\\\"", with: "\"")
            .replacingOccurrences(of: "\\\\", with: "\\")
    }
}

/// Manages local workspace bookmarks, fast ignored-aware file tree scanning, git status/branch/worktrees/diff,
/// and streaming shell execution for the embedded coding terminal.
public actor WorkspaceManager {
    public static let defaultBookmarksKey = "com.maiachat.mac.recentWorkspaces.v1"
    public static let defaultCloudProjectsKey = "com.maiachat.mac.cloudProjects.v1"
    public static let maxRecentWorkspaces = 20
    public static let maxCloudProjects = 50

    public static let defaultIgnoredNames: Set<String> = [
        ".git",
        "node_modules",
        ".next",
        ".build",
        "target",
        ".swiftpm",
        "DerivedData",
        "__pycache__",
        ".venv",
        "dist",
        ".DS_Store",
    ]

    private let defaultsSuiteName: String?
    private let bookmarksKey: String
    private let cloudProjectsKey: String

    public init(
        defaultsSuiteName: String? = nil,
        bookmarksKey: String = WorkspaceManager.defaultBookmarksKey,
        cloudProjectsKey: String = WorkspaceManager.defaultCloudProjectsKey
    ) {
        self.defaultsSuiteName = defaultsSuiteName
        self.bookmarksKey = bookmarksKey
        self.cloudProjectsKey = cloudProjectsKey
    }

    /// Default parent folder for newly created projects (`~/Desktop`).
    public static var defaultProjectsParentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Desktop", directoryHint: .isDirectory)
            .standardizedFileURL
    }

    /// Returns true for internal agent/QA scratch directories that should never surface as user projects.
    public static func isInternalAgentDirectory(_ path: String) -> Bool {
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
        return standardized.contains("/.gemini/antigravity/brain/")
            || standardized.hasSuffix("/.gemini/antigravity/brain")
            || standardized.contains("/.claude/worktrees/")
            || standardized.hasSuffix("/.claude/worktrees")
    }

    // MARK: - Recent Workspace Bookmarks

    public func recentWorkspaces() -> [WorkspaceBookmark] {
        let defaults = userDefaults()
        guard let data = defaults.data(forKey: bookmarksKey),
              let decoded = try? JSONDecoder().decode([WorkspaceBookmark].self, from: data) else {
            return []
        }
        return decoded
            .filter { !Self.isInternalAgentDirectory($0.path) }
            .sorted { $0.lastOpenedAt > $1.lastOpenedAt }
    }

    @discardableResult
    public func addWorkspace(_ url: URL) -> WorkspaceBookmark {
        let standardized = url.standardizedFileURL.path
        let bookmark = WorkspaceBookmark(path: standardized, lastOpenedAt: Date())
        guard !Self.isInternalAgentDirectory(standardized) else {
            return bookmark
        }
        var list = recentWorkspaces()
        list.removeAll { $0.path == standardized }
        list.insert(bookmark, at: 0)
        if list.count > Self.maxRecentWorkspaces {
            list = Array(list.prefix(Self.maxRecentWorkspaces))
        }
        saveBookmarks(list)
        return bookmark
    }

    public func removeWorkspace(_ url: URL) {
        removeWorkspace(path: url.standardizedFileURL.path)
    }

    public func removeWorkspace(path: String) {
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
        var list = recentWorkspaces()
        list.removeAll { $0.path == standardized }
        saveBookmarks(list)
    }

    /// Creates a new project directory inside `parentDirectory`, seeds a minimal `README.md` if empty,
    /// optionally runs `git init`, and registers the folder in `recentWorkspaces()`.
    public func createNewProject(
        name: String,
        parentDirectory: URL = WorkspaceManager.defaultProjectsParentURL,
        initializeGit: Bool = true
    ) async throws -> URL {
        let sanitized = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sanitized.isEmpty,
              sanitized != ".",
              sanitized != "..",
              !sanitized.contains(".."),
              !sanitized.contains("/"),
              !sanitized.contains("\\"),
              !sanitized.contains("\0") else {
            throw WorkspaceError.invalidProjectName(name)
        }

        let parent = parentDirectory.standardizedFileURL
        let projectURL = parent.appending(path: sanitized, directoryHint: .isDirectory).standardizedFileURL
        guard projectURL.deletingLastPathComponent().path == parent.path else {
            throw WorkspaceError.invalidProjectName(name)
        }

        try FileManager.default.createDirectory(at: projectURL, withIntermediateDirectories: true)

        let existingItems = (try? FileManager.default.contentsOfDirectory(atPath: projectURL.path)) ?? []
        if existingItems.isEmpty {
            let readme = "# \(sanitized)\n\nCreated with MaiaChat Code Studio.\n"
            try readme.write(to: projectURL.appending(path: "README.md"), atomically: true, encoding: .utf8)
        }

        if initializeGit {
            let gitDir = projectURL.appending(path: ".git")
            if !FileManager.default.fileExists(atPath: gitDir.path) {
                let (code, _, stderr) = await runGit(["init"], in: projectURL)
                guard code == 0 else {
                    throw WorkspaceError.gitFailed(stderr.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
        }

        _ = addWorkspace(projectURL)
        return projectURL
    }

    public func clearRecentWorkspaces() {
        saveBookmarks([])
    }

    // MARK: - Cloud Project Bookmarks

    public func cloudProjects() -> [CloudProjectBookmark] {
        let defaults = userDefaults()
        guard let data = defaults.data(forKey: cloudProjectsKey),
              let decoded = try? JSONDecoder().decode([CloudProjectBookmark].self, from: data) else {
            return []
        }
        return decoded
    }

    @discardableResult
    public func createCloudProject(name: String, gitRepoURL: String? = nil) -> CloudProjectBookmark {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName = trimmedName.isEmpty ? "Cloud Project" : trimmedName
        let slug = CloudProjectBookmark.sanitizeWorkspaceSlug(from: displayName)
        let cleanedGitRepo = gitRepoURL?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedGitRepo = (cleanedGitRepo?.isEmpty == false) ? cleanedGitRepo : nil
        let now = Date()

        var list = cloudProjects()
        let bookmark: CloudProjectBookmark
        if let existingIdx = list.firstIndex(where: { $0.workspaceSlug == slug }) {
            let existing = list.remove(at: existingIdx)
            bookmark = CloudProjectBookmark(
                id: existing.id,
                name: displayName,
                workspaceSlug: slug,
                gitRepoURL: normalizedGitRepo ?? existing.gitRepoURL,
                conversationId: existing.conversationId,
                lastTaskKey: existing.lastTaskKey,
                createdAt: existing.createdAt,
                lastOpenedAt: now
            )
        } else {
            bookmark = CloudProjectBookmark(
                name: displayName,
                workspaceSlug: slug,
                gitRepoURL: normalizedGitRepo,
                createdAt: now,
                lastOpenedAt: now
            )
        }

        list.insert(bookmark, at: 0)
        if list.count > Self.maxCloudProjects {
            list = Array(list.prefix(Self.maxCloudProjects))
        }
        saveCloudProjects(list)
        return bookmark
    }

    @discardableResult
    public func upsertCloudProject(_ project: CloudProjectBookmark) -> [CloudProjectBookmark] {
        var updated = project
        let rawSlug = project.workspaceSlug.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.workspaceSlug = CloudProjectBookmark.sanitizeWorkspaceSlug(from: rawSlug.isEmpty ? project.name : rawSlug)

        var list = cloudProjects()
        list.removeAll { $0.id == updated.id || $0.workspaceSlug == updated.workspaceSlug }
        list.insert(updated, at: 0)
        if list.count > Self.maxCloudProjects {
            list = Array(list.prefix(Self.maxCloudProjects))
        }
        saveCloudProjects(list)
        return list
    }

    public func removeCloudProject(id: String) {
        var list = cloudProjects()
        list.removeAll { $0.id == id }
        saveCloudProjects(list)
    }

    private func userDefaults() -> UserDefaults {
        defaultsSuiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }

    private func saveBookmarks(_ list: [WorkspaceBookmark]) {
        guard let data = try? JSONEncoder().encode(list) else { return }
        userDefaults().set(data, forKey: bookmarksKey)
    }

    private func saveCloudProjects(_ list: [CloudProjectBookmark]) {
        guard let data = try? JSONEncoder().encode(list) else { return }
        userDefaults().set(data, forKey: cloudProjectsKey)
    }

    // MARK: - File Tree & Reading

    /// Fast bounded recursive workspace file tree scanner skipping `.git`, `node_modules`, `.next`, `.build`, `target`, etc.
    public func scanFileTree(
        at rootURL: URL,
        maxDepth: Int = 5,
        maxEntries: Int = 2000,
        ignoredNames: Set<String> = WorkspaceManager.defaultIgnoredNames
    ) async throws -> [WorkspaceFileNode] {
        let root = rootURL.standardizedFileURL
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDir), isDir.boolValue else {
            throw WorkspaceError.directoryNotFound(root.path)
        }
        return await Task.detached(priority: .utility) {
            var count = 0
            return Self.buildNodes(
                dir: root,
                relativeBase: "",
                depth: maxDepth,
                maxEntries: maxEntries,
                entryCount: &count,
                ignoredNames: ignoredNames
            )
        }.value
    }

    /// Reads UTF-8 text of a file inside a workspace up to `maxBytes`.
    public func readFile(at fileURL: URL, maxBytes: Int = 512_000) async throws -> String {
        let url = fileURL.standardizedFileURL
        let values = try url.resourceValues(forKeys: [.fileSizeKey])
        if let size = values.fileSize, size > maxBytes {
            throw WorkspaceError.fileTooLarge(url.lastPathComponent, size)
        }
        return try String(contentsOf: url, encoding: .utf8)
    }

    private static func buildNodes(
        dir: URL,
        relativeBase: String,
        depth: Int,
        maxEntries: Int,
        entryCount: inout Int,
        ignoredNames: Set<String>
    ) -> [WorkspaceFileNode] {
        guard depth > 0, entryCount < maxEntries else { return [] }
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey],
            options: []
        ) else {
            return []
        }

        let sorted = items.sorted { lhs, rhs in
            let lDir = (try? lhs.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            let rDir = (try? rhs.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if lDir != rDir { return lDir && !rDir }
            return lhs.lastPathComponent.localizedCaseInsensitiveCompare(rhs.lastPathComponent) == .orderedAscending
        }

        var nodes: [WorkspaceFileNode] = []
        for item in sorted {
            if entryCount >= maxEntries { break }
            let name = item.lastPathComponent
            if ignoredNames.contains(name) { continue }

            let vals = try? item.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey])
            let isDir = (vals?.isDirectory ?? false) && !(vals?.isSymbolicLink ?? false)
            let rel = relativeBase.isEmpty ? name : "\(relativeBase)/\(name)"
            entryCount += 1

            if isDir {
                let children = depth > 1
                    ? buildNodes(
                        dir: item,
                        relativeBase: rel,
                        depth: depth - 1,
                        maxEntries: maxEntries,
                        entryCount: &entryCount,
                        ignoredNames: ignoredNames
                    )
                    : []
                nodes.append(WorkspaceFileNode(
                    relativePath: rel,
                    fullPath: item.path,
                    name: name,
                    isDirectory: true,
                    sizeBytes: nil,
                    children: children
                ))
            } else {
                nodes.append(WorkspaceFileNode(
                    relativePath: rel,
                    fullPath: item.path,
                    name: name,
                    isDirectory: false,
                    sizeBytes: vals?.fileSize.map(Int64.init),
                    children: nil
                ))
            }
        }
        return nodes
    }

    // MARK: - Git Integration

    /// Inspects git branch, porcelain status, and worktree list concurrently.
    public func gitStatus(at rootURL: URL) async -> GitStatusSnapshot {
        let root = rootURL.standardizedFileURL
        async let checkRepo = runGit(["rev-parse", "--is-inside-work-tree"], in: root)
        async let branchResult = runGit(["branch", "--show-current"], in: root)
        async let statusResult = runGit(["status", "--porcelain=v1"], in: root)
        async let worktreeResult = runGit(["worktree", "list", "--porcelain"], in: root)

        let (repoCode, repoOut, _) = await checkRepo
        guard repoCode == 0, repoOut.trimmingCharacters(in: .whitespacesAndNewlines) == "true" else {
            return GitStatusSnapshot(isGitRepository: false)
        }

        let (_, branchOut, _) = await branchResult
        let (_, statusOut, _) = await statusResult
        let (_, wtOut, _) = await worktreeResult

        var branch = branchOut.trimmingCharacters(in: .whitespacesAndNewlines)
        if branch.isEmpty {
            let (headCode, headOut, _) = await runGit(["rev-parse", "--short", "HEAD"], in: root)
            if headCode == 0 {
                branch = "HEAD@" + headOut.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        return GitStatusSnapshot(
            isGitRepository: true,
            branch: branch.isEmpty ? nil : branch,
            files: GitOutputParser.parsePorcelainV1Status(statusOut),
            worktrees: GitOutputParser.parseWorktreeListPorcelain(wtOut)
        )
    }

    /// Returns unified `git diff` (staged or unstaged, optionally scoped to one file path).
    /// For unstaged diffs, also synthesizes unified `+` diffs for untracked text files (<= 256 KB)
    /// so newly agent-created files appear cleanly in diff viewers.
    public func gitDiff(at rootURL: URL, staged: Bool = false, path: String? = nil) async throws -> String {
        let root = rootURL.standardizedFileURL
        var args = ["diff", "--no-color"]
        if staged { args.append("--cached") }
        if let path, !path.isEmpty {
            args += ["--", path]
        }
        let (code, stdout, stderr) = await runGit(args, in: root)
        guard code == 0 else {
            throw WorkspaceError.gitFailed(stderr.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        guard !staged else { return stdout }

        var lsArgs = ["ls-files", "--others", "--exclude-standard"]
        if let path, !path.isEmpty {
            lsArgs += ["--", path]
        }
        let (lsCode, lsOut, _) = await runGit(lsArgs, in: root)
        guard lsCode == 0 else { return stdout }

        let untrackedPaths = lsOut
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !Self.isSkippedDiffBinaryPath($0) }
            .prefix(25)

        guard !untrackedPaths.isEmpty else { return stdout }

        var combined = stdout
        for relPath in untrackedPaths {
            if let synthetic = Self.synthesizeUntrackedUnifiedDiff(rootURL: root, relativePath: relPath) {
                if !combined.isEmpty && !combined.hasSuffix("\n") {
                    combined += "\n"
                }
                combined += synthetic
            }
        }
        return combined
    }

    private static let skippedDiffBinarySuffixes: [String] = [
        ".db",
        ".db-wal",
        ".db-shm",
        ".sqlite",
        ".sqlite3",
        ".png",
        ".jpg",
        ".jpeg",
        ".webp",
        ".pdf",
        ".zip",
        ".icns",
    ]

    /// True when `relativePath` matches a known binary or SQLite WAL/SHM artifact that should never
    /// be dumped into a synthesized text diff.
    public static func isSkippedDiffBinaryPath(_ relativePath: String) -> Bool {
        let lower = relativePath.lowercased()
        return skippedDiffBinarySuffixes.contains { lower.hasSuffix($0) }
    }

    /// Synthesizes a clean unified `+` diff hunk for a newly created untracked text file (bounded to 256 KB).
    public static func synthesizeUntrackedUnifiedDiff(
        rootURL: URL,
        relativePath: String,
        maxBytes: Int = 256 * 1024
    ) -> String? {
        guard !isSkippedDiffBinaryPath(relativePath) else {
            return nil
        }
        let fileURL = rootURL.appending(path: relativePath)
        guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true,
              let size = values.fileSize,
              size <= maxBytes,
              let data = try? Data(contentsOf: fileURL) else {
            return nil
        }
        // Skip any file containing NUL bytes (binary / SQLite WAL / compiled assets).
        if data.contains(0) {
            return nil
        }
        guard let text = String(data: data, encoding: .utf8) else {
            return nil
        }
        var lines = text.components(separatedBy: "\n")
        if text.hasSuffix("\n") && !lines.isEmpty {
            lines.removeLast()
        }
        let lineCount = lines.count
        var out = """
        diff --git a/\(relativePath) b/\(relativePath)
        new file mode 100644
        --- /dev/null
        +++ b/\(relativePath)
        """
        if lineCount > 0 {
            out += "\n@@ -0,0 +1,\(lineCount) @@\n"
            out += lines.map { "+\($0)" }.joined(separator: "\n")
        }
        out += "\n"
        return out
    }

    /// Creates a new git worktree on `branch` at `path` (creating the branch if it does not yet exist).
    @discardableResult
    public func createWorktree(
        at rootURL: URL,
        branch: String,
        path: URL,
        baseRef: String? = nil
    ) async throws -> GitWorktree {
        let root = rootURL.standardizedFileURL
        let dest = path.standardizedFileURL
        let (branchExistsCode, _, _) = await runGit(["show-ref", "--verify", "--quiet", "refs/heads/\(branch)"], in: root)

        var args = ["worktree", "add"]
        if branchExistsCode == 0 {
            args += [dest.path, branch]
        } else {
            args += ["-b", branch, dest.path]
            if let baseRef, !baseRef.isEmpty {
                args.append(baseRef)
            }
        }

        let (code, _, stderr) = await runGit(args, in: root)
        guard code == 0 else {
            throw WorkspaceError.gitFailed(stderr.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        let snapshot = await gitStatus(at: root)
        if let found = snapshot.worktrees.first(where: {
            URL(fileURLWithPath: $0.path).resolvingSymlinksInPath().path == dest.resolvingSymlinksInPath().path
        }) {
            return found
        }
        return GitWorktree(path: dest.path, head: nil, branch: branch, isBare: false, isDetached: false, isMain: false)
    }

    /// Removes an existing linked worktree.
    public func removeWorktree(at rootURL: URL, worktreePath: URL, force: Bool = false) async throws {
        var args = ["worktree", "remove"]
        if force { args.append("--force") }
        args.append(worktreePath.standardizedFileURL.path)
        let (code, _, stderr) = await runGit(args, in: rootURL.standardizedFileURL)
        guard code == 0 else {
            throw WorkspaceError.gitFailed(stderr.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    // MARK: - Streaming Embedded Shell Runner

    /// Executes a shell command in `directory` and streams stdout/stderr lines in real time.
    /// Cancelling the consuming Swift `Task` gracefully terminates the child process.
    public func runCommand(
        _ command: String,
        in directory: URL,
        environment: [String: String] = [:]
    ) -> AsyncThrowingStream<String, Error> {
        let dir = directory.standardizedFileURL
        return AsyncThrowingStream { continuation in
            let processBox = OSAllocatedUnfairLock<Process?>(initialState: nil)

            let worker = Task.detached(priority: .userInitiated) {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/bin/zsh")
                process.arguments = ["-lc", command]
                process.currentDirectoryURL = dir

                var env = ProcessInfo.processInfo.environment
                let home = FileManager.default.homeDirectoryForCurrentUser.path
                env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:\(home)/.local/bin:\(home)/.omlx/bin:\(home)/.lmstudio/bin:" + (env["PATH"] ?? "/usr/bin:/bin")
                for (k, v) in environment {
                    env[k] = v
                }
                process.environment = env

                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = pipe
                process.standardInput = FileHandle.nullDevice

                let lineBuffer = OSAllocatedUnfairLock<String>(initialState: "")

                pipe.fileHandleForReading.readabilityHandler = { handle in
                    let data = handle.availableData
                    guard !data.isEmpty else { return }
                    let chunk = String(decoding: data, as: UTF8.self)
                    let linesToEmit = lineBuffer.withLock { buffer -> [String] in
                        buffer += chunk
                        let parts = buffer.components(separatedBy: "\n")
                        guard parts.count > 1 else { return [] }
                        buffer = parts.last ?? ""
                        return Array(parts.dropLast())
                    }
                    for line in linesToEmit {
                        continuation.yield(line.hasSuffix("\r") ? String(line.dropLast()) : line)
                    }
                }

                processBox.withLock { $0 = process }

                do {
                    try process.run()
                    process.waitUntilExit()
                    pipe.fileHandleForReading.readabilityHandler = nil

                    let remainingData = pipe.fileHandleForReading.readDataToEndOfFile()
                    let tailChunk = remainingData.isEmpty ? "" : String(decoding: remainingData, as: UTF8.self)
                    let finalLines = lineBuffer.withLock { buffer -> [String] in
                        buffer += tailChunk
                        let remaining = buffer
                        buffer = ""
                        guard !remaining.isEmpty else { return [] }
                        return remaining.components(separatedBy: "\n")
                    }
                    for (idx, line) in finalLines.enumerated() {
                        if idx == finalLines.count - 1 && line.isEmpty { continue }
                        continuation.yield(line.hasSuffix("\r") ? String(line.dropLast()) : line)
                    }

                    processBox.withLock { $0 = nil }

                    if process.terminationStatus == 0 || Task.isCancelled {
                        continuation.finish()
                    } else {
                        continuation.finish(throwing: WorkspaceError.commandFailed(
                            exitCode: process.terminationStatus,
                            message: ""
                        ))
                    }
                } catch {
                    pipe.fileHandleForReading.readabilityHandler = nil
                    processBox.withLock { $0 = nil }
                    continuation.finish(throwing: error)
                }
            }

            continuation.onTermination = { _ in
                worker.cancel()
                processBox.withLock { proc in
                    if let proc, proc.isRunning {
                        proc.terminate()
                    }
                }
            }
        }
    }

    // MARK: - Subprocess Helper

    private func runGit(_ arguments: [String], in directory: URL) async -> (Int32, String, String) {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
                process.arguments = arguments
                process.currentDirectoryURL = directory
                let outPipe = Pipe()
                let errPipe = Pipe()
                process.standardOutput = outPipe
                process.standardError = errPipe
                process.standardInput = FileHandle.nullDevice
                do {
                    try process.run()
                    let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                    let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    continuation.resume(returning: (
                        process.terminationStatus,
                        String(decoding: outData, as: UTF8.self),
                        String(decoding: errData, as: UTF8.self)
                    ))
                } catch {
                    continuation.resume(returning: (-1, "", error.localizedDescription))
                }
            }
        }
    }
}

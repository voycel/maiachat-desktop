import Foundation
import Testing
@testable import MaiaCore

struct WorkspaceManagerTests {
    @Test func shouldParseGitPorcelainV1StatusWorktreesAndDiffSummary() {
        let statusOutput = """
         M Sources/MaiaCore/Chat/ChatStream.swift
        M  Package.swift
        A  Sources/MaiaCore/NewFile.swift
        D  OldFile.swift
        R  OldName.swift -> NewName.swift
        ?? Untracked.md
        UU Conflict.swift
        """
        let files = GitOutputParser.parsePorcelainV1Status(statusOutput)
        #expect(files.count == 7)
        #expect(files[0].path == "Sources/MaiaCore/Chat/ChatStream.swift")
        #expect(files[0].kind == .modified && !files[0].isStaged && files[0].isUnstaged)
        #expect(files[1].path == "Package.swift")
        #expect(files[1].isStaged && !files[1].isUnstaged)
        #expect(files[2].kind == .added)
        #expect(files[3].kind == .deleted)
        #expect(files[4].kind == .renamed && files[4].originalPath == "OldName.swift" && files[4].path == "NewName.swift")
        #expect(files[5].kind == .untracked && !files[5].isStaged)
        #expect(files[6].kind == .conflicted)

        let worktreeOutput = """
        worktree /Users/testuser/repo
        HEAD 1111111111111111111111111111111111111111
        branch refs/heads/main

        worktree /Users/testuser/repo-wt
        HEAD 2222222222222222222222222222222222222222
        branch refs/heads/feat/local-engines

        worktree /Users/testuser/repo-detached
        HEAD 3333333333333333333333333333333333333333
        detached
        """
        let worktrees = GitOutputParser.parseWorktreeListPorcelain(worktreeOutput)
        #expect(worktrees.count == 3)
        #expect(worktrees[0].isMain && worktrees[0].branch == "main")
        #expect(!worktrees[1].isMain && worktrees[1].branch == "feat/local-engines")
        #expect(worktrees[2].isDetached && worktrees[2].branch == nil)

        let diffSample = """
        diff --git a/Foo.swift b/Foo.swift
        --- a/Foo.swift
        +++ b/Foo.swift
        @@ -1,3 +1,4 @@
         let a = 1
        -let b = 2
        +let b = 3
        +let c = 4
        """
        let summary = GitOutputParser.parseDiffSummary(diffSample)
        #expect(summary == GitDiffSummary(filesChanged: 1, insertions: 2, deletions: 1))
    }

    @Test func shouldPersistBookmarksAndScanFileTreeSkippingIgnoredDirectories() async throws {
        let suiteName = "com.maiachat.tests.ws.\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName) }

        let tmp = FileManager.default.temporaryDirectory.appending(path: "maia-ws-tree-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }

        try FileManager.default.createDirectory(at: tmp.appending(path: "Sources"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: tmp.appending(path: "node_modules/pkg"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: tmp.appending(path: ".git/objects"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: tmp.appending(path: ".build/debug"), withIntermediateDirectories: true)
        try Data("print(1)".utf8).write(to: tmp.appending(path: "Sources/App.swift"))
        try Data("ignored".utf8).write(to: tmp.appending(path: "node_modules/pkg/index.js"))

        let manager = WorkspaceManager(defaultsSuiteName: suiteName)
        let bm = await manager.addWorkspace(tmp)
        #expect(bm.name == tmp.lastPathComponent)
        #expect(await manager.recentWorkspaces().count == 1)

        let tree = try await manager.scanFileTree(at: tmp)
        #expect(tree.count == 1)
        #expect(tree.first?.name == "Sources")
        #expect(tree.first?.children?.first?.relativePath == "Sources/App.swift")

        await manager.removeWorkspace(path: tmp.path)
        #expect(await manager.recentWorkspaces().isEmpty)
    }

    @Test func shouldInspectRealGitRepoCreateWorktreeAndStreamShellCommand() async throws {
        let tmp = FileManager.default.temporaryDirectory.appending(path: "maia-git-real-\(UUID().uuidString)")
        let repo = tmp.appending(path: "repo", directoryHint: .isDirectory)
        let wtPath = tmp.appending(path: "wt-feature", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: tmp) }
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)

        let manager = WorkspaceManager()

        // Initialize a real git repo and make an initial commit using streaming shell runner.
        var initLines: [String] = []
        let initCmd = """
        git init -b main && \
        git config user.email "test@maiachat.local" && \
        git config user.name "MaiaTest" && \
        echo "hello" > README.md && \
        git add README.md && \
        git commit -m "init" && \
        echo "READY_MARKER"
        """
        for try await line in await manager.runCommand(initCmd, in: repo) {
            initLines.append(line)
        }
        #expect(initLines.contains("READY_MARKER"))

        // Modify README.md and verify gitStatus + gitDiff
        try Data("hello\nworld\n".utf8).write(to: repo.appending(path: "README.md"))
        let status = await manager.gitStatus(at: repo)
        #expect(status.isGitRepository)
        #expect(status.branch == "main")
        #expect(status.files.first?.path == "README.md")
        #expect(status.files.first?.kind == .modified)

        let diff = try await manager.gitDiff(at: repo)
        #expect(diff.contains("+world"))

        // P1-10: Untracked new files produce clean synthesized unified '+' diffs (both scoped and repo-wide)
        try Data("export const add = (a, b) => a + b;\n".utf8).write(to: repo.appending(path: "calc.mjs"))
        let untrackedScoped = try await manager.gitDiff(at: repo, staged: false, path: "calc.mjs")
        #expect(untrackedScoped.contains("diff --git a/calc.mjs b/calc.mjs"))
        #expect(untrackedScoped.contains("new file mode 100644"))
        #expect(untrackedScoped.contains("+++ b/calc.mjs"))
        #expect(untrackedScoped.contains("+export const add = (a, b) => a + b;"))

        let untrackedFull = try await manager.gitDiff(at: repo, staged: false)
        #expect(untrackedFull.contains("+world"))
        #expect(untrackedFull.contains("+export const add = (a, b) => a + b;"))

        // Staged diff must NOT include unstaged untracked files
        let stagedDiff = try await manager.gitDiff(at: repo, staged: true)
        #expect(!stagedDiff.contains("calc.mjs"))

        // Create a linked git worktree
        let wt = try await manager.createWorktree(at: repo, branch: "feat/demo", path: wtPath)
        #expect(wt.branch == "feat/demo")
        let afterStatus = await manager.gitStatus(at: repo)
        #expect(afterStatus.worktrees.count == 2)
    }

    @Test func shouldCreateNewProjectFilterInternalAgentPathsAndRemoveWorkspaceByURL() async throws {
        let suiteName = "com.maiachat.tests.ws.projects.\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName) }

        let tmpParent = FileManager.default.temporaryDirectory.appending(path: "maia-projects-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: tmpParent) }
        try FileManager.default.createDirectory(at: tmpParent, withIntermediateDirectories: true)

        #expect(WorkspaceManager.defaultProjectsParentURL.lastPathComponent == "Desktop")

        let manager = WorkspaceManager(defaultsSuiteName: suiteName)

        // Reject invalid/traversal project names
        for badName in ["", "   ", ".", "..", "../escape", "nested/path", "foo\\bar", "a..b"] {
            await #expect(throws: WorkspaceError.self) {
                _ = try await manager.createNewProject(name: badName, parentDirectory: tmpParent, initializeGit: false)
            }
        }

        // Create a real new project with README.md + git init
        let created = try await manager.createNewProject(name: "studio-demo", parentDirectory: tmpParent, initializeGit: true)
        #expect(created.lastPathComponent == "studio-demo")
        #expect(FileManager.default.fileExists(atPath: created.appending(path: "README.md").path))
        #expect(FileManager.default.fileExists(atPath: created.appending(path: ".git").path))
        let readmeText = try String(contentsOf: created.appending(path: "README.md"), encoding: .utf8)
        #expect(readmeText.contains("# studio-demo"))
        #expect(await manager.recentWorkspaces().map(\.path) == [created.standardizedFileURL.path])

        // Brain-path & Claude worktree hygiene: both addWorkspace() and pre-seeded UserDefaults must be filtered out
        let brainURL = URL(fileURLWithPath: "/Users/testuser/.gemini/antigravity/brain/abc-123/scratch/qa_demo")
        let claudeWTURL = URL(fileURLWithPath: "/Users/testuser/.claude/worktrees/temp-wt")
        _ = await manager.addWorkspace(brainURL)
        _ = await manager.addWorkspace(claudeWTURL)
        #expect(await manager.recentWorkspaces().map(\.path) == [created.standardizedFileURL.path])

        // Inject raw polluted bookmarks directly into UserDefaults to simulate pre-existing entries
        let polluted = [
            WorkspaceBookmark(path: created.path),
            WorkspaceBookmark(path: brainURL.path),
            WorkspaceBookmark(path: claudeWTURL.path),
        ]
        UserDefaults(suiteName: suiteName)?.set(try JSONEncoder().encode(polluted), forKey: WorkspaceManager.defaultBookmarksKey)
        let filtered = await manager.recentWorkspaces()
        #expect(filtered.count == 1)
        #expect(filtered.first?.path == created.standardizedFileURL.path)

        // Remove workspace by URL overload
        await manager.removeWorkspace(created)
        #expect(await manager.recentWorkspaces().isEmpty)
    }
}

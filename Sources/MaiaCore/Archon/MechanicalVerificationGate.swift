import Foundation

/// Ground-truth git snapshot gathered mechanically before trusting a child agent's completion claim.
public struct WorkspaceGitEvidence: Equatable, Sendable {
    public let isGitRepository: Bool
    public let changedFileCount: Int
    public let changedFilesPreview: [String]
    public let diffShortStat: String

    public init(
        isGitRepository: Bool,
        changedFileCount: Int,
        changedFilesPreview: [String],
        diffShortStat: String
    ) {
        self.isGitRepository = isGitRepository
        self.changedFileCount = changedFileCount
        self.changedFilesPreview = changedFilesPreview
        self.diffShortStat = diffShortStat
    }

    public static let empty = WorkspaceGitEvidence(
        isGitRepository: false,
        changedFileCount: 0,
        changedFilesPreview: [],
        diffShortStat: ""
    )
}

/// Deterministic mechanical verification engine for MaiaChat's Archon Policy Kernel.
/// Instead of blindly believing a coding agent's "All done!" text, inspects real `git status` / `git diff`
/// and runs a vetted, workspace-confined build/test check, catching false completions at Tier 0 (0 LLM tokens).
public enum MechanicalVerificationGate {
    /// Auto-detects the safest fast build/check command for a workspace (unless an explicit project override is configured).
    public static func detectVerificationCommand(
        workspaceURL: URL,
        projectName: String,
        customOverrides: [String: String] = [:]
    ) -> String? {
        let normalizedPath = workspaceURL.standardizedFileURL.path
        if let override = customOverrides[normalizedPath] ?? customOverrides[projectName] {
            let trimmed = override.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && ArchonSafetyGuard.isSafeBuildOrTestCommand(trimmed) {
                return trimmed
            }
        }

        let fm = FileManager.default
        if fm.fileExists(atPath: workspaceURL.appending(path: "Package.swift").path) {
            return "swift build"
        }
        if fm.fileExists(atPath: workspaceURL.appending(path: "Cargo.toml").path) {
            return "cargo check"
        }
        if fm.fileExists(atPath: workspaceURL.appending(path: "go.mod").path) {
            return "go test ./..."
        }
        let pkgJSON = workspaceURL.appending(path: "package.json")
        if let data = try? Data(contentsOf: pkgJSON),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let scripts = obj["scripts"] as? [String: Any] {
            if scripts["typecheck"] != nil { return "npm run typecheck" }
            if scripts["test"] != nil { return "npm test" }
            if scripts["build"] != nil { return "npm run build" }
        }
        if fm.fileExists(atPath: workspaceURL.appending(path: "pyproject.toml").path)
            || fm.fileExists(atPath: workspaceURL.appending(path: "pytest.ini").path) {
            return "pytest"
        }
        return nil
    }

    /// Captures exact `git status --porcelain` and `git diff --shortstat` evidence for a workspace.
    public static func inspectGitWorkspace(at workspaceURL: URL) async -> WorkspaceGitEvidence {
        guard FileManager.default.fileExists(atPath: workspaceURL.path) else {
            return .empty
        }
        let (checkCode, _) = await LocalAgentLoopRunner.runShellCommand(
            "git rev-parse --is-inside-work-tree",
            in: workspaceURL,
            timeoutSeconds: 4.0
        )
        guard checkCode == 0 else { return .empty }

        let (statusCode, statusOut) = await LocalAgentLoopRunner.runShellCommand(
            "git status --porcelain",
            in: workspaceURL,
            timeoutSeconds: 5.0
        )
        let lines = statusCode == 0
            ? statusOut.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            : []
        let files = lines.map { line -> String in
            if line.count > 3 {
                return String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            }
            return line
        }

        let (statCode, statOut) = await LocalAgentLoopRunner.runShellCommand(
            "git diff --shortstat",
            in: workspaceURL,
            timeoutSeconds: 5.0
        )
        let shortStat = statCode == 0
            ? statOut.trimmingCharacters(in: .whitespacesAndNewlines)
            : ""

        return WorkspaceGitEvidence(
            isGitRepository: true,
            changedFileCount: files.count,
            changedFilesPreview: Array(files.prefix(12)),
            diffShortStat: shortStat
        )
    }

    /// Executes a hard-safety-vetted verification command and returns an immutable `VerificationReceipt`.
    public static func verify(
        workspaceURL: URL,
        command: String,
        timeoutSeconds: TimeInterval = 45.0
    ) async -> VerificationReceipt? {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              ArchonSafetyGuard.matchHardBlockedShell(trimmed) == nil,
              ArchonSafetyGuard.isSafeBuildOrTestCommand(trimmed) else {
            return nil
        }
        guard FileManager.default.fileExists(atPath: workspaceURL.path) else { return nil }

        let git = await inspectGitWorkspace(at: workspaceURL)
        let t0 = Date()
        let (exitCode, output) = await LocalAgentLoopRunner.runShellCommand(
            trimmed,
            in: workspaceURL,
            timeoutSeconds: timeoutSeconds
        )
        let elapsedMs = Int(Date().timeIntervalSince(t0) * 1000.0)
        let clipped = clipOutputTail(output, maxChars: 1_200)

        return VerificationReceipt(
            command: trimmed,
            exitCode: exitCode,
            passed: exitCode == 0,
            changedFileCount: git.changedFileCount,
            changedFilesPreview: git.changedFilesPreview,
            outputExcerpt: clipped,
            durationMs: elapsedMs
        )
    }

    /// Formats deterministic failure feedback to send directly back to a child coding session (0 LLM tokens).
    public static func buildDeterministicFailureFeedback(receipt: VerificationReceipt) -> String {
        """
        [Archon Mechanical Verification Failed]
        Command `\(receipt.command)` exited with code \(receipt.exitCode) (\(receipt.durationMs) ms).
        Fix the error below before marking this task complete and re-run `\(receipt.command)` to verify:

        ```
        \(receipt.outputExcerpt)
        ```
        """
    }

    private static func clipOutputTail(_ raw: String, maxChars: Int) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > maxChars else { return trimmed }
        return "…\n" + String(trimmed.suffix(maxChars))
    }
}

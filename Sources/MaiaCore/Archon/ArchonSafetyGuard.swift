import Foundation

/// Deterministic hard safety boundary for Archon tool-approval delegation.
/// No LLM output or untrusted prompt-injection inside a child coding session can override these blocks.
public enum ArchonSafetyGuard {
    public enum Verdict: Equatable, Sendable {
        case safeReadOnly(reason: String)
        case safeWorkspaceMutation(reason: String)
        case safeWorkspaceBuildOrTest(reason: String)
        case blocked(reason: String)

        public var isBlocked: Bool {
            if case .blocked = self { return true }
            return false
        }

        public var summary: String {
            switch self {
            case .safeReadOnly(let r),
                 .safeWorkspaceMutation(let r),
                 .safeWorkspaceBuildOrTest(let r),
                 .blocked(let r):
                r
            }
        }
    }

    /// Hard-blocked shell patterns (destructive, privileged, production deploy, remote push, secret access, or pipe-to-shell).
    private static let hardBlockedShellPatterns: [(pattern: String, reason: String)] = [
        (#"(?i)\brm\s+-[a-z]*r[a-z]*f\b|\brm\s+-[a-z]*f[a-z]*r\b|\brm\s+--recursive\s+--force\b"#, "Recursive forced file deletion (`rm -rf`)"),
        (#"(?i)\bsudo\b|\bdoas\b|\bsu\s+"#, "Privileged root/sudo execution"),
        (#"(?i)\bgit\s+push\b[^\n]*(?:--force(?:-with-lease)?\b|\s-f\b)"#, "Force-pushing git history"),
        (#"(?i)\bgit\s+reset\s+--hard\b|\bgit\s+clean\s+-[a-z]*f"#, "Destructive git reset/clean discarding local work"),
        (#"(?i)\bdrop\s+(?:table|database|schema)\b|\btruncate\s+table\b|\bdelete\s+from\s+[a-z0-9_."`]+\s*(?:;|$)"#, "Destructive database operation"),
        (#"(?i)\b(?:curl|wget)\b[^\n|]*\|\s*(?:sudo\s+)?(?:sh|bash|zsh|python3?)\b"#, "Piping remote script directly into shell"),
        (#"(?i)\b(?:kubectl|helm|terraform|pulumi|flyctl|vercel|wrangler|railway)\b[^\n]*\b(?:apply|deploy|destroy|delete|push|publish|release)\b"#, "Production or infrastructure deployment mutation"),
        (#"(?i)\b(?:npm|pnpm|yarn|cargo|twine|gem)\s+publish\b|\bgh\s+release\s+create\b"#, "Public package or release publication"),
        (#"(?i)\bdocker\s+(?:system\s+prune|volume\s+(?:rm|prune)|compose\s+down\s+[^\n]*-v)\b"#, "Destructive Docker volume/system prune"),
        (#"(?i)\b(?:ssh|scp|rsync)\b[^\n]*@"#, "Remote host SSH/file transfer"),
        (#"(?i)(?:~/|\.ssh/|id_ed25519|id_rsa|\.aws/credentials|keychain|security\s+find-generic-password)"#, "Sensitive credential or SSH key access"),
        (#"(?i)\b(?:mkfs|dd\s+if=|diskutil\s+erase|shutdown|reboot|killall\s+-9)\b"#, "System-level destructive command"),
        (#"(?i)\bchmod\s+(?:-R\s+)?777\b"#, "Insecure recursive world-writable permissions"),
        (#">\s*/dev/(?!null\b)"#, "Direct device node write"),
    ]

    /// Safe developer build, test, lint, and inspection prefixes allowed under `.safeWorkspace` approval authority.
    private static let safeBuildTestPrefixes: [String] = [
        "swift test", "swift build", "swift package",
        "npm test", "npm run test", "npm run build", "npm run lint", "npm run typecheck", "npm run check",
        "pnpm test", "pnpm run test", "pnpm build", "pnpm run build", "pnpm lint", "pnpm typecheck",
        "yarn test", "yarn build", "yarn lint",
        "npx tsc", "npx vitest", "npx jest", "npx eslint", "npx prettier --check",
        "pytest", "python3 -m pytest", "python3 -m unittest", "ruff check", "mypy",
        "cargo test", "cargo check", "cargo clippy", "cargo build",
        "go test", "go build", "go vet",
        "git status", "git diff", "git log", "git branch", "git show", "git rev-parse",
        "ls ", "ls", "pwd", "wc ", "rg ", "grep ", "find ", "head ", "tail ", "cat ", "stat ",
        "xcodebuild test", "xcodebuild build", "make test", "make build",
    ]

    /// Sensitive filenames/paths that Archon must never auto-approve mutating or exfiltrating.
    private static let sensitivePathTokens: [String] = [
        ".env", ".ssh", "id_rsa", "id_ed25519", "secrets", "credentials", "keychain", "token.json", "private.key",
    ]

    /// Evaluates a pending tool call under Archon's configured `authority` and optional `workspacePath`.
    public static func evaluate(
        approval: WatchedPendingApproval,
        authority: ArchonApprovalAuthority,
        workspacePath: String?
    ) -> Verdict {
        let tool = approval.toolName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        // 1. Read-only workspace inspection tools are always safe unless reading sensitive credential paths.
        let readOnlyTools: Set<String> = [
            "read_file", "list_files", "search_files", "git_status", "git_diff", "grep_search", "find_by_name", "list_media_models",
        ]
        if readOnlyTools.contains(tool) || !approval.isMutating {
            if let path = extractPath(from: approval.argumentsJSON), isSensitivePath(path) {
                return .blocked(reason: "Sensitive credential path `\(path)` requires human approval.")
            }
            return .safeReadOnly(reason: "Read-only inspection tool `\(approval.toolName)`.")
        }

        // 2. If authority is `.neverApprove`, Archon never auto-approves mutating tools.
        if authority == .neverApprove {
            return .blocked(reason: "Approval authority is set to Messages only; mutating tool waits for you.")
        }

        // 3. Computer-use / GUI automation tools always require human oversight for Archon.
        if tool.hasPrefix("computer_") || tool.hasPrefix("noca_") || tool.hasPrefix("browser_noca") {
            return .blocked(reason: "Desktop computer-control actions (`\(approval.toolName)`) require your direct review.")
        }

        // 4. File write / edit / media asset generation tools: verify workspace confinement & non-sensitive path.
        if tool == "write_file" || tool == "edit_file" || tool == "sculta_3d"
            || tool == "generate_image" || tool == "generate_video" {
            let rawPath = extractPath(from: approval.argumentsJSON) ?? ""
            if isSensitivePath(rawPath) {
                return .blocked(reason: "Modifying sensitive file `\(rawPath)` requires human approval.")
            }
            if let ws = workspacePath, !ws.isEmpty, !rawPath.isEmpty {
                let rootURL = URL(fileURLWithPath: ws, isDirectory: true)
                if LocalAgentLoopRunner.resolveSafePath(rawPath, within: rootURL) == nil {
                    return .blocked(reason: "Path `\(rawPath)` escapes the project workspace.")
                }
            }
            return .safeWorkspaceMutation(reason: "Workspace-scoped `\(approval.toolName)` on `\(rawPath.isEmpty ? "project file" : rawPath)`.")
        }

        if tool == "delete_file" {
            return .blocked(reason: "Deleting files (`delete_file`) requires your explicit approval.")
        }

        // 5. Shell commands: enforce hard blocks FIRST, then evaluate safe workspace build/test allowlist.
        if tool == "run_command" || tool == "shell" || tool == "bash" || tool == "execute_command" {
            let command = extractCommand(from: approval.argumentsJSON, fallbackSummary: approval.summary)
            if let blockedReason = matchHardBlockedShell(command) {
                return .blocked(reason: "\(blockedReason) — blocked by Archon Safety Guard.")
            }
            if LocalAgentLoopRunner.isDestructiveCommand(command) {
                return .blocked(reason: "Destructive shell command detected by safety guard.")
            }
            if isSafeBuildOrTestCommand(command) {
                return .safeWorkspaceBuildOrTest(reason: "Safe workspace build/test/inspection command.")
            }
            if authority == .fullWorkspace {
                // In Full Workspace Autonomy, allow non-destructive workspace commands that do not push/deploy/network-pipe.
                if containsExternalMutation(command) {
                    return .blocked(reason: "External network or remote git mutation requires human review.")
                }
                return .safeWorkspaceMutation(reason: "Non-destructive workspace command under Full Workspace Autonomy.")
            }
            return .blocked(reason: "Shell command `\(clip(command, max: 80))` is outside safe build/test allowlist; left for you.")
        }

        return .blocked(reason: "Unrecognized mutating tool `\(approval.toolName)` requires your review.")
    }

    /// Checks whether a candidate shell command hits any unconditional hard safety block.
    public static func matchHardBlockedShell(_ command: String) -> String? {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Empty shell command" }
        let range = NSRange(trimmed.startIndex..., in: trimmed)
        for rule in hardBlockedShellPatterns {
            if let regex = try? NSRegularExpression(pattern: rule.pattern),
               regex.firstMatch(in: trimmed, range: range) != nil {
                return rule.reason
            }
        }
        return nil
    }

    public static func isSafeBuildOrTestCommand(_ command: String) -> Bool {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        // Reject shell subshells/chaining into unknown external mutations.
        if trimmed.contains("`") || trimmed.contains("$(") { return false }
        // Split simple `&&` / `;` chains and require EVERY segment to be safe.
        let segments = trimmed
            .replacingOccurrences(of: "&&", with: "\n")
            .replacingOccurrences(of: ";", with: "\n")
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !segments.isEmpty else { return false }
        for seg in segments {
            let lower = seg.lowercased()
            if lower.hasPrefix("cd ") { continue }
            let matched = safeBuildTestPrefixes.contains { prefix in
                lower == prefix || lower.hasPrefix(prefix)
            }
            if !matched {
                return false
            }
        }
        return true
    }

    private static func containsExternalMutation(_ command: String) -> Bool {
        let patterns = [
            #"(?i)\bgit\s+push\b"#,
            #"(?i)\bgh\s+pr\s+(?:merge|create)\b"#,
            #"(?i)\bcurl\b[^\n]*-X\s*(?:POST|PUT|DELETE|PATCH)\b"#,
            #"(?i)\b(?:deploy|release|publish|migrate:prod|production)\b"#,
        ]
        let range = NSRange(command.startIndex..., in: command)
        for p in patterns {
            if let r = try? NSRegularExpression(pattern: p), r.firstMatch(in: command, range: range) != nil {
                return true
            }
        }
        return false
    }

    private static func isSensitivePath(_ rawPath: String) -> Bool {
        let lower = rawPath.lowercased()
        return sensitivePathTokens.contains { token in
            lower == token || lower.hasSuffix("/\(token)") || lower.contains("/\(token)/") || lower.contains("\(token).")
        }
    }

    private static func extractPath(from argsJSON: String) -> String? {
        guard let data = argsJSON.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        for key in ["path", "file_path", "target_path", "filename"] {
            if let val = dict[key] as? String, !val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return val.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return nil
    }

    private static func extractCommand(from argsJSON: String, fallbackSummary: String) -> String {
        if let data = argsJSON.data(using: .utf8),
           let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for key in ["command", "cmd", "script"] {
                if let val = dict[key] as? String, !val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return val.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
        }
        return fallbackSummary.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func clip(_ text: String, max: Int) -> String {
        text.count <= max ? text : String(text.prefix(max - 1)) + "…"
    }
}

import Darwin
import Foundation
import os

/// Execution mode for the built-in local chat & coding agent.
public enum CodingAgentMode: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case chat = "Chat"
    case ask = "Ask"
    case plan = "Plan"
    case agent = "Agent"

    public var id: String { rawValue }
}

/// Tool approval policy controlling when mutating workspace tools pause for user confirmation.
public enum AgentApprovalPolicy: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    /// Prompts approval for every mutating tool (`write_file`, `edit_file`, `run_command`).
    case askEveryTime = "Ask every time"
    /// Auto-approves `write_file`, `edit_file`, and safe `run_command` inside the workspace;
    /// only prompts on destructive shell commands (`rm -rf`, `sudo`, `git reset --hard`, etc.).
    case autoWorkspace = "Auto"
    /// Auto-approves all workspace-confined tools without pausing (still enforces `resolveSafePath`).
    case fullAccess = "Full Access"

    public var id: String { rawValue }
}

/// Execution architecture for single-model, auto-escalating, dual-role Orchestrator + Coder, or parallel Swarm runs.
public enum HybridExecutionMode: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case single = "Single Model"
    case escalationFallback = "Auto-Escalate"
    case orchestratorAndWorker = "Orchestrator + Coder"
    case swarm = "Swarm"

    public var id: String { rawValue }
}

/// Decision parsed from an Orchestrator Step-3 review reply.
public enum OrchestratorReviewVerdict: Equatable, Sendable {
    case approved(String)
    case revise(String)
}

/// Hybrid Local + Cloud/Subscription routing configuration for `LocalAgentLoopRunner`.
/// Supports single-model runs, automatic fallback escalation, and true dual-role Orchestrator + Coder execution
/// where either role may be any Local Engine, Cloud API, or Subscription CLI.
public struct HybridRoutingConfig: Codable, Hashable, Sendable {
    public var primaryLocal: LocalEndpointConfig
    public var escalationCloud: LocalEndpointConfig?
    public var escalateOnVerificationFailure: Bool
    public var useCloudForPlanning: Bool
    public var executionMode: HybridExecutionMode
    public var orchestrator: LocalEndpointConfig?
    public var maxReviewRounds: Int

    /// Semantic alias for the Coder (implementation/worker) endpoint.
    public var coder: LocalEndpointConfig { primaryLocal }

    public init(
        primaryLocal: LocalEndpointConfig,
        escalationCloud: LocalEndpointConfig? = nil,
        escalateOnVerificationFailure: Bool = true,
        useCloudForPlanning: Bool = false,
        executionMode: HybridExecutionMode = .single,
        orchestrator: LocalEndpointConfig? = nil,
        maxReviewRounds: Int = 3
    ) {
        self.primaryLocal = primaryLocal
        self.escalationCloud = escalationCloud
        self.escalateOnVerificationFailure = escalateOnVerificationFailure
        self.useCloudForPlanning = useCloudForPlanning
        self.executionMode = executionMode
        self.orchestrator = orchestrator
        self.maxReviewRounds = min(6, max(1, maxReviewRounds))
    }

    private enum CodingKeys: String, CodingKey {
        case primaryLocal
        case escalationCloud
        case escalateOnVerificationFailure
        case useCloudForPlanning
        case executionMode
        case orchestrator
        case maxReviewRounds
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.primaryLocal = try container.decode(LocalEndpointConfig.self, forKey: .primaryLocal)
        self.escalationCloud = try container.decodeIfPresent(LocalEndpointConfig.self, forKey: .escalationCloud)
        self.escalateOnVerificationFailure = try container.decodeIfPresent(Bool.self, forKey: .escalateOnVerificationFailure) ?? true
        self.useCloudForPlanning = try container.decodeIfPresent(Bool.self, forKey: .useCloudForPlanning) ?? false
        self.executionMode = try container.decodeIfPresent(HybridExecutionMode.self, forKey: .executionMode) ?? .single
        self.orchestrator = try container.decodeIfPresent(LocalEndpointConfig.self, forKey: .orchestrator)
        let rawRounds = try container.decodeIfPresent(Int.self, forKey: .maxReviewRounds) ?? 3
        self.maxReviewRounds = min(6, max(1, rawRounds))
    }
}

/// Request delivered to the UI approval callback before a mutating workspace tool executes.
public struct AgentToolApprovalRequest: Hashable, Sendable {
    public let toolCallID: String
    public let toolName: String
    public let summary: String
    public let argumentsJSON: String
    public let isMutating: Bool

    public init(
        toolCallID: String,
        toolName: String,
        summary: String,
        argumentsJSON: String,
        isMutating: Bool
    ) {
        self.toolCallID = toolCallID
        self.toolName = toolName
        self.summary = summary
        self.argumentsJSON = argumentsJSON
        self.isMutating = isMutating
    }
}

/// Real-time repetition-loop detector for local reasoning/text streams.
/// Catches degenerate loops where a small model repeats the exact same phrase or line 6+ times in a row,
/// allowing the agent loop to abort just that stuck turn and recover cleanly without imposing arbitrary time limits.
public struct StreamRepetitionDetector: Sendable {
    private var buffer = ""
    private var charsSinceCheck = 0
    private let maxBufferChars = 4_096
    private let checkStrideChars = 256

    public init() {}

    /// Appends a streaming text/reasoning chunk and returns a short description if a repetition loop is detected.
    public mutating func ingest(_ delta: String) -> String? {
        guard !delta.isEmpty else { return nil }
        buffer.append(delta)
        charsSinceCheck += delta.count
        if buffer.count > maxBufferChars {
            buffer.removeFirst(buffer.count - maxBufferChars)
        }
        guard buffer.count >= 480, charsSinceCheck >= checkStrideChars else { return nil }
        charsSinceCheck = 0
        return Self.detectLoop(in: buffer)
    }

    public static func detectLoop(in text: String) -> String? {
        let bytes = Array(text.utf8)
        let n = bytes.count
        guard n >= 480 else { return nil }

        // 1. Consecutive exact block repetition at the stream tail (period 24..240 bytes)
        let maxPeriod = min(240, n / 6)
        if maxPeriod >= 24 {
            for period in stride(from: 24, through: maxPeriod, by: 1) {
                let minRepeats = period >= 40 ? 6 : 10
                guard n >= period * minRepeats else { continue }
                let tailStart = n - period
                // Ensure the repeating block has meaningful alphanumeric content (not padding/borders)
                var alnumCount = 0
                for k in 0..<period {
                    let b = bytes[tailStart + k]
                    if (b >= 48 && b <= 57) || (b >= 65 && b <= 90) || (b >= 97 && b <= 122) {
                        alnumCount += 1
                    }
                }
                guard alnumCount >= 12 else { continue }

                var repeats = 1
                var cursor = tailStart - period
                while cursor >= 0 && repeats < minRepeats {
                    var matched = true
                    for k in 0..<period {
                        if bytes[cursor + k] != bytes[tailStart + k] {
                            matched = false
                            break
                        }
                    }
                    if !matched { break }
                    repeats += 1
                    cursor -= period
                }
                if repeats >= minRepeats {
                    return "Repeated \(period)-byte block \(repeats)+ times in a row"
                }
            }
        }

        // 2. Identical non-trivial reasoning line repeated >= 6 times inside the 4 KB rolling window
        var lineCounts: [Substring: Int] = [:]
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.count >= 36 else { continue }
            let alnum = trimmed.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.count
            guard alnum >= 16 else { continue }
            let key = Substring(trimmed)
            let next = (lineCounts[key] ?? 0) + 1
            if next >= 6 {
                return "Repeated identical line \(next) times within recent output"
            }
            lineCounts[key] = next
        }

        return nil
    }
}

/// Optional concurrency gate injected by `StudioSwarmRunner` to throttle parallel local worker turns
/// dynamically (e.g. stepping `4 → 2 → 1` when KV-cache bandwidth saturation slows decode).
public struct SwarmTurnGate: Sendable {
    public let acquire: @Sendable () async -> Int
    public let release: @Sendable (_ promptTokens: Int, _ decodeTPS: Double?, _ activeDuringTurn: Int) async -> Void

    public init(
        acquire: @escaping @Sendable () async -> Int,
        release: @escaping @Sendable (_ promptTokens: Int, _ decodeTPS: Double?, _ activeDuringTurn: Int) async -> Void
    ) {
        self.acquire = acquire
        self.release = release
    }
}

/// Turn-limit policy for the local coding agent loop.
/// Defaults to `.untilDone` (frontier agent behavior like Claude Code / Codex / Pi): the agent keeps working
/// until it completes naturally with zero tool calls, protected by doom-loop detection, mid-run compaction,
/// and a generous runaway safety ceiling (`defaultRunawaySafetyCeiling = 250`).
public enum AgentTurnLimit: Hashable, Codable, Sendable {
    /// Keep working until the task finishes naturally (internally bounded only by the runaway safety ceiling).
    case untilDone
    /// Pause after a fixed number of turns (e.g. 16, 32, 64, 128) with a continuation summary.
    case fixed(Int)

    /// Internal runaway safety net when `.untilDone` is active so a bug can never spin forever.
    public static let defaultRunawaySafetyCeiling: Int = 250

    /// Optional quick manual caps surfaced alongside `.untilDone` in Studio UI pickers.
    public static let fixedPresets: [Int] = [16, 32, 64, 128]

    /// Bridges legacy numeric turn counts (`nil` or `<= 0` → `.untilDone`; positive → `.fixed(n)`).
    public init(maxTurns: Int?) {
        if let maxTurns, maxTurns > 0 {
            self = .fixed(max(1, maxTurns))
        } else {
            self = .untilDone
        }
    }

    public var isUntilDone: Bool {
        if case .untilDone = self { return true }
        return false
    }

    /// Returns the explicit turn cap for `.fixed(n)`, or `nil` when `.untilDone`.
    public var fixedLimit: Int? {
        if case .fixed(let count) = self { return max(1, count) }
        return nil
    }

    /// Hard upper bound enforced by the loop runner (`fixedLimit` or `runawayCeiling`).
    public func effectiveLimit(runawayCeiling: Int = AgentTurnLimit.defaultRunawaySafetyCeiling) -> Int {
        switch self {
        case .untilDone:
            return max(1, runawayCeiling)
        case .fixed(let count):
            return max(1, count)
        }
    }

    /// Human-readable label (never uses `"Auto"` so it cannot be confused with the `Auto` approval mode).
    public var displayName: String {
        switch self {
        case .untilDone: "Until done"
        case .fixed(let count): "\(max(1, count)) turns"
        }
    }

    public var pickerMenuLabel: String {
        switch self {
        case .untilDone: "Until done (∞)"
        case .fixed(let count): "\(max(1, count)) turns"
        }
    }

    public var shortTagLabel: String {
        switch self {
        case .untilDone: "Until done"
        case .fixed(let count): "\(max(1, count))"
        }
    }

    private enum CodingKeys: String, CodingKey {
        case mode
        case count
    }

    public init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer() {
            if let str = try? single.decode(String.self) {
                let normalized = str.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if normalized == "untildone" || normalized == "until_done" || normalized == "unlimited" {
                    self = .untilDone
                    return
                }
                if normalized.hasPrefix("fixed:"),
                   let val = Int(normalized.dropFirst("fixed:".count)),
                   val > 0 {
                    self = .fixed(val)
                    return
                }
            }
            if let num = try? single.decode(Int.self) {
                self = AgentTurnLimit(maxTurns: num)
                return
            }
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let mode = (try container.decodeIfPresent(String.self, forKey: .mode) ?? "untilDone").lowercased()
        if mode == "fixed", let count = try container.decodeIfPresent(Int.self, forKey: .count), count > 0 {
            self = .fixed(max(1, count))
        } else {
            self = .untilDone
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .untilDone:
            try container.encode("untilDone", forKey: .mode)
        case .fixed(let count):
            try container.encode("fixed", forKey: .mode)
            try container.encode(max(1, count), forKey: .count)
        }
    }
}

/// Reason why `LocalAgentLoopRunner` paused or terminated a run.
public enum AgentLoopStopReason: String, Codable, Hashable, Sendable {
    case completedNormally
    case fixedTurnLimitReached
    case runawaySafetyCeilingReached
    case doomLoopHalted
    case noProgressHalted
}

/// Tracks a rolling window of tool calls `(toolName, normalizedArgs, outcome/errorSignature)` plus
/// argument-independent consecutive failure streaks and an unconditional zero-progress spin breaker:
/// - **3 consecutive identical calls/errors** OR **4 identical failing signatures in the last 6 calls**:
///   injects a crisp recovery nudge instructing the model to inspect the error and change strategy.
/// - **3 consecutive failures on the same tool** OR **4 consecutive failures overall** (even with varied args):
///   injects a tool-specific corrective nudge (e.g. `edit_file` → `read_file`/`write_file`; `sculta_3d` → `spec` + fix syntax).
/// - **5 consecutive identical failing calls** OR **6 consecutive failures on the same tool** OR
///   **8 consecutive failures overall** OR **>= 10 failures in the last 12 calls with zero successful writes**:
///   hard-pauses cleanly with a diagnostic summary showing the failing tool and latest error.
/// - **Unconditional zero-progress spin breaker**: nudges at **10** consecutive turns with zero successful
///   file writes/edits or forward progress, and hard-pauses at **14** turns (and still enforces the 10-turn
///   post-nudge no-progress halt after an earlier repeat/failure nudge).
public struct AgentDoomLoopGuard: Sendable {
    public struct CallRecord: Hashable, Sendable {
        public let toolName: String
        public let normalizedArgs: String
        public let isError: Bool
        public let errorSignature: String

        public var exactKey: String {
            "\(toolName)|\(normalizedArgs)|\(isError ? "err:\(errorSignature)" : "ok")"
        }

        public var failingKey: String? {
            isError ? "\(toolName)|\(normalizedArgs)|\(errorSignature)" : nil
        }
    }

    public enum Decision: Equatable, Sendable {
        case allow
        case nudge(notice: String, prompt: String)
        case halt(reason: AgentLoopStopReason, detail: String)
    }

    private var window: [CallRecord] = []
    private let maxWindowSize = 12
    private var hasNudged = false
    private var lastNudgedExactKey: String?
    private var turnsWithoutProgressAfterNudge = 0
    private var consecutiveNoProgressTurns = 0
    private var hasIssuedNoProgressNudge = false
    private var consecutiveFailuresSameTool = 0
    private var lastFailingToolName: String?
    private var consecutiveFailuresGlobal = 0
    private var hasNudgedSameToolStreak = false
    private var hasNudgedGlobalStreak = false
    private var seenSuccessfulKeys: Set<String> = []
    private var scratchStemFiles: [String: Set<String>] = [:]
    private var scratchStemCallCounts: [String: Int] = [:]
    private var nudgedScratchStems: Set<String> = []
    private var consecutiveIdenticalOutputs = 0
    private var lastIdenticalOutputKey: String?
    private var hasNudgedIdenticalOutput = false
    private var consecutiveReadOnlyModeTurns = 0
    private var hasIssuedReadOnlyModeNudge = false

    public init() {}

    /// Deterministic 64-bit FNV-1a hash used to fingerprint tool outputs stably across turns.
    public static func stableOutputFingerprint(_ output: String) -> UInt64 {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in trimmed.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return hash
    }

    /// Extracts a workspace path argument (if present) from normalized JSON arguments.
    public static func extractPathArgument(from normalizedArgs: String) -> String? {
        guard let data = normalizedArgs.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let path = dict["path"] as? String else {
            return nil
        }
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Extracts the shell `command` string (if present) from normalized JSON arguments.
    public static func extractCommandArgument(from normalizedArgs: String) -> String? {
        guard let data = normalizedArgs.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let command = dict["command"] as? String else {
            return nil
        }
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Conservatively returns `true` when a `run_command` shell string performs ONLY read-only
    /// inspection (e.g. `ls`, `find`, `cat`, `grep`, `sed -n`, `curl` GET, `tar -t`/`-O`,
    /// read-only `sqlite3`, `git status`/`diff`/`log`) and performs no file mutations, builds, or tests.
    /// Build/test/edit commands (`swift test`, `npm run build`, `git commit`, `sed -i`, redirections
    /// to files, etc.) always return `false` so they continue counting as forward progress.
    public static func isReadOnlyShellCommand(_ rawCommand: String) -> Bool {
        let trimmed = rawCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        // Split into shell segments across `&&`, `||`, `;`, `|`, and newlines while respecting quotes.
        // Reject unquoted command substitution (`$(...)` / backticks) or file output redirections.
        var segments: [[String]] = []
        var currentTokens: [String] = []
        var currentToken = ""
        var quote: Character? = nil
        var escaped = false
        let chars = Array(trimmed)
        var i = 0

        func flushToken() {
            if !currentToken.isEmpty {
                currentTokens.append(currentToken)
                currentToken = ""
            }
        }
        func flushSegment() {
            flushToken()
            if !currentTokens.isEmpty {
                segments.append(currentTokens)
                currentTokens = []
            }
        }

        while i < chars.count {
            let ch = chars[i]
            if escaped {
                currentToken.append(ch)
                escaped = false
                i += 1
                continue
            }
            if ch == "\\" && quote != "'" {
                escaped = true
                i += 1
                continue
            }
            if let q = quote {
                if ch == q {
                    quote = nil
                } else {
                    currentToken.append(ch)
                }
                i += 1
                continue
            }
            if ch == "'" || ch == "\"" {
                quote = ch
                i += 1
                continue
            }
            // Reject command substitution outside single quotes conservatively
            if ch == "`" || (ch == "$" && i + 1 < chars.count && chars[i + 1] == "(") {
                return false
            }
            // Subshell grouping parens are transparent for segment scanning
            if ch == "(" || ch == ")" {
                flushSegment()
                i += 1
                continue
            }
            // Redirection checks outside quotes
            if ch == ">" {
                // Allow benign fd/null redirections (`2>&1`, `1>&2`, `2>/dev/null`, `>/dev/null`, `1>/dev/null`)
                let prevIsFD = currentToken == "1" || currentToken == "2" || currentToken.isEmpty
                var j = i + 1
                if j < chars.count && chars[j] == ">" { j += 1 }
                while j < chars.count && chars[j] == " " { j += 1 }
                let rest = String(chars[j...])
                if prevIsFD && (rest.hasPrefix("&1") || rest.hasPrefix("&2") || rest.hasPrefix("/dev/null")) {
                    currentToken = ""
                    if rest.hasPrefix("&1") || rest.hasPrefix("&2") {
                        i = j + 2
                    } else {
                        i = j + "/dev/null".count
                    }
                    continue
                }
                // Any other file redirection (`> file`, `>> file`) is mutating
                return false
            }
            // Segment delimiters: `&&`, `||`, `|`, `;`, newline
            if ch == ";" || ch == "\n" {
                flushSegment()
                i += 1
                continue
            }
            if ch == "&" && i + 1 < chars.count && chars[i + 1] == "&" {
                flushSegment()
                i += 2
                continue
            }
            if ch == "|" {
                flushSegment()
                i += (i + 1 < chars.count && chars[i + 1] == "|") ? 2 : 1
                continue
            }
            if ch == " " || ch == "\t" {
                flushToken()
                i += 1
                continue
            }
            currentToken.append(ch)
            i += 1
        }
        flushSegment()

        guard !segments.isEmpty else { return false }

        let unconditionalReadOnly: Set<String> = [
            "cd", "ls", "ll", "cat", "head", "tail", "less", "more",
            "grep", "egrep", "fgrep", "rg", "ag", "ack",
            "awk", "cut", "sort", "uniq", "wc", "tr", "diff", "comm", "cmp",
            "file", "stat", "du", "df", "pwd", "echo", "printf",
            "true", "false", "test", "[", "which", "command", "type",
            "realpath", "readlink", "dirname", "basename", "date", "uname",
            "whoami", "id", "env", "printenv", "ps", "lsof",
            "dig", "nslookup", "host", "whois", "ping", "nc", "netcat",
            "strings", "shasum", "sha256sum", "md5", "md5sum", "base64",
            "jq", "yq", "tree", "hexdump", "xxd",
        ]
        let shellControlPrefixes: Set<String> = ["do", "then", "else", "elif", "if", "!"]
        let shellControlOnly: Set<String> = ["done", "fi", "else", "do", "then"]
        let gitReadOnlySubcommands: Set<String> = [
            "status", "diff", "log", "show", "branch", "tag", "rev-parse",
            "ls-files", "ls-tree", "grep", "blame", "shortlog", "describe", "remote",
        ]
        let sqliteMutatingMarkers = [
            "insert ", "update ", "delete ", "drop ", "alter ", "create ",
            "replace ", "vacuum", "attach ", "reindex", ".restore", ".import",
        ]

        var sawExecutable = false

        for rawSeg in segments {
            var seg = rawSeg
            // Strip shell control keywords and `for <var> in ...` headers
            while let first = seg.first, shellControlPrefixes.contains(first) {
                seg.removeFirst()
            }
            if seg.isEmpty { continue }
            if seg.count == 1 && shellControlOnly.contains(seg[0]) { continue }
            if seg[0] == "for" || seg[0] == "while" || seg[0] == "until" {
                continue
            }
            // Strip leading VAR=val assignments
            while let first = seg.first, first.contains("="), !first.hasPrefix("-"), !first.hasPrefix("/") {
                seg.removeFirst()
            }
            // Strip leading `timeout <duration>` wrapper
            if seg.first == "timeout", seg.count >= 3 {
                seg.removeFirst(2)
            }
            guard let rawExe = seg.first else { continue }
            let exe = (rawExe as NSString).lastPathComponent.lowercased()
            let args = Array(seg.dropFirst())
            sawExecutable = true

            if unconditionalReadOnly.contains(exe) {
                continue
            }

            switch exe {
            case "find":
                let mutatingFindFlags: Set<String> = ["-delete", "-exec", "-execdir", "-ok", "-okdir", "-fprint", "-fls"]
                if args.contains(where: { mutatingFindFlags.contains($0) }) {
                    return false
                }
            case "sed":
                if args.contains(where: { $0 == "-i" || $0.hasPrefix("-i") || $0 == "--in-place" || $0.hasPrefix("--in-place=") }) {
                    return false
                }
            case "git":
                var idx = 0
                while idx < args.count {
                    let tok = args[idx]
                    if tok == "-C" || tok == "-c" || tok == "--git-dir" || tok == "--work-tree" {
                        idx += 2
                    } else if tok.hasPrefix("-") {
                        idx += 1
                    } else {
                        break
                    }
                }
                guard idx < args.count else { return false }
                let sub = args[idx].lowercased()
                if sub == "config" {
                    let restArgs = args[(idx + 1)...]
                    if !restArgs.contains(where: { $0 == "--get" || $0 == "--get-all" || $0 == "--list" || $0 == "-l" }) {
                        return false
                    }
                } else if !gitReadOnlySubcommands.contains(sub) {
                    return false
                }
            case "curl":
                var idx = 0
                while idx < args.count {
                    let tok = args[idx]
                    let lower = tok.lowercased()
                    // Note: curl short flags are case-sensitive (`-d` is POST data, `-D` is dump-header;
                    // `-F` is multipart form upload, `-f` is --fail; `-T` is upload file).
                    if tok == "-d" || tok == "-F" || tok == "-T"
                        || lower == "--data" || lower == "--data-raw" || lower == "--data-binary"
                        || lower == "--data-urlencode" || lower == "--form" || lower == "--form-string"
                        || lower == "--upload-file" || lower == "--json" {
                        return false
                    }
                    if tok == "-X" || lower == "--request" {
                        guard idx + 1 < args.count else { return false }
                        let method = args[idx + 1].uppercased()
                        if method != "GET" && method != "HEAD" && method != "OPTIONS" {
                            return false
                        }
                        idx += 2
                        continue
                    }
                    if tok == "-o" || lower == "--output" {
                        guard idx + 1 < args.count else { return false }
                        let outPath = args[idx + 1]
                        if outPath != "/dev/null" && !outPath.hasPrefix("/tmp/") {
                            return false
                        }
                        idx += 2
                        continue
                    }
                    if tok == "-D" || lower == "--dump-header" {
                        guard idx + 1 < args.count else { return false }
                        let dumpPath = args[idx + 1]
                        if dumpPath != "-" && dumpPath != "/dev/null" && !dumpPath.hasPrefix("/tmp/") {
                            return false
                        }
                        idx += 2
                        continue
                    }
                    idx += 1
                }
            case "tar":
                let flags = args.filter { $0.hasPrefix("-") || ($0 == args.first && !$0.contains("/") && !$0.contains(".")) }
                let isList = flags.contains { $0 == "--list" || ($0.contains("t") && !$0.contains("c") && !$0.contains("x")) }
                let isExtractToStdout = flags.contains { $0.contains("O") || $0 == "--to-stdout" }
                if !isList && !isExtractToStdout {
                    return false
                }
            case "sqlite3":
                let joinedLower = " " + args.joined(separator: " ").lowercased() + " "
                if sqliteMutatingMarkers.contains(where: { joinedLower.contains($0) }) {
                    return false
                }
            case "openssl":
                let allowedOpenssl: Set<String> = ["s_client", "x509", "verify", "dgst", "version", "ciphers", "asn1parse"]
                guard let sub = args.first?.lowercased(), allowedOpenssl.contains(sub) else {
                    return false
                }
            case "plutil":
                guard args.contains("-p") || args.contains("-lint") else { return false }
            default:
                return false
            }
        }

        return sawExecutable
    }

    /// Normalizes trailing digits in a file path (e.g. `_t396.sculta` → `_t<n>.sculta`) and flags numbered scratch/temp patterns
    /// without false-positiving on legitimate multi-file project modules (like `module_1.swift` or `part_1.txt`).
    public static func normalizeNumberedPath(_ rawPath: String) -> (stemPattern: String, isNumberedScratch: Bool) {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return ("", false) }

        let dir: String
        let filename: String
        if let lastSlash = trimmed.lastIndex(of: "/") {
            dir = String(trimmed[..<lastSlash])
            filename = String(trimmed[trimmed.index(after: lastSlash)...])
        } else {
            dir = ""
            filename = trimmed
        }

        let ext: String
        let baseName: String
        if let dotIdx = filename.lastIndex(of: "."), dotIdx > filename.startIndex {
            baseName = String(filename[..<dotIdx])
            ext = String(filename[filename.index(after: dotIdx)...])
        } else {
            baseName = filename
            ext = ""
        }

        let pattern = #"^(.*?)(\d+)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: baseName, range: NSRange(baseName.startIndex..., in: baseName)),
              let prefixRange = Range(match.range(at: 1), in: baseName),
              let digitsRange = Range(match.range(at: 2), in: baseName),
              !baseName[digitsRange].isEmpty else {
            return (trimmed.lowercased(), false)
        }

        let prefix = String(baseName[prefixRange])
        guard !prefix.isEmpty else { return (trimmed.lowercased(), false) }

        let lowerPrefix = prefix.lowercased()
        let lowerExt = ext.lowercased()
        let cleanPrefix = lowerPrefix.trimmingCharacters(in: CharacterSet(charactersIn: "_-"))
        let scratchTokens: Set<String> = [
            "t", "tmp", "temp", "scratch", "retry", "attempt", "probe",
            "draft", "debug", "bak", "backup", "copy", "test", "check", "trial", "wip",
        ]
        let isScratchPattern = lowerPrefix.hasPrefix("_")
            || scratchTokens.contains(cleanPrefix)
            || scratchTokens.contains(where: { lowerPrefix.hasPrefix("\($0)_") || lowerPrefix.hasPrefix("\($0)-") || lowerPrefix.hasSuffix("_\($0)") || lowerPrefix.hasSuffix("-\($0)") })
            || (lowerExt == "sculta" && (cleanPrefix.count <= 2 || cleanPrefix.hasPrefix("v")))

        let normalizedFile = ext.isEmpty ? "\(prefix)<N>" : "\(prefix)<N>.\(ext)"
        let normalizedPath = dir.isEmpty ? normalizedFile.lowercased() : "\(dir)/\(normalizedFile)".lowercased()
        return (normalizedPath, isScratchPattern)
    }

    /// Canonicalizes JSON arguments with sorted keys and compact formatting so semantically equivalent calls match.
    public static func normalizeArgumentsJSON(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let data = trimmed.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data),
              JSONSerialization.isValidJSONObject(json),
              let canonical = try? JSONSerialization.data(withJSONObject: json, options: [.sortedKeys]),
              let str = String(data: canonical, encoding: .utf8) else {
            return trimmed
        }
        return str
    }

    /// Extracts a stable, concise error signature from a failing tool output (preferring explicit `ERROR:` lines).
    public static func normalizeErrorSignature(_ output: String) -> String {
        let nonEmptyLines = output
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let preferred = nonEmptyLines.first(where: { $0.uppercased().hasPrefix("ERROR:") })
            ?? nonEmptyLines.first
            ?? ""
        let lower = preferred.lowercased()
        return lower.count > 160 ? String(lower.prefix(160)) : lower
    }

    /// Returns true if a tool call writes, edits, deletes, compiles, or generates workspace files (excluding read-only `sculta_3d spec`).
    public static func isFileWriteOrEditTool(_ toolName: String, normalizedArgs: String) -> Bool {
        switch toolName {
        case "write_file", "edit_file", "delete_file", "generate_image", "generate_video":
            return true
        case "sculta_3d":
            return !normalizedArgs.lowercased().contains("\"action\":\"spec\"")
        default:
            return false
        }
    }

    /// Builds a tool-specific corrective nudge prompt when a tool fails repeatedly (even with varied arguments).
    public static func toolSpecificFailureNudgePrompt(
        toolName: String,
        errorSignature: String,
        failureCount: Int,
        isGlobalStreak: Bool = false
    ) -> String {
        let errHint = errorSignature.isEmpty ? "repeated errors" : "\"\(errorSignature)\""
        if isGlobalStreak {
            return """
            Recovery nudge: \(failureCount) consecutive tool calls have failed (latest: `\(toolName)` — \(errHint)).
            Stop retrying failing calls. Carefully read the exact error output above, inspect relevant files with `read_file` or `list_files`, and change your approach before attempting another mutating call — or clearly explain what is blocking you.
            """
        }
        switch toolName {
        case "edit_file":
            return """
            Recovery nudge: `edit_file` has failed \(failureCount) times in a row (latest error: \(errHint)).
            Stop guessing `old_text` snippets. Call `read_file` on the target file to inspect the exact lines, indentation, and whitespace, OR rewrite the file cleanly using `write_file`.
            """
        case "sculta_3d":
            return """
            Recovery nudge: `sculta_3d` has failed \(failureCount) times in a row (latest error: \(errHint)).
            Stop retrying the failing script (and do not create numbered retry files like `_t1.sculta`, `_t2.sculta`). Call `sculta_3d(action: "spec")` to verify valid Sculta-Pipe DSL syntax, read the exact `ERROR:` line above, and fix the root syntax error directly.
            """
        case "run_command":
            return """
            Recovery nudge: `run_command` has failed \(failureCount) times in a row (latest error: \(errHint)).
            Stop re-running failing commands blindly. Read the exact stderr/exit error above, inspect the relevant source files with `read_file`, and fix the underlying bug before re-running.
            """
        default:
            return """
            Recovery nudge: `\(toolName)` has failed \(failureCount) times in a row (latest error: \(errHint)).
            Stop repeating failing calls. Inspect the error message carefully (use `read_file` or `list_files` if needed), change your strategy to fix the root cause, or clearly summarize what is blocking you.
            """
        }
    }

    /// Records all tool calls executed in a single assistant turn and returns whether to continue,
    /// inject a recovery nudge, or halt cleanly.
    public mutating func recordTurn(
        results: [(toolName: String, argumentsJSON: String, output: String, isError: Bool)],
        isReadOnlyMode: Bool = false
    ) -> Decision {
        guard !results.isEmpty else { return .allow }

        var madeStateChangingProgress = false
        var mutatedNonScratchTarget = false
        var activeScratchStem: String?
        var activeScratchDistinctCount = 0
        var activeScratchCallCount = 0
        for item in results {
            let normArgs = Self.normalizeArgumentsJSON(item.argumentsJSON)
            let effectiveIsError = LocalAgentLoopRunner.inferToolIsError(
                toolName: item.toolName,
                output: item.output,
                reportedIsError: item.isError
            )
            let errSig = effectiveIsError ? Self.normalizeErrorSignature(item.output) : ""
            let record = CallRecord(
                toolName: item.toolName,
                normalizedArgs: normArgs,
                isError: effectiveIsError,
                errorSignature: errSig
            )
            window.append(record)
            if window.count > maxWindowSize {
                window.removeFirst(window.count - maxWindowSize)
            }

            if effectiveIsError {
                consecutiveFailuresGlobal += 1
                consecutiveIdenticalOutputs = 0
                lastIdenticalOutputKey = nil
                hasNudgedIdenticalOutput = false
                if lastFailingToolName == item.toolName {
                    consecutiveFailuresSameTool += 1
                } else {
                    lastFailingToolName = item.toolName
                    consecutiveFailuresSameTool = 1
                    hasNudgedSameToolStreak = false
                }
            } else {
                consecutiveFailuresGlobal = 0
                consecutiveFailuresSameTool = 0
                lastFailingToolName = nil
                hasNudgedSameToolStreak = false
                hasNudgedGlobalStreak = false

                let isFileWrite = Self.isFileWriteOrEditTool(item.toolName, normalizedArgs: normArgs)
                var isNumberedScratchWrite = false
                if isFileWrite, let rawPath = Self.extractPathArgument(from: normArgs) {
                    let (stemPattern, isNumbered) = Self.normalizeNumberedPath(rawPath)
                    if isNumbered {
                        isNumberedScratchWrite = true
                        var seen = scratchStemFiles[stemPattern] ?? []
                        seen.insert(rawPath.lowercased())
                        scratchStemFiles[stemPattern] = seen
                        let nextCount = (scratchStemCallCounts[stemPattern] ?? 0) + 1
                        scratchStemCallCounts[stemPattern] = nextCount
                        activeScratchStem = stemPattern
                        activeScratchDistinctCount = seen.count
                        activeScratchCallCount = nextCount
                    } else {
                        mutatedNonScratchTarget = true
                    }
                }

                if mutatedNonScratchTarget {
                    scratchStemFiles.removeAll()
                    scratchStemCallCounts.removeAll()
                    nudgedScratchStems.removeAll()
                    consecutiveIdenticalOutputs = 0
                    lastIdenticalOutputKey = nil
                    hasNudgedIdenticalOutput = false
                } else {
                    let outFP = Self.stableOutputFingerprint(item.output)
                    let outKey = "\(item.toolName)|\(outFP)"
                    if lastIdenticalOutputKey == outKey {
                        consecutiveIdenticalOutputs += 1
                    } else {
                        lastIdenticalOutputKey = outKey
                        consecutiveIdenticalOutputs = 1
                        hasNudgedIdenticalOutput = false
                    }
                }

                let isMutating = LocalAgentLoopRunner.isMutatingTool(item.toolName)
                if isMutating {
                    let isSpecReadOnly = item.toolName == "sculta_3d"
                        && normArgs.lowercased().contains("\"action\":\"spec\"")
                    let isShellReadOnly = item.toolName == "run_command"
                        && Self.isReadOnlyShellCommand(Self.extractCommandArgument(from: normArgs) ?? "")
                    if !isSpecReadOnly && !isShellReadOnly && !isNumberedScratchWrite {
                        madeStateChangingProgress = true
                    }
                } else if isReadOnlyMode && !seenSuccessfulKeys.contains(record.exactKey) {
                    madeStateChangingProgress = true
                }
                seenSuccessfulKeys.insert(record.exactKey)
            }
        }

        if isReadOnlyMode {
            consecutiveReadOnlyModeTurns += 1
        } else {
            consecutiveReadOnlyModeTurns = 0
            hasIssuedReadOnlyModeNudge = false
        }

        if madeStateChangingProgress {
            turnsWithoutProgressAfterNudge = 0
            consecutiveNoProgressTurns = 0
            hasNudged = false
            hasIssuedNoProgressNudge = false
            lastNudgedExactKey = nil
        } else {
            consecutiveNoProgressTurns += 1
        }

        guard let latest = window.last else { return .allow }

        // Count consecutive identical calls/errors at the tail of the rolling window.
        var consecutiveIdentical = 0
        for rec in window.reversed() {
            if rec.exactKey == latest.exactKey {
                consecutiveIdentical += 1
            } else {
                break
            }
        }

        let latestErrHint = latest.errorSignature.isEmpty ? "repeated error" : latest.errorSignature

        // 1A. Hard halt on 5 consecutive identical failing calls.
        if latest.isError && consecutiveIdentical >= 5 {
            return .halt(
                reason: .doomLoopHalted,
                detail: "Repeated failing tool call `\(latest.toolName)` \(consecutiveIdentical) times in a row (\(latestErrHint))."
            )
        }

        // 1B. Argument-independent hard halt on 6 consecutive failures on the same tool.
        if latest.isError && consecutiveFailuresSameTool >= 6 {
            return .halt(
                reason: .doomLoopHalted,
                detail: "Tool `\(latest.toolName)` failed \(consecutiveFailuresSameTool) times in a row (latest error: \(latestErrHint))."
            )
        }

        // 1C. Argument-independent hard halt on 8 consecutive failures across all tools.
        if latest.isError && consecutiveFailuresGlobal >= 8 {
            return .halt(
                reason: .doomLoopHalted,
                detail: "\(consecutiveFailuresGlobal) consecutive tool calls failed (latest: `\(latest.toolName)` — \(latestErrHint))."
            )
        }

        // 1D. Hard halt on >= 10 failures out of the last 12 calls with zero successful file writes/edits.
        let recentTwelve = window.suffix(12)
        let failuresInRecentTwelve = recentTwelve.filter(\.isError).count
        let hasSuccessfulWriteInRecentTwelve = recentTwelve.contains { rec in
            !rec.isError && Self.isFileWriteOrEditTool(rec.toolName, normalizedArgs: rec.normalizedArgs)
        }
        if failuresInRecentTwelve >= 10 && !hasSuccessfulWriteInRecentTwelve {
            let failingTool = window.last(where: \.isError)?.toolName ?? latest.toolName
            let failingSig = window.last(where: \.isError)?.errorSignature ?? latestErrHint
            let sigText = failingSig.isEmpty ? "repeated errors" : failingSig
            return .halt(
                reason: .doomLoopHalted,
                detail: "\(failuresInRecentTwelve) of the last \(recentTwelve.count) tool calls failed with zero successful file writes (latest: `\(failingTool)` — \(sigText))."
            )
        }

        // 1E. Numbered scratch-file churn hard halt (7+ sequentially numbered temp files matching same stem without editing a target file).
        if let stem = activeScratchStem,
           max(activeScratchDistinctCount, activeScratchCallCount) >= 7 {
            let count = max(activeScratchDistinctCount, activeScratchCallCount)
            return .halt(
                reason: .doomLoopHalted,
                detail: "Created \(count) sequentially numbered scratch files matching `\(stem)` without editing a target file."
            )
        }

        // 1F. Consecutive identical-output cycle hard halt (7+ consecutive identical tool outputs without mutating a non-scratch target file).
        if !latest.isError && consecutiveIdenticalOutputs >= 7 {
            return .halt(
                reason: .doomLoopHalted,
                detail: "Tool `\(latest.toolName)` emitted identical output \(consecutiveIdenticalOutputs) consecutive times without updating a target file."
            )
        }

        // 2. Post-nudge no-progress halt: 10 consecutive turns after an earlier nudge with zero state-changing progress.
        if hasNudged && !madeStateChangingProgress {
            turnsWithoutProgressAfterNudge += 1
            if turnsWithoutProgressAfterNudge >= 10 {
                return .halt(
                    reason: .noProgressHalted,
                    detail: "No successful workspace changes or tool progress for \(turnsWithoutProgressAfterNudge) consecutive turns after a recovery nudge."
                )
            }
        }

        // 3. Unconditional zero-progress hard halt at 14 consecutive turns with zero writes/edits/forward progress.
        if !madeStateChangingProgress && consecutiveNoProgressTurns >= 14 {
            return .halt(
                reason: .noProgressHalted,
                detail: "No successful file writes, edits, or forward tool progress for \(consecutiveNoProgressTurns) consecutive turns."
            )
        }

        // 3B. Read-only (`Plan`) mode runaway exploration breaker: hard-pause at 22 consecutive read-only turns.
        if isReadOnlyMode && consecutiveReadOnlyModeTurns >= 22 {
            return .halt(
                reason: .noProgressHalted,
                detail: "Completed \(consecutiveReadOnlyModeTurns) consecutive read-only turns without delivering a final plan or summary."
            )
        }

        // Count identical failing signatures within the last 6 calls, and interleaved identical
        // non-failing calls within the rolling 12-call window (catches 2-calls-per-turn A/B loops).
        let recentSix = window.suffix(6)
        var maxFailingInSix = 0
        var failingSignatureRecord: CallRecord?
        if latest.isError, let fKey = latest.failingKey {
            let count = recentSix.filter { $0.failingKey == fKey }.count
            maxFailingInSix = count
            failingSignatureRecord = latest
        }
        let identicalSuccessInWindow = latest.isError
            ? 0
            : window.filter { $0.exactKey == latest.exactKey }.count

        // 4A. Recovery nudge on 3 consecutive identical calls/errors, 3 identical non-failing calls
        //     in the recent 12-call window (even interleaved), OR 4 identical failing signatures in the last 6 calls.
        let hitThreeConsecutive = consecutiveIdentical == 3
        let hitThreeInterleavedSuccess = !latest.isError && identicalSuccessInWindow >= 3
        let hitFourInSixFailing = maxFailingInSix >= 4 && failingSignatureRecord != nil
        if (hitThreeConsecutive || hitThreeInterleavedSuccess || hitFourInSixFailing) && lastNudgedExactKey != latest.exactKey {
            hasNudged = true
            lastNudgedExactKey = latest.exactKey
            turnsWithoutProgressAfterNudge = 0
            if latest.isError {
                hasNudgedSameToolStreak = true
                hasNudgedGlobalStreak = true
            }

            if latest.isError {
                let notice = "Detected repeated failing `\(latest.toolName)` call — steering agent to try a different approach"
                let prompt = Self.toolSpecificFailureNudgePrompt(
                    toolName: latest.toolName,
                    errorSignature: latest.errorSignature,
                    failureCount: max(consecutiveIdentical, maxFailingInSix)
                )
                return .nudge(notice: notice, prompt: prompt)
            } else {
                let notice = "Detected repeated `\(latest.toolName)` call — steering agent to make progress"
                let prompt = """
                Recovery nudge: you have called `\(latest.toolName)` with identical arguments 3 times in a row.
                Do not repeat the same call again — use the information you already gathered to edit files, run verification, or provide your final answer.
                """
                return .nudge(notice: notice, prompt: prompt)
            }
        }

        // 4B. Argument-independent corrective nudge at 3 consecutive failures on the same tool.
        if latest.isError && consecutiveFailuresSameTool >= 3 && !hasNudgedSameToolStreak {
            hasNudgedSameToolStreak = true
            hasNudgedGlobalStreak = true
            hasNudged = true
            turnsWithoutProgressAfterNudge = 0
            let notice = "Detected \(consecutiveFailuresSameTool) consecutive `\(latest.toolName)` failures — steering agent to fix the root cause"
            let prompt = Self.toolSpecificFailureNudgePrompt(
                toolName: latest.toolName,
                errorSignature: latest.errorSignature,
                failureCount: consecutiveFailuresSameTool
            )
            return .nudge(notice: notice, prompt: prompt)
        }

        // 4C. Argument-independent corrective nudge at 4 consecutive failures overall (across tools).
        if latest.isError && consecutiveFailuresGlobal >= 4 && !hasNudgedGlobalStreak {
            hasNudgedGlobalStreak = true
            hasNudged = true
            turnsWithoutProgressAfterNudge = 0
            let notice = "Detected \(consecutiveFailuresGlobal) consecutive tool failures — steering agent to change strategy"
            let prompt = Self.toolSpecificFailureNudgePrompt(
                toolName: latest.toolName,
                errorSignature: latest.errorSignature,
                failureCount: consecutiveFailuresGlobal,
                isGlobalStreak: true
            )
            return .nudge(notice: notice, prompt: prompt)
        }

        // 4D. Numbered scratch-file churn corrective nudge at 4+ sequentially numbered temp files matching the same stem.
        if let stem = activeScratchStem,
           max(activeScratchDistinctCount, activeScratchCallCount) >= 4,
           !nudgedScratchStems.contains(stem) {
            nudgedScratchStems.insert(stem)
            hasNudged = true
            turnsWithoutProgressAfterNudge = 0
            let count = max(activeScratchDistinctCount, activeScratchCallCount)
            let notice = "Detected \(count) numbered scratch files matching `\(stem)` — steering agent to edit the target file directly"
            let prompt = """
            Recovery nudge: Stop creating numbered temp files (`\(stem)` — \(count) files so far); edit the target file directly and run verification on it instead of spawning more numbered scratch copies.
            """
            return .nudge(notice: notice, prompt: prompt)
        }

        // 4E. Consecutive identical-output cycle nudge at 3+ identical outputs without mutating a non-scratch target file.
        if !latest.isError && consecutiveIdenticalOutputs >= 3 && !hasNudgedIdenticalOutput {
            hasNudgedIdenticalOutput = true
            hasNudged = true
            turnsWithoutProgressAfterNudge = 0
            let notice = "Detected \(consecutiveIdenticalOutputs) consecutive identical `\(latest.toolName)` outputs — steering agent to stop spinning"
            let prompt = """
            Recovery nudge: `\(latest.toolName)` returned identical output \(consecutiveIdenticalOutputs) times in a row without updating a target file. Stop repeating the same cycle, edit the target file directly, or provide your final answer.
            """
            return .nudge(notice: notice, prompt: prompt)
        }

        // 5. Unconditional zero-progress nudge at turn 10 (when no earlier repeat/failure nudge fired).
        if !madeStateChangingProgress && !hasNudged && !hasIssuedNoProgressNudge && consecutiveNoProgressTurns == 10 {
            hasIssuedNoProgressNudge = true
            let notice = "No file writes or forward progress after 10 turns — steering agent to act or wrap up"
            let prompt = """
            Recovery nudge: you have completed 10 consecutive turns with zero successful file writes or edits.
            Stop spinning on repeated reads, shell inspections, or failed calls — either apply your concrete changes using `write_file` or `edit_file` now, OR if this is an audit/analysis/review task (or you already have enough evidence), stop running inspection commands and synthesize your complete final answer now.
            """
            return .nudge(notice: notice, prompt: prompt)
        }

        // 5B. Read-only (`Plan`) mode wrap-up nudge at 16 consecutive read-only turns.
        if isReadOnlyMode && !hasIssuedReadOnlyModeNudge && consecutiveReadOnlyModeTurns == 16 {
            hasIssuedReadOnlyModeNudge = true
            let notice = "16 consecutive read-only turns — steering agent to synthesize its final answer"
            let prompt = """
            Wrap-up nudge: you have completed 16 read-only exploration turns.
            Stop issuing further read-only inspection calls and deliver your complete plan, audit, or analysis based on the evidence you already gathered.
            """
            return .nudge(notice: notice, prompt: prompt)
        }

        return .allow
    }
}

/// Configuration for one autonomous multi-step local coding agent loop run.
public struct AgentLoopConfiguration: Hashable, Sendable {
    public var mode: CodingAgentMode
    public var workspaceURL: URL
    public var routing: HybridRoutingConfig
    /// Turn-limit policy (defaults to `.untilDone`, with optional manual caps like `.fixed(16)`).
    public var turnLimit: AgentTurnLimit
    /// Internal runaway safety ceiling enforced when `turnLimit == .untilDone` (default 250).
    public var runawaySafetyCeiling: Int
    /// Context occupancy fraction (default 0.72, i.e., 72%) at which mid-run tool-output compaction triggers proactively.
    public var midRunCompactionThreshold: Double
    public var verificationCommand: String?
    public var autoApproveReadOnlyTools: Bool
    public var approvalPolicy: AgentApprovalPolicy
    public var systemPrompt: String?
    public var temperature: Double?
    public var localThinkingEffort: LocalThinkingEffort
    public var activeContextLimitTokens: Int?
    /// Optional set of workspace-relative file or directory paths this agent is allowed to mutate.
    /// Reads remain unrestricted across the workspace; `write_file`/`edit_file`/`delete_file`
    /// reject paths outside `allowedWritePaths` when non-nil (used by parallel Swarm workers).
    public var allowedWritePaths: Set<String>?
    /// App allowlist scope enforced by local Computer-Use tools (`NOCA` + `Dexter-1` + `MacKeyboardBridge`).
    public var computerControlScope: ComputerControlScope
    /// When `true`, explicitly activates Computer Use inside this coding session (always injects NOCA protocol
    /// and auto-starts installed NOCA controllers on demand).
    public var computerUseEnabled: Bool
    /// Snapshot of currently ready local/remote MaiaChat Media Studio image & video models injected into the
    /// system prompt so even text-only local models know they can call `generate_image` / `generate_video`.
    public var mediaStudioCapabilities: MediaStudioCapabilitySummary?
    /// Progressive-disclosure summary of enabled & trusted portable plugins (`~/.maiachat/plugins` & workspace).
    public var pluginCapabilities: PluginCapabilitySummary?

    /// Backwards-compatible numeric view of the effective iteration cap (`fixedLimit` or `runawaySafetyCeiling`).
    /// Setting a value `<= 0` switches to `.untilDone`; positive values set `.fixed(n)`.
    public var maxIterations: Int {
        get { turnLimit.effectiveLimit(runawayCeiling: runawaySafetyCeiling) }
        set { turnLimit = AgentTurnLimit(maxTurns: newValue) }
    }

    public init(
        mode: CodingAgentMode = .agent,
        workspaceURL: URL,
        routing: HybridRoutingConfig,
        turnLimit: AgentTurnLimit? = nil,
        maxIterations: Int? = nil,
        runawaySafetyCeiling: Int = AgentTurnLimit.defaultRunawaySafetyCeiling,
        midRunCompactionThreshold: Double = 0.72,
        verificationCommand: String? = nil,
        autoApproveReadOnlyTools: Bool = true,
        approvalPolicy: AgentApprovalPolicy = .askEveryTime,
        systemPrompt: String? = nil,
        temperature: Double? = 0.2,
        localThinkingEffort: LocalThinkingEffort = .auto,
        activeContextLimitTokens: Int? = nil,
        allowedWritePaths: Set<String>? = nil,
        computerControlScope: ComputerControlScope = .browserOnly,
        computerUseEnabled: Bool = false,
        mediaStudioCapabilities: MediaStudioCapabilitySummary? = nil,
        pluginCapabilities: PluginCapabilitySummary? = nil
    ) {
        self.mode = mode
        self.workspaceURL = workspaceURL
        self.routing = routing
        if let turnLimit {
            self.turnLimit = turnLimit
        } else if let maxIterations {
            self.turnLimit = AgentTurnLimit(maxTurns: maxIterations)
        } else {
            self.turnLimit = .untilDone
        }
        self.runawaySafetyCeiling = max(1, runawaySafetyCeiling)
        self.midRunCompactionThreshold = min(0.95, max(0.50, midRunCompactionThreshold))
        self.verificationCommand = verificationCommand
        self.autoApproveReadOnlyTools = autoApproveReadOnlyTools
        self.approvalPolicy = approvalPolicy
        self.systemPrompt = systemPrompt
        self.temperature = temperature
        self.localThinkingEffort = localThinkingEffort
        self.activeContextLimitTokens = activeContextLimitTokens
        self.allowedWritePaths = allowedWritePaths
        self.computerControlScope = computerControlScope
        self.computerUseEnabled = computerUseEnabled
        self.mediaStudioCapabilities = mediaStudioCapabilities
        self.pluginCapabilities = pluginCapabilities
    }
}

/// Live events emitted during a multi-step `LocalAgentLoopRunner` execution.
public enum AgentLoopEvent: Sendable {
    /// Emitted at the start of each turn. `maxIterations` is `nil` in `.untilDone` mode and positive for fixed caps / bounded phases.
    case iterationStarted(iteration: Int, maxIterations: Int?, routeLabel: String)
    case rolePhaseChanged(role: String, routeLabel: String, summary: String)
    /// Subtle live run-status event (e.g., mid-run compaction or doom-loop recovery nudge).
    case runNotice(String)
    case assistantTurnCompleted(LocalChatMessage)
    case stream(LocalStreamEvent)
    case toolRequested(LocalToolCall)
    case toolCompleted(id: String, name: String, output: String, isError: Bool)
    case verificationStarted(command: String)
    case verificationCompleted(command: String, exitCode: Int32, output: String)
    case escalated(reason: String, targetLabel: String)
    case contextLimitUpdated(Int)
    /// Emitted right before `.completed` whenever the loop halts due to a turn cap, safety ceiling, doom loop, or no-progress guard.
    case paused(reason: AgentLoopStopReason, summary: String, iterations: Int)
    case completed(finalText: String, iterations: Int, messages: [LocalChatMessage], telemetry: LocalStreamTelemetry?)
    case failed(String)
}

/// Built-in autonomous coding agent loop runner supporting Ask/Plan/Agent modes,
/// Approval Policies (`Ask every time | Auto | Full Access`), Hybrid auto-escalation,
/// true dual-role Orchestrator + Coder review loops, 7 workspace-confined tools, and verification gates.
public actor LocalAgentLoopRunner {
    public typealias ApprovalHandler = @Sendable (AgentToolApprovalRequest) async -> Bool

    private let client: LocalDirectClient

    public init(client: LocalDirectClient = LocalDirectClient()) {
        self.client = client
    }

    /// Standard coding tool definitions offered to the model based on `CodingAgentMode`.
    public static func tools(for mode: CodingAgentMode) -> [LocalToolDefinition] {
        let readOnly: [LocalToolDefinition] = [
            LocalToolDefinition(
                name: "read_file",
                description: "Read UTF-8 text contents of a file inside the workspace.",
                parametersJSON: #"{"type":"object","properties":{"path":{"type":"string","description":"Relative or workspace file path"},"start_line":{"type":"integer"},"end_line":{"type":"integer"}},"required":["path"]}"#
            ),
            LocalToolDefinition(
                name: "list_files",
                description: "List files and subdirectories inside the workspace (ignores .git, node_modules, .build).",
                parametersJSON: #"{"type":"object","properties":{"path":{"type":"string","description":"Optional subdirectory relative to workspace"},"max_depth":{"type":"integer"}}}"#
            ),
            LocalToolDefinition(
                name: "search_files",
                description: "Search text files in the workspace for a regex or case-insensitive substring pattern. Returns matching lines as relativePath:lineNumber: lineText.",
                parametersJSON: #"{"type":"object","properties":{"pattern":{"type":"string","description":"Regex or case-insensitive substring pattern to search for"},"path":{"type":"string","description":"Optional file or subdirectory relative to workspace"},"max_results":{"type":"integer","description":"Maximum matching lines to return (default 50)"}},"required":["pattern"]}"#
            ),
            LocalToolDefinition(
                name: "git_diff",
                description: "Show git diff for the workspace or a specific path.",
                parametersJSON: #"{"type":"object","properties":{"staged":{"type":"boolean"},"path":{"type":"string"}}}"#
            ),
            MediaStudioToolBridge.listModelsToolDefinition,
        ]

        let mutating: [LocalToolDefinition] = [
            LocalToolDefinition(
                name: "write_file",
                description: "Create or overwrite a file inside the workspace with full content.",
                parametersJSON: #"{"type":"object","properties":{"path":{"type":"string"},"content":{"type":"string"}},"required":["path","content"]}"#
            ),
            LocalToolDefinition(
                name: "edit_file",
                description: "Replace an exact substring inside an existing workspace file. Fails if old_text matches multiple times unless replace_all is true.",
                parametersJSON: #"{"type":"object","properties":{"path":{"type":"string"},"old_text":{"type":"string"},"new_text":{"type":"string"},"replace_all":{"type":"boolean","description":"Replace all occurrences instead of requiring a single unique match (default false)"}},"required":["path","old_text","new_text"]}"#
            ),
            LocalToolDefinition(
                name: "run_command",
                description: "Run a non-blocking shell command in the workspace root (60s timeout) and capture stdout/stderr and exit code.",
                parametersJSON: #"{"type":"object","properties":{"command":{"type":"string"}},"required":["command"]}"#
            ),
            ScultaToolBridge.toolDefinition,
            MediaStudioToolBridge.generateImageToolDefinition,
            MediaStudioToolBridge.generateVideoToolDefinition,
            LocalToolDefinition(
                name: "computer_list_apps",
                description: "List visible open macOS GUI applications (with frontmost active app), current Computer-Use safety scope, Panic-Stop state, and Accessibility/Screen Recording permission status.",
                parametersJSON: #"{"type":"object","properties":{}}"#
            ),
            LocalToolDefinition(
                name: "computer_observe",
                description: "Inspect macOS desktop windows, Accessibility tree elements (with semantic refs and state_id), and optional screenshot metadata via local NVIDIA NOCA computer_controller (https://127.0.0.1:18800). Read-only.",
                parametersJSON: #"{"type":"object","properties":{"mode":{"type":"string","enum":["windows","accessibility","screenshot"],"description":"What to observe: windows list, semantic accessibility tree, or screenshot state_id. Default: accessibility"},"root_id":{"type":"string","description":"Optional window root_id returned by mode='windows'"}},"required":[]}"#
            ),
            LocalToolDefinition(
                name: "computer_focus_app",
                description: "Focus (bring to foreground) an open macOS application by name or bundle ID. Gated by ComputerUseSafetyGuard scope (Browser Only or All Open Apps).",
                parametersJSON: #"{"type":"object","properties":{"app_name":{"type":"string","description":"Application display name or bundle ID (e.g. Safari, Google Chrome, Arc)"}},"required":["app_name"]}"#
            ),
            LocalToolDefinition(
                name: "computer_mouse",
                description: "Execute one short atomic mouse gesture (click, double-click, right-click, drag, or visual scroll) via local Dexter-1 0.8B MLX. Gated by ComputerUseSafetyGuard, app scope, sensitive-action confirmation, and Panic-Stop.",
                parametersJSON: #"{"type":"object","properties":{"instruction":{"type":"string","description":"Short atomic mouse gesture instruction quoting exact visible labels (e.g. Click the \"Apply\" button)"},"target_app":{"type":"string","description":"Target open macOS application name (e.g. Safari, Google Chrome)"},"end_mode":{"type":"string","enum":["release","status"],"description":"Stop after first button release (clicks) or status completion (drags/scrolls). Default: release"},"timeout_seconds":{"type":"number","description":"Step timeout in seconds (max 15)"}},"required":["instruction","target_app"]}"#
            ),
            LocalToolDefinition(
                name: "computer_keyboard",
                description: "Type text or press a keyboard shortcut in the focused macOS app via native CGEvent (complements Dexter-1 mouse control). Gated by ComputerUseSafetyGuard, Accessibility permission check, and Panic-Stop.",
                parametersJSON: #"{"type":"object","properties":{"action":{"type":"string","enum":["type","shortcut"],"description":"Whether to type Unicode text or press a key shortcut"},"text":{"type":"string","description":"Text to type when action is 'type'"},"key":{"type":"string","description":"Key name when action is 'shortcut' (e.g. l, return, tab, escape, c, v)"},"modifiers":{"type":"array","items":{"type":"string"},"description":"Optional modifiers for shortcut (e.g. [\"command\"], [\"command\", \"shift\"])"},"target_app":{"type":"string","description":"Target open macOS application name (e.g. Safari, Google Chrome)"}},"required":["action","target_app"]}"#
            ),
            LocalToolDefinition(
                name: "noca_computer_action",
                description: "Execute a state-bound desktop click, scroll, text type, or hotkey via local NVIDIA NOCA computer_controller using a state_id from computer_observe. Strictly gated by ComputerUseSafetyGuard and Panic-Stop.",
                parametersJSON: #"{"type":"object","properties":{"action":{"type":"string","enum":["click","scroll","type","hotkey"],"description":"Desktop action to perform"},"state_id":{"type":"string","description":"Fresh state_id returned by computer_observe"},"target_app":{"type":"string","description":"Target open macOS app name (for safety scope check)"},"ref":{"type":"string","description":"Optional semantic Accessibility element ref from computer_observe"},"x":{"type":"number","description":"Optional screen X coordinate (when not using ref)"},"y":{"type":"number","description":"Optional screen Y coordinate (when not using ref)"},"button":{"type":"string","enum":["left","right","middle"],"description":"Mouse button for click (default left)"},"count":{"type":"integer","description":"Click count 1..3 (default 1)"},"direction":{"type":"string","enum":["up","down","left","right"],"description":"Scroll direction"},"amount":{"type":"integer","description":"Scroll amount (default 3)"},"text":{"type":"string","description":"Text to type for action='type'"},"replace":{"type":"boolean","description":"Replace existing field contents for action='type'"},"keys":{"type":"array","items":{"type":"string"},"description":"Key names for action='hotkey' (e.g. [\"command\",\"l\"])"},"instruction":{"type":"string","description":"Short human-readable description of the action"}},"required":["action","state_id","target_app"]}"#
            ),
            LocalToolDefinition(
                name: "noca_browser_action",
                description: "Drive Chromium via local NVIDIA NOCA browser_controller (https://127.0.0.1:18801): initiate session, navigate to URL, inspect page state, click element index, type text, or cleanup session. Gated by ComputerUseSafetyGuard.",
                parametersJSON: #"{"type":"object","properties":{"action":{"type":"string","enum":["initiate","navigate","state","click","input_text","cleanup"],"description":"Browser controller action"},"session_id":{"type":"string","description":"Session ID returned by action='initiate'"},"url":{"type":"string","description":"Target URL for action='navigate'"},"index":{"type":"integer","description":"Interactive element index for click or input_text"},"text":{"type":"string","description":"Text to enter for action='input_text'"}},"required":["action"]}"#
            ),
        ]

        switch mode {
        case .chat, .ask:
            return []
        case .plan:
            return readOnly
        case .agent:
            return readOnly + mutating
        }
    }

    /// Returns built-in tools plus optional progressive-disclosure plugin skill reader, trusted MCP tools,
    /// and (when explicitly enabled in Chat mode) computer-control & media generation tools.
    public static func tools(
        for mode: CodingAgentMode,
        pluginCapabilities: PluginCapabilitySummary?,
        computerUseEnabled: Bool = false
    ) -> [LocalToolDefinition] {
        var result = tools(for: mode)
        if mode == .chat && computerUseEnabled {
            let computerNames: Set<String> = [
                "computer_list_apps", "computer_focus_app", "computer_mouse", "computer_keyboard",
                "noca_computer_action", "noca_browser_action",
            ]
            result.append(contentsOf: tools(for: .agent).filter { computerNames.contains($0.name) })
        }
        guard mode != .ask && mode != .chat, let caps = pluginCapabilities else {
            return result
        }
        if !caps.skills.isEmpty {
            result.append(
                LocalToolDefinition(
                    name: PluginCapabilitySummary.readSkillToolName,
                    description: "Load the full instructions of an installed plugin SKILL.md on demand by skill name.",
                    parametersJSON: #"{"type":"object","properties":{"name":{"type":"string","description":"Exact skill name listed in INSTALLED PLUGIN SKILLS"}},"required":["name"]}"#
                )
            )
        }
        if !caps.mcpServers.isEmpty {
            result.append(
                LocalToolDefinition(
                    name: PluginCapabilitySummary.listMCPToolsToolName,
                    description: "List tools exposed by an enabled, user-trusted plugin MCP server.",
                    parametersJSON: #"{"type":"object","properties":{"server":{"type":"string","description":"Exact MCP server name listed in TRUSTED PLUGIN MCP SERVERS"}},"required":["server"]}"#
                )
            )
            result.append(
                LocalToolDefinition(
                    name: PluginCapabilitySummary.callMCPToolToolName,
                    description: "Invoke a tool on an enabled, user-trusted plugin MCP server (requires approval under standard policy).",
                    parametersJSON: #"{"type":"object","properties":{"server":{"type":"string","description":"Exact MCP server name"},"tool":{"type":"string","description":"Tool name returned by list_plugin_mcp_tools"},"arguments":{"type":"object","description":"JSON arguments object for the MCP tool"}},"required":["server","tool"]}"#
                )
            )
        }
        return result
    }

    public static func isMutatingTool(_ name: String) -> Bool {
        switch name {
        case "write_file", "edit_file", "delete_file", "run_command", "sculta_3d",
             "generate_image", "generate_video",
             "computer_focus_app", "computer_mouse", "computer_keyboard",
             "noca_computer_action", "noca_browser_action",
             PluginCapabilitySummary.callMCPToolToolName:
            return true
        default:
            return false
        }
    }

    /// Detects destructive shell commands that still require explicit approval under `.autoWorkspace`.
    public static func isDestructiveCommand(_ command: String) -> Bool {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        let patterns: [String] = [
            #"(?i)\brm\s+-[a-z]*r[a-z]*f\b"#,
            #"(?i)\brm\s+-[a-z]*f[a-z]*r\b"#,
            #"(?i)\brm\s+(?:-[a-z]*r\s+-[a-z]*f|-[a-z]*f\s+-[a-z]*r|--recursive\s+--force|--force\s+--recursive)\b"#,
            #"(?i)\bsudo\b"#,
            #"(?i)\bgit\s+reset\s+--hard\b"#,
            #"(?i)\bgit\s+push\b[^\n]*(?:--force(?:-with-lease)?\b|\s-f\b)"#,
            #"(?i)\bmkfs(?:\.[a-z0-9]+)?\b"#,
            #"(?i)\bdd\s+"#,
            #"\bchmod\s+(?:-[a-zA-Z]*R\b|--recursive\b)"#,
            #"(?i)\b(?:curl|wget)\b[^\n|]*\|\s*(?:sudo\s+)?(?:sh|bash|zsh)\b"#,
            #">\s*/dev/(?!null\b)"#,
        ]

        let range = NSRange(trimmed.startIndex..., in: trimmed)
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern),
               regex.firstMatch(in: trimmed, range: range) != nil {
                return true
            }
        }
        return false
    }

    /// Determines whether a tool call requires prompting `approveTool` under the active `AgentApprovalPolicy`.
    public static func requiresApproval(
        for call: LocalToolCall,
        policy: AgentApprovalPolicy,
        autoApproveReadOnlyTools: Bool = true
    ) -> Bool {
        let mutating = isMutatingTool(call.name)
        if !mutating {
            return !autoApproveReadOnlyTools && policy != .fullAccess
        }
        if call.name == "computer_mouse" || call.name == "computer_keyboard"
            || call.name == "noca_computer_action" || call.name == "noca_browser_action" {
            let args = call.decodedArguments()
            let targetApp = (args["target_app"] as? String) ?? (call.name == "noca_browser_action" ? "Google Chrome" : nil)
            let instruction: String
            switch call.name {
            case "computer_mouse":
                instruction = (args["instruction"] as? String) ?? ""
            case "computer_keyboard":
                let text = (args["text"] as? String) ?? ""
                let key = (args["key"] as? String) ?? ""
                instruction = text.isEmpty ? key : text
            case "noca_computer_action":
                let action = (args["action"] as? String) ?? ""
                let text = (args["text"] as? String) ?? ""
                let descr = (args["instruction"] as? String) ?? ""
                instruction = [action, descr, text].filter { !$0.isEmpty }.joined(separator: " ")
            default:
                let action = (args["action"] as? String) ?? ""
                let url = (args["url"] as? String) ?? ""
                let text = (args["text"] as? String) ?? ""
                instruction = [action, url, text].filter { !$0.isEmpty }.joined(separator: " ")
            }
            if ComputerUseSafetyGuard.shared.requiresConfirmation(instruction: instruction, appName: targetApp) {
                return true
            }
        }
        switch policy {
        case .fullAccess:
            return false
        case .autoWorkspace:
            if call.name == "write_file" || call.name == "edit_file" || call.name == "sculta_3d"
                || call.name == "generate_image" || call.name == "generate_video"
                || call.name == "computer_focus_app" || call.name == "computer_mouse" || call.name == "computer_keyboard"
                || call.name == "noca_computer_action" || call.name == "noca_browser_action" {
                return false
            }
            if call.name == "run_command" {
                let cmd = (call.decodedArguments()["command"] as? String) ?? ""
                return isDestructiveCommand(cmd)
            }
            return true
        case .askEveryTime:
            return true
        }
    }

    /// Parses an Orchestrator review reply into `.approved` or `.revise`.
    public static func parseOrchestratorReviewVerdict(_ text: String) -> OrchestratorReviewVerdict {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let firstLine = trimmed
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? ""
        let normalizedLead = firstLine
            .trimmingCharacters(in: CharacterSet(charactersIn: "*#_>`- "))
            .uppercased()

        if normalizedLead.hasPrefix("APPROVED:") || normalizedLead == "APPROVED" {
            return .approved(trimmed)
        }
        if normalizedLead.hasPrefix("REVISE:") || normalizedLead == "REVISE" {
            return .revise(trimmed)
        }
        return .revise(trimmed)
    }

    /// Runs an autonomous coding loop (single-model, auto-escalate, or dual-role Orchestrator + Coder)
    /// and yields real-time events for UI streaming.
    public func run(
        prompt: String,
        history: [LocalChatMessage] = [],
        configuration: AgentLoopConfiguration,
        approveTool: @escaping ApprovalHandler = { !$0.isMutating },
        turnGate: SwarmTurnGate? = nil,
        mediaToolHandler: MediaStudioToolHandler? = nil
    ) -> AsyncStream<AgentLoopEvent> {
        let client = self.client
        return AsyncStream { continuation in
            let task = Task {
                if configuration.mode == .agent,
                   configuration.routing.executionMode == .orchestratorAndWorker,
                   let orchestratorEndpoint = configuration.routing.orchestrator {
                    await Self.runOrchestratorAndWorker(
                        client: client,
                        prompt: prompt,
                        history: history,
                        configuration: configuration,
                        orchestratorEndpoint: orchestratorEndpoint,
                        approveTool: approveTool,
                        mediaToolHandler: mediaToolHandler,
                        continuation: continuation
                    )
                    return
                }

                await Self.runSingleOrEscalatingLoop(
                    client: client,
                    prompt: prompt,
                    history: history,
                    configuration: configuration,
                    approveTool: approveTool,
                    turnGate: turnGate,
                    mediaToolHandler: mediaToolHandler,
                    continuation: continuation
                )
            }

            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    // MARK: - Single / Escalation Fallback Loop

    private static func runSingleOrEscalatingLoop(
        client: LocalDirectClient,
        prompt: String,
        history: [LocalChatMessage],
        configuration: AgentLoopConfiguration,
        approveTool: @escaping ApprovalHandler,
        turnGate: SwarmTurnGate? = nil,
        mediaToolHandler: MediaStudioToolHandler? = nil,
        continuation: AsyncStream<AgentLoopEvent>.Continuation
    ) async {
        var conversation = history
        conversation.append(LocalChatMessage(role: .user, content: prompt))
        // Uncompacted user-facing transcript so mid-run context compaction never erases earlier
        // progress narration ("Let me check…") or reasoning from the completed thread.
        var transcript = conversation

        let availableTools = Self.tools(
            for: configuration.mode,
            pluginCapabilities: configuration.pluginCapabilities,
            computerUseEnabled: configuration.computerUseEnabled
        )
        let systemPrompt = Self.buildSystemPrompt(configuration: configuration, prompt: prompt)
        var activeEndpoint = (configuration.mode == .plan && configuration.routing.useCloudForPlanning)
            ? (configuration.routing.escalationCloud ?? configuration.routing.primaryLocal)
            : configuration.routing.primaryLocal

        let hardCeiling = configuration.turnLimit.effectiveLimit(runawayCeiling: configuration.runawaySafetyCeiling)
        let displayedMaxIterations = configuration.turnLimit.fixedLimit

        var lastText = ""
        var lastTelemetry: LocalStreamTelemetry?
        var verificationFailures = 0
        var lengthRecoveries = 0
        var repetitionRecoveries = 0
        var activeContextLimit = configuration.activeContextLimitTokens
        var lastReportedPromptTokens: Int?
        var doomGuard = AgentDoomLoopGuard()
        var completedFiles: [String] = []
        var successfulToolsCount = 0
        var failedToolsCount = 0
        var lastSuccessfulAction: String?
        var lastFailureSummary: String?

        for iteration in 1...hardCeiling {
            if Task.isCancelled {
                continuation.yield(.failed("Cancelled."))
                continuation.finish()
                return
            }

            let routeLabel = activeEndpoint.label ?? activeEndpoint.modelID
            continuation.yield(.iterationStarted(
                iteration: iteration,
                maxIterations: displayedMaxIterations,
                routeLabel: routeLabel
            ))

            let turnResult: StreamTurnResult
            do {
                turnResult = try await collectStreamTurnWithContextCompaction(
                    client: client,
                    endpoint: activeEndpoint,
                    messages: &conversation,
                    tools: availableTools,
                    temperature: configuration.temperature,
                    systemPrompt: systemPrompt,
                    workingDirectory: configuration.workspaceURL,
                    allowCLIFullAccess: configuration.approvalPolicy == .fullAccess,
                    thinkingEffort: activeEndpoint.isLocalEndpoint ? configuration.localThinkingEffort : nil,
                    contextLimitTokens: &activeContextLimit,
                    lastReportedPromptTokens: lastReportedPromptTokens,
                    proactiveCompactionThreshold: configuration.midRunCompactionThreshold,
                    turnGate: turnGate,
                    continuation: continuation
                )
            } catch {
                if let cloud = configuration.routing.escalationCloud,
                   cloud.baseURL != activeEndpoint.baseURL || cloud.modelID != activeEndpoint.modelID {
                    let reason = "Primary route failed (\(error.localizedDescription)); escalating to cloud."
                    activeEndpoint = cloud
                    continuation.yield(.escalated(reason: reason, targetLabel: cloud.label ?? cloud.modelID))
                    continue
                }
                continuation.yield(.failed(error.localizedDescription))
                continuation.finish()
                return
            }

            if let loopReason = turnResult.repetitionLoopReason,
               repetitionRecoveries < 3,
               iteration < hardCeiling {
                repetitionRecoveries += 1
                if let t = turnResult.telemetry {
                    lastTelemetry = t
                }
                continuation.yield(.runNotice("Detected text repetition loop — nudging agent to continue cleanly"))
                conversation.append(LocalChatMessage(
                    role: .user,
                    content: "Circuit breaker stopped your previous turn because it entered a repetition loop (\(loopReason)). Do NOT repeat prior thoughts — immediately emit your next tool call (`write_file`, `edit_file`, `run_command`) or return a concise final summary."
                ))
                continue
            }

            if let err = turnResult.streamError {
                continuation.yield(.failed(err))
                continuation.finish()
                return
            }

            if let t = turnResult.telemetry {
                lastTelemetry = t
                if t.promptTokens > 0 { lastReportedPromptTokens = t.promptTokens }
            }
            lastText = turnResult.text
            let assistantMsg = LocalChatMessage(
                role: .assistant,
                content: turnResult.text,
                reasoning: turnResult.reasoning.isEmpty ? nil : turnResult.reasoning,
                toolCalls: turnResult.toolCalls.isEmpty ? nil : turnResult.toolCalls,
                authorLabel: routeLabel,
                telemetry: turnResult.telemetry
            )
            conversation.append(assistantMsg)
            transcript.append(assistantMsg)
            continuation.yield(.assistantTurnCompleted(assistantMsg))

            if !turnResult.toolCalls.isEmpty {
                var turnToolResults: [(toolName: String, argumentsJSON: String, output: String, isError: Bool)] = []
                for call in turnResult.toolCalls {
                    let (output, isError) = await executeToolWithApproval(
                        call: call,
                        configuration: configuration,
                        approveTool: approveTool,
                        mediaToolHandler: mediaToolHandler,
                        continuation: continuation
                    )
                    turnToolResults.append((
                        toolName: call.name,
                        argumentsJSON: call.argumentsJSON,
                        output: output,
                        isError: isError
                    ))
                    let summaryLabel = Self.summarizeToolCall(call)
                    if isError {
                        failedToolsCount += 1
                        let errLine = AgentDoomLoopGuard.normalizeErrorSignature(output)
                        lastFailureSummary = errLine.isEmpty ? summaryLabel : "\(summaryLabel) — \(errLine)"
                    } else {
                        successfulToolsCount += 1
                        lastSuccessfulAction = summaryLabel
                        if (call.name == "write_file" || call.name == "edit_file" || call.name == "delete_file"
                            || call.name == "generate_image" || call.name == "generate_video"),
                           let path = call.decodedArguments()["path"] as? String,
                           !path.isEmpty,
                           !completedFiles.contains(path) {
                            completedFiles.append(path)
                        }
                    }
                    let toolMsg = LocalChatMessage(
                        role: .tool,
                        content: output,
                        toolCallID: call.id,
                        toolName: call.name
                    )
                    conversation.append(toolMsg)
                    transcript.append(toolMsg)
                }

                switch doomGuard.recordTurn(results: turnToolResults, isReadOnlyMode: configuration.mode == .plan) {
                case .allow:
                    break
                case .nudge(let notice, let nudgePrompt):
                    continuation.yield(.runNotice(notice))
                    conversation.append(LocalChatMessage(role: .user, content: nudgePrompt))
                case .halt(let stopReason, let detail):
                    let stopSummary = Self.buildPauseSummary(
                        reason: stopReason,
                        iterations: iteration,
                        turnLimit: configuration.turnLimit,
                        runawayCeiling: configuration.runawaySafetyCeiling,
                        detail: detail,
                        completedFiles: completedFiles,
                        successfulToolsCount: successfulToolsCount,
                        failedToolsCount: failedToolsCount,
                        lastSuccessfulAction: lastSuccessfulAction,
                        lastFailureSummary: lastFailureSummary
                    )
                    let pauseMsg = LocalChatMessage(
                        role: .assistant,
                        content: stopSummary,
                        authorLabel: routeLabel,
                        telemetry: lastTelemetry
                    )
                    conversation.append(pauseMsg)
                    transcript.append(pauseMsg)
                    continuation.yield(.assistantTurnCompleted(pauseMsg))
                    continuation.yield(.paused(reason: stopReason, summary: stopSummary, iterations: iteration))
                    continuation.yield(.completed(
                        finalText: stopSummary,
                        iterations: iteration,
                        messages: transcript,
                        telemetry: lastTelemetry
                    ))
                    continuation.finish()
                    return
                }
                continue
            }

            if Self.isLengthTruncated(turnResult.finishReason),
               lengthRecoveries < 2,
               iteration < hardCeiling {
                lengthRecoveries += 1
                conversation.append(LocalChatMessage(
                    role: .user,
                    content: Self.lengthTruncationRecoveryPrompt
                ))
                continue
            }

            if configuration.mode == .agent,
               let verifyCmd = configuration.verificationCommand?.trimmingCharacters(in: .whitespacesAndNewlines),
               !verifyCmd.isEmpty {
                continuation.yield(.verificationStarted(command: verifyCmd))
                let (exitCode, verifyOutput) = await Self.runShellCommand(verifyCmd, in: configuration.workspaceURL)
                continuation.yield(.verificationCompleted(command: verifyCmd, exitCode: exitCode, output: verifyOutput))

                if exitCode != 0 && iteration < hardCeiling {
                    verificationFailures += 1
                    if configuration.routing.escalateOnVerificationFailure,
                       verificationFailures >= 1,
                       let cloud = configuration.routing.escalationCloud,
                       cloud.baseURL != activeEndpoint.baseURL || cloud.modelID != activeEndpoint.modelID {
                        activeEndpoint = cloud
                        continuation.yield(.escalated(
                            reason: "Verification `\(verifyCmd)` failed (exit \(exitCode)); escalating to \(cloud.label ?? cloud.modelID).",
                            targetLabel: cloud.label ?? cloud.modelID
                        ))
                    }
                    let clipped = String(verifyOutput.prefix(6000))
                    conversation.append(LocalChatMessage(
                        role: .user,
                        content: "Verification command `\(verifyCmd)` failed with exit code \(exitCode).\nOutput:\n```\n\(clipped)\n```\nPlease diagnose and fix the failure."
                    ))
                    continue
                }
            }

            continuation.yield(.completed(
                finalText: lastText,
                iterations: iteration,
                messages: transcript,
                telemetry: lastTelemetry
            ))
            continuation.finish()
            return
        }

        // Loop hit either a manual fixed turn cap or the runaway safety ceiling without natural completion.
        // Always emit a structured, non-blank continuation summary + `.paused(...)` event so Studio surfaces Continue.
        let stopReason: AgentLoopStopReason = configuration.turnLimit.isUntilDone
            ? .runawaySafetyCeilingReached
            : .fixedTurnLimitReached
        let pauseSummary = Self.buildPauseSummary(
            reason: stopReason,
            iterations: hardCeiling,
            turnLimit: configuration.turnLimit,
            runawayCeiling: configuration.runawaySafetyCeiling,
            detail: nil,
            completedFiles: completedFiles,
            successfulToolsCount: successfulToolsCount,
            failedToolsCount: failedToolsCount,
            lastSuccessfulAction: lastSuccessfulAction,
            lastFailureSummary: lastFailureSummary
        )
        let finalRouteLabel = activeEndpoint.label ?? activeEndpoint.modelID
        let trimmedLastText = lastText.trimmingCharacters(in: .whitespacesAndNewlines)
        let combinedFinalText = trimmedLastText.isEmpty
            ? pauseSummary
            : "\(trimmedLastText)\n\n---\n\n\(pauseSummary)"
        let pauseMsg = LocalChatMessage(
            role: .assistant,
            content: pauseSummary,
            authorLabel: finalRouteLabel,
            telemetry: lastTelemetry
        )
        conversation.append(pauseMsg)
        transcript.append(pauseMsg)
        continuation.yield(.assistantTurnCompleted(pauseMsg))
        continuation.yield(.paused(reason: stopReason, summary: pauseSummary, iterations: hardCeiling))
        continuation.yield(.completed(
            finalText: combinedFinalText,
            iterations: hardCeiling,
            messages: transcript,
            telemetry: lastTelemetry
        ))
        continuation.finish()
    }

    /// Formats a clear, non-blank human-readable stop summary whenever a run pauses due to a turn cap,
    /// runaway safety ceiling, doom-loop guard, or no-progress guard.
    public static func buildPauseSummary(
        reason: AgentLoopStopReason,
        iterations: Int,
        turnLimit: AgentTurnLimit,
        runawayCeiling: Int = AgentTurnLimit.defaultRunawaySafetyCeiling,
        detail: String? = nil,
        completedFiles: [String] = [],
        successfulToolsCount: Int = 0,
        failedToolsCount: Int = 0,
        lastSuccessfulAction: String? = nil,
        lastFailureSummary: String? = nil
    ) -> String {
        let headline: String
        switch reason {
        case .fixedTurnLimitReached:
            let cap = turnLimit.fixedLimit ?? iterations
            headline = "**Paused at the \(cap)-turn limit** (completed \(iterations) \(iterations == 1 ? "step" : "steps"))."
        case .runawaySafetyCeilingReached:
            headline = "**Paused at the \(runawayCeiling)-turn safety ceiling** to prevent an infinite loop."
        case .doomLoopHalted:
            headline = "**Paused automatically — repeated failing action detected** (at step \(iterations))."
        case .noProgressHalted:
            headline = "**Paused automatically — no progress detected** (at step \(iterations))."
        case .completedNormally:
            headline = "Completed in \(iterations) \(iterations == 1 ? "step" : "steps")."
        }

        var bullets: [String] = []
        if let detail, !detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            bullets.append("- **Why it paused:** \(detail)")
        }

        if !completedFiles.isEmpty {
            let fileList = completedFiles.prefix(12).map { "`\($0)`" }.joined(separator: ", ")
            let more = completedFiles.count > 12 ? " (+\(completedFiles.count - 12) more)" : ""
            bullets.append("- **Completed so far:** Updated \(fileList)\(more) (\(successfulToolsCount) tool \(successfulToolsCount == 1 ? "call" : "calls") succeeded).")
        } else if successfulToolsCount > 0 {
            let lastSuffix = lastSuccessfulAction.map { " — last: `\($0)`" } ?? ""
            bullets.append("- **Completed so far:** \(successfulToolsCount) tool \(successfulToolsCount == 1 ? "call" : "calls") succeeded\(lastSuffix).")
        } else {
            bullets.append("- **Completed so far:** No workspace files were modified before pausing.")
        }

        switch reason {
        case .fixedTurnLimitReached:
            let lastActionNote = lastSuccessfulAction.map { " (last action: `\($0)`)" } ?? ""
            bullets.append("- **What remains:** The agent was still actively working\(lastActionNote). Click **Continue** to keep going from here, or switch to **Until done** in the toolbar.")
        case .runawaySafetyCeilingReached:
            bullets.append("- **What remains:** Review the workspace changes so far and click **Continue** if more work is needed.")
        case .doomLoopHalted, .noProgressHalted:
            if let lastFailureSummary, !lastFailureSummary.isEmpty {
                bullets.append("- **Last blocker:** `\(lastFailureSummary)`")
            }
            bullets.append("- **Next step:** Inspect the blocker above, adjust instructions if needed, or click **Continue** to retry with a fresh step.")
        case .completedNormally:
            break
        }

        return ([headline, ""] + bullets).joined(separator: "\n")
    }

    // MARK: - Dual-Role Orchestrator + Coder Execution Loop

    private static func runOrchestratorAndWorker(
        client: LocalDirectClient,
        prompt: String,
        history: [LocalChatMessage],
        configuration: AgentLoopConfiguration,
        orchestratorEndpoint: LocalEndpointConfig,
        approveTool: @escaping ApprovalHandler,
        mediaToolHandler: MediaStudioToolHandler? = nil,
        continuation: AsyncStream<AgentLoopEvent>.Continuation
    ) async {
        let coderEndpoint = configuration.routing.coder
        let orchestratorLabel = orchestratorEndpoint.label ?? orchestratorEndpoint.modelID
        let coderLabel = coderEndpoint.label ?? coderEndpoint.modelID
        let maxReviewRounds = min(6, max(1, configuration.routing.maxReviewRounds))
        let extraContext = configuration.systemPrompt?.trimmingCharacters(in: .whitespacesAndNewlines)

        var transcript = history
        transcript.append(LocalChatMessage(role: .user, content: prompt))

        var totalIterations = 0
        var lastTelemetry: LocalStreamTelemetry?

        // MARK: Step 1 — Orchestrator Plan (Read-Only Tools ONLY, ZERO code writing)
        continuation.yield(.rolePhaseChanged(
            role: "Orchestrator",
            routeLabel: orchestratorLabel,
            summary: "Planning architecture & coder instructions"
        ))

        let planTools = Self.tools(for: .plan, pluginCapabilities: configuration.pluginCapabilities)
        var planSystemPrompt = """
        You are the Technical Orchestrator for workspace \(configuration.workspaceURL.path).
        Inspect ONLY the minimum files needed inside \(configuration.workspaceURL.path) (at most 3 read turns).
        Produce a concise, concrete architecture & step-by-step implementation brief for the Coder agent under 1,000 words with exact workspace-relative file paths, key function/API signatures, and verification test expectations.
        Do NOT write files or full code implementations yourself — delegate all coding and verification to the Coder.
        NEVER reference or tell the Coder to read external skills, dotfiles, or any files outside \(configuration.workspaceURL.path) (the Coder is strictly workspace-confined).
        """
        if let extraContext, !extraContext.isEmpty {
            planSystemPrompt += "\n\nAdditional workspace instructions:\n\(extraContext)"
        }
        if let mediaSummary = configuration.mediaStudioCapabilities {
            planSystemPrompt += "\n\n" + mediaSummary.systemPromptBlock(forCLITransport: orchestratorEndpoint.isCLITransport)
        }

        var planMessages = history
        var initialPlanPrompt = prompt
        // If Orchestrator runs over MaiaChat UI chat (no native tool calls), supply a compact workspace tree snapshot.
        if orchestratorEndpoint.dialect == .maiaCloudChat && !orchestratorEndpoint.usesMaiaExternalAPIKey {
            let treeText = await workspaceFileListSummary(at: configuration.workspaceURL)
            if !treeText.isEmpty {
                initialPlanPrompt += "\n\nCurrent workspace files:\n\(treeText)"
            }
        }
        planMessages.append(LocalChatMessage(role: .user, content: initialPlanPrompt))

        let maxPlanTurns = 4
        var orchestratorBrief = ""
        var orchestratorContextLimit: Int? = nil
        for planTurn in 1...maxPlanTurns {
            if Task.isCancelled {
                continuation.yield(.failed("Cancelled."))
                continuation.finish()
                return
            }

            totalIterations += 1
            continuation.yield(.iterationStarted(
                iteration: planTurn,
                maxIterations: maxPlanTurns,
                routeLabel: "Orchestrator · \(orchestratorLabel)"
            ))

            let turn: StreamTurnResult
            do {
                turn = try await collectStreamTurnWithContextCompaction(
                    client: client,
                    endpoint: orchestratorEndpoint,
                    messages: &planMessages,
                    tools: planTools,
                    temperature: configuration.temperature,
                    systemPrompt: planSystemPrompt,
                    workingDirectory: configuration.workspaceURL,
                    allowCLIFullAccess: false,
                    thinkingEffort: orchestratorEndpoint.isLocalEndpoint ? configuration.localThinkingEffort : nil,
                    contextLimitTokens: &orchestratorContextLimit,
                    lastReportedPromptTokens: nil,
                    continuation: continuation
                )
            } catch {
                continuation.yield(.failed("Orchestrator plan failed: \(error.localizedDescription)"))
                continuation.finish()
                return
            }

            if let err = turn.streamError {
                continuation.yield(.failed("Orchestrator plan error: \(err)"))
                continuation.finish()
                return
            }

            if let t = turn.telemetry { lastTelemetry = t }
            let planMsg = LocalChatMessage(
                role: .assistant,
                content: turn.text,
                reasoning: turn.reasoning.isEmpty ? nil : turn.reasoning,
                toolCalls: turn.toolCalls.isEmpty ? nil : turn.toolCalls,
                authorLabel: "Orchestrator · \(orchestratorLabel)",
                telemetry: turn.telemetry
            )
            planMessages.append(planMsg)
            transcript.append(planMsg)
            continuation.yield(.assistantTurnCompleted(planMsg))

            if turn.toolCalls.isEmpty {
                orchestratorBrief = turn.text
                break
            }

            // Execute read-only tools ONLY; strictly reject any mutating tool call from Orchestrator.
            for call in turn.toolCalls {
                continuation.yield(.toolRequested(call))
                let (output, isError): (String, Bool)
                if Self.isMutatingTool(call.name) {
                    (output, isError) = ("Orchestrator is read-only; delegate file modifications and commands to the Coder.", true)
                } else {
                    let approved: Bool
                    if Self.requiresApproval(
                        for: call,
                        policy: configuration.approvalPolicy,
                        autoApproveReadOnlyTools: configuration.autoApproveReadOnlyTools
                    ) {
                        let req = AgentToolApprovalRequest(
                            toolCallID: call.id,
                            toolName: call.name,
                            summary: Self.summarizeToolCall(call),
                            argumentsJSON: call.argumentsJSON,
                            isMutating: false
                        )
                        approved = await approveTool(req)
                    } else {
                        approved = true
                    }
                    if approved {
                        (output, isError) = await Self.executeTool(
                            call,
                            workspaceURL: configuration.workspaceURL,
                            allowedWritePaths: configuration.allowedWritePaths,
                            mediaToolHandler: mediaToolHandler,
                            mediaCapabilities: configuration.mediaStudioCapabilities
                        )
                    } else {
                        (output, isError) = ("Tool execution denied by user.", true)
                    }
                }
                continuation.yield(.toolCompleted(id: call.id, name: call.name, output: output, isError: isError))
                let toolMsg = LocalChatMessage(role: .tool, content: output, toolCallID: call.id, toolName: call.name)
                planMessages.append(toolMsg)
                transcript.append(toolMsg)
            }

            if planTurn == maxPlanTurns {
                // Force one concise tool-free synthesis turn so the Coder receives concrete instructions.
                planMessages.append(LocalChatMessage(
                    role: .user,
                    content: "Now provide your final architecture & step-by-step implementation brief for the Coder agent without calling more tools."
                ))
                totalIterations += 1
                do {
                    let synth = try await collectStreamTurn(
                        client: client,
                        endpoint: orchestratorEndpoint,
                        messages: planMessages,
                        tools: [],
                        temperature: configuration.temperature,
                        systemPrompt: planSystemPrompt,
                        workingDirectory: configuration.workspaceURL,
                        allowCLIFullAccess: false,
                        continuation: continuation
                    )
                    if let t = synth.telemetry { lastTelemetry = t }
                    orchestratorBrief = synth.text
                    let synthMsg = LocalChatMessage(
                        role: .assistant,
                        content: synth.text,
                        reasoning: synth.reasoning.isEmpty ? nil : synth.reasoning,
                        authorLabel: "Orchestrator · \(orchestratorLabel)",
                        telemetry: synth.telemetry
                    )
                    transcript.append(synthMsg)
                    continuation.yield(.assistantTurnCompleted(synthMsg))
                } catch {
                    continuation.yield(.failed("Orchestrator synthesis failed: \(error.localizedDescription)"))
                    continuation.finish()
                    return
                }
            }
        }

        // MARK: Step 2 & Step 3 — Iterative Coder Implementation + Orchestrator Review Loop
        var coderSystemPrompt = """
        You are the Coder agent working strictly inside workspace \(configuration.workspaceURL.path).
        Implement the Technical Orchestrator's instructions completely using read_file, list_files, search_files, git_diff, write_file, edit_file, and run_command.
        Prefer read_file, search_files, and list_files over run_command for inspection, and batch multiple independent read_file or write_file tool calls in parallel.
        Finish reading within your first 3-4 turns and start calling write_file or edit_file promptly. Always apply code changes to disk rather than pasting code in chat, and verify with non-blocking run_command tests.
        Keep your <think> reasoning brief and write one focused file per write_file call so you never hit output token limits.
        NEVER attempt to read or write files outside \(configuration.workspaceURL.path).
        """
        if let extraContext, !extraContext.isEmpty {
            coderSystemPrompt += "\n\nAdditional workspace instructions:\n\(extraContext)"
        }
        if let mediaSummary = configuration.mediaStudioCapabilities {
            coderSystemPrompt += "\n\n" + mediaSummary.systemPromptBlock(forCLITransport: coderEndpoint.isCLITransport)
        }
        if Self.shouldInjectSculta3DProtocol(for: prompt, workspaceURL: configuration.workspaceURL) {
            coderSystemPrompt += "\n\n" + Self.sculta3DVerificationProtocol
        }

        let reviewSystemPrompt = """
        You are the Technical Orchestrator reviewing the Coder agent's work in workspace \(configuration.workspaceURL.path).
        Review the Coder's diff, files, and test output against the user's goal.
        If complete and passing, start your reply with `APPROVED:` and give a concise final summary.
        If anything is missing, broken, or below quality bar, start with `REVISE:` followed by exact surgical fix instructions for the Coder (do not write the files yourself).
        """

        let coderTools = Self.tools(for: .agent, pluginCapabilities: configuration.pluginCapabilities)
        var coderMessages = history
        var currentInstructions = orchestratorBrief
        var lastReviewText = ""
        var coderContextLimit = configuration.activeContextLimitTokens
        var lastCoderPromptTokens: Int?

        for round in 1...maxReviewRounds {
            if Task.isCancelled {
                continuation.yield(.failed("Cancelled."))
                continuation.finish()
                return
            }

            // MARK: Step 2 — Coder Implementation (Full Agent Tools under approvalPolicy)
            continuation.yield(.rolePhaseChanged(
                role: "Coder",
                routeLabel: coderLabel,
                summary: "Implementing & testing (Round \(round)/\(maxReviewRounds))"
            ))

            let coderDirective: String
            if round == 1 {
                coderDirective = """
                User goal:
                \(prompt)

                Orchestrator implementation brief:
                \(currentInstructions)

                Implement all required changes in the workspace using your tools and verify them before summarizing.
                """
            } else {
                coderDirective = """
                Orchestrator review requested revisions (Round \(round)/\(maxReviewRounds)):
                \(currentInstructions)

                Apply these exact surgical fixes in the workspace, re-test, and summarize what you changed.
                """
            }
            coderMessages.append(LocalChatMessage(role: .user, content: coderDirective))

            let coderHardCeiling = configuration.turnLimit.effectiveLimit(runawayCeiling: configuration.runawaySafetyCeiling)
            let coderDisplayedMax = configuration.turnLimit.fixedLimit
            var coderRoundSummary = ""
            var lastTestOutput = ""
            var mutatingToolCallsInRound = 0
            var fileEditToolCallsInRound = 0
            var lengthRecoveriesInRound = 0
            var didNudgeProseOnlyInRound = false
            var didNudgeStartWritingInRound = false
            var coderDoomGuard = AgentDoomLoopGuard()
            var coderCompletedFiles: [String] = []
            var coderSuccessfulTools = 0
            var coderFailedTools = 0
            var coderLastAction: String?
            var coderLastFailure: String?

            for coderIter in 1...coderHardCeiling {
                if Task.isCancelled {
                    continuation.yield(.failed("Cancelled."))
                    continuation.finish()
                    return
                }

                totalIterations += 1
                continuation.yield(.iterationStarted(
                    iteration: coderIter,
                    maxIterations: coderDisplayedMax,
                    routeLabel: "Coder · \(coderLabel)"
                ))

                let coderTurn: StreamTurnResult
                do {
                    coderTurn = try await collectStreamTurnWithContextCompaction(
                        client: client,
                        endpoint: coderEndpoint,
                        messages: &coderMessages,
                        tools: coderTools,
                        temperature: configuration.temperature,
                        systemPrompt: coderSystemPrompt,
                        workingDirectory: configuration.workspaceURL,
                        allowCLIFullAccess: configuration.approvalPolicy == .fullAccess,
                        thinkingEffort: coderEndpoint.isLocalEndpoint ? configuration.localThinkingEffort : nil,
                        contextLimitTokens: &coderContextLimit,
                        lastReportedPromptTokens: lastCoderPromptTokens,
                        proactiveCompactionThreshold: configuration.midRunCompactionThreshold,
                        continuation: continuation
                    )
                } catch {
                    continuation.yield(.failed("Coder execution failed: \(error.localizedDescription)"))
                    continuation.finish()
                    return
                }

                if let err = coderTurn.streamError {
                    continuation.yield(.failed("Coder error: \(err)"))
                    continuation.finish()
                    return
                }

                if let t = coderTurn.telemetry {
                    lastTelemetry = t
                    if t.promptTokens > 0 { lastCoderPromptTokens = t.promptTokens }
                }
                coderRoundSummary = coderTurn.text
                let coderMsg = LocalChatMessage(
                    role: .assistant,
                    content: coderTurn.text,
                    reasoning: coderTurn.reasoning.isEmpty ? nil : coderTurn.reasoning,
                    toolCalls: coderTurn.toolCalls.isEmpty ? nil : coderTurn.toolCalls,
                    authorLabel: "Coder · \(coderLabel)",
                    telemetry: coderTurn.telemetry
                )
                coderMessages.append(coderMsg)
                transcript.append(coderMsg)
                continuation.yield(.assistantTurnCompleted(coderMsg))

                if !coderTurn.toolCalls.isEmpty {
                    var coderTurnToolResults: [(toolName: String, argumentsJSON: String, output: String, isError: Bool)] = []
                    for call in coderTurn.toolCalls {
                        let (output, isError) = await executeToolWithApproval(
                            call: call,
                            configuration: configuration,
                            approveTool: approveTool,
                            mediaToolHandler: mediaToolHandler,
                            continuation: continuation
                        )
                        coderTurnToolResults.append((
                            toolName: call.name,
                            argumentsJSON: call.argumentsJSON,
                            output: output,
                            isError: isError
                        ))
                        let summaryLabel = Self.summarizeToolCall(call)
                        if isError {
                            coderFailedTools += 1
                            let errLine = AgentDoomLoopGuard.normalizeErrorSignature(output)
                            coderLastFailure = errLine.isEmpty ? summaryLabel : "\(summaryLabel) — \(errLine)"
                        } else {
                            coderSuccessfulTools += 1
                            coderLastAction = summaryLabel
                            if Self.isMutatingTool(call.name) {
                                mutatingToolCallsInRound += 1
                                if call.name == "write_file" || call.name == "edit_file"
                                    || call.name == "generate_image" || call.name == "generate_video" {
                                    fileEditToolCallsInRound += 1
                                    if let path = call.decodedArguments()["path"] as? String,
                                       !path.isEmpty,
                                       !coderCompletedFiles.contains(path) {
                                        coderCompletedFiles.append(path)
                                    }
                                }
                            }
                        }
                        if call.name == "run_command" {
                            let cmd = (call.decodedArguments()["command"] as? String) ?? ""
                            lastTestOutput = "$ \(cmd)\n\(String(output.prefix(6000)))"
                        }
                        let toolMsg = LocalChatMessage(
                            role: .tool,
                            content: output,
                            toolCallID: call.id,
                            toolName: call.name
                        )
                        coderMessages.append(toolMsg)
                        transcript.append(toolMsg)
                    }

                    var haltedCoderByGuard = false
                    switch coderDoomGuard.recordTurn(results: coderTurnToolResults, isReadOnlyMode: false) {
                    case .allow:
                        break
                    case .nudge(let notice, let nudgePrompt):
                        continuation.yield(.runNotice(notice))
                        coderMessages.append(LocalChatMessage(role: .user, content: nudgePrompt))
                    case .halt(let stopReason, let detail):
                        let pauseSummary = Self.buildPauseSummary(
                            reason: stopReason,
                            iterations: coderIter,
                            turnLimit: configuration.turnLimit,
                            runawayCeiling: configuration.runawaySafetyCeiling,
                            detail: detail,
                            completedFiles: coderCompletedFiles,
                            successfulToolsCount: coderSuccessfulTools,
                            failedToolsCount: coderFailedTools,
                            lastSuccessfulAction: coderLastAction,
                            lastFailureSummary: coderLastFailure
                        )
                        coderRoundSummary = pauseSummary
                        let pauseMsg = LocalChatMessage(
                            role: .assistant,
                            content: pauseSummary,
                            authorLabel: "Coder · \(coderLabel)",
                            telemetry: lastTelemetry
                        )
                        transcript.append(pauseMsg)
                        continuation.yield(.assistantTurnCompleted(pauseMsg))
                        continuation.yield(.paused(reason: stopReason, summary: pauseSummary, iterations: coderIter))
                        haltedCoderByGuard = true
                    }
                    if haltedCoderByGuard {
                        break
                    }

                    if coderIter == 5,
                       coderHardCeiling >= 10,
                       fileEditToolCallsInRound == 0,
                       !didNudgeStartWritingInRound {
                        didNudgeStartWritingInRound = true
                        coderMessages.append(LocalChatMessage(
                            role: .user,
                            content: "You have spent 5 turns inspecting without editing any files yet. Stop reading and begin writing the implementation files now using write_file/edit_file, then run verification tests."
                        ))
                    }
                    continue
                }

                // Output token truncation recovery: if a thinking model hits finish_reason=length / max_tokens
                // before closing its tool call, retry with a brief-reasoning nudge instead of ending the round.
                if Self.isLengthTruncated(coderTurn.finishReason),
                   lengthRecoveriesInRound < 2,
                   coderIter < coderHardCeiling {
                    lengthRecoveriesInRound += 1
                    coderMessages.append(LocalChatMessage(
                        role: .user,
                        content: Self.lengthTruncationRecoveryPrompt
                    ))
                    continue
                }

                // Anti-prose-only nudge: if Round 1 finishes with zero mutating tool calls and fenced code in prose,
                // inject one automatic correction message so the Coder writes files to disk before review.
                if round == 1,
                   mutatingToolCallsInRound == 0,
                   !didNudgeProseOnlyInRound,
                   coderIter < coderHardCeiling,
                   coderTurn.text.contains("```") {
                    didNudgeProseOnlyInRound = true
                    coderMessages.append(LocalChatMessage(
                        role: .user,
                        content: "You returned code in chat prose without applying it to disk. Use write_file or edit_file to actually create/update the workspace files, then verify with run_command."
                    ))
                    continue
                }

                // Optional verification gate after Coder finishes edits.
                if let verifyCmd = configuration.verificationCommand?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !verifyCmd.isEmpty {
                    continuation.yield(.verificationStarted(command: verifyCmd))
                    let (exitCode, verifyOutput) = await Self.runShellCommand(verifyCmd, in: configuration.workspaceURL)
                    continuation.yield(.verificationCompleted(command: verifyCmd, exitCode: exitCode, output: verifyOutput))
                    let clipped = String(verifyOutput.prefix(6000))
                    lastTestOutput = "Verification command `\(verifyCmd)` exited \(exitCode):\n\(clipped)"

                    if exitCode != 0 && coderIter < coderHardCeiling {
                        coderMessages.append(LocalChatMessage(
                            role: .user,
                            content: "Verification command `\(verifyCmd)` failed with exit code \(exitCode).\nOutput:\n```\n\(clipped)\n```\nFix the failure before review."
                        ))
                        continue
                    }
                }

                break
            }

            // MARK: Step 3 — Orchestrator Review (Diff & Test Inspection, NO mutating tools)
            continuation.yield(.rolePhaseChanged(
                role: "Orchestrator",
                routeLabel: orchestratorLabel,
                summary: "Reviewing diff & test results (Round \(round)/\(maxReviewRounds))"
            ))

            let manager = WorkspaceManager()
            let rawDiff = (try? await manager.gitDiff(at: configuration.workspaceURL, staged: false)) ?? ""
            let clippedDiff = rawDiff.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "(no git diff available)"
                : String(rawDiff.prefix(28_000))
            let fileInventory = await workspaceFileLineCountInventory(at: configuration.workspaceURL)

            let reviewPrompt = """
            User goal:
            \(prompt)

            Coder summary (Round \(round)/\(maxReviewRounds)):
            \(coderRoundSummary.isEmpty ? "(no summary text)" : coderRoundSummary)

            Workspace files (with line counts):
            \(fileInventory.isEmpty ? "(empty)" : String(fileInventory.prefix(8_000)))

            Git diff (up to 28,000 chars):
            ```diff
            \(clippedDiff)
            ```

            Last test / verification output:
            \(lastTestOutput.isEmpty ? "(no command output recorded)" : String(lastTestOutput.prefix(6000)))

            Review the Coder's diff, files, and test output against the user's goal.
            If complete and passing, start your reply with `APPROVED:` and give a concise final summary.
            If anything is missing, broken, or below quality bar, start with `REVISE:` followed by exact surgical fix instructions for the Coder (do not write the files yourself).
            """

            totalIterations += 1
            continuation.yield(.iterationStarted(
                iteration: round,
                maxIterations: maxReviewRounds,
                routeLabel: "Orchestrator · \(orchestratorLabel)"
            ))

            let reviewTurn: StreamTurnResult
            do {
                reviewTurn = try await collectStreamTurn(
                    client: client,
                    endpoint: orchestratorEndpoint,
                    messages: [LocalChatMessage(role: .user, content: reviewPrompt)],
                    tools: [],
                    temperature: configuration.temperature,
                    systemPrompt: reviewSystemPrompt,
                    workingDirectory: configuration.workspaceURL,
                    allowCLIFullAccess: false,
                    continuation: continuation
                )
            } catch {
                continuation.yield(.failed("Orchestrator review failed: \(error.localizedDescription)"))
                continuation.finish()
                return
            }

            if let err = reviewTurn.streamError {
                continuation.yield(.failed("Orchestrator review error: \(err)"))
                continuation.finish()
                return
            }

            if let t = reviewTurn.telemetry { lastTelemetry = t }
            lastReviewText = reviewTurn.text
            let reviewMsg = LocalChatMessage(
                role: .assistant,
                content: reviewTurn.text,
                reasoning: reviewTurn.reasoning.isEmpty ? nil : reviewTurn.reasoning,
                authorLabel: "Orchestrator · \(orchestratorLabel)",
                telemetry: reviewTurn.telemetry
            )
            transcript.append(reviewMsg)
            continuation.yield(.assistantTurnCompleted(reviewMsg))

            switch Self.parseOrchestratorReviewVerdict(reviewTurn.text) {
            case .approved(let finalSummary):
                continuation.yield(.completed(
                    finalText: finalSummary,
                    iterations: totalIterations,
                    messages: transcript,
                    telemetry: lastTelemetry
                ))
                continuation.finish()
                return

            case .revise(let feedback):
                currentInstructions = feedback
            }
        }

        continuation.yield(.completed(
            finalText: lastReviewText,
            iterations: totalIterations,
            messages: transcript,
            telemetry: lastTelemetry
        ))
        continuation.finish()
    }

    // MARK: - Context Compaction & Overflow Recovery

    /// Parses a server-reported maximum context length from an error message such as
    /// `"maximum context length is 131072"` or `"131205 tokens > 131072"`.
    public static func parseReportedContextLimit(from message: String) -> Int? {
        let patterns = [
            #"(?i)maximum\s+context\s+length\s+(?:is|of)\s+(\d{4,8})"#,
            #"(?i)context\s+(?:length|window)\s+(?:is|of|limit(?:\s+is)?)\s+(\d{4,8})"#,
            #"(?i)\d+\s+tokens?\s*>\s*(\d{4,8})"#,
            #"(?i)exceeds\s+(?:the\s+)?(?:max(?:imum)?\s+)?(?:context\s+)?(?:limit|length)\s+(?:of\s+)?(\d{4,8})"#,
        ]
        let nsRange = NSRange(message.startIndex..., in: message)
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern),
               let match = regex.firstMatch(in: message, range: nsRange),
               match.numberOfRanges > 1,
               let range = Range(match.range(at: 1), in: message),
               let val = Int(message[range]),
               val >= 1024 {
                return val
            }
        }
        return nil
    }

    /// Conservative token estimate for proactive 80% compaction checks (~3.6 chars/token for code + JSON).
    public static func estimatePromptTokens(messages: [LocalChatMessage], systemPrompt: String?) -> Int {
        let chars = totalCharacterCount(messages) + (systemPrompt?.count ?? 0)
        return Int(ceil(Double(chars) / 3.6))
    }

    /// True when observed prompt usage (last engine-reported prompt tokens or current char estimate)
    /// reaches `threshold` (default 80%) of `contextLimitTokens`.
    public static func shouldProactivelyCompact(
        lastReportedPromptTokens: Int?,
        estimatedPromptTokens: Int,
        contextLimitTokens: Int?,
        threshold: Double = 0.80
    ) -> Bool {
        guard let limit = contextLimitTokens, limit > 0 else { return false }
        let observed = max(lastReportedPromptTokens ?? 0, estimatedPromptTokens)
        return Double(observed) >= Double(limit) * threshold
    }

    /// Detects HTTP/SSE `context_length_exceeded` and prompt-too-long errors from local/cloud engines.
    public static func isContextLengthExceededError(_ message: String) -> Bool {
        let lower = message.lowercased()
        let markers = [
            "context_length_exceeded",
            "context length exceeded",
            "maximum context length",
            "prompt is too long",
            "prompt too long",
            "exceeds the context",
            "exceeds max context",
            "context window exceeded",
            "too many tokens",
            "input is too long",
        ]
        return markers.contains(where: { lower.contains($0) })
    }

    /// Lightweight automatic context compaction for long multi-turn agent loops:
    /// preserves system messages, the user's goal, and the most recent `keepRecentToolExchanges` tool
    /// results verbatim while summarizing older large tool outputs (and older `write_file` payloads),
    /// then drops oldest middle turns on clean non-tool boundaries if still oversized.
    public static func compactConversationForContextLimit(
        _ messages: [LocalChatMessage],
        keepRecentToolExchanges: Int = 6
    ) -> (messages: [LocalChatMessage], didCompact: Bool) {
        guard !messages.isEmpty else { return (messages, false) }

        let beforeChars = totalCharacterCount(messages)
        let keepToolCount = max(1, keepRecentToolExchanges)
        let toolIndices = messages.indices.filter { messages[$0].role == .tool }
        let protectedToolIndices = Set(toolIndices.suffix(keepToolCount))
        let protectedToolCallIDs = Set(protectedToolIndices.compactMap { messages[$0].toolCallID })

        let assistantIndices = messages.indices.filter { messages[$0].role == .assistant }
        let protectedAssistantIndices = Set(assistantIndices.suffix(max(4, keepToolCount)))

        var compacted = messages
        var modified = false

        // Stage 1: Compact older tool result payloads & older write_file tool-call bodies in-place
        // so all tool_call_id pairings remain 100% valid for both OpenAI and Anthropic APIs.
        for idx in compacted.indices {
            var msg = compacted[idx]
            switch msg.role {
            case .tool:
                guard !protectedToolIndices.contains(idx), msg.content.count > 240 else { continue }
                let toolLabel = msg.toolName ?? "tool"
                let firstLine = msg.content
                    .split(whereSeparator: \.isNewline)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .first(where: { !$0.isEmpty }) ?? ""
                let snippet = firstLine.count > 120 ? String(firstLine.prefix(119)) + "…" : firstLine
                msg.content = "[Compacted earlier \(toolLabel) output (\(msg.content.count) chars): \(snippet) — re-read with read_file/search_files if needed.]"
                compacted[idx] = msg
                modified = true

            case .assistant:
                var msgChanged = false
                if var calls = msg.toolCalls, !calls.isEmpty {
                    for callIdx in calls.indices {
                        let call = calls[callIdx]
                        if !protectedToolCallIDs.contains(call.id),
                           (call.name == "write_file" || call.name == "edit_file" || call.name == "sculta_3d"),
                           call.argumentsJSON.count > 400 {
                            let args = call.decodedArguments()
                            let path = (args["path"] as? String) ?? "file"
                            let compactObj: [String: Any]?
                            if call.name == "write_file" {
                                let originalChars = (args["content"] as? String)?.count ?? call.argumentsJSON.count
                                compactObj = [
                                    "path": path,
                                    "content": "[Compacted \(originalChars) chars already written to \(path)]",
                                ]
                            } else if call.name == "edit_file" {
                                let oldChars = (args["old_text"] as? String)?.count ?? 0
                                let newChars = (args["new_text"] as? String)?.count ?? 0
                                compactObj = [
                                    "path": path,
                                    "old_text": "[Compacted \(oldChars) chars]",
                                    "new_text": "[Compacted \(newChars) chars applied to \(path)]",
                                ]
                            } else if let script = args["script"] as? String, script.count > 300 {
                                var shrunk = args
                                shrunk["script"] = "[Compacted \(script.count) chars already evaluated in \(path)]"
                                compactObj = shrunk
                            } else {
                                compactObj = nil
                            }
                            if let compactObj,
                               let data = try? JSONSerialization.data(withJSONObject: compactObj),
                               let jsonStr = String(data: data, encoding: .utf8) {
                                calls[callIdx] = LocalToolCall(id: call.id, name: call.name, argumentsJSON: jsonStr)
                                msgChanged = true
                            }
                        }
                    }
                    if msgChanged { msg.toolCalls = calls }
                }
                if !protectedAssistantIndices.contains(idx) {
                    if msg.content.count > 1_200 {
                        let head = String(msg.content.prefix(600))
                        msg.content = "\(head)\n… [compacted \(msg.content.count) chars from earlier turn]"
                        msgChanged = true
                    }
                    if msg.reasoning != nil {
                        msg.reasoning = nil
                        msgChanged = true
                    }
                }
                if msgChanged {
                    compacted[idx] = msg
                    modified = true
                }

            case .system, .user:
                break
            }
        }

        let afterStage1Chars = totalCharacterCount(compacted)
        let shrankEnough = beforeChars > 0 && Double(afterStage1Chars) <= Double(beforeChars) * 0.85

        // Stage 2: If Stage 1 didn't free enough space (or history is still very large),
        // drop oldest middle turns on clean boundaries while keeping system prompts, the initial user goal,
        // and the most recent tool exchanges / turns intact.
        if !shrankEnough || afterStage1Chars > 100_000 {
            var prefixEnd = 0
            while prefixEnd < compacted.count && compacted[prefixEnd].role == .system {
                prefixEnd += 1
            }
            if let firstUserIdx = compacted.indices.first(where: { $0 >= prefixEnd && compacted[$0].role == .user }) {
                prefixEnd = firstUserIdx + 1
            }

            // Compute a safe tail start that retains the last `keepToolCount` tool exchanges
            // without ever beginning on an orphaned `.tool` message.
            let targetTailStart: Int
            if let earliestProtectedTool = protectedToolIndices.min() {
                var start = earliestProtectedTool
                while start > prefixEnd && compacted[start].role == .tool {
                    start -= 1
                }
                // Include the preceding assistant message that issued the protected tool calls.
                if start > prefixEnd && compacted[start].role == .assistant {
                    targetTailStart = start
                } else {
                    targetTailStart = max(prefixEnd, earliestProtectedTool)
                }
            } else {
                targetTailStart = max(prefixEnd, compacted.count - min(compacted.count, 6))
            }

            var safeTailStart = max(prefixEnd, targetTailStart)
            while safeTailStart < compacted.count && compacted[safeTailStart].role == .tool {
                safeTailStart += 1
            }

            if safeTailStart > prefixEnd + 1 {
                let droppedSlice = Array(compacted[prefixEnd..<safeTailStart])
                let droppedCount = droppedSlice.count
                let touchedFiles = SessionCompactor.extractTouchedFilesSummary(from: droppedSlice)
                let filesNote = touchedFiles.isEmpty
                    ? ""
                    : " Files modified/created earlier: \(touchedFiles.joined(separator: ", "))."
                var trimmed: [LocalChatMessage] = []
                trimmed.append(contentsOf: compacted[..<prefixEnd])
                trimmed.append(LocalChatMessage(
                    role: .user,
                    content: "[Context compacted: \(droppedCount) earlier messages were summarized/trimmed to fit the model context window.\(filesNote) Continue using the current workspace files and recent tool results below.]"
                ))
                trimmed.append(contentsOf: compacted[safeTailStart...])
                compacted = trimmed
                modified = true
            }
        }

        let finalChars = totalCharacterCount(compacted)
        return (compacted, modified && finalChars < beforeChars)
    }

    private static func totalCharacterCount(_ messages: [LocalChatMessage]) -> Int {
        messages.reduce(0) { acc, msg in
            let toolChars = (msg.toolCalls ?? []).reduce(0) { $0 + $1.argumentsJSON.count + $1.name.count }
            return acc + msg.content.count + toolChars
        }
    }

    // MARK: - Shared Streaming & Approval Helpers

    private static let lengthTruncationRecoveryPrompt =
        "Your previous response hit the output token limit (finish_reason=length) before finishing its tool call. Keep your reasoning brief (under 300 words) and write ONE focused file per write_file call."

    private static func isLengthTruncated(_ finishReason: String?) -> Bool {
        guard let normalized = finishReason?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else {
            return false
        }
        return normalized == "length" || normalized == "max_tokens"
    }

    private struct StreamTurnResult {
        var text = ""
        var reasoning = ""
        var toolCalls: [LocalToolCall] = []
        var finishReason: String?
        var telemetry: LocalStreamTelemetry?
        var streamError: String?
        var repetitionLoopReason: String?
    }

    private static func collectStreamTurnWithContextCompaction(
        client: LocalDirectClient,
        endpoint: LocalEndpointConfig,
        messages: inout [LocalChatMessage],
        tools: [LocalToolDefinition],
        temperature: Double?,
        systemPrompt: String?,
        workingDirectory: URL,
        allowCLIFullAccess: Bool,
        thinkingEffort: LocalThinkingEffort? = nil,
        contextLimitTokens: inout Int?,
        lastReportedPromptTokens: Int? = nil,
        proactiveCompactionThreshold: Double = 0.72,
        turnGate: SwarmTurnGate? = nil,
        continuation: AsyncStream<AgentLoopEvent>.Continuation
    ) async throws -> StreamTurnResult {
        // Proactive mid-run compaction (~70-75% context budget) before sending if prompt approaches context cap.
        let estimatedTokens = Self.estimatePromptTokens(messages: messages, systemPrompt: systemPrompt)
        if Self.shouldProactivelyCompact(
            lastReportedPromptTokens: lastReportedPromptTokens,
            estimatedPromptTokens: estimatedTokens,
            contextLimitTokens: contextLimitTokens,
            threshold: proactiveCompactionThreshold
        ) {
            let proactive = Self.compactConversationForContextLimit(messages)
            if proactive.didCompact {
                messages = proactive.messages
                continuation.yield(.runNotice("Compacted earlier tool output to keep working"))
            }
        }

        func tightenLimitIfReported(from errMsg: String) {
            if let reportedLimit = Self.parseReportedContextLimit(from: errMsg) {
                if contextLimitTokens == nil || reportedLimit < (contextLimitTokens ?? Int.max) {
                    contextLimitTokens = reportedLimit
                    continuation.yield(.contextLimitUpdated(reportedLimit))
                }
            }
        }

        do {
            let first = try await collectStreamTurn(
                client: client,
                endpoint: endpoint,
                messages: messages,
                tools: tools,
                temperature: temperature,
                systemPrompt: systemPrompt,
                workingDirectory: workingDirectory,
                allowCLIFullAccess: allowCLIFullAccess,
                thinkingEffort: thinkingEffort,
                suppressRecoverableContextErrorEvent: true,
                turnGate: turnGate,
                continuation: continuation
            )
            if let err = first.streamError, Self.isContextLengthExceededError(err) {
                tightenLimitIfReported(from: err)
                let compacted = Self.compactConversationForContextLimit(messages)
                if compacted.didCompact {
                    messages = compacted.messages
                    continuation.yield(.runNotice("Compacted earlier tool output to keep working"))
                    return try await collectStreamTurn(
                        client: client,
                        endpoint: endpoint,
                        messages: messages,
                        tools: tools,
                        temperature: temperature,
                        systemPrompt: systemPrompt,
                        workingDirectory: workingDirectory,
                        allowCLIFullAccess: allowCLIFullAccess,
                        thinkingEffort: thinkingEffort,
                        suppressRecoverableContextErrorEvent: false,
                        turnGate: turnGate,
                        continuation: continuation
                    )
                }
                continuation.yield(.stream(.error(err)))
            }
            return first
        } catch {
            if Self.isContextLengthExceededError(error.localizedDescription) {
                tightenLimitIfReported(from: error.localizedDescription)
                let compacted = Self.compactConversationForContextLimit(messages)
                if compacted.didCompact {
                    messages = compacted.messages
                    continuation.yield(.runNotice("Compacted earlier tool output to keep working"))
                    return try await collectStreamTurn(
                        client: client,
                        endpoint: endpoint,
                        messages: messages,
                        tools: tools,
                        temperature: temperature,
                        systemPrompt: systemPrompt,
                        workingDirectory: workingDirectory,
                        allowCLIFullAccess: allowCLIFullAccess,
                        thinkingEffort: thinkingEffort,
                        suppressRecoverableContextErrorEvent: false,
                        turnGate: turnGate,
                        continuation: continuation
                    )
                }
            }
            throw error
        }
    }

    private static func collectStreamTurn(
        client: LocalDirectClient,
        endpoint: LocalEndpointConfig,
        messages: [LocalChatMessage],
        tools: [LocalToolDefinition],
        temperature: Double?,
        systemPrompt: String?,
        workingDirectory: URL,
        allowCLIFullAccess: Bool,
        thinkingEffort: LocalThinkingEffort? = nil,
        suppressRecoverableContextErrorEvent: Bool = false,
        turnGate: SwarmTurnGate? = nil,
        continuation: AsyncStream<AgentLoopEvent>.Continuation
    ) async throws -> StreamTurnResult {
        let activeDuringTurn: Int
        if let turnGate {
            activeDuringTurn = await turnGate.acquire()
            if activeDuringTurn == 0 || Task.isCancelled {
                throw CancellationError()
            }
        } else {
            activeDuringTurn = 1
        }
        var released = false
        func releaseGateIfNeeded(promptTokens: Int, decodeTPS: Double?) async {
            guard !released else { return }
            released = true
            await turnGate?.release(promptTokens, decodeTPS, activeDuringTurn)
        }

        var result = StreamTurnResult()
        var reasoningLoopDetector = StreamRepetitionDetector()
        var textLoopDetector = StreamRepetitionDetector()
        do {
            let stream = await client.streamChat(
                endpoint: endpoint,
                messages: messages,
                tools: tools,
                temperature: temperature,
                systemPrompt: systemPrompt,
                workingDirectory: workingDirectory,
                allowCLIFullAccess: allowCLIFullAccess,
                thinkingEffort: thinkingEffort
            )
            for try await event in stream {
                if Task.isCancelled { break }
                if case .error(let msg) = event,
                   suppressRecoverableContextErrorEvent,
                   Self.isContextLengthExceededError(msg) {
                    result.streamError = msg
                    continue
                }
                continuation.yield(.stream(event))
                switch event {
                case .textDelta(let delta):
                    result.text += delta
                    if endpoint.isLocalEndpoint, result.toolCalls.isEmpty,
                       let reason = textLoopDetector.ingest(delta) {
                        result.repetitionLoopReason = reason
                        break
                    }
                case .reasoningDelta(let r):
                    result.reasoning += r
                    if endpoint.isLocalEndpoint,
                       let reason = reasoningLoopDetector.ingest(r) {
                        result.repetitionLoopReason = reason
                        break
                    }
                case .toolCallCompleted(let call):
                    result.toolCalls.append(call)
                case .telemetry(let t):
                    result.telemetry = t
                case .finished(let reason, let t):
                    result.finishReason = reason
                    result.telemetry = t
                case .error(let msg):
                    result.streamError = msg
                case .toolCallDelta:
                    break
                }
                if result.repetitionLoopReason != nil {
                    break
                }
            }
            await releaseGateIfNeeded(
                promptTokens: result.telemetry?.promptTokens ?? 0,
                decodeTPS: result.telemetry?.decodeTokensPerSecond
            )
            return result
        } catch {
            await releaseGateIfNeeded(
                promptTokens: result.telemetry?.promptTokens ?? 0,
                decodeTPS: result.telemetry?.decodeTokensPerSecond
            )
            throw error
        }
    }

    private static func executeToolWithApproval(
        call: LocalToolCall,
        configuration: AgentLoopConfiguration,
        approveTool: @escaping ApprovalHandler,
        mediaToolHandler: MediaStudioToolHandler? = nil,
        continuation: AsyncStream<AgentLoopEvent>.Continuation
    ) async -> (output: String, isError: Bool) {
        continuation.yield(.toolRequested(call))
        let mutating = Self.isMutatingTool(call.name)
        let approved: Bool
        let userConfirmedSensitive: Bool
        if Self.requiresApproval(
            for: call,
            policy: configuration.approvalPolicy,
            autoApproveReadOnlyTools: configuration.autoApproveReadOnlyTools
        ) {
            let req = AgentToolApprovalRequest(
                toolCallID: call.id,
                toolName: call.name,
                summary: Self.summarizeToolCall(call),
                argumentsJSON: call.argumentsJSON,
                isMutating: mutating
            )
            approved = await approveTool(req)
            userConfirmedSensitive = approved
        } else {
            approved = true
            userConfirmedSensitive = false
        }

        let (output, rawIsError): (String, Bool)
        if approved {
            (output, rawIsError) = await Self.executeTool(
                call,
                workspaceURL: configuration.workspaceURL,
                allowedWritePaths: configuration.allowedWritePaths,
                computerControlScope: configuration.computerControlScope,
                userConfirmedSensitive: userConfirmedSensitive,
                mediaToolHandler: mediaToolHandler,
                mediaCapabilities: configuration.mediaStudioCapabilities,
                pluginCapabilities: configuration.pluginCapabilities
            )
        } else {
            (output, rawIsError) = ("Tool execution denied by user.", true)
        }
        let isError = Self.inferToolIsError(toolName: call.name, output: output, reportedIsError: rawIsError)

        continuation.yield(.toolCompleted(id: call.id, name: call.name, output: output, isError: isError))
        return (output, isError)
    }

    /// Ensures `isError` is 100% accurate across all tool failure paths, catching non-throwing error strings,
    /// `edit_file` target misses, `sculta_3d` eval/lint failures, and non-zero `run_command` exit codes.
    public static func inferToolIsError(toolName: String, output: String, reportedIsError: Bool) -> Bool {
        if reportedIsError { return true }
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let firstLine = trimmed
            .split(whereSeparator: \.isNewline)
            .first
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
        let lowerFirst = firstLine.lowercased()

        // Explicit `run_command` non-zero exit header ("exit N" where N != 0)
        if toolName == "run_command", lowerFirst.hasPrefix("exit ") {
            let codeStr = lowerFirst.dropFirst("exit ".count).trimmingCharacters(in: .whitespaces)
            if let code = Int(codeStr), code != 0 {
                return true
            }
        }

        // Explicit `sculta_3d` eval/lint failure headers
        if toolName == "sculta_3d" {
            if lowerFirst.hasPrefix("sculta eval fail")
                || lowerFirst.hasPrefix("sculta render failed")
                || lowerFirst.contains("fail(exit=")
                || (lowerFirst.hasPrefix("sculta ") && lowerFirst.contains("exit=") && !lowerFirst.contains("exit=0")) {
                return true
            }
        }

        // Never false-positive on raw source-file content returned by read-only inspection tools.
        let returnsArbitraryFileContent = (toolName == "read_file" || toolName == "search_files" || toolName == "git_diff")
        if !returnsArbitraryFileContent {
            let errorPrefixes = [
                "error:",
                "failed to ",
                "missing required ",
                "refused to ",
                "write refused",
                "target text not found",
                "ambiguous edit:",
                "unknown tool:",
                "tool execution denied",
            ]
            if errorPrefixes.contains(where: { lowerFirst.hasPrefix($0) }) {
                return true
            }
        }
        return false
    }

    private static func workspaceFileListSummary(at workspaceURL: URL) async -> String {
        let manager = WorkspaceManager()
        guard let nodes = try? await manager.scanFileTree(at: workspaceURL, maxDepth: 4, maxEntries: 300) else {
            return ""
        }
        return flattenTree(nodes, indent: "").joined(separator: "\n")
    }

    /// Compact per-file line-count inventory for Step 3 Orchestrator review so newly created
    /// and untracked files are immediately visible with size context.
    private static func workspaceFileLineCountInventory(at workspaceURL: URL) async -> String {
        let manager = WorkspaceManager()
        guard let nodes = try? await manager.scanFileTree(at: workspaceURL, maxDepth: 4, maxEntries: 300) else {
            return ""
        }
        return flattenTreeWithLineCounts(nodes).joined(separator: "\n")
    }

    // MARK: - Tool Execution (Workspace-Confined)

    private static let searchIgnoredDirectories: Set<String> = [
        ".git",
        "node_modules",
        ".venv",
        "venv",
        ".build",
        "__pycache__",
        ".next",
        ".swiftpm",
        "DerivedData",
        "target",
    ]

    /// Checks whether a resolved workspace file URL falls within a worker's `allowedWritePaths`
    /// (exact relative file match OR inside an owned subdirectory prefix). Always returns `true` when `allowedWritePaths == nil`.
    public static func isWritePathAllowed(
        _ target: URL,
        within workspaceURL: URL,
        allowedWritePaths: Set<String>?
    ) -> Bool {
        guard let allowedWritePaths else { return true }
        let root = workspaceURL.resolvingSymlinksInPath().standardizedFileURL
        let rootPrefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        let resolvedTarget = target.resolvingSymlinksInPath().standardizedFileURL.path
        let relative: String
        if resolvedTarget.hasPrefix(rootPrefix) {
            relative = String(resolvedTarget.dropFirst(rootPrefix.count))
        } else if resolvedTarget == root.path {
            relative = ""
        } else {
            return false
        }
        let normalizedTarget = normalizeOwnedRelativePath(relative)
        guard !normalizedTarget.isEmpty else { return false }

        for rawAllowed in allowedWritePaths {
            let owned = normalizeOwnedRelativePath(rawAllowed)
            guard !owned.isEmpty else { continue }
            if owned == "." || owned == "*" { return true }
            if normalizedTarget == owned { return true }
            if normalizedTarget.hasPrefix(owned + "/") { return true }
        }
        return false
    }

    private static func normalizeOwnedRelativePath(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while value.hasPrefix("./") {
            value = String(value.dropFirst(2))
        }
        while value.hasPrefix("/") {
            value = String(value.dropFirst())
        }
        while value.hasSuffix("/") && value.count > 1 {
            value = String(value.dropLast())
        }
        return value
    }

    private static func ownershipViolationMessage(rawPath: String, allowedWritePaths: Set<String>) -> String {
        let sorted = allowedWritePaths.sorted().joined(separator: ", ")
        return "Write refused by Swarm file ownership guardrail: '\(rawPath)' is outside your owned files [\(sorted)]. You may READ any file in the workspace, but only write/edit files you own."
    }

    public static func executeTool(
        _ call: LocalToolCall,
        workspaceURL: URL,
        allowedWritePaths: Set<String>? = nil,
        computerControlScope: ComputerControlScope = .browserOnly,
        userConfirmedSensitive: Bool = false,
        mediaToolHandler: MediaStudioToolHandler? = nil,
        mediaCapabilities: MediaStudioCapabilitySummary? = nil,
        pluginCapabilities: PluginCapabilitySummary? = nil
    ) async -> (output: String, isError: Bool) {
        let args = call.decodedArguments()
        switch call.name {
        case "read_file":
            guard let rawPath = args["path"] as? String, !rawPath.isEmpty else {
                return ("Missing required argument: path", true)
            }
            guard let target = resolveSafePath(rawPath, within: workspaceURL) else {
                return ("Refused to read path outside workspace: \(rawPath)", true)
            }
            do {
                let text = try String(contentsOf: target, encoding: .utf8)
                let lines = text.components(separatedBy: .newlines)
                let start = max(1, (args["start_line"] as? Int) ?? 1)
                let end = min(lines.count, (args["end_line"] as? Int) ?? min(lines.count, start + 399))
                guard start <= end, !lines.isEmpty else { return ("", false) }
                let numbered = (start...end).map { idx in "\(idx): \(lines[idx - 1])" }.joined(separator: "\n")
                return (String(numbered.prefix(24_000)), false)
            } catch {
                return ("Failed to read \(rawPath): \(error.localizedDescription)", true)
            }

        case "write_file":
            guard let rawPath = args["path"] as? String, !rawPath.isEmpty,
                  let content = args["content"] as? String else {
                return ("Missing required arguments: path, content", true)
            }
            guard let target = resolveSafePath(rawPath, within: workspaceURL) else {
                return ("Refused to write path outside workspace: \(rawPath)", true)
            }
            if let allowedWritePaths, !isWritePathAllowed(target, within: workspaceURL, allowedWritePaths: allowedWritePaths) {
                return (ownershipViolationMessage(rawPath: rawPath, allowedWritePaths: allowedWritePaths), true)
            }
            do {
                try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try content.write(to: target, atomically: true, encoding: .utf8)
                return ("Wrote \(content.utf8.count) bytes to \(rawPath).", false)
            } catch {
                return ("Failed to write \(rawPath): \(error.localizedDescription)", true)
            }

        case "edit_file":
            guard let rawPath = args["path"] as? String,
                  let oldText = args["old_text"] as? String,
                  let newText = args["new_text"] as? String else {
                return ("Missing required arguments: path, old_text, new_text", true)
            }
            guard !oldText.isEmpty else {
                return ("old_text must not be empty. Use write_file to create or overwrite a file, or provide exact non-empty context to edit.", true)
            }
            guard let target = resolveSafePath(rawPath, within: workspaceURL) else {
                return ("Refused to edit path outside workspace: \(rawPath)", true)
            }
            if let allowedWritePaths, !isWritePathAllowed(target, within: workspaceURL, allowedWritePaths: allowedWritePaths) {
                return (ownershipViolationMessage(rawPath: rawPath, allowedWritePaths: allowedWritePaths), true)
            }
            let replaceAll = (args["replace_all"] as? Bool) ?? false
            do {
                let existing = try String(contentsOf: target, encoding: .utf8)
                let matchCount = countOccurrences(of: oldText, in: existing)
                guard matchCount > 0 else {
                    let hint = Self.formatEditFileMismatchHint(path: rawPath, oldText: oldText, existingContent: existing)
                    return (hint, true)
                }
                if matchCount > 1 && !replaceAll {
                    return ("Ambiguous edit: found \(matchCount) occurrences of old_text in \(rawPath). Include more surrounding context lines to make the match unique, or pass replace_all: true to update all \(matchCount) occurrences.", true)
                }
                let updated: String
                if replaceAll {
                    updated = existing.replacingOccurrences(of: oldText, with: newText)
                } else if let range = existing.range(of: oldText) {
                    var copy = existing
                    copy.replaceSubrange(range, with: newText)
                    updated = copy
                } else {
                    updated = existing
                }
                try updated.write(to: target, atomically: true, encoding: .utf8)
                if matchCount > 1 {
                    return ("Updated \(rawPath) (\(matchCount) occurrences).", false)
                }
                return ("Updated \(rawPath).", false)
            } catch {
                return ("Failed to edit \(rawPath): \(error.localizedDescription)", true)
            }

        case "delete_file":
            guard let rawPath = args["path"] as? String, !rawPath.isEmpty else {
                return ("Missing required argument: path", true)
            }
            guard let target = resolveSafePath(rawPath, within: workspaceURL) else {
                return ("Refused to delete path outside workspace: \(rawPath)", true)
            }
            if let allowedWritePaths, !isWritePathAllowed(target, within: workspaceURL, allowedWritePaths: allowedWritePaths) {
                return (ownershipViolationMessage(rawPath: rawPath, allowedWritePaths: allowedWritePaths), true)
            }
            do {
                try FileManager.default.removeItem(at: target)
                return ("Deleted \(rawPath).", false)
            } catch {
                return ("Failed to delete \(rawPath): \(error.localizedDescription)", true)
            }

        case "list_files":
            let sub = (args["path"] as? String) ?? ""
            let depth = min(6, max(1, (args["max_depth"] as? Int) ?? 3))
            let target = sub.isEmpty ? workspaceURL : resolveSafePath(sub, within: workspaceURL)
            guard let dir = target else {
                return ("Refused to list path outside workspace: \(sub)", true)
            }
            let manager = WorkspaceManager()
            do {
                let nodes = try await manager.scanFileTree(at: dir, maxDepth: depth, maxEntries: 300)
                let lines = flattenTree(nodes, indent: "")
                return (lines.joined(separator: "\n"), false)
            } catch {
                return ("Failed to list files: \(error.localizedDescription)", true)
            }

        case "search_files":
            guard let pattern = args["pattern"] as? String, !pattern.isEmpty else {
                return ("Missing required argument: pattern", true)
            }
            let sub = (args["path"] as? String) ?? ""
            let target = sub.isEmpty ? workspaceURL : resolveSafePath(sub, within: workspaceURL)
            guard let searchRoot = target else {
                return ("Refused to search path outside workspace: \(sub)", true)
            }
            let maxResults = min(500, max(1, (args["max_results"] as? Int) ?? 50))
            return searchWorkspaceFiles(
                pattern: pattern,
                searchRoot: searchRoot,
                workspaceURL: workspaceURL,
                maxResults: maxResults
            )

        case "git_diff":
            let staged = (args["staged"] as? Bool) ?? false
            let path = args["path"] as? String
            let manager = WorkspaceManager()
            do {
                let diff = try await manager.gitDiff(at: workspaceURL, staged: staged, path: path)
                let trimmed = diff.trimmingCharacters(in: .whitespacesAndNewlines)
                return (trimmed.isEmpty ? "(no diff)" : String(trimmed.prefix(24_000)), false)
            } catch {
                return ("git diff failed: \(error.localizedDescription)", true)
            }

        case "run_command":
            guard let cmd = args["command"] as? String, !cmd.isEmpty else {
                return ("Missing required argument: command", true)
            }
            let (exitCode, output) = await runShellCommand(cmd, in: workspaceURL)
            let clipped = String(output.prefix(20_000))
            return ("exit \(exitCode)\n\(clipped)", exitCode != 0)

        case "sculta_3d":
            return await ScultaToolBridge.execute(
                arguments: args,
                workspaceURL: workspaceURL,
                allowedWritePaths: allowedWritePaths
            )

        case PluginCapabilitySummary.readSkillToolName:
            guard let skillName = (args["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !skillName.isEmpty else {
                return ("Missing required argument: name", true)
            }
            guard let skill = pluginCapabilities?.skills.first(where: {
                $0.name.caseInsensitiveCompare(skillName) == .orderedSame
                    || $0.id.caseInsensitiveCompare(skillName) == .orderedSame
            }) else {
                return ("Plugin skill '\(skillName)' is not installed or not enabled.", true)
            }
            do {
                let raw = try String(contentsOfFile: skill.filePath, encoding: .utf8)
                let parsed = PluginManager.parseFrontmatterMarkdown(raw)
                return (String((parsed.body.isEmpty ? raw : parsed.body).prefix(24_000)), false)
            } catch {
                return ("Failed to read plugin skill '\(skillName)': \(error.localizedDescription)", true)
            }

        case PluginCapabilitySummary.listMCPToolsToolName:
            guard let serverName = (args["server"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !serverName.isEmpty else {
                return ("Missing required argument: server", true)
            }
            guard let spec = pluginCapabilities?.mcpServers.first(where: {
                $0.name.caseInsensitiveCompare(serverName) == .orderedSame
                    || $0.id.caseInsensitiveCompare(serverName) == .orderedSame
            }) else {
                return ("Trusted plugin MCP server '\(serverName)' is not installed or not enabled.", true)
            }
            do {
                let tools = try await PluginMCPClient.listTools(spec: spec)
                if tools.isEmpty {
                    return ("MCP server '\(spec.name)' returned 0 tools.", false)
                }
                let lines = tools.map { tool in
                    tool.description.isEmpty ? "- \(tool.name)" : "- \(tool.name): \(tool.description)"
                }
                return (String(lines.joined(separator: "\n").prefix(20_000)), false)
            } catch {
                return ("MCP tools/list failed for '\(spec.name)': \(error.localizedDescription)", true)
            }

        case PluginCapabilitySummary.callMCPToolToolName:
            guard let serverName = (args["server"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !serverName.isEmpty,
                  let toolName = (args["tool"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !toolName.isEmpty else {
                return ("Missing required arguments: server and tool", true)
            }
            guard let spec = pluginCapabilities?.mcpServers.first(where: {
                $0.name.caseInsensitiveCompare(serverName) == .orderedSame
                    || $0.id.caseInsensitiveCompare(serverName) == .orderedSame
            }) else {
                return ("Trusted plugin MCP server '\(serverName)' is not installed or not enabled.", true)
            }
            let toolArgs = (args["arguments"] as? [String: Any]) ?? [:]
            do {
                let result = try await PluginMCPClient.callTool(spec: spec, toolName: toolName, arguments: toolArgs)
                return (String(result.prefix(24_000)), false)
            } catch {
                return ("MCP tools/call '\(toolName)' failed on '\(spec.name)': \(error.localizedDescription)", true)
            }

        case MediaStudioToolBridge.listModelsToolName:
            return await MediaStudioToolBridge.executeListModels(
                arguments: args,
                handler: mediaToolHandler,
                fallbackCapabilities: mediaCapabilities
            )

        case MediaStudioToolBridge.generateImageToolName:
            return await MediaStudioToolBridge.executeGenerateImage(
                arguments: args,
                workspaceURL: workspaceURL,
                allowedWritePaths: allowedWritePaths,
                handler: mediaToolHandler
            )

        case MediaStudioToolBridge.generateVideoToolName:
            return await MediaStudioToolBridge.executeGenerateVideo(
                arguments: args,
                workspaceURL: workspaceURL,
                allowedWritePaths: allowedWritePaths,
                handler: mediaToolHandler
            )

        case "computer_list_apps":
            let apps = MacKeyboardBridge.listOpenApps()
            let perms = MacKeyboardBridge.permissionStatus()
            let guardState = ComputerUseSafetyGuard.shared
            var lines: [String] = [
                "scope: \(computerControlScope.displayName) (\(computerControlScope.rawValue))",
                "panic_stop: \(guardState.isPanicked ? "ACTIVE (\(guardState.panicReason ?? "halted"))" : "off")",
                "permissions: accessibility=\(perms.accessibilityGranted ? "granted" : "missing"), screen_recording=\(perms.screenRecordingGranted ? "granted" : "missing")",
                "open_apps (\(apps.count)):",
            ]
            for app in apps {
                let activeTag = app.isActive ? " [ACTIVE]" : ""
                let bundle = app.bundleIdentifier.map { " (\($0))" } ?? ""
                lines.append("- \(app.name)\(bundle)\(activeTag)")
            }
            if let guidance = perms.actionableGuidance {
                lines.append("HINT: \(guidance)")
            }
            return (lines.joined(separator: "\n"), false)

        case "computer_observe":
            let mode = ((args["mode"] as? String) ?? "accessibility").lowercased()
            let rootID = args["root_id"] as? String
            let noca = NOCABridge.shared
            var health = await noca.healthCheck(service: .computer)
            if !health.healthy && noca.isControllersInstalled {
                _ = await noca.startServices()
                health = await noca.healthCheck(service: .computer)
            }
            guard health.healthy else {
                let apps = MacKeyboardBridge.listOpenApps().map(\.name).joined(separator: ", ")
                return ("NVIDIA NOCA computer_controller is not running on 127.0.0.1:18800. Open Computer Use in the sidebar to install/start NOCA controllers. Currently open apps: \(apps.isEmpty ? "none" : apps).", true)
            }
            switch mode {
            case "windows":
                let res = await noca.listWindows()
                if !res.ok { return (res.message, true) }
                let lines = res.windows.map { w in
                    let focusTag = w.focused ? " [FOCUSED]" : ""
                    let bundle = w.bundleID.map { " (\($0))" } ?? ""
                    return "- root_id=\(w.id) | \(w.appName)\(bundle) — \"\(w.title)\"\(focusTag)"
                }
                return ((["NOCA windows (\(res.windows.count)):"] + lines).joined(separator: "\n"), false)
            case "screenshot":
                let shot = await noca.captureScreenshot(rootID: rootID)
                guard shot.ok else { return (shot.message, true) }
                let dims = (shot.width != nil && shot.height != nil) ? "\(shot.width!)x\(shot.height!)" : "unknown"
                let bytes = shot.imageData?.count ?? 0
                return ("state_id: \(shot.stateID ?? "unknown")\nartifact_id: \(shot.artifactID ?? "none")\ndimensions: \(dims)\nbytes: \(bytes)", false)
            default:
                let snap = await noca.observeAccessibility(rootID: rootID)
                return (snap.summaryText, !snap.ok)
            }

        case "noca_computer_action":
            guard let action = (args["action"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                  ["click", "scroll", "type", "hotkey"].contains(action) else {
                return ("Invalid action for noca_computer_action (expected click, scroll, type, or hotkey).", true)
            }
            guard let stateID = (args["state_id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !stateID.isEmpty else {
                return ("Missing required argument: state_id (call computer_observe first).", true)
            }
            let targetApp = args["target_app"] as? String
            let ref = args["ref"] as? String
            let point: NOCAPointTarget? = {
                if let x = args["x"] as? Double, let y = args["y"] as? Double {
                    return NOCAPointTarget(x: x, y: y, space: "desktop_px")
                }
                if let xInt = args["x"] as? Int, let yInt = args["y"] as? Int {
                    return NOCAPointTarget(x: Double(xInt), y: Double(yInt), space: "desktop_px")
                }
                return nil
            }()
            let openApps = MacKeyboardBridge.listOpenApps()
            let matchedBundle = targetApp.flatMap { name in
                openApps.first {
                    $0.name.caseInsensitiveCompare(name) == .orderedSame
                        || $0.bundleIdentifier?.caseInsensitiveCompare(name) == .orderedSame
                }?.bundleIdentifier
            }
            let noca = NOCABridge.shared
            let res: NOCAActionResult
            switch action {
            case "click":
                let button = (args["button"] as? String) ?? "left"
                let count = (args["count"] as? Int) ?? 1
                let summary = (args["instruction"] as? String) ?? "Click \(ref ?? "point")"
                res = await noca.executeMouseClick(
                    stateID: stateID,
                    targetRef: ref,
                    point: point,
                    button: button,
                    count: count,
                    instructionSummary: summary,
                    targetApp: targetApp,
                    targetBundleID: matchedBundle,
                    scope: computerControlScope,
                    safetyGuard: .shared,
                    userConfirmedSensitive: userConfirmedSensitive
                )
            case "scroll":
                let direction = (args["direction"] as? String) ?? "down"
                let amount = (args["amount"] as? Int) ?? 3
                let summary = (args["instruction"] as? String) ?? "Scroll \(direction) \(amount)"
                res = await noca.executeMouseScroll(
                    stateID: stateID,
                    targetRef: ref,
                    point: point,
                    direction: direction,
                    amount: amount,
                    instructionSummary: summary,
                    targetApp: targetApp,
                    targetBundleID: matchedBundle,
                    scope: computerControlScope,
                    safetyGuard: .shared,
                    userConfirmedSensitive: userConfirmedSensitive
                )
            case "type":
                guard let text = args["text"] as? String, !text.isEmpty else {
                    return ("Missing required argument: text for action='type'.", true)
                }
                let replace = (args["replace"] as? Bool) ?? false
                res = await noca.executeKeyboardType(
                    stateID: stateID,
                    text: text,
                    targetRef: ref,
                    replace: replace,
                    targetApp: targetApp,
                    targetBundleID: matchedBundle,
                    scope: computerControlScope,
                    safetyGuard: .shared,
                    userConfirmedSensitive: userConfirmedSensitive
                )
            default:
                guard let keys = args["keys"] as? [String], !keys.isEmpty else {
                    return ("Missing required argument: keys for action='hotkey'.", true)
                }
                res = await noca.executeKeyboardHotkey(
                    stateID: stateID,
                    keys: keys,
                    targetApp: targetApp,
                    targetBundleID: matchedBundle,
                    scope: computerControlScope,
                    safetyGuard: .shared,
                    userConfirmedSensitive: userConfirmedSensitive
                )
            }
            return (res.message, !res.ok)

        case "noca_browser_action":
            guard let action = (args["action"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else {
                return ("Missing required argument: action", true)
            }
            let noca = NOCABridge.shared
            let bHealth = await noca.healthCheck(service: .browser)
            if !bHealth.healthy && noca.isControllersInstalled {
                _ = await noca.startServices()
            }
            switch action {
            case "initiate":
                let res = await noca.browserInitiateSession()
                if let sid = res.sessionID {
                    return ("session_id: \(sid)\n\(res.message)", !res.ok)
                }
                return (res.message, true)
            case "navigate":
                guard let sid = args["session_id"] as? String, let url = args["url"] as? String else {
                    return ("Missing required arguments: session_id and url", true)
                }
                let res = await noca.browserNavigate(
                    sessionID: sid,
                    url: url,
                    scope: computerControlScope,
                    safetyGuard: .shared,
                    userConfirmedSensitive: userConfirmedSensitive
                )
                return (res.message, !res.ok)
            case "state":
                guard let sid = args["session_id"] as? String else {
                    return ("Missing required argument: session_id", true)
                }
                let res = await noca.browserGetState(sessionID: sid)
                return (String(res.summary.prefix(6_000)), !res.ok)
            case "click":
                guard let sid = args["session_id"] as? String, let index = args["index"] as? Int else {
                    return ("Missing required arguments: session_id and index", true)
                }
                let res = await noca.browserClickElement(
                    sessionID: sid,
                    index: index,
                    scope: computerControlScope,
                    safetyGuard: .shared,
                    userConfirmedSensitive: userConfirmedSensitive
                )
                return (res.message, !res.ok)
            case "input_text":
                guard let sid = args["session_id"] as? String,
                      let index = args["index"] as? Int,
                      let text = args["text"] as? String else {
                    return ("Missing required arguments: session_id, index, and text", true)
                }
                let res = await noca.browserInputText(
                    sessionID: sid,
                    index: index,
                    text: text,
                    scope: computerControlScope,
                    safetyGuard: .shared,
                    userConfirmedSensitive: userConfirmedSensitive
                )
                return (res.message, !res.ok)
            case "cleanup":
                guard let sid = args["session_id"] as? String else {
                    return ("Missing required argument: session_id", true)
                }
                let ok = await noca.browserCleanupSession(sessionID: sid)
                return (ok ? "Cleaned up NOCA browser session \(sid)." : "Failed to cleanup browser session \(sid).", !ok)
            default:
                return ("Unsupported noca_browser_action: \(action)", true)
            }

        case "computer_focus_app":
            guard let appName = args["app_name"] as? String, !appName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return ("Missing required argument: app_name", true)
            }
            let safety = ComputerUseSafetyGuard.shared
            if safety.isPanicked {
                return ("Panic-Stop is active (\(safety.panicReason ?? "halted")). Reset Panic-Stop before controlling apps.", true)
            }
            let openApps = MacKeyboardBridge.listOpenApps()
            let matchedBundle = openApps.first {
                $0.name.caseInsensitiveCompare(appName) == .orderedSame
                    || $0.bundleIdentifier?.caseInsensitiveCompare(appName) == .orderedSame
            }?.bundleIdentifier
            guard safety.isAppAllowed(appName: appName, bundleID: matchedBundle, scope: computerControlScope) else {
                return ("Blocked by ComputerUseSafetyGuard: '\(appName)' is not allowed under \(computerControlScope.displayName) scope.", true)
            }
            let focusResult = MacKeyboardBridge.focusApp(named: appName)
            return (focusResult.message, !focusResult.ok)

        case "computer_mouse":
            guard let instruction = args["instruction"] as? String, !instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return ("Missing required argument: instruction", true)
            }
            let targetApp = args["target_app"] as? String
            let endModeRaw = (args["end_mode"] as? String)?.lowercased() ?? "release"
            let endMode = DexterPointerEndMode(rawValue: endModeRaw) ?? .release
            let timeout = args["timeout_seconds"] as? Double
            let openApps = MacKeyboardBridge.listOpenApps()
            let matchedBundle = targetApp.flatMap { name in
                openApps.first {
                    $0.name.caseInsensitiveCompare(name) == .orderedSame
                        || $0.bundleIdentifier?.caseInsensitiveCompare(name) == .orderedSame
                }?.bundleIdentifier
            }
            let bridge = DexterBridge()
            let res = await bridge.executeMouseAction(
                instruction: instruction,
                targetApp: targetApp,
                targetBundleID: matchedBundle,
                scope: computerControlScope,
                safetyGuard: .shared,
                userConfirmedSensitive: userConfirmedSensitive,
                endMode: endMode,
                timeoutSeconds: timeout
            )
            return (res.message, !res.ok)

        case "computer_keyboard":
            guard let action = (args["action"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                  action == "type" || action == "shortcut" else {
                return ("Missing or invalid argument: action (must be 'type' or 'shortcut')", true)
            }
            let targetApp = args["target_app"] as? String
            let text = args["text"] as? String
            let key = args["key"] as? String
            let rawModifiers = (args["modifiers"] as? [String]) ?? []
            let inspectionText = action == "type" ? (text ?? "") : ((rawModifiers + [key ?? ""]).joined(separator: "+"))
            let openApps = MacKeyboardBridge.listOpenApps()
            let matchedBundle = targetApp.flatMap { name in
                openApps.first {
                    $0.name.caseInsensitiveCompare(name) == .orderedSame
                        || $0.bundleIdentifier?.caseInsensitiveCompare(name) == .orderedSame
                }?.bundleIdentifier
            }
            let safety = ComputerUseSafetyGuard.shared
            let decision = safety.evaluateAction(
                instruction: inspectionText,
                targetAppName: targetApp,
                targetBundleID: matchedBundle,
                scope: computerControlScope,
                userConfirmedSensitive: userConfirmedSensitive
            )
            switch decision {
            case .blocked(let reason):
                return (reason, true)
            case .requiresConfirmation(let reasons):
                return ("Keyboard action requires explicit user confirmation (\(reasons.joined(separator: ", "))).", true)
            case .allow:
                break
            }
            guard safety.consumeActionBudget() else {
                return ("Computer-Use action blocked: Panic-Stop is active or per-turn action limit was reached.", true)
            }
            if let targetApp, !targetApp.isEmpty {
                let focusRes = MacKeyboardBridge.focusApp(named: targetApp)
                if !focusRes.ok {
                    return ("Aborted keyboard action: \(focusRes.message)", true)
                }
            }
            if action == "type" {
                guard let text, !text.isEmpty else {
                    return ("Missing required argument: text for action='type'", true)
                }
                let res = MacKeyboardBridge.typeText(text)
                return (res.message, !res.ok)
            } else {
                guard let key, !key.isEmpty else {
                    return ("Missing required argument: key for action='shortcut'", true)
                }
                let parsedModifiers = rawModifiers.compactMap(MacKeyModifier.parse)
                let res = MacKeyboardBridge.pressShortcut(key: key, modifiers: parsedModifiers)
                return (res.message, !res.ok)
            }

        default:
            return ("Unknown tool: \(call.name)", true)
        }
    }

    public static func resolveSafePath(_ rawPath: String, within workspaceURL: URL) -> URL? {
        let root = workspaceURL.resolvingSymlinksInPath().standardizedFileURL
        let candidate: URL
        if rawPath.hasPrefix("/") {
            candidate = URL(fileURLWithPath: rawPath).standardizedFileURL
        } else {
            candidate = root.appending(path: rawPath).standardizedFileURL
        }
        let resolvedParent = candidate.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        let resolvedCandidate = resolvedParent.appending(path: candidate.lastPathComponent).standardizedFileURL
        let rootPath = root.path.hasSuffix("/") ? root.path : root.path + "/"
        if resolvedCandidate.path == root.path || resolvedCandidate.path.hasPrefix(rootPath) {
            return resolvedCandidate
        }
        return nil
    }

    /// Concise Sculta 3D + High-Detail Architectural Diorama Craft + `/verification-before-completion` protocol
    /// injected whenever 3D modeling, `.sculta`, `.glb`, or `.obj` deliverables are requested.
    public static let sculta3DVerificationProtocol: String = """
    SCULTA 3D + HIGH-DETAIL ARCHITECTURAL DIORAMA CRAFT + /verification-before-completion PROTOCOL:
    1. Call `sculta_3d(action: "spec")` (and `topic: "scene"` if building multi-part assemblies) before writing your first `.sculta` script.
    2. Author structured Sculta-Pipe `.sculta` using `#` for comments (NEVER `//`), semantic `group("...")` hierarchies, explicit `color=(r,g,b)` on EVERY `| mat("name", color=(r,g,b), roughness=..., metallic=..., emissive=...)` pipe (never omit `color=` and never write standalone `mat(...)` lines), `move(x, y, 0)` after `align_z0(z)` so Z is not double-shifted, and `roof*` groups (`group("roof/...")` / `roof_*` names) on upper roof elements so the interactive Roof Lift cutaway reveals hollow furnished interiors cleanly. Prefix helper meshes with `_`.
    3. HIGH-DETAIL ARCHITECTURAL DIORAMA CRAFT RULES (NEVER settle for primitive placeholder geometry):
       - NO primitive stacked-sphere/cone trees or flat sticker windows:
         • Trees & foliage: build real multi-cluster instanced canopies (15–40+ overlapping varied leaf clusters/boughs per tree) over a separate textured bark trunk with visible forked branching. Populate yards with ground grass tufts, trimmed hedges, flowering shrubs, small colorful flower beds, and potted plants.
         • Windows & openings: build recessed multi-pane mullioned windows with outer frames, sliding sashes, projecting sills, inner translucent glass panes, and interior curtains/furnished rooms behind them (never flat colored rectangles pasted on exterior walls).
         • Roofs: model individual ribbed/ridged roof tiles (`kawara` rows), ridge caps, end caps, eaves fascia boards, rafters, and rain gutters/downspouts inside `group("roof/...")`.
         • Walls, boundaries & streetscape: build scored concrete perimeter wall blocks with recessed mortar gaps and coping caps, detailed gates/postboxes/porch woodwork, and sagging multi-strand catenary utility wires between poles, transformers, streetlamps, and house eaves.
       - Instancing & Poly Target: actively use Sculta loops, transforms, and instancing for repeated architectural elements (roof tiles, wall blocks, fence pickets, window mullions, grass tufts, flower clusters, stair treads) to achieve crisp architectural density (tens of thousands of tris, 150–300+ parts) while remaining strictly `WT=ok`, `NM=0`, and 0 lint errors.
    4. TRUE ITERATIVE VISUAL REFINEMENT (MINIMUM 3 PASSES):
       - Do NOT stop after the first compiling draft. Run at least 3 progressive refinement passes via `sculta_3d`:
         • Pass 1 — Massing, hollow interior rooms, roofline under `roof/*`, and perimeter layout → `sculta_3d(action: "eval", path: "<file>.sculta")` + `lint` → inspect `quad` & `iso` PNGs and fix proportions or contact faults.
         • Pass 2 — Architectural detailing: add `kawara` roof tile rows/ridge caps/gutters, recessed mullioned windows/sills/curtains, scored perimeter block wall/coping/gate, timber porch/engawa, and furnished interior under `roof/*` → re-`eval` + `lint` and verify `quad`/`iso` renders.
         • Pass 3 — Organic foliage, micro-props & silhouette polish: add 15–40+ cluster branching trees, grass tufts, hedges, colorful flowers, potted plants, AC condenser, utility pole/streetlamp/sagging multi-strand wires → final `eval` + `lint`.
    5. STRICT VERIFICATION GATE: Iterate until verification passes strictly: `WT=ok` (all parts watertight), `NM=0` (zero non-manifold edges/verts), zero unintended `INTERSECTING` or `DISJOINT` contact faults in lint, and rendered `quad`/`iso` views visually verified.
    6. Never claim completion until both `<stem>.glb` and `<stem>.obj` are exported cleanly from the final passing `.sculta` revision and summarized with exact V/F/tris/parts stats.
    """

    /// Detects whether a user prompt (or existing `.sculta` files in the workspace) calls for the Sculta 3D workflow.
    public static func shouldInjectSculta3DProtocol(for prompt: String, workspaceURL: URL? = nil) -> Bool {
        let lower = prompt.lowercased()
        let triggers = [
            "sculta",
            ".sculta",
            ".glb",
            ".obj",
            "3d model",
            "3d scene",
            "3d diorama",
            "3d house",
            "3d asset",
            "diorama",
            "gltf",
            "watertight mesh",
            "polyhedral",
        ]
        if triggers.contains(where: { lower.contains($0) }) {
            return true
        }
        if let workspaceURL,
           let items = try? FileManager.default.contentsOfDirectory(atPath: workspaceURL.path),
           items.contains(where: { $0.lowercased().hasSuffix(".sculta") }) {
            return true
        }
        return false
    }

    /// Concise System-2 → System-1 Computer-Use guidance injected when the user asks to control a browser or open macOS app.
    public static let computerUseProtocol: String = """
    LOCAL COMPUTER-USE PROTOCOL (NVIDIA NOCA Native Controllers + Dexter-1 + MacKeyboardBridge):
    1. Start with `computer_list_apps` or `computer_observe` (NOCA) to inspect open GUI apps, semantic Accessibility tree element refs, active scope (`Browser Only` vs `All Open Apps`), and macOS permissions.
    2. When NOCA controllers are running, prefer `computer_observe` → `noca_computer_action` (state-bound semantic ref or screen-coordinate click/scroll/type/hotkey) or `noca_browser_action` for Chromium DOM tasks.
    3. Otherwise call `computer_focus_app(app_name: ...)` followed by `computer_mouse` (Dexter-1) and `computer_keyboard` (native CGEvent).
    4. Respect `ComputerUseSafetyGuard`: never bypass scope restrictions or Panic-Stop (`⌃⌥⎋`), and always pause for user confirmation before payments, checkouts, transfers, deletions, passwords/logins, or irreversible submissions/sending.
    """

    /// Detects whether a user prompt requests local browser or macOS GUI app control.
    public static func shouldInjectComputerUseProtocol(for prompt: String) -> Bool {
        let lower = prompt.lowercased()
        let triggers = [
            "computer use",
            "computer-use",
            "noca",
            "dexter",
            "open safari",
            "in safari",
            "in chrome",
            "in google chrome",
            "in arc",
            "in brave",
            "in firefox",
            "control my browser",
            "control the browser",
            "control my mac",
            "control my computer",
            "accessibility tree",
            "click the ",
            "click on ",
            "fill out the form",
            "focus app",
            "browser automation",
        ]
        return triggers.contains(where: { lower.contains($0) })
    }

    public static func buildSystemPrompt(configuration: AgentLoopConfiguration, prompt: String = "") -> String {
        let wants3D = shouldInjectSculta3DProtocol(for: prompt, workspaceURL: configuration.workspaceURL)
        let wantsComputerUse = configuration.computerUseEnabled || shouldInjectComputerUseProtocol(for: prompt)
        let mediaBlock = configuration.mediaStudioCapabilities?.systemPromptBlock(
            forCLITransport: configuration.routing.primaryLocal.isCLITransport,
            isAskMode: configuration.mode == .ask || configuration.mode == .chat
        )
        let pluginBlock = configuration.pluginCapabilities?.systemPromptBlock()
        if let custom = configuration.systemPrompt, !custom.isEmpty {
            var out = custom
            if let mediaBlock, !mediaBlock.isEmpty { out += "\n\n" + mediaBlock }
            if let pluginBlock, !pluginBlock.isEmpty { out += "\n\n" + pluginBlock }
            if wants3D { out += "\n\n" + sculta3DVerificationProtocol }
            if wantsComputerUse && (configuration.mode == .agent || (configuration.mode == .chat && configuration.computerUseEnabled)) {
                out += "\n\n" + computerUseProtocol
            }
            return out
        }
        let workspace = configuration.workspaceURL.path
        var base: String
        switch configuration.mode {
        case .chat:
            if configuration.computerUseEnabled {
                base = "You are MaiaChat in direct Chat mode with Computer Use enabled (scope: \(configuration.computerControlScope.displayName)). Answer naturally and use computer_* / noca_* tools safely whenever the user asks you to control apps or the browser."
            } else {
                base = "You are MaiaChat in direct Chat mode. Answer clearly, concisely, and conversationally without assuming coding or repository edits unless asked."
            }
        case .ask:
            base = "You are MaiaChat running directly on Apple Silicon. Workspace: \(workspace). Answer clearly and concisely."
        case .plan:
            base = "You are MaiaChat in Plan mode. Workspace: \(workspace). Use read-only tools (read_file, list_files, search_files, git_diff, list_media_models) to inspect the codebase and produce a crisp, actionable implementation plan without modifying files."
        case .agent:
            base = "You are MaiaChat in Agent mode. Workspace: \(workspace). Inspect files with read_file/list_files/search_files/git_diff, make surgical edits with edit_file/write_file, generate local/remote project images & videos with Media Studio tools (list_media_models/generate_image/generate_video), compile 3D scenes with sculta_3d, control local apps/browsers safely via computer_* tools (scope: \(configuration.computerControlScope.displayName)), and verify changes with non-blocking run_command calls."
            if let owned = configuration.allowedWritePaths, !owned.isEmpty {
                base += " SWARM FILE OWNERSHIP: You may read any workspace file, but ONLY write or edit your owned paths: \(owned.sorted().joined(separator: ", "))."
            }
        }
        if let mediaBlock, !mediaBlock.isEmpty {
            base += "\n\n" + mediaBlock
        }
        if let pluginBlock, !pluginBlock.isEmpty {
            base += "\n\n" + pluginBlock
        }
        if wants3D && configuration.mode != .ask && configuration.mode != .chat {
            base += "\n\n" + sculta3DVerificationProtocol
        }
        if wantsComputerUse && (configuration.mode == .agent || (configuration.mode == .chat && configuration.computerUseEnabled)) {
            base += "\n\n" + computerUseProtocol
        }
        return base
    }

    private static func summarizeToolCall(_ call: LocalToolCall) -> String {
        let args = call.decodedArguments()
        switch call.name {
        case "read_file", "write_file", "edit_file":
            return "\(call.name): \(args["path"] as? String ?? "?")"
        case "run_command":
            return "$ \(args["command"] as? String ?? "")"
        case "git_diff":
            return "git diff \(args["path"] as? String ?? "")".trimmingCharacters(in: .whitespaces)
        case "list_files":
            return "list_files \(args["path"] as? String ?? ".")"
        case "search_files":
            let pattern = args["pattern"] as? String ?? ""
            let sub = (args["path"] as? String).flatMap { $0.isEmpty ? nil : " in \($0)" } ?? ""
            return "search_files \"\(pattern)\"\(sub)"
        case "sculta_3d":
            let action = (args["action"] as? String) ?? "eval"
            let path = (args["path"] as? String).flatMap { $0.isEmpty ? nil : " \($0)" } ?? ""
            return "sculta_3d \(action)\(path)"
        case PluginCapabilitySummary.readSkillToolName:
            return "read_plugin_skill: \(args["name"] as? String ?? "?")"
        case PluginCapabilitySummary.listMCPToolsToolName:
            return "mcp list: \(args["server"] as? String ?? "?")"
        case PluginCapabilitySummary.callMCPToolToolName:
            return "mcp \(args["server"] as? String ?? "?")::\(args["tool"] as? String ?? "?")"
        case MediaStudioToolBridge.listModelsToolName:
            let mod = (args["modality"] as? String).flatMap { $0.isEmpty || $0 == "all" ? nil : " (\($0))" } ?? ""
            return "list_media_models\(mod)"
        case MediaStudioToolBridge.generateImageToolName:
            let path = (args["path"] as? String) ?? "image.png"
            let size = (args["size"] as? String).flatMap { $0.isEmpty ? nil : " (\($0))" } ?? ""
            return "generate_image: \(path)\(size)"
        case MediaStudioToolBridge.generateVideoToolName:
            let path = (args["path"] as? String) ?? "video.mp4"
            let preset = (args["preset"] as? String) ?? "480p"
            return "generate_video: \(path) (\(preset))"
        case "computer_list_apps":
            return "computer_list_apps"
        case "computer_observe":
            let mode = (args["mode"] as? String) ?? "accessibility"
            return "computer_observe (\(mode))"
        case "computer_focus_app":
            return "focus \(args["app_name"] as? String ?? "?")"
        case "computer_mouse":
            let target = (args["target_app"] as? String).map { " [\($0)]" } ?? ""
            let instr = (args["instruction"] as? String) ?? ""
            return "mouse\(target): \(instr.prefix(64))"
        case "computer_keyboard":
            let action = (args["action"] as? String) ?? "type"
            let target = (args["target_app"] as? String).map { " [\($0)]" } ?? ""
            return "keyboard \(action)\(target)"
        case "noca_computer_action":
            let action = (args["action"] as? String) ?? "action"
            let target = (args["target_app"] as? String).map { " [\($0)]" } ?? ""
            return "noca \(action)\(target)"
        case "noca_browser_action":
            let action = (args["action"] as? String) ?? "action"
            return "noca browser \(action)"
        default:
            return call.name
        }
    }

    private static func countOccurrences(of target: String, in text: String) -> Int {
        guard !target.isEmpty else { return 0 }
        var count = 0
        var searchRange = text.startIndex..<text.endIndex
        while let found = text.range(of: target, range: searchRange) {
            count += 1
            searchRange = found.upperBound..<text.endIndex
        }
        return count
    }

    /// Produces an actionable `edit_file` mismatch diagnostic showing file line count, nearest matching lines,
    /// and explicit recovery guidance (`read_file` or `write_file`).
    public static func formatEditFileMismatchHint(path: String, oldText: String, existingContent: String) -> String {
        let fileLines = existingContent.components(separatedBy: .newlines)
        let lineCount = fileLines.count
        let needleFirstLine = oldText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first(where: { !$0.isEmpty }) ?? ""

        let needleTokens: Set<String> = Set(
            needleFirstLine
                .lowercased()
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { $0.count >= 3 }
        )

        var scored: [(lineNumber: Int, score: Int, text: String)] = []
        if !needleFirstLine.isEmpty {
            let needleLower = needleFirstLine.lowercased()
            for (idx, line) in fileLines.enumerated() {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard !trimmed.isEmpty else { continue }
                let lower = trimmed.lowercased()
                var score = 0
                if lower == needleLower {
                    score += 100
                } else if lower.contains(needleLower) || needleLower.contains(lower) {
                    score += 50
                }
                if !needleTokens.isEmpty {
                    let lineTokens = Set(
                        lower
                            .components(separatedBy: CharacterSet.alphanumerics.inverted)
                            .filter { $0.count >= 3 }
                    )
                    score += needleTokens.intersection(lineTokens).count * 10
                }
                if score > 0 {
                    scored.append((idx + 1, score, trimmed))
                }
            }
        }

        let topMatches = scored
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.lineNumber < rhs.lineNumber
            }
            .prefix(3)

        var parts = [
            "Target text not found in \(path) (\(lineCount) \(lineCount == 1 ? "line" : "lines")).",
        ]
        if !topMatches.isEmpty {
            let rendered = topMatches.map { match in
                let clipped = match.text.count > 120 ? String(match.text.prefix(119)) + "…" : match.text
                return "  L\(match.lineNumber): \(clipped)"
            }.joined(separator: "\n")
            parts.append("Nearest matching lines:\n\(rendered)")
        }
        parts.append("Use read_file on \(path) to inspect exact whitespace/line endings before retrying edit_file, or rewrite the file cleanly with write_file.")
        return parts.joined(separator: "\n")
    }

    private static func searchWorkspaceFiles(
        pattern: String,
        searchRoot: URL,
        workspaceURL: URL,
        maxResults: Int
    ) -> (output: String, isError: Bool) {
        let fm = FileManager.default
        let resolvedWorkspace = workspaceURL.resolvingSymlinksInPath().standardizedFileURL
        let rootPrefix = resolvedWorkspace.path.hasSuffix("/") ? resolvedWorkspace.path : resolvedWorkspace.path + "/"
        let resolvedSearch = searchRoot.resolvingSymlinksInPath().standardizedFileURL

        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: resolvedSearch.path, isDirectory: &isDir) else {
            return ("Path not found: \(searchRoot.lastPathComponent)", true)
        }

        let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
        let maxOutputChars = 16_000
        let maxFileBytes = 2 * 1024 * 1024

        var candidateFiles: [URL] = []
        if isDir.boolValue {
            if let enumerator = fm.enumerator(
                at: resolvedSearch,
                includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey],
                options: []
            ) {
                while let item = enumerator.nextObject() as? URL {
                    let name = item.lastPathComponent
                    if searchIgnoredDirectories.contains(name) {
                        enumerator.skipDescendants()
                        continue
                    }
                    let vals = try? item.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
                    if vals?.isSymbolicLink == true {
                        if vals?.isDirectory == true { enumerator.skipDescendants() }
                        continue
                    }
                    if vals?.isDirectory == true { continue }
                    if vals?.isRegularFile == true {
                        if let size = vals?.fileSize, size > maxFileBytes { continue }
                        candidateFiles.append(item)
                    }
                }
            }
            candidateFiles.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        } else {
            candidateFiles = [resolvedSearch]
        }

        var linesOut: [String] = []
        var totalChars = 0
        var hitCap = false

        for fileURL in candidateFiles {
            if linesOut.count >= maxResults || totalChars >= maxOutputChars {
                hitCap = true
                break
            }
            guard let data = try? Data(contentsOf: fileURL) else { continue }
            if data.count > maxFileBytes { continue }
            // Skip binary files (NUL byte in first 8 KB or non-UTF8).
            if data.prefix(8192).contains(0) { continue }
            guard let text = String(data: data, encoding: .utf8) else { continue }

            let fullPath = fileURL.resolvingSymlinksInPath().standardizedFileURL.path
            let relPath = fullPath.hasPrefix(rootPrefix)
                ? String(fullPath.dropFirst(rootPrefix.count))
                : fileURL.lastPathComponent

            let fileLines = text.components(separatedBy: .newlines)
            for (idx, rawLine) in fileLines.enumerated() {
                let matched: Bool
                if let regex {
                    let nsRange = NSRange(rawLine.startIndex..., in: rawLine)
                    matched = regex.firstMatch(in: rawLine, range: nsRange) != nil
                } else {
                    matched = rawLine.localizedCaseInsensitiveContains(pattern)
                }
                guard matched else { continue }

                let clippedLine = rawLine.count > 300 ? String(rawLine.prefix(299)) + "…" : rawLine
                let formatted = "\(relPath):\(idx + 1): \(clippedLine)"
                if totalChars + formatted.count + 1 > maxOutputChars {
                    hitCap = true
                    break
                }
                linesOut.append(formatted)
                totalChars += formatted.count + 1
                if linesOut.count >= maxResults {
                    hitCap = true
                    break
                }
            }
        }

        if linesOut.isEmpty {
            return ("(no matches for '\(pattern)')", false)
        }
        var result = linesOut.joined(separator: "\n")
        if hitCap {
            result += "\n… (results capped at \(linesOut.count) matches / 16,000 chars)"
        }
        return (String(result.prefix(maxOutputChars)), false)
    }

    private static func flattenTree(_ nodes: [WorkspaceFileNode], indent: String) -> [String] {
        var out: [String] = []
        for node in nodes {
            out.append("\(indent)\(node.name)\(node.isDirectory ? "/" : "")")
            if let children = node.children {
                out.append(contentsOf: flattenTree(children, indent: indent + "  "))
            }
        }
        return out
    }

    private static func flattenTreeWithLineCounts(_ nodes: [WorkspaceFileNode]) -> [String] {
        var out: [String] = []
        for node in nodes {
            if node.isDirectory {
                if let children = node.children {
                    out.append(contentsOf: flattenTreeWithLineCounts(children))
                }
            } else {
                let url = URL(fileURLWithPath: node.fullPath)
                let descriptor: String
                if let size = node.sizeBytes, size > 1_000_000 {
                    descriptor = String(format: "%.1f MB", Double(size) / 1_048_576.0)
                } else if let data = try? Data(contentsOf: url) {
                    if data.prefix(8192).contains(0) {
                        descriptor = "binary, \(data.count) B"
                    } else if let text = String(data: data, encoding: .utf8) {
                        let lineCount = text.isEmpty ? 0 : text.components(separatedBy: .newlines).count
                        descriptor = "\(lineCount) \(lineCount == 1 ? "line" : "lines")"
                    } else {
                        descriptor = "binary, \(data.count) B"
                    }
                } else {
                    descriptor = "unreadable"
                }
                out.append("\(node.relativePath) (\(descriptor))")
            }
        }
        return out
    }

    /// Runs a shell command in `directory` with concurrent pipe draining and a hard timeout
    /// (SIGTERM, escalating to SIGKILL after 2s) so blocking servers never hang the coding loop.
    public static func runShellCommand(
        _ command: String,
        in directory: URL,
        timeoutSeconds: TimeInterval = 60.0
    ) async -> (Int32, String) {
        let effectiveTimeout = max(0.1, timeoutSeconds)
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/bin/zsh")
                process.arguments = ["-lc", command]
                process.currentDirectoryURL = directory

                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = pipe
                process.standardInput = FileHandle.nullDevice

                let readHandle = pipe.fileHandleForReading
                let outputBox = OSAllocatedUnfairLock<Data>(initialState: Data())
                let maxCapturedBytes = 256 * 1024

                let exitSem = DispatchSemaphore(value: 0)
                process.terminationHandler = { _ in
                    exitSem.signal()
                }

                do {
                    try process.run()
                } catch {
                    try? readHandle.close()
                    continuation.resume(returning: (-1, error.localizedDescription))
                    return
                }

                try? pipe.fileHandleForWriting.close()

                // Drain stdout/stderr concurrently on a single dedicated reader so large outputs
                // (>64 KB macOS pipe buffer) never deadlock and no in-flight chunk is dropped on exit.
                let readerGroup = DispatchGroup()
                readerGroup.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    defer { readerGroup.leave() }
                    while true {
                        let chunk = (try? readHandle.read(upToCount: 16 * 1024)) ?? Data()
                        if chunk.isEmpty { break }
                        outputBox.withLock { data in
                            if data.count < maxCapturedBytes {
                                let remaining = maxCapturedBytes - data.count
                                data.append(chunk.prefix(remaining))
                            }
                        }
                    }
                }

                var timedOut = false
                if exitSem.wait(timeout: .now() + effectiveTimeout) == .timedOut {
                    timedOut = true
                    let pid = process.processIdentifier
                    Self.signalChildProcesses(parentPID: pid, signalFlag: "-TERM")
                    process.terminate()
                    if exitSem.wait(timeout: .now() + 2.0) == .timedOut {
                        Self.signalChildProcesses(parentPID: pid, signalFlag: "-KILL")
                        kill(pid, SIGKILL)
                        _ = exitSem.wait(timeout: .now() + 1.0)
                    }
                    try? readHandle.close()
                    _ = readerGroup.wait(timeout: .now() + 1.0)
                } else {
                    readerGroup.wait()
                    try? readHandle.close()
                }

                let captured = outputBox.withLock { String(decoding: $0, as: UTF8.self) }
                if timedOut {
                    let secsLabel = effectiveTimeout == floor(effectiveTimeout)
                        ? "\(Int(effectiveTimeout))s"
                        : String(format: "%.1fs", effectiveTimeout)
                    let notice = "Command timed out after \(secsLabel) (exit 124). Do not run blocking dev servers or long-lived daemons directly in run_command; run one-shot tests/checks or exit cleanly after a bounded timeout."
                    let combined = captured.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? notice
                        : "\(captured)\n\n\(notice)"
                    continuation.resume(returning: (124, combined))
                } else {
                    continuation.resume(returning: (process.terminationStatus, captured))
                }
            }
        }
    }

    private static func signalChildProcesses(parentPID: Int32, signalFlag: String) {
        let pkill = Process()
        pkill.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        pkill.arguments = [signalFlag, "-P", String(parentPID)]
        pkill.standardOutput = FileHandle.nullDevice
        pkill.standardError = FileHandle.nullDevice
        try? pkill.run()
        pkill.waitUntilExit()
    }
}

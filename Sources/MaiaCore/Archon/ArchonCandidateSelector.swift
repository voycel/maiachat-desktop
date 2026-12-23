import Foundation

/// Deterministic zero-token focus gate & candidate selector for Archon sweeps.
/// Runs before any LLM call so idle intervals spend 0 tokens.
public enum ArchonCandidateSelector {
    /// Recent window prioritized before older threads (48 hours).
    public static let recentWindowSeconds: TimeInterval = 48 * 3600
    /// Hard age cap for unpinned sessions so weeks-old threads are never woken unexpectedly (7 days). Pinned stay exempt.
    public static let maxUnpinnedAgeSeconds: TimeInterval = 7 * 24 * 3600
    /// Seen map TTL (30 days).
    public static let seenTTLSeconds: TimeInterval = 30 * 24 * 3600
    /// Max candidates passed in a single sweep prompt to keep context compact.
    public static let maxFocusCandidates = 25
    /// Max seen entries retained.
    public static let maxSeenEntries = 500

    public struct SelectionResult: Equatable, Sendable {
        public let allEligible: [WatchedSessionSnapshot]
        public let unseen: [WatchedSessionSnapshot]
        public let urgentApprovals: [WatchedSessionSnapshot]

        public var hasWork: Bool { !unseen.isEmpty || !urgentApprovals.isEmpty }
    }

    /// Quiet duration before an ordinary idle/stopped thread becomes eligible (so Archon never interrupts while you type).
    public static func quietWindowSeconds(intervalMinutes: Int) -> TimeInterval {
        intervalMinutes <= 2 ? 60 : 180
    }

    /// Prunes expired timestamps from `seen` and bounds its size.
    public static func pruneSeen(_ seen: [String: TimeInterval], now: Date = Date()) -> [String: TimeInterval] {
        let cutoff = now.timeIntervalSince1970 - seenTTLSeconds
        let valid = seen.filter { $0.value.isFinite && $0.value >= cutoff }
        if valid.count <= maxSeenEntries { return valid }
        let kept = valid.sorted { $0.value > $1.value }.prefix(maxSeenEntries)
        return Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
    }

    /// Selects eligible and unseen coding sessions in Archon's focus.
    /// - `bypassQuietWindow`: set `true` on manual "Sweep Now" or explicit Delegation so just-stopped sessions are included.
    public static func select(
        sessions: [WatchedSessionSnapshot],
        config: ArchonConfig,
        seen: [String: TimeInterval],
        now: Date = Date(),
        bypassQuietWindow: Bool = false,
        deprioritizeIDs: Set<String> = []
    ) -> SelectionResult {
        let nowTs = now.timeIntervalSince1970
        let quietSec = bypassQuietWindow ? 0 : quietWindowSeconds(intervalMinutes: config.intervalMinutes)
        let watchedPaths: Set<String>? = config.effectiveWatchedProjectPaths.map { paths in
            Set(paths.map { URL(fileURLWithPath: $0).standardizedFileURL.path })
        }
        let pinnedOnly = config.isPinnedOnlyEffective

        let eligible = sessions.filter { session in
            // Running sessions are actively making progress — never interrupt them.
            guard session.status != .running else { return false }
            // Must have at least one message to inspect.
            guard !session.recentMessages.isEmpty || session.pendingApproval != nil || session.lastError != nil else {
                return false
            }
            if pinnedOnly && !session.pinned { return false }
            if let watchedPaths {
                if watchedPaths.isEmpty { return false }
                let normalized = session.workspacePath.map { URL(fileURLWithPath: $0).standardizedFileURL.path } ?? ""
                if !watchedPaths.contains(normalized) && !watchedPaths.contains(session.projectName) {
                    return false
                }
            }

            // Pending tool approvals are ALWAYS immediately eligible when approval authority allows (or manual sweep).
            if session.status == .waitingApproval || session.pendingApproval != nil {
                return true
            }

            let stoppedTs = session.lastStoppedAt.timeIntervalSince1970
            let age = max(0, nowTs - stoppedTs)
            if age < quietSec { return false }
            if !session.pinned && age > maxUnpinnedAgeSeconds { return false }
            return true
        }

        let orderedAll = rank(eligible, nowTs: nowTs, deprioritizeIDs: deprioritizeIDs)
        let urgentApprovals = orderedAll.filter { session in
            guard session.status == .waitingApproval || session.pendingApproval != nil else { return false }
            let stoppedTs = session.lastStoppedAt.timeIntervalSince1970
            let seenTs = seen[session.id] ?? 0
            return bypassQuietWindow || stoppedTs > seenTs
        }

        let unseenRaw = orderedAll.filter { session in
            if bypassQuietWindow { return true }
            let stoppedTs = session.lastStoppedAt.timeIntervalSince1970
            return stoppedTs > (seen[session.id] ?? 0)
        }

        return SelectionResult(
            allEligible: Array(orderedAll.prefix(maxFocusCandidates)),
            unseen: Array(unseenRaw.prefix(maxFocusCandidates)),
            urgentApprovals: urgentApprovals
        )
    }

    private static func rank(
        _ sessions: [WatchedSessionSnapshot],
        nowTs: TimeInterval,
        deprioritizeIDs: Set<String>
    ) -> [WatchedSessionSnapshot] {
        sessions.sorted { lhs, rhs in
            let lPriority = priorityBucket(lhs, nowTs: nowTs, deprioritized: deprioritizeIDs.contains(lhs.id))
            let rPriority = priorityBucket(rhs, nowTs: nowTs, deprioritized: deprioritizeIDs.contains(rhs.id))
            if lPriority != rPriority { return lPriority < rPriority }
            if lhs.pinned != rhs.pinned { return lhs.pinned }
            return lhs.lastStoppedAt > rhs.lastStoppedAt
        }
    }

    private static func priorityBucket(_ s: WatchedSessionSnapshot, nowTs: TimeInterval, deprioritized: Bool) -> Int {
        // 0: Pending approval, 1: Failed/paused, 2: Recent (<=48h) fresh, 3: Recent deprioritized, 4: Older backfill
        if s.status == .waitingApproval || s.pendingApproval != nil { return 0 }
        if s.status == .failed || s.status == .paused { return deprioritized ? 2 : 1 }
        let isRecent = (nowTs - s.lastStoppedAt.timeIntervalSince1970) <= recentWindowSeconds
        if isRecent { return deprioritized ? 3 : 2 }
        return 4
    }

    /// Fast deterministic matcher surfacing the quiet "Archon can handle this · Delegate" banner in Code Studio
    /// with zero LLM calls whenever a stopped session or safe pending approval matches a saved rule or policy.
    public static func matchDiscoveryOffer(
        for session: WatchedSessionSnapshot,
        config: ArchonConfig,
        learned: ArchonLearnedState
    ) -> ArchonDiscoveryOffer? {
        guard config.offerInlineDelegate, session.status != .running else { return nil }

        // 1. Pending safe workspace tool approval
        if let approval = session.pendingApproval {
            let verdict = ArchonSafetyGuard.evaluate(
                approval: approval,
                authority: config.approvalAuthority == .neverApprove ? .safeWorkspace : config.approvalAuthority,
                workspacePath: session.workspacePath
            )
            if !verdict.isBlocked {
                return ArchonDiscoveryOffer(
                    sessionID: session.id,
                    matchedLessonTitle: "Safe workspace approval",
                    reason: verdict.summary,
                    isPendingApproval: true
                )
            }
            return nil
        }

        // 2. Failed or paused thread matching retry/continue patterns
        let lastText = (session.lastAssistantText ?? session.lastError ?? "").lowercased()
        guard !lastText.isEmpty else { return nil }

        let activeLessons = learned.activeLessons.filter { lesson in
            lesson.scope == .general
                || (lesson.scope == .project && lesson.target?.lowercased() == session.projectName.lowercased())
                || (lesson.scope == .session && lesson.target == session.id)
        }

        // Check keyword overlap with active lessons when the agent is asking a question or paused.
        let looksLikePrompt = lastText.contains("?")
            || lastText.contains("would you like")
            || lastText.contains("want me to")
            || lastText.contains("should i")
            || lastText.contains("ready to")
            || session.status == .paused
            || session.status == .failed

        guard looksLikePrompt else { return nil }

        for lesson in activeLessons {
            let keywords = significantKeywords(from: "\(lesson.words) \(lesson.meaning)")
            let hits = keywords.filter { lastText.contains($0) }
            if hits.count >= 2 || (session.status == .failed && lesson.words.lowercased().contains("retry")) {
                return ArchonDiscoveryOffer(
                    sessionID: session.id,
                    matchedLessonTitle: lesson.words,
                    reason: lesson.meaning,
                    isPendingApproval: false
                )
            }
        }
        return nil
    }

    private static let stopWords: Set<String> = [
        "the", "and", "for", "with", "that", "this", "from", "your", "when", "then",
        "into", "only", "about", "after", "before", "should", "would", "could", "always",
        "never", "make", "just", "have", "will", "they", "them", "what", "which", "where",
    ]

    private static func significantKeywords(from text: String) -> [String] {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 4 && !stopWords.contains($0) }
    }
}

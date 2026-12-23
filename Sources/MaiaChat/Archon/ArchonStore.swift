import Foundation
import MaiaCore
import Observation
import SwiftUI

/// Main-actor observable store driving Archon (MaiaChat's top-level autonomous command orchestrator).
/// Coordinates periodic zero-token sweeps, instant tool-approval watch across concurrent coding sessions,
/// Learning/Autonomous graduation, thread history scanning, passive mini-scans, and local+cloud sync.
@Observable @MainActor
final class ArchonStore {
    // Persisted snapshot fields surfaced reactively to SwiftUI
    var config = ArchonConfig()
    private(set) var runtime = ArchonRuntimeState()
    private(set) var learned = ArchonLearnedState()
    private(set) var logs: [ArchonLogEntry] = []
    private(set) var messages: [ArchonChatMessage] = []
    private(set) var proposals: [ArchonProposal] = []
    private(set) var scans: [ArchonScanCard] = []
    private(set) var upskill = ArchonUpskillState()

    // Live UI state
    private(set) var isRunning = false
    private(set) var streamingText = ""
    private(set) var streamingReasoning = ""
    private(set) var activityStatus: String?
    private(set) var activeRouteLabel: String?
    private(set) var isUsingFallbackRoute = false
    var error: String?
    var notice: String?
    var draft = ""
    var presentingSettings = false
    var activeTabRawValue: String = "Chat"
    private(set) var watchedSessions: [WatchedSessionSnapshot] = []
    private(set) var unreadDigest: ArchonUnreadDigest = .empty

    @ObservationIgnored private let persistence: ArchonPersistenceStore
    @ObservationIgnored private let engine: ArchonEngine
    @ObservationIgnored private weak var boundApp: AppModel?
    @ObservationIgnored private var tickerTask: Task<Void, Never>?
    @ObservationIgnored private var approvalWatchTask: Task<Void, Never>?
    @ObservationIgnored private var activeTurnTask: Task<Void, Never>?
    @ObservationIgnored private var didBootstrap = false

    init(
        persistence: ArchonPersistenceStore = ArchonPersistenceStore(),
        client: LocalDirectClient = LocalDirectClient()
    ) {
        self.persistence = persistence
        self.engine = ArchonEngine(client: client)
    }

    // MARK: - Derived Properties

    var accentColor: Color {
        Color.fromHexString(config.accentHex, fallback: Theme.accent)
    }

    var pendingProposals: [ArchonProposal] {
        proposals.filter { $0.status == .pending }
    }

    var hasPendingProposal: Bool {
        !pendingProposals.isEmpty
    }

    var waitingApprovalCount: Int {
        watchedSessions.count { $0.status == .waitingApproval || $0.pendingApproval != nil }
    }

    var runningSessionsCount: Int {
        watchedSessions.count { $0.status == .running }
    }

    var showLearningProgress: Bool {
        config.mode == .learning && learned.reviewed < config.learningGoal
    }

    var learningMeterText: String {
        if showLearningProgress {
            return "\(learned.reviewed)/\(config.learningGoal)"
        }
        return "\(learned.activeLessons.count)"
    }

    var hasUnreadChat: Bool {
        guard let lastArchon = messages.last(where: { $0.role == .archon }) else { return false }
        guard let readAt = runtime.lastReadAt else { return true }
        return lastArchon.createdAt > readAt
    }

    // MARK: - Lifecycle & Background Ticker

    func configure(app: AppModel) {
        boundApp = app
        app.studioStore.onSessionNeedsArchonCheck = { [weak self] sessionID in
            Task { @MainActor [weak self] in
                self?.handleSessionApprovalOrStopSignal(sessionID: sessionID)
            }
        }
        app.studioStore.onHumanPromptSent = { [weak self] sessionID, projectName, title, text in
            Task { @MainActor [weak self] in
                self?.recordHumanSteeringMessage(
                    sessionID: sessionID,
                    projectName: projectName,
                    sessionTitle: title,
                    text: text
                )
            }
        }

        guard !didBootstrap else { return }
        didBootstrap = true
        Task { [weak self] in
            guard let self else { return }
            let loaded = await self.persistence.load()
            self.applySnapshot(loaded)
            if let app = self.boundApp, app.studioStore.sessions.isEmpty {
                await app.studioStore.preloadSessionsForArchon()
            }
            self.refreshWatchedSessions()
            self.startBackgroundTicker()
        }
    }

    func refreshWatchedSessions() {
        guard let app = boundApp else { return }
        watchedSessions = app.studioStore.watchedSessionSnapshots(cloudApprovals: app.approvals)
        recomputeUnreadDigest()
    }

    func markRead() {
        runtime.lastReadAt = Date()
        recomputeUnreadDigest()
        persist()
    }

    func discoveryOffer(for session: LocalSession?) -> ArchonDiscoveryOffer? {
        guard let session, config.offerInlineDelegate else { return nil }
        refreshWatchedSessionsIfStale()
        guard let snap = watchedSessions.first(where: { $0.id == session.id }) else { return nil }
        return ArchonCandidateSelector.matchDiscoveryOffer(for: snap, config: config, learned: learned)
    }

    private func refreshWatchedSessionsIfStale() {
        guard let app = boundApp else { return }
        watchedSessions = app.studioStore.watchedSessionSnapshots(cloudApprovals: app.approvals)
    }

    private func startBackgroundTicker() {
        tickerTask?.cancel()
        tickerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled, let self else { return }
                self.refreshWatchedSessions()
                await self.evaluateScheduledTick()
            }
        }
    }

    private func evaluateScheduledTick() async {
        guard config.mode != .off, !isRunning else { return }
        // In Learning mode, wait until user responds to an open proposal before stacking another.
        if config.mode == .learning && hasPendingProposal { return }

        let now = Date()
        if let nextAt = runtime.nextSweepAt, now < nextAt {
            return
        }

        // Cheap zero-token gate: skip LLM turn completely when nothing in focus has changed.
        let selection = ArchonCandidateSelector.select(
            sessions: watchedSessions,
            config: config,
            seen: runtime.seen,
            now: now,
            bypassQuietWindow: false,
            deprioritizeIDs: Set(runtime.syncedPrompt?.sweepSessions.keys ?? Dictionary<String, TimeInterval>().keys)
        )
        runtime.nextSweepAt = now.addingTimeInterval(TimeInterval(config.intervalMinutes * 60))
        guard selection.hasWork else {
            persist()
            return
        }
        await runSweep(candidates: selection.unseen.isEmpty ? selection.urgentApprovals : selection.unseen, forceDeep: false)
    }

    private func handleSessionApprovalOrStopSignal(sessionID: String) {
        refreshWatchedSessions()
        guard config.mode != .off,
              config.instantApprovalWatch,
              config.approvalAuthority != .neverApprove,
              !isRunning else {
            return
        }
        if config.mode == .learning && hasPendingProposal { return }

        // Debounce 2s so rapid tool requests settle before Archon wakes.
        approvalWatchTask?.cancel()
        approvalWatchTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self, !self.isRunning else { return }
            self.refreshWatchedSessions()
            let selection = ArchonCandidateSelector.select(
                sessions: self.watchedSessions,
                config: self.config,
                seen: self.runtime.seen,
                now: Date(),
                bypassQuietWindow: false
            )
            if !selection.urgentApprovals.isEmpty {
                await self.runSweep(candidates: selection.urgentApprovals, forceDeep: false)
            }
        }
    }

    // MARK: - User Actions: Sweep, Chat, Delegate, Scan, Reset

    func sweepNow() {
        guard !isRunning else { return }
        refreshWatchedSessions()
        let selection = ArchonCandidateSelector.select(
            sessions: watchedSessions,
            config: config,
            seen: runtime.seen,
            now: Date(),
            bypassQuietWindow: true
        )
        guard !selection.allEligible.isEmpty else {
            notice = "No stopped or waiting coding sessions in focus right now."
            runtime.lastSweepAt = Date()
            runtime.lastSummary = "No stopped or waiting sessions in focus."
            persist()
            return
        }
        Task { [weak self] in
            await self?.runSweep(candidates: selection.allEligible, forceDeep: true)
        }
    }

    func sendChatMessage(_ rawText: String? = nil) {
        let text = (rawText ?? draft).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isRunning else { return }
        if rawText == nil { draft = "" }
        error = nil
        messages.append(ArchonChatMessage(role: .user, content: text))
        persist()

        let lower = text.lowercased()
        if lower.contains("switch to autonomous") || lower.contains("go autonomous") {
            setMode(.autonomous)
        }

        Task { [weak self] in
            await self?.executeTurn(
                prompt: text,
                forceAutonomousForDelegation: false,
                allowMutatingActions: true,
                isMiniScan: false
            )
        }
    }

    func delegateSession(_ sessionID: String, matchedRule: String? = nil) {
        guard !isRunning else {
            notice = "Archon is busy — try delegating again in a moment."
            return
        }
        refreshWatchedSessions()
        guard let target = watchedSessions.first(where: { $0.id == sessionID }) else {
            error = "Could not find that coding session."
            return
        }
        let prompt = ArchonPromptBuilder.buildDelegatePrompt(session: target, matchedRule: matchedRule)
        messages.append(ArchonChatMessage(
            role: .user,
            content: "Delegated \"\(target.title)\" to Archon.",
            referencedSessionID: target.id
        ))
        persist()
        Task { [weak self] in
            await self?.executeTurn(
                prompt: prompt,
                forceAutonomousForDelegation: true,
                allowMutatingActions: true,
                isMiniScan: false
            )
        }
    }

    func scanRecentThreads() {
        guard !isRunning, let app = boundApp else { return }
        error = nil
        let (digest, count, projects) = ArchonPersistenceStore.buildHistoryScanDigest(
            localSessions: app.studioStore.sessions,
            includeExternalCLITranscripts: true
        )
        let includePack = learned.lessons.isEmpty

        // If the user has fewer than 2 historical sessions, immediately present the 5-rule Starter Pack card with 0 tokens!
        if count < ArchonPromptBuilder.minScanSessions || digest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let card = ArchonScanCard(scannedSessions: count, items: ArchonPromptBuilder.starterPack)
            scans.insert(card, at: 0)
            messages.append(ArchonChatMessage(
                role: .archon,
                content: "I didn't find enough past coding sessions yet, so I prepared a 5-rule Starter Pack. Untick anything you don't want and save it to get started right away.",
                authorLabel: "Archon",
                scanCardID: card.id
            ))
            persist()
            return
        }

        let prompt = ArchonPromptBuilder.buildHistoryScanPrompt(
            digestText: digest,
            scannedCount: count,
            projectNames: projects,
            existingLessons: learned.lessons
        )
        messages.append(ArchonChatMessage(
            role: .user,
            content: "Scan my \(count) recent coding threads and propose workflow rules."
        ))
        persist()

        Task { [weak self] in
            await self?.executeTurn(
                prompt: prompt,
                forceAutonomousForDelegation: false,
                allowMutatingActions: false,
                isMiniScan: false,
                scannedSessionCount: count,
                includeStarterPackOnScan: includePack
            )
        }
    }

    func resetChat() {
        stopCurrentTurn()
        messages = []
        runtime.threadResetToken = UUID().uuidString
        runtime.syncedPrompt = nil
        runtime.compactedUpToMessageID = nil
        runtime.compactionSummaryMarkdown = nil
        notice = "Started a fresh Archon conversation (rules, logs, and settings kept)."
        persist()
    }

    func stopCurrentTurn() {
        activeTurnTask?.cancel()
        activeTurnTask = nil
        isRunning = false
        streamingText = ""
        streamingReasoning = ""
        activityStatus = nil
    }

    // MARK: - Interactive Proposal & Scan Card Actions

    func approveProposal(_ proposalID: String) {
        guard let idx = proposals.firstIndex(where: { $0.id == proposalID }),
              proposals[idx].status == .pending,
              let app = boundApp else {
            return
        }
        let proposal = proposals[idx]
        proposals[idx].status = .approved
        proposals[idx].resolvedAt = Date()
        learned.reviewed += 1
        learned.approved += 1
        let milestone = checkGraduationMilestone()
        persist()

        Task { [weak self] in
            guard let self else { return }
            do {
                switch proposal.actionKind {
                case .sendMessage:
                    if let msg = proposal.proposedMessage, !msg.isEmpty {
                        try await app.studioStore.sendPromptToSession(
                            sessionID: proposal.sessionID,
                            prompt: msg,
                            authorLabel: "Archon",
                            app: app
                        )
                    }
                case .retry:
                    try await app.studioStore.retrySessionFromArchon(
                        sessionID: proposal.sessionID,
                        guidance: proposal.proposedMessage,
                        authorLabel: "Archon",
                        app: app
                    )
                case .approveTool, .denyTool:
                    try await app.studioStore.resolveApprovalFromArchon(
                        sessionID: proposal.sessionID,
                        toolCallID: proposal.toolCallID,
                        approve: proposal.actionKind == .approveTool,
                        feedback: proposal.proposedMessage,
                        app: app
                    )
                case .leaveForUser:
                    break
                }

                let logKind: ArchonLogKind = switch proposal.actionKind {
                case .sendMessage: .unblocked
                case .retry: .retried
                case .approveTool: .approvedTool
                case .denyTool: .deniedTool
                case .leaveForUser: .needsYou
                }
                self.logs.insert(ArchonLogEntry(
                    kind: logKind,
                    mode: .dryRun,
                    sessionID: proposal.sessionID,
                    sessionTitle: proposal.sessionTitle,
                    projectName: proposal.projectName,
                    why: "Approved proposal: \(proposal.reasoning)",
                    sentMessage: proposal.proposedMessage,
                    toolSummary: proposal.toolSummary
                ), at: 0)
                if let milestone {
                    self.messages.append(ArchonChatMessage(
                        role: .archon,
                        content: "You've reviewed \(self.learned.reviewed) of \(self.config.learningGoal) turns with \(self.learned.activeLessons.count) active rules. Ready for me to switch to Autonomous mode?",
                        authorLabel: "Archon",
                        graduateMilestone: milestone
                    ))
                }
                self.recomputeUnreadDigest()
                self.persist()
                self.notice = "Executed approved action on \"\(proposal.sessionTitle)\"."
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    func correctProposal(
        _ proposalID: String,
        correctionText: String,
        scope: ArchonLessonScope = .general,
        executeCorrectedMessage: Bool = true
    ) {
        let trimmed = correctionText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let idx = proposals.firstIndex(where: { $0.id == proposalID }),
              let app = boundApp else {
            return
        }
        let proposal = proposals[idx]
        proposals[idx].status = .corrected
        proposals[idx].resolvedAt = Date()
        proposals[idx].userCorrection = trimmed

        let target: String? = switch scope {
        case .general: nil
        case .project: proposal.projectName
        case .session: proposal.sessionID
        }
        let lesson = ArchonLesson(
            scope: scope,
            target: target,
            words: trimmed,
            meaning: trimmed,
            source: .taught
        )
        learned.lessons.insert(lesson, at: 0)
        learned.reviewed += 1
        upskill.emptyStreak = 0
        let milestone = checkGraduationMilestone()

        logs.insert(ArchonLogEntry(
            kind: .learned,
            mode: .dryRun,
            sessionID: proposal.sessionID,
            sessionTitle: proposal.sessionTitle,
            projectName: proposal.projectName,
            why: "Saved correction as rule (\(scope.displayName))",
            sentMessage: trimmed,
            matchedRule: lesson.id
        ), at: 0)

        if let milestone {
            messages.append(ArchonChatMessage(
                role: .archon,
                content: "Saved that rule. You've reviewed \(learned.reviewed) of \(config.learningGoal) turns — want me to switch to Autonomous mode early?",
                authorLabel: "Archon",
                graduateMilestone: milestone
            ))
        }
        persist()

        if executeCorrectedMessage && proposal.actionKind == .sendMessage {
            Task { [weak self] in
                try? await app.studioStore.sendPromptToSession(
                    sessionID: proposal.sessionID,
                    prompt: trimmed,
                    authorLabel: "Archon",
                    app: app
                )
                self?.notice = "Saved rule and sent your corrected guidance."
            }
        } else {
            notice = "Saved rule: \"\(trimmed)\""
        }
    }

    func skipProposal(_ proposalID: String) {
        guard let idx = proposals.firstIndex(where: { $0.id == proposalID }) else { return }
        proposals[idx].status = .skipped
        proposals[idx].resolvedAt = Date()
        let p = proposals[idx]
        logs.insert(ArchonLogEntry(
            kind: .skipped,
            mode: .dryRun,
            sessionID: p.sessionID,
            sessionTitle: p.sessionTitle,
            projectName: p.projectName,
            why: "Skipped by user."
        ), at: 0)
        persist()
    }

    func saveScanCard(_ scanID: String, keptItemIDs: [String]) {
        guard let idx = scans.firstIndex(where: { $0.id == scanID }) else { return }
        let card = scans[idx]
        let keptSet = Set(keptItemIDs)
        let keptItems = card.items.filter { keptSet.contains($0.id) }
        guard !keptItems.isEmpty else { return }

        let existingWords = Set(learned.lessons.map { $0.words.lowercased() })
        var added = 0
        for item in keptItems {
            guard !existingWords.contains(item.lesson.lowercased()) else { continue }
            learned.lessons.insert(ArchonLesson(
                scope: item.scope,
                target: item.target,
                words: item.lesson,
                meaning: item.observation,
                source: item.isStarterPack ? .starterPack : .scan
            ), at: 0)
            added += 1
        }
        learned.reviewed = min(config.learningGoal, learned.reviewed + added)
        scans[idx].savedAt = Date()
        scans[idx].keptItemIDs = keptItemIDs
        upskill.emptyStreak = 0

        if config.mode == .learning && ArchonLearnedState.qualifiesForPostScanAutonomous(keptCount: keptItems.count, totalCount: card.items.count) {
            messages.append(ArchonChatMessage(
                role: .archon,
                content: "Saved \(added) workflow \(added == 1 ? "rule" : "rules"). You kept \(keptItems.count) of \(card.items.count) — switch to Autonomous mode now, or stay in Learning mode?",
                authorLabel: "Archon",
                graduateMilestone: learned.reviewed
            ))
        }
        notice = "Saved \(added) \(added == 1 ? "rule" : "rules") to Archon."
        persist()
    }

    func applyStarterPack() {
        let existing = Set(learned.lessons.map { $0.words.lowercased() })
        var added = 0
        for item in ArchonPromptBuilder.starterPack where !existing.contains(item.lesson.lowercased()) {
            learned.lessons.insert(ArchonLesson(
                scope: .general,
                target: nil,
                words: item.lesson,
                meaning: item.observation,
                source: .starterPack
            ), at: 0)
            added += 1
        }
        notice = added > 0 ? "Added \(added) Starter Pack rules." : "Starter Pack rules are already active."
        persist()
    }

    // MARK: - Settings & Rule Mutations

    func setMode(_ mode: ArchonMode) {
        config.mode = mode
        if mode != .off && runtime.nextSweepAt == nil {
            runtime.nextSweepAt = Date().addingTimeInterval(60)
        }
        persist()
        syncToCloudIfSignedIn()
    }

    func graduateToAutonomous() {
        config.mode = .autonomous
        notice = "Archon is now in Autonomous mode."
        persist()
        syncToCloudIfSignedIn()
    }

    func dismissModeCard(_ key: String) {
        if !learned.dismissedModeCards.contains(key) {
            learned.dismissedModeCards.append(key)
        }
        persist()
    }

    func addManualLesson(scope: ArchonLessonScope, target: String?, words: String, meaning: String = "") {
        let trimmed = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let resolvedMeaning = meaning.trimmingCharacters(in: .whitespacesAndNewlines)
        learned.lessons.insert(ArchonLesson(
            scope: scope,
            target: scope == .general ? nil : target,
            words: trimmed,
            meaning: resolvedMeaning.isEmpty ? trimmed : resolvedMeaning,
            source: .taught
        ), at: 0)
        upskill.emptyStreak = 0
        persist()
        syncToCloudIfSignedIn()
    }

    func toggleLessonDisabled(_ id: String) {
        guard let idx = learned.lessons.firstIndex(where: { $0.id == id }) else { return }
        learned.lessons[idx].disabled.toggle()
        persist()
        syncToCloudIfSignedIn()
    }

    func deleteLesson(_ id: String) {
        learned.lessons.removeAll { $0.id == id }
        persist()
        syncToCloudIfSignedIn()
    }

    func updateConfig(_ mutate: (inout ArchonConfig) -> Void) {
        mutate(&config)
        learned.goal = config.learningGoal
        if config.mode != .off {
            runtime.nextSweepAt = Date().addingTimeInterval(TimeInterval(config.intervalMinutes * 60))
        }
        persist()
        syncToCloudIfSignedIn()
    }

    // MARK: - Passive Self-Improving Mini-Scans

    private func recordHumanSteeringMessage(
        sessionID: String,
        projectName: String,
        sessionTitle: String,
        text: String
    ) {
        let cleaned = ArchonPromptBuilder.oneLine(text)
        guard !ArchonPromptBuilder.isFillerMessage(cleaned) else { return }
        let clipped = cleaned.count > 220 ? String(cleaned.prefix(219)) + "…" : cleaned
        upskill.entries.append(ArchonUpskillEntry(
            sessionID: sessionID,
            projectName: projectName,
            sessionTitle: sessionTitle,
            text: clipped
        ))
        if upskill.entries.count > ArchonUpskillState.maxBufferSize {
            upskill.entries.removeFirst(upskill.entries.count - ArchonUpskillState.maxBufferSize)
        }
        persist()

        let threshold = upskill.adaptiveThreshold(activeLessonCount: learned.activeLessons.count)
        guard config.mode != .off, !isRunning, upskill.entries.count >= threshold else { return }

        let batch = Array(upskill.entries.prefix(threshold))
        upskill.entries.removeFirst(min(threshold, upskill.entries.count))
        let beforeAutoCount = learned.lessons.count(where: \.isAutoDiscovered)
        let prompt = ArchonPromptBuilder.buildMiniScanPrompt(entries: batch, activeLessons: learned.activeLessons)
        persist()

        Task { [weak self] in
            guard let self else { return }
            await self.executeTurn(
                prompt: prompt,
                forceAutonomousForDelegation: false,
                allowMutatingActions: false,
                isMiniScan: true
            )
            let afterAutoCount = self.learned.lessons.count(where: \.isAutoDiscovered)
            if afterAutoCount > beforeAutoCount {
                self.upskill.emptyStreak = 0
            } else {
                self.upskill.emptyStreak = min(ArchonUpskillState.maxEmptyStreak, self.upskill.emptyStreak + 1)
            }
            self.persist()
        }
    }

    // MARK: - Internal Engine Execution

    private func runSweep(candidates: [WatchedSessionSnapshot], forceDeep: Bool) async {
        let built = ArchonPromptBuilder.buildSweepPing(
            threadResetToken: runtime.threadResetToken,
            now: Date(),
            config: config,
            learned: learned,
            candidates: candidates,
            previousSync: runtime.syncedPrompt,
            forceDeep: forceDeep
        )
        runtime.syncedPrompt = built.nextSynced
        persist()
        await executeTurn(
            prompt: built.text,
            forceAutonomousForDelegation: false,
            allowMutatingActions: true,
            isMiniScan: false
        )
    }

    private func executeTurn(
        prompt: String,
        forceAutonomousForDelegation: Bool,
        allowMutatingActions: Bool,
        isMiniScan: Bool,
        scannedSessionCount: Int = 0,
        includeStarterPackOnScan: Bool = false
    ) async {
        guard !isRunning, let app = boundApp else { return }
        isRunning = true
        streamingText = ""
        streamingReasoning = ""
        activityStatus = isMiniScan ? "Scanning recent habits…" : "Evaluating sessions…"
        error = nil

        let bridge = LiveArchonBridge(app: app)
        let currentSnap = makeSnapshot()
        let task = Task { [weak self] in
            guard let self else { return }
            let outcome = await self.engine.executeTurn(
                prompt: prompt,
                snapshot: currentSnap,
                bridge: bridge,
                forceAutonomousForDelegation: forceAutonomousForDelegation,
                allowMutatingActions: allowMutatingActions,
                isMiniScan: isMiniScan,
                scannedSessionCount: scannedSessionCount,
                includeStarterPackOnScan: includeStarterPackOnScan,
                onEvent: { [weak self] event in
                    await MainActor.run {
                        self?.handleEngineEvent(event)
                    }
                }
            )
            await MainActor.run {
                self.applySnapshot(outcome.snapshot)
                if let reply = outcome.reply, !isMiniScan {
                    self.messages.append(reply)
                }
                if let err = outcome.error {
                    self.error = err
                }
                self.isRunning = false
                self.streamingText = ""
                self.streamingReasoning = ""
                self.activityStatus = nil
                self.recomputeUnreadDigest()
                self.refreshWatchedSessions()
                self.persist()
            }
        }
        activeTurnTask = task
        await task.value
        activeTurnTask = nil
    }

    private func handleEngineEvent(_ event: ArchonEngineEvent) {
        switch event {
        case .routeSelected(let label, let isFallback):
            activeRouteLabel = label
            isUsingFallbackRoute = isFallback
        case .streamingDelta(let delta):
            streamingText += delta
        case .reasoningDelta(let delta):
            streamingReasoning += delta
        case .toolActivity(let status):
            activityStatus = status
        case .proposalCreated(let prop):
            if !proposals.contains(where: { $0.id == prop.id }) {
                proposals.insert(prop, at: 0)
            }
        case .scanCardCreated(let card):
            if !scans.contains(where: { $0.id == card.id }) {
                scans.insert(card, at: 0)
            }
        case .logRecorded(let entry):
            if !logs.contains(where: { $0.id == entry.id }) {
                logs.insert(entry, at: 0)
            }
            recomputeUnreadDigest()
        case .learningUpdated(let updated):
            learned = updated
        case .compacted(let before, let after):
            notice = "Archon context compacted (\(before) → \(after) tok)."
        case .completed, .failed:
            break
        }
    }

    private func checkGraduationMilestone() -> Int? {
        guard config.mode == .learning else { return nil }
        if learned.reviewed >= config.learningGoal {
            config.mode = .autonomous
            notice = "Archon completed \(config.learningGoal) learning turns and graduated to Autonomous mode."
            return nil
        }
        if let m = learned.nextOfferableMilestone {
            learned.offeredMilestones.append(m)
            return m
        }
        return nil
    }

    private func makeSnapshot() -> ArchonStoreSnapshot {
        ArchonStoreSnapshot(
            config: config,
            runtime: runtime,
            learned: learned,
            logs: logs,
            messages: messages,
            proposals: proposals,
            scans: scans,
            upskill: upskill
        )
    }

    private func applySnapshot(_ snap: ArchonStoreSnapshot) {
        config = snap.config
        runtime = snap.runtime
        learned = snap.learned
        learned.goal = config.learningGoal
        logs = snap.logs
        messages = snap.messages
        proposals = snap.proposals
        scans = snap.scans
        upskill = snap.upskill
        recomputeUnreadDigest()
    }

    private func recomputeUnreadDigest() {
        unreadDigest = ArchonEngine.computeUnreadDigest(logs: logs, lastReadAt: runtime.lastReadAt)
    }

    private func persist() {
        let snap = makeSnapshot()
        Task { [persistence] in
            try? await persistence.save(snap)
        }
    }

    /// Best-effort sync of Archon mode, approval authority, interval, and rules to MaiaChat Cloud `/api/director` when signed in.
    private func syncToCloudIfSignedIn() {
        guard let app = boundApp, app.signedIn else { return }
        let modeRaw = config.mode.rawValue
        let authorityRaw = config.approvalAuthority.rawValue
        let interval = max(5, config.intervalMinutes)
        let lessonsPayload: [[String: Any]] = learned.lessons.prefix(80).map { l in
            [
                "id": l.id,
                "scope": l.scope.rawValue,
                "target": l.target ?? NSNull(),
                "words": l.words,
                "meaning": l.meaning,
                "disabled": l.disabled,
                "source": l.source.rawValue,
            ]
        }
        Task {
            let body: [String: Any] = [
                "enabled": config.mode != .off,
                "intervalMinutes": interval,
                "mode": modeRaw,
                "approvalAuthority": authorityRaw,
                "lessons": lessonsPayload,
            ]
            _ = try? await app.api.sendRaw("PUT", "/api/director", body: body)
        }
    }
}

/// Concrete `ArchonSessionBridge` connecting `ArchonEngine` to live `AppModel` / `WorkspaceStudioStore`.
private struct LiveArchonBridge: ArchonSessionBridge {
    let app: AppModel

    func snapshotWatchedSessions() async -> [WatchedSessionSnapshot] {
        await MainActor.run {
            app.studioStore.watchedSessionSnapshots(cloudApprovals: app.approvals)
        }
    }

    func resolveEndpoints(primary: ArchonRouteRef?, fallbacks: [ArchonRouteRef]) async -> [(ref: ArchonRouteRef, config: LocalEndpointConfig)] {
        await MainActor.run {
            var orderedTargets: [(ArchonRouteRef, StudioRouteTarget)] = []
            var seenIDs: Set<String> = []

            func appendRef(_ ref: ArchonRouteRef) {
                guard seenIDs.insert(ref.id).inserted else { return }
                if let target = StudioRouteTarget.fromPersisted(
                    endpointID: ref.endpointID,
                    provider: ref.provider,
                    modelID: ref.modelID,
                    label: ref.label
                ) {
                    orderedTargets.append((ref, target))
                }
            }

            if let primary { appendRef(primary) }
            for fb in fallbacks { appendRef(fb) }

            // Auto-fallback to Studio's active Orchestrator or Primary route or first live local engine if unset
            if orderedTargets.isEmpty {
                let candidates: [StudioRouteTarget?] = [
                    app.studioStore.orchestratorRoute,
                    app.studioStore.primaryRoute,
                    app.engineStore.liveEngines.first.map {
                        .localEngine(engineID: $0.id, modelID: app.engineStore.defaultModelID(for: $0))
                    },
                ]
                for case let target? in candidates {
                    let c = target.persistedComponents
                    let ref = ArchonRouteRef(endpointID: c.endpointID, provider: c.provider, modelID: c.modelID, label: c.label)
                    if seenIDs.insert(ref.id).inserted {
                        orderedTargets.append((ref, target))
                    }
                }
            }
            return orderedTargets
        }.asyncCompactMap { pair in
            guard let ep = try? await app.studioStore.resolveEndpoint(for: pair.1, app: app) else { return nil }
            return (pair.0, ep)
        }
    }

    func sendMessageToSession(sessionID: String, message: String, archonAuthorLabel: String) async throws {
        try await app.studioStore.sendPromptToSession(
            sessionID: sessionID,
            prompt: message,
            authorLabel: archonAuthorLabel,
            app: app
        )
    }

    func retrySession(sessionID: String, guidance: String?, archonAuthorLabel: String) async throws {
        try await app.studioStore.retrySessionFromArchon(
            sessionID: sessionID,
            guidance: guidance,
            authorLabel: archonAuthorLabel,
            app: app
        )
    }

    func resolvePendingApproval(sessionID: String, toolCallID: String?, approve: Bool, feedback: String?) async throws {
        try await app.studioStore.resolveApprovalFromArchon(
            sessionID: sessionID,
            toolCallID: toolCallID,
            approve: approve,
            feedback: feedback,
            app: app
        )
    }
}

private extension Array {
    func asyncCompactMap<T>(_ transform: (Element) async -> T?) async -> [T] {
        var result: [T] = []
        for element in self {
            if let mapped = await transform(element) {
                result.append(mapped)
            }
        }
        return result
    }
}

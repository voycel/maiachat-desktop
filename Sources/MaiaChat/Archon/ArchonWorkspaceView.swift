import AppKit
import MaiaCore
import SwiftUI

/// Top-level command workspace for Archon:
/// Chat (with interactive Learning-mode proposals & history scan cards),
/// Activity Logs, Learnings & Rules, and the Live Concurrent Sessions Board.
struct ArchonWorkspaceView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case chat = "Chat"
        case logs = "Logs"
        case learnings = "Learnings"
        case sessions = "Sessions"

        var id: String { rawValue }
    }

    @Environment(AppModel.self) private var app
    @ViewState private var logFilter: ArchonLogKind? = nil
    @ViewState private var newRuleScope: ArchonLessonScope = .general
    @ViewState private var newRuleTarget = ""
    @ViewState private var newRuleText = ""
    @FocusState private var composerFocused: Bool

    private var archon: ArchonStore { app.archonStore }
    private var accent: Color { archon.accentColor }
    private var selectedTab: Tab {
        get { Tab(rawValue: archon.activeTabRawValue) ?? .chat }
        nonmutating set { archon.activeTabRawValue = newValue.rawValue }
    }

    var body: some View {
        @Bindable var bindableArchon = app.archonStore
        VStack(spacing: 0) {
            headerBar
            Divider().overlay(Theme.hairline)

            switch selectedTab {
            case .chat:
                chatPane
            case .logs:
                logsPane
            case .learnings:
                learningsPane
            case .sessions:
                sessionsPane
            }
        }
        .background(Theme.windowBackground)
        .navigationTitle("Archon")
        .overlay(alignment: .bottom) {
            if !app.broadcastCleanMode {
                NoticeBar(text: $bindableArchon.notice)
                    .padding(.bottom, selectedTab == .chat ? 84 : 16)
            }
        }
        .onAppear {
            archon.refreshWatchedSessions()
            archon.markRead()
        }
        .onChange(of: archon.messages.count) { _, _ in
            archon.markRead()
        }
        .onChange(of: selectedTab) { _, tab in
            if tab == .sessions || tab == .logs {
                archon.refreshWatchedSessions()
            }
            if tab == .chat || tab == .logs {
                archon.markRead()
            }
        }
    }

    // MARK: - Header Bar

    private var headerBar: some View {
        HStack(spacing: Theme.space3) {
            HStack(spacing: 8) {
                ArchonGlyph(style: archon.config.iconStyle, accent: accent, size: 20)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text("Archon")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.textPrimary)
                        modeStatusTag
                    }
                    Text(headerSubtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textMuted)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            HStack(spacing: 2) {
                ForEach(Tab.allCases) { tab in
                    tabButton(tab)
                }
            }
            .padding(2)
            .background(Theme.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.chipRadius)
                    .strokeBorder(Theme.hairline, lineWidth: 0.75)
            )

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                if archon.isRunning {
                    Button {
                        archon.stopCurrentTurn()
                    } label: {
                        Label("Stop", systemImage: "stop.fill")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                } else {
                    Button {
                        selectedTab = .chat
                        archon.sweepNow()
                    } label: {
                        Label("Sweep now", systemImage: "play.fill")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))
                    .help("Inspect stopped or waiting coding sessions right now")
                }

                Button {
                    selectedTab = .chat
                    archon.scanRecentThreads()
                } label: {
                    Label("Scan threads", systemImage: "text.magnifyingglass")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(archon.isRunning)
                .help("Scan recent MaiaChat, Claude Code, and Codex threads to extract workflow rules")

                Button {
                    archon.presentingSettings = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 12))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Archon settings")
            }
        }
        .padding(.horizontal, Theme.space4)
        .padding(.vertical, 10)
        .background(Theme.cardBackground)
    }

    private var modeStatusTag: some View {
        let label: String = switch archon.config.mode {
        case .off: "Paused"
        case .learning: "Learning \(archon.learned.reviewed)/\(archon.config.learningGoal)"
        case .autonomous: "Autonomous"
        }
        let fg: Color = switch archon.config.mode {
        case .off: Theme.textMuted
        case .learning: Theme.working
        case .autonomous: accent
        }
        let bg: Color = switch archon.config.mode {
        case .off: Theme.raisedBackground
        case .learning: Theme.working.opacity(0.12)
        case .autonomous: accent.opacity(0.12)
        }
        return StudioTag(text: label, foreground: fg, background: bg, border: fg.opacity(0.28), monospaced: archon.config.mode == .learning)
    }

    private var headerSubtitle: String {
        var parts: [String] = []
        if let route = archon.activeRouteLabel ?? archon.config.primaryRoute?.label {
            parts.append(archon.isUsingFallbackRoute ? "\(route) (fallback)" : route)
        } else {
            parts.append("Uses Studio route")
        }
        parts.append("Every \(formatInterval(archon.config.intervalMinutes))")
        if archon.runningSessionsCount > 0 {
            parts.append("\(archon.runningSessionsCount) running")
        }
        if archon.waitingApprovalCount > 0 {
            parts.append("\(archon.waitingApprovalCount) waiting approval")
        }
        return parts.joined(separator: " · ")
    }

    private func tabButton(_ tab: Tab) -> some View {
        let active = selectedTab == tab
        let badge: Int = switch tab {
        case .chat: archon.pendingProposals.count
        case .logs: 0
        case .learnings: archon.learned.activeLessons.count
        case .sessions: archon.watchedSessions.count
        }
        return Button {
            selectedTab = tab
        } label: {
            HStack(spacing: 4) {
                Text(tab.rawValue)
                    .font(.system(size: 11.5, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? Theme.textPrimary : Theme.textSecondary)
                if badge > 0 {
                    Text("\(badge)")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(tab == .chat ? Theme.working : Theme.textMuted)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(active ? Theme.cardBackground : .clear, in: RoundedRectangle(cornerRadius: Theme.tagRadius))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.tagRadius)
                    .strokeBorder(active ? Theme.hairlineStrong : .clear, lineWidth: 0.75)
            )
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Chat Tab

    private var chatPane: some View {
        VStack(spacing: 0) {
            if archon.messages.isEmpty && !archon.isRunning {
                welcomeEmptyState
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Theme.space4) {
                        ForEach(archon.messages) { msg in
                            archonChatRow(msg)
                        }
                        if archon.isRunning {
                            liveStreamingCard
                        }
                    }
                    .padding(Theme.space5)
                    .frame(maxWidth: 840, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
                .defaultScrollAnchor(.bottom)
            }

            VStack(spacing: Theme.space2) {
                if let err = archon.error {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.danger)
                            .padding(.top, 1)
                        Text(app.redactedDiagnostic(err))
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.danger)
                            .textSelection(.enabled)
                        Spacer(minLength: 4)
                        Button { archon.error = nil } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 10))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.textMuted)
                    }
                    .padding(10)
                    .background(Theme.danger.opacity(0.09), in: RoundedRectangle(cornerRadius: Theme.controlRadius))
                    .overlay(RoundedRectangle(cornerRadius: Theme.controlRadius).strokeBorder(Theme.danger.opacity(0.28)))
                }

                archonComposer
            }
            .padding(.horizontal, Theme.space4)
            .padding(.bottom, Theme.space4)
            .padding(.top, Theme.space2)
            .frame(maxWidth: 872)
            .frame(maxWidth: .infinity)
        }
    }

    private var welcomeEmptyState: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.space5) {
                VStack(alignment: .leading, spacing: Theme.space3) {
                    HStack(spacing: 12) {
                        ArchonGlyph(style: archon.config.iconStyle, accent: accent, size: 32)
                            .padding(10)
                            .background(accent.opacity(0.10), in: RoundedRectangle(cornerRadius: Theme.controlRadius))
                            .overlay(
                                RoundedRectangle(cornerRadius: Theme.controlRadius)
                                    .strokeBorder(accent.opacity(0.24), lineWidth: 0.75)
                            )

                        VStack(alignment: .leading, spacing: 3) {
                            Text("Archon Command Orchestrator")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(Theme.textPrimary)
                            Text("Runs across your concurrent coding sessions, resolves safe workspace approvals, and unblocks stalled agents in your style.")
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }

                    HStack(spacing: Theme.space2) {
                        Button {
                            archon.scanRecentThreads()
                        } label: {
                            Label("Scan recent threads", systemImage: "text.magnifyingglass")
                        }
                        .buttonStyle(StudioPrimaryButtonStyle(controlSize: .regular))
                        .disabled(archon.isRunning)

                        Button {
                            archon.applyStarterPack()
                            selectedTab = .learnings
                        } label: {
                            Label("Add 5 starter rules", systemImage: "checklist")
                        }
                        .buttonStyle(.bordered)

                        Button {
                            archon.sweepNow()
                        } label: {
                            Label("Sweep active threads", systemImage: "play.fill")
                        }
                        .buttonStyle(.bordered)
                        .disabled(archon.isRunning)
                    }
                    .padding(.top, 2)
                }
                .studioCard(padding: Theme.space5)

                HStack(alignment: .top, spacing: Theme.space3) {
                    welcomeStatCard(
                        title: "1. Build trust in Learning",
                        detail: "Archon dry-runs actions as proposals first. Approve, correct, or skip until you're ready for Autonomous mode.",
                        tag: "\(archon.learned.reviewed)/\(archon.config.learningGoal) reviewed"
                    )
                    welcomeStatCard(
                        title: "2. Hard safety firewall",
                        detail: "Safe workspace edits & tests can be approved automatically; destructive shell, force-push, DB drops, and secrets are always blocked.",
                        tag: archon.config.approvalAuthority.displayName
                    )
                    welcomeStatCard(
                        title: "3. Multi-session parallel coding",
                        detail: "Switch between Code Studio threads without stopping active agents. Archon watches all concurrent sessions together.",
                        tag: "\(archon.watchedSessions.count) watched"
                    )
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(Theme.space6)
            .frame(maxWidth: 840, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    private func welcomeStatCard(title: String, detail: String, tag: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            StudioTag(text: tag, foreground: Theme.textSecondary, background: Theme.raisedBackground, monospaced: true)
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
            Text(detail)
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .studioCard(padding: Theme.space4)
    }

    @ViewBuilder
    private func archonChatRow(_ msg: ArchonChatMessage) -> some View {
        if msg.role == .user {
            HStack {
                Spacer(minLength: 80)
                VStack(alignment: .trailing, spacing: 4) {
                    Text(msg.content)
                        .font(app.studioStore.uiFont(13.5))
                        .foregroundStyle(Theme.textPrimary)
                        .textSelection(.enabled)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Theme.userBubble, in: RoundedRectangle(cornerRadius: Theme.bubbleRadius))
                    if let sid = msg.referencedSessionID {
                        jumpToSessionButton(sessionID: sid)
                    }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: Theme.space3) {
                HStack(spacing: 6) {
                    ArchonGlyph(style: archon.config.iconStyle, accent: accent, size: 14)
                    Text(msg.authorLabel ?? "Archon")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                    Spacer()
                    Text(relativeTimestamp(msg.createdAt))
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(Theme.textMuted)
                }

                if !msg.content.isEmpty {
                    MarkdownView(text: msg.content)
                }

                if let sid = msg.referencedSessionID {
                    jumpToSessionButton(sessionID: sid)
                }

                if let propID = msg.proposalID,
                   let proposal = archon.proposals.first(where: { $0.id == propID }) {
                    ArchonProposalCardView(
                        proposal: proposal,
                        accent: accent,
                        onOpenSession: { openSessionInStudio(proposal.sessionID) },
                        onApprove: { archon.approveProposal(proposal.id) },
                        onCorrect: { text, scope, execute in
                            archon.correctProposal(proposal.id, correctionText: text, scope: scope, executeCorrectedMessage: execute)
                        },
                        onSkip: { archon.skipProposal(proposal.id) }
                    )
                }

                if let scanID = msg.scanCardID,
                   let card = archon.scans.first(where: { $0.id == scanID }) {
                    ArchonScanCardView(
                        card: card,
                        accent: accent,
                        onSave: { keptIDs in
                            archon.saveScanCard(card.id, keptItemIDs: keptIDs)
                        }
                    )
                }

                if let milestone = msg.graduateMilestone,
                   archon.config.mode == .learning,
                   !archon.learned.dismissedModeCards.contains("grad-\(milestone)") {
                    HStack(spacing: Theme.space2) {
                        Button("Switch to Autonomous") {
                            archon.graduateToAutonomous()
                        }
                        .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))

                        Button("Keep learning") {
                            archon.dismissModeCard("grad-\(milestone)")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        Spacer()
                    }
                    .padding(.top, 2)
                }
            }
            .padding(.leading, Theme.space4)
            .padding(.trailing, Theme.space4)
            .padding(.vertical, Theme.space3)
            .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.cardRadius))
            .overlay(alignment: .leading) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(accent.opacity(0.7))
                    .frame(width: 2.5)
                    .padding(.vertical, 10)
                    .padding(.leading, 1)
            }
            .overlay(
                RoundedRectangle(cornerRadius: Theme.cardRadius)
                    .strokeBorder(Theme.hairline, lineWidth: 1)
            )
        }
    }

    private var liveStreamingCard: some View {
        VStack(alignment: .leading, spacing: Theme.space2) {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.mini)
                Text(archon.activityStatus ?? "Thinking…")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                if let route = archon.activeRouteLabel {
                    StudioTag(text: route, monospaced: true)
                }
            }
            if !archon.streamingReasoning.isEmpty {
                DisclosureGroup("Reasoning") {
                    Text(archon.streamingReasoning)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.top, 4)
                }
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Theme.textMuted)
            }
            if !archon.streamingText.isEmpty {
                MarkdownView(text: archon.streamingText)
            }
        }
        .studioCard(padding: Theme.space4, border: accent.opacity(0.35))
    }

    private var archonComposer: some View {
        @Bindable var bindableArchon = app.archonStore
        return HStack(alignment: .bottom, spacing: Theme.space2) {
            TextField(
                "Ask Archon to check threads, teach a rule, or set priorities…",
                text: $bindableArchon.draft,
                axis: .vertical
            )
            .textFieldStyle(.plain)
            .font(app.studioStore.uiFont(13.5))
            .lineLimit(1...5)
            .focused($composerFocused)
            .onSubmit {
                if !NSEvent.modifierFlags.contains(.shift) {
                    archon.sendChatMessage()
                }
            }

            if archon.isRunning {
                Button {
                    archon.stopCurrentTurn()
                } label: {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 11))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            } else {
                Button {
                    archon.sendChatMessage()
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))
                .disabled(archon.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(.horizontal, Theme.space3)
        .padding(.vertical, 10)
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.composerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.composerRadius)
                .strokeBorder(composerFocused ? accent.opacity(0.55) : Theme.hairlineStrong, lineWidth: 1)
        )
    }

    // MARK: - Logs Tab

    private var logsPane: some View {
        let filtered = archon.logs.filter { logFilter == nil || $0.kind == logFilter }
        return VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    logFilterChip(label: "All (\(archon.logs.count))", kind: nil)
                    ForEach(ArchonLogKind.allCases, id: \.self) { kind in
                        let count = archon.logs.count { $0.kind == kind }
                        if count > 0 {
                            logFilterChip(label: "\(kind.displayName) (\(count))", kind: kind)
                        }
                    }
                }
                .padding(.horizontal, Theme.space4)
                .padding(.vertical, 10)
            }
            Divider().overlay(Theme.hairline)

            if filtered.isEmpty {
                VStack(spacing: Theme.space2) {
                    Spacer()
                    Text("No Archon activity logged yet")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                    Text("Run a sweep or leave Archon running in Learning or Autonomous mode to see every decision recorded here.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Theme.space2) {
                        ForEach(filtered) { entry in
                            logRow(entry)
                        }
                    }
                    .padding(Theme.space4)
                    .frame(maxWidth: 920, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func logFilterChip(label: String, kind: ArchonLogKind?) -> some View {
        let active = logFilter == kind
        return Button {
            logFilter = kind
        } label: {
            Text(label)
                .font(.system(size: 11.5, weight: active ? .semibold : .regular))
                .foregroundStyle(active ? Theme.textPrimary : Theme.textSecondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(active ? Theme.cardBackground : Theme.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.tagRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.tagRadius)
                        .strokeBorder(active ? accent.opacity(0.45) : Theme.hairline, lineWidth: 0.75)
                )
        }
        .buttonStyle(.plain)
    }

    private func logRow(_ entry: ArchonLogEntry) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                logKindTag(entry.kind)
                StudioTag(
                    text: entry.mode == .autonomous ? "Autonomous" : "Dry run",
                    foreground: Theme.textMuted,
                    background: Theme.raisedBackground
                )
                Button {
                    openSessionInStudio(entry.sessionID)
                } label: {
                    Text(entry.sessionTitle)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                }
                .buttonStyle(.plain)

                if !entry.projectName.isEmpty {
                    Text("· \(entry.projectName)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textMuted)
                        .lineLimit(1)
                }
                Spacer()
                Text(relativeTimestamp(entry.timestamp))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.textMuted)
            }

            Text(entry.why)
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.textSecondary)

            if let tool = entry.toolSummary, !tool.isEmpty {
                Text(tool)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(Theme.textPrimary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.codeBackground, in: RoundedRectangle(cornerRadius: Theme.tagRadius))
            }

            if let sent = entry.sentMessage, !sent.isEmpty {
                Text(sent)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textPrimary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.tagRadius))
            }
        }
        .studioCard(padding: Theme.space3)
    }

    private func logKindTag(_ kind: ArchonLogKind) -> some View {
        let color: Color = switch kind {
        case .unblocked, .approvedTool, .retried: accent
        case .deniedTool: Theme.danger
        case .needsYou, .proposed: Theme.working
        case .finished: Theme.done
        case .skipped, .learned: Theme.textSecondary
        }
        return StudioTag(text: kind.displayName, foreground: color, background: color.opacity(0.12), border: color.opacity(0.28))
    }

    // MARK: - Learnings Tab

    private var learningsPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.space4) {
                // Trust & mode overview card
                VStack(alignment: .leading, spacing: Theme.space3) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Autonomy & trust")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Theme.textPrimary)
                            Text("Teach Archon how you review, verify, and approve changes. At \(archon.config.learningGoal) reviewed turns, Learning graduates to Autonomous.")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.textSecondary)
                        }
                        Spacer()
                        Picker("Mode", selection: Binding(
                            get: { archon.config.mode },
                            set: { archon.setMode($0) }
                        )) {
                            ForEach(ArchonMode.allCases) { mode in
                                Text(mode.displayName).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 260)
                    }

                    // Progress bar
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Reviewed learning turns")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(Theme.textSecondary)
                            Spacer()
                            Text("\(archon.learned.reviewed) / \(archon.config.learningGoal) · \(archon.learned.activeLessons.count) active rules")
                                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(Theme.textPrimary)
                        }
                        GeometryReader { geo in
                            let ratio = min(1.0, Double(archon.learned.reviewed) / Double(max(1, archon.config.learningGoal)))
                            ZStack(alignment: .leading) {
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(Theme.raisedBackground)
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(accent)
                                    .frame(width: max(4, geo.size.width * ratio))
                            }
                        }
                        .frame(height: 6)
                    }

                    HStack(spacing: Theme.space3) {
                        Picker("Approval authority", selection: Binding(
                            get: { archon.config.approvalAuthority },
                            set: { next in archon.updateConfig { $0.approvalAuthority = next } }
                        )) {
                            ForEach(ArchonApprovalAuthority.allCases) { auth in
                                Text(auth.displayName).tag(auth)
                            }
                        }
                        .fixedSize(horizontal: true, vertical: false)

                        Spacer()

                        Button("Add Starter Pack") {
                            archon.applyStarterPack()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button("Scan Recent Threads") {
                            selectedTab = .chat
                            archon.scanRecentThreads()
                        }
                        .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))
                        .disabled(archon.isRunning)
                    }
                }
                .studioCard(padding: Theme.space4)

                // Add rule form
                VStack(alignment: .leading, spacing: Theme.space2) {
                    Text("Add a rule directly")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)

                    HStack(spacing: 8) {
                        Picker("Scope", selection: $newRuleScope) {
                            Text("Always").tag(ArchonLessonScope.general)
                            Text("Project").tag(ArchonLessonScope.project)
                        }
                        .labelsHidden()
                        .frame(width: 96)

                        if newRuleScope == .project {
                            TextField("Project name", text: $newRuleTarget)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 150)
                        }

                        TextField("e.g. Run swift test after code edits before summarizing", text: $newRuleText)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { submitManualRule() }

                        Button("Add rule") {
                            submitManualRule()
                        }
                        .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))
                        .disabled(newRuleText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .studioCard(padding: Theme.space4)

                // Rules list
                VStack(alignment: .leading, spacing: Theme.space2) {
                    HStack {
                        Text("Rules (\(archon.learned.lessons.count))")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.textPrimary)
                        Spacer()
                        Text("Passive mini-scan buffer: \(archon.upskill.entries.count)/\(archon.upskill.adaptiveThreshold(activeLessonCount: archon.learned.activeLessons.count)) prompts")
                            .font(.system(size: 11, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(Theme.textMuted)
                    }

                    if archon.learned.lessons.isEmpty {
                        Text("No rules saved yet. Click \"Scan Recent Threads\" or \"Add Starter Pack\" above to bootstrap Archon.")
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.textSecondary)
                            .padding(.vertical, 12)
                    } else {
                        ForEach(archon.learned.lessons) { lesson in
                            lessonRow(lesson)
                        }
                    }
                }
            }
            .padding(Theme.space5)
            .frame(maxWidth: 920, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    private func lessonRow(_ lesson: ArchonLesson) -> some View {
        HStack(alignment: .top, spacing: Theme.space3) {
            Toggle("", isOn: Binding(
                get: { !lesson.disabled },
                set: { _ in archon.toggleLessonDisabled(lesson.id) }
            ))
            .toggleStyle(.switch)
            .controlSize(.mini)
            .labelsHidden()
            .padding(.top, 2)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    StudioTag(
                        text: lesson.scope == .general ? "Always" : (lesson.target ?? lesson.scope.displayName),
                        foreground: lesson.disabled ? Theme.textMuted : Theme.textSecondary
                    )
                    StudioTag(
                        text: lessonSourceLabel(lesson.source),
                        foreground: Theme.textMuted,
                        background: Theme.raisedBackground
                    )
                }
                Text(lesson.words)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(lesson.disabled ? Theme.textMuted : Theme.textPrimary)
                if !lesson.meaning.isEmpty && lesson.meaning != lesson.words {
                    Text(lesson.meaning)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textSecondary)
                }
            }

            Spacer(minLength: 8)

            Button {
                archon.deleteLesson(lesson.id)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.textMuted)
            }
            .buttonStyle(.borderless)
            .help("Delete rule")
        }
        .studioCard(padding: Theme.space3, background: lesson.disabled ? Theme.raisedBackground.opacity(0.45) : Theme.cardBackground)
    }

    private func submitManualRule() {
        let trimmed = newRuleText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let target = newRuleScope == .project ? newRuleTarget.trimmingCharacters(in: .whitespacesAndNewlines) : nil
        archon.addManualLesson(scope: newRuleScope, target: target?.isEmpty == true ? nil : target, words: trimmed)
        newRuleText = ""
    }

    private func lessonSourceLabel(_ source: ArchonLessonSource) -> String {
        switch source {
        case .taught: "Taught"
        case .scan: "History scan"
        case .autoMiniScan: "Auto-learned"
        case .starterPack: "Starter pack"
        }
    }

    // MARK: - Live Concurrent Sessions Tab

    private var sessionsPane: some View {
        let sorted = archon.watchedSessions.sorted { lhs, rhs in
            if lhs.status.priorityRank != rhs.status.priorityRank {
                return lhs.status.priorityRank < rhs.status.priorityRank
            }
            if lhs.pinned != rhs.pinned { return lhs.pinned }
            return lhs.updatedAt > rhs.updatedAt
        }

        return ScrollView {
            VStack(alignment: .leading, spacing: Theme.space4) {
                HStack(spacing: Theme.space3) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Concurrent coding sessions")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.textPrimary)
                        Text("All local and cloud coding threads run in parallel. Archon monitors stopped threads and pending workspace approvals.")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                    Button {
                        Task {
                            await app.studioStore.createNewSession(engineStore: app.engineStore)
                            app.pendingSelection = .codeStudio
                        }
                    } label: {
                        Label("New parallel thread", systemImage: "plus")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        archon.refreshWatchedSessions()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Refresh session status")
                }

                if sorted.isEmpty {
                    VStack(spacing: Theme.space2) {
                        Text("No coding sessions yet")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Theme.textPrimary)
                        Text("Open a project in Code Studio and start one or more coding threads. Archon will track them here automatically.")
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
                    .studioCard()
                } else {
                    LazyVStack(alignment: .leading, spacing: Theme.space2) {
                        ForEach(sorted) { snap in
                            sessionRow(snap)
                        }
                    }
                }
            }
            .padding(Theme.space5)
            .frame(maxWidth: 920, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    private func sessionRow(_ snap: WatchedSessionSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                StatusDot(color: sessionStatusColor(snap.status), size: 7)

                Text(snap.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)

                StudioTag(text: snap.status.displayName, foreground: sessionStatusColor(snap.status), background: sessionStatusColor(snap.status).opacity(0.12))

                if snap.source == .maiaCloud {
                    StudioTag(text: "Cloud", monospaced: true)
                }
                if snap.lastSenderIsArchon {
                    StudioTag(text: "Archon acted", foreground: accent, background: accent.opacity(0.12), border: accent.opacity(0.28))
                }

                Spacer(minLength: 4)

                Button {
                    app.studioStore.togglePinSession(snap.id)
                    archon.refreshWatchedSessions()
                } label: {
                    Image(systemName: snap.pinned ? "pin.fill" : "pin")
                        .font(.system(size: 11))
                        .foregroundStyle(snap.pinned ? accent : Theme.textMuted)
                }
                .buttonStyle(.borderless)
                .help(snap.pinned ? "Unpin thread" : "Pin thread for Archon focus")

                Button("Delegate") {
                    selectedTab = .chat
                    archon.delegateSession(snap.id)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(archon.isRunning || snap.status == .running)

                Button("Open") {
                    openSessionInStudio(snap.id)
                }
                .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))
            }

            HStack(spacing: 10) {
                if !snap.projectName.isEmpty {
                    Label(snap.projectName, systemImage: "folder")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textSecondary)
                }
                if let model = snap.modelLabel, !model.isEmpty {
                    Text(model)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Theme.textMuted)
                }
                Text("\(snap.recentMessages.count) turns · \(relativeTimestamp(snap.updatedAt))")
                    .font(.system(size: 11, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textMuted)
            }

            if let pending = snap.pendingApproval {
                let guardVerdict = ArchonSafetyGuard.evaluate(
                    approval: pending,
                    authority: archon.config.approvalAuthority,
                    workspacePath: snap.workspacePath
                )
                HStack(spacing: 8) {
                    Image(systemName: !guardVerdict.isBlocked ? "checkmark.shield" : "exclamationmark.shield")
                        .font(.system(size: 12))
                        .foregroundStyle(!guardVerdict.isBlocked ? Theme.done : Theme.working)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Pending approval: \(pending.toolName)")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(Theme.textPrimary)
                        Text(pending.summary)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 4)
                    StudioTag(
                        text: !guardVerdict.isBlocked ? "Safe for Archon" : "Needs human",
                        foreground: !guardVerdict.isBlocked ? Theme.done : Theme.working,
                        background: (!guardVerdict.isBlocked ? Theme.done : Theme.working).opacity(0.12)
                    )
                }
                .padding(8)
                .background(Theme.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.chipRadius)
                        .strokeBorder(Theme.working.opacity(0.35), lineWidth: 0.75)
                )
            } else if let err = snap.lastError, !err.isEmpty {
                Text("Error: \(app.redactedDiagnostic(err))")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.danger)
                    .lineLimit(2)
            } else if let excerpt = snap.lastAssistantText, !excerpt.isEmpty {
                Text(excerpt)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(2)
            }
        }
        .studioCard(padding: Theme.space3)
    }

    private func sessionStatusColor(_ status: WatchedSessionStatus) -> Color {
        switch status {
        case .waitingApproval: Theme.working
        case .running: Theme.done
        case .failed: Theme.danger
        case .paused: Theme.working
        case .completed: Theme.done
        case .idle: Theme.textMuted
        }
    }

    // MARK: - Helpers

    private func jumpToSessionButton(sessionID: String) -> some View {
        let title = archon.watchedSessions.first(where: { $0.id == sessionID })?.title ?? "Open coding thread"
        return Button {
            openSessionInStudio(sessionID)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "arrow.up.right.square")
                    .font(.system(size: 11))
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(accent)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(accent.opacity(0.10), in: RoundedRectangle(cornerRadius: Theme.tagRadius))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.tagRadius)
                    .strokeBorder(accent.opacity(0.24), lineWidth: 0.75)
            )
        }
        .buttonStyle(.plain)
    }

    private func openSessionInStudio(_ sessionID: String) {
        if app.studioStore.openSessionByID(sessionID) {
            app.pendingSelection = .codeStudio
        } else {
            archon.notice = "That session is no longer in local Code Studio history."
        }
    }

    private func formatInterval(_ minutes: Int) -> String {
        if minutes >= 60 && minutes % 60 == 0 {
            let h = minutes / 60
            return h == 1 ? "1h" : "\(h)h"
        }
        return "\(minutes)m"
    }

    private func relativeTimestamp(_ date: Date) -> String {
        let delta = max(0, Int(Date().timeIntervalSince(date)))
        if delta < 45 { return "just now" }
        if delta < 3600 { return "\(delta / 60)m ago" }
        if delta < 86_400 { return "\(delta / 3600)h ago" }
        return "\(delta / 86_400)d ago"
    }
}

private extension WatchedSessionStatus {
    var priorityRank: Int {
        switch self {
        case .waitingApproval: 0
        case .running: 1
        case .failed: 2
        case .paused: 3
        case .idle: 4
        case .completed: 5
        }
    }

    var displayName: String {
        switch self {
        case .waitingApproval: "Waiting approval"
        case .running: "Running"
        case .failed: "Failed"
        case .paused: "Paused"
        case .idle: "Idle"
        case .completed: "Completed"
        }
    }
}

// MARK: - Inline Interactive Proposal Card (Learning Mode Dry-Run)

private struct ArchonProposalCardView: View {
    let proposal: ArchonProposal
    let accent: Color
    let onOpenSession: () -> Void
    let onApprove: () -> Void
    let onCorrect: (String, ArchonLessonScope, Bool) -> Void
    let onSkip: () -> Void

    @ViewState private var showingCorrection = false
    @ViewState private var correctionDraft = ""
    @ViewState private var correctionScope: ArchonLessonScope = .general
    @ViewState private var alsoExecute = true

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space2) {
            HStack(spacing: 8) {
                StudioTag(
                    text: actionLabel,
                    foreground: accent,
                    background: accent.opacity(0.12),
                    border: accent.opacity(0.28)
                )
                Button(proposal.sessionTitle) {
                    onOpenSession()
                }
                .buttonStyle(.plain)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)

                if !proposal.projectName.isEmpty {
                    Text("· \(proposal.projectName)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textMuted)
                }
                Spacer()
                statusBadge
            }

            Text(proposal.reasoning)
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)

            if let tool = proposal.toolSummary, !tool.isEmpty {
                Text(tool)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(Theme.textPrimary)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.codeBackground, in: RoundedRectangle(cornerRadius: Theme.tagRadius))
            }

            if let msg = proposal.proposedMessage, !msg.isEmpty {
                Text(msg)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.textPrimary)
                    .textSelection(.enabled)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.tagRadius))
            }

            if proposal.status == .pending {
                if showingCorrection {
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("Teach Archon what to do instead…", text: $correctionDraft, axis: .vertical)
                            .textFieldStyle(.roundedBorder)
                            .lineLimit(1...4)
                        HStack(spacing: 8) {
                            Picker("Scope", selection: $correctionScope) {
                                Text("Always").tag(ArchonLessonScope.general)
                                Text("This project").tag(ArchonLessonScope.project)
                                Text("This thread").tag(ArchonLessonScope.session)
                            }
                            .labelsHidden()
                            .frame(width: 120)

                            if proposal.actionKind == .sendMessage {
                                Toggle("Also send now", isOn: $alsoExecute)
                                    .toggleStyle(.checkbox)
                                    .font(.system(size: 11.5))
                            }
                            Spacer()
                            Button("Cancel") { showingCorrection = false }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            Button("Save rule") {
                                onCorrect(correctionDraft, correctionScope, alsoExecute)
                                showingCorrection = false
                            }
                            .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))
                            .disabled(correctionDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                    .padding(.top, 2)
                } else {
                    HStack(spacing: 8) {
                        Button("Approve & execute") {
                            onApprove()
                        }
                        .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))

                        Button("Correct & teach") {
                            correctionDraft = proposal.proposedMessage ?? ""
                            showingCorrection = true
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button("Skip") {
                            onSkip()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        Spacer()
                    }
                    .padding(.top, 2)
                }
            } else if let correction = proposal.userCorrection, !correction.isEmpty {
                Text("Rule saved: \(correction)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.done)
            }
        }
        .padding(Theme.space3)
        .background(Theme.windowBackground.opacity(0.65), in: RoundedRectangle(cornerRadius: Theme.controlRadius))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.controlRadius)
                .strokeBorder(proposal.status == .pending ? accent.opacity(0.32) : Theme.hairline, lineWidth: 1)
        )
    }

    private var actionLabel: String {
        switch proposal.actionKind {
        case .sendMessage: "Proposed message"
        case .approveTool: "Proposed approval"
        case .denyTool: "Proposed denial"
        case .retry: "Proposed retry"
        case .leaveForUser: "Needs your decision"
        }
    }

    private var statusBadge: some View {
        let (text, color): (String, Color) = switch proposal.status {
        case .pending: ("Dry run", Theme.working)
        case .approved: ("Executed", Theme.done)
        case .corrected: ("Corrected & learned", accent)
        case .skipped: ("Skipped", Theme.textMuted)
        }
        return StudioTag(text: text, foreground: color, background: color.opacity(0.12))
    }
}

// MARK: - Inline History Scan Card

private struct ArchonScanCardView: View {
    let card: ArchonScanCard
    let accent: Color
    let onSave: ([String]) -> Void

    @ViewState private var selectedIDs: Set<String> = []
    @ViewState private var initialized = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space2) {
            HStack {
                Text(card.scannedSessions > 0 ? "Proposed rules from \(card.scannedSessions) recent threads" : "Starter workflow rules")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                if card.isSaved {
                    StudioTag(text: "Saved \(card.keptItemIDs.count) rules", foreground: Theme.done, background: Theme.done.opacity(0.12))
                }
            }

            ForEach(card.items) { item in
                let isSelected = card.isSaved ? card.keptItemIDs.contains(item.id) : selectedIDs.contains(item.id)
                HStack(alignment: .top, spacing: 8) {
                    if !card.isSaved {
                        Toggle("", isOn: Binding(
                            get: { selectedIDs.contains(item.id) },
                            set: { checked in
                                if checked { selectedIDs.insert(item.id) } else { selectedIDs.remove(item.id) }
                            }
                        ))
                        .toggleStyle(.checkbox)
                        .labelsHidden()
                        .padding(.top, 2)
                    } else {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "minus.circle")
                            .font(.system(size: 12))
                            .foregroundStyle(isSelected ? Theme.done : Theme.textMuted)
                            .padding(.top, 2)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(item.lesson)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Theme.textPrimary)
                            StudioTag(
                                text: item.scope == .general ? "Always" : (item.target ?? item.scope.displayName),
                                foreground: Theme.textMuted
                            )
                        }
                        if !item.observation.isEmpty {
                            Text(item.observation)
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                }
                .padding(.vertical, 3)
            }

            if !card.isSaved {
                HStack {
                    Button("Save selected (\(selectedIDs.count))") {
                        onSave(card.items.map(\.id).filter { selectedIDs.contains($0) })
                    }
                    .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))
                    .disabled(selectedIDs.isEmpty)
                    Spacer()
                }
                .padding(.top, 4)
            }
        }
        .padding(Theme.space3)
        .background(Theme.windowBackground.opacity(0.65), in: RoundedRectangle(cornerRadius: Theme.controlRadius))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.controlRadius)
                .strokeBorder(card.isSaved ? Theme.hairline : accent.opacity(0.32), lineWidth: 1)
        )
        .onAppear {
            guard !initialized else { return }
            initialized = true
            selectedIDs = Set(card.items.map(\.id))
        }
    }
}

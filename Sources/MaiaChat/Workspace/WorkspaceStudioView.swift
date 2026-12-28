import AppKit
import MaiaCore
import SwiftUI

/// Daily-Driver 2-Pane + Right Utility Dock Coding Studio:
/// Wide Multi-Provider Coding Agent Loop (Local, Subscriptions, Cloud + Dual-Role Orchestrator/Coder) ·
/// Collapsible, resizable Right Utility Dock (Files, Diff, Preview, Terminal, Runs, Cloud, Logs).
struct WorkspaceStudioView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var colorScheme

    enum ExplorerMode: String, CaseIterable, Identifiable {
        case files = "Files"
        case changes = "Changes"

        var id: String { rawValue }
    }

    enum CloudExplorerMode: String, CaseIterable, Identifiable {
        case files = "Files"
        case runs = "Runs"

        var id: String { rawValue }
    }

    @ViewState private var explorerMode: ExplorerMode = .files
    @ViewState private var cloudExplorerMode: CloudExplorerMode = .files
    @ViewState private var showLoopSettings = false
    @ViewState private var showModelPopover = false
    @ViewState private var showCLILauncher = false
    @ViewState private var showCreateWorktree = false
    @ViewState private var showNewProject = false
    @ViewState private var showHuggingFaceDownloader = false
    @ViewState private var showFallbackPickerFromBanner = false
    @ViewState private var showAppearancePopover = false
    @ViewState private var showTopMemoryPopover = false
    @ViewState private var showComposerMemoryPopover = false
    @ViewState private var selectedComputerID: String?
    @ViewState private var dismissedArchonOfferSessionIDs: Set<String> = []
    @ViewState private var dragStartInspectorWidth: Double?
    @ViewState private var hoveringResizeDivider = false
    @ViewState private var liveReasoningExpanded = false
    @ViewState private var isSelectingMessages = false
    @ViewState private var selectedMessageIDs: Set<String> = []
    @ViewState private var lastSelectedMessageID: String?
    @ViewState private var copiedMessageID: String?
    @FocusState private var composerFocused: Bool
    @FocusState private var terminalInputFocused: Bool

    private var store: WorkspaceStudioStore { app.studioStore }
    private var engineStore: LocalEngineStore { app.engineStore }
    private var palette: StudioThemePalette { store.activePalette }

    var body: some View {
        @Bindable var studio = app.studioStore
        GeometryReader { space in
            // Keep the sidebar and composer reachable at larger type sizes on small displays.
            VStack(spacing: 0) {
                ScrollView(.horizontal) {
                    topControlBar.frame(minWidth: space.size.width, alignment: .leading)
                }
                .background(palette.cardBackground)
                Divider().overlay(palette.hairline)
                ScrollView(.horizontal) {
                    agentControlStrip.frame(minWidth: space.size.width, alignment: .leading)
                }
                .background(palette.sidebarBackground)
                Divider().overlay(palette.hairline)
                HStack(spacing: 0) {
                    centerChatPane
                        .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()

                    if store.rightInspectorVisible {
                        let maxDockWidth = max(220.0, Double(space.size.width) - 360.0)
                        let clampedWidth = min(max(220.0, store.rightInspectorWidth), maxDockWidth)
                        inspectorResizeDivider(effectiveWidth: clampedWidth, maxWidth: maxDockWidth)
                            .zIndex(20)
                        rightInspectorPane
                            .frame(width: CGFloat(clampedWidth))
                            .frame(maxHeight: .infinity)
                            .clipped()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            }
        }
        .background(palette.windowBackground)
        .navigationTitle("Code Studio")
        .overlay(alignment: .bottom) {
            if !app.broadcastCleanMode {
                NoticeBar(text: $studio.notice)
                    .padding(.bottom, 88)
            }
        }
        .sheet(isPresented: $showCreateWorktree) {
            CreateWorktreeSheet()
                .environment(app)
        }
        .sheet(isPresented: $showNewProject) {
            NewProjectSheet(
                initialTarget: store.executionTarget,
                onCreatedLocal: { projectURL in
                    app.pendingSelection = .project(projectURL.path)
                },
                onCreatedCloud: { project in
                    app.pendingSelection = .cloudProject(project.id)
                }
            )
            .environment(app)
        }
        .sheet(isPresented: $showHuggingFaceDownloader) {
            HuggingFaceDownloaderSheet()
                .environment(app)
        }
        .task {
            liveReasoningExpanded = store.showReasoning
            await store.bootstrap(engineStore: engineStore)
            store.configureScheduler(app: app)
            store.syncActiveContextLimit(from: engineStore)
            await store.refreshOMLXPoolStatus(engineStore: engineStore)
            if app.signedIn {
                await store.refreshCloudTasks(api: app.api)
            }
            if let engineID = store.selectedLogEngineID ?? store.selectedEngineID {
                engineStore.subscribeToLogs(for: engineID)
                await engineStore.refreshLogs(for: engineID)
            }
        }
        .onChange(of: engineStore.liveCount) { _, _ in
            store.syncDefaultEngineSelection(from: engineStore)
            Task { await store.refreshOMLXPoolStatus(engineStore: engineStore) }
        }
        .onChange(of: engineStore.engines) { _, _ in
            store.syncActiveContextLimit(from: engineStore)
        }
        .onChange(of: store.primaryRoute) { _, _ in
            store.syncActiveContextLimit(from: engineStore)
        }
        .onChange(of: store.diffStaged) { _, _ in
            Task { await store.refreshDiff() }
        }
        .onChange(of: store.showReasoning) { _, show in
            liveReasoningExpanded = show
        }
        .onChange(of: store.activeSessionID) { _, _ in
            isSelectingMessages = false
            selectedMessageIDs = []
            lastSelectedMessageID = nil
        }
        .task(id: copiedMessageID) {
            guard copiedMessageID != nil else { return }
            try? await Task.sleep(for: .seconds(1.8))
            copiedMessageID = nil
        }
    }

    private func inspectorResizeDivider(effectiveWidth: Double, maxWidth: Double) -> some View {
        ZStack {
            Rectangle()
                .fill(hoveringResizeDivider ? palette.accent : palette.hairline)
                .frame(width: hoveringResizeDivider ? 2 : 1)
            RoundedRectangle(cornerRadius: 1.5)
                .fill(hoveringResizeDivider ? palette.accent : palette.hairlineStrong.opacity(0.6))
                .frame(width: 3, height: 28)
                .opacity(hoveringResizeDivider ? 1 : 0.45)
        }
        .frame(width: 6)
        .frame(maxHeight: .infinity)
        .contentShape(.rect)
        .gesture(
            DragGesture(coordinateSpace: .global)
                .onChanged { value in
                    if dragStartInspectorWidth == nil {
                        dragStartInspectorWidth = effectiveWidth
                    }
                    let base = dragStartInspectorWidth ?? effectiveWidth
                    let proposed = base - value.translation.width
                    store.rightInspectorWidth = min(maxWidth, max(220.0, proposed))
                }
                .onEnded { _ in
                    dragStartInspectorWidth = nil
                }
        )
        .onTapGesture(count: 2) {
            withAnimation(.easeOut(duration: 0.16)) {
                store.rightInspectorWidth = effectiveWidth < 400 ? min(maxWidth, 480) : 260
            }
        }
        .help("Drag left or right to resize dock · Double-click to toggle compact/wide")
        .onHover { hovering in
            hoveringResizeDivider = hovering
            if hovering {
                NSCursor.resizeLeftRight.push()
            } else {
                NSCursor.pop()
            }
        }
    }

    // MARK: - Top Studio Control Bar (Strip 1: Thread, Route, CLI, Live Context/Speed Pill, Dock Toggle)

    private var topControlBar: some View {
        HStack(spacing: Theme.space2) {
            // Session Switcher
            Menu {
                Button {
                    Task {
                        if store.executionTarget == .maiaCloud, let project = store.activeCloudProject {
                            await store.createNewCloudSession(
                                for: project,
                                api: app.signedIn ? app.api : nil,
                                catalog: app.catalog
                            )
                        } else {
                            await store.createNewSession(engineStore: engineStore)
                        }
                    }
                } label: {
                    Label(
                        store.executionTarget == .maiaCloud ? "New cloud run" : "New coding thread",
                        systemImage: "square.and.pencil"
                    )
                }
                if !store.sessions.isEmpty {
                    Divider()
                    ForEach(store.sessions.prefix(15)) { session in
                        let status = store.sessionStatus(for: session.id)
                        Button {
                            store.selectSession(session)
                        } label: {
                            HStack {
                                if session.id == store.activeSessionID {
                                    Image(systemName: "checkmark")
                                }
                                Text(sessionMenuTitle(session: session, status: status))
                            }
                        }
                    }
                }
                if let active = store.activeSession {
                    Divider()
                    Button(active.pinned ? "Unpin thread" : "Pin thread for Archon") {
                        store.togglePinSession(active.id)
                        app.archonStore.refreshWatchedSessions()
                    }
                    if store.sessions.count > 1 {
                        Button("Delete current thread", role: .destructive) {
                            Task { await store.deleteSession(active) }
                        }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    if store.activeSession?.pinned == true {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 9.5))
                            .foregroundStyle(app.archonStore.accentColor)
                    } else {
                        Image(systemName: "text.bubble")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.textMuted)
                    }
                    Text(store.activeSession?.title ?? "New thread")
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                        .frame(maxWidth: 164, alignment: .leading)
                }
            }
            .menuStyle(.borderedButton)
            .controlSize(.small)

            if store.concurrentActiveCount > 1 || !store.waitingApprovalSessionIDs.isEmpty {
                Button {
                    app.pendingSelection = .archon
                } label: {
                    HStack(spacing: 4) {
                        StatusDot(
                            color: store.waitingApprovalSessionIDs.isEmpty ? Theme.done : Theme.working,
                            size: 6
                        )
                        Text(concurrentSessionsBadgeLabel)
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Theme.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.tagRadius))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.tagRadius)
                            .strokeBorder(Theme.hairline, lineWidth: 0.75)
                    )
                }
                .buttonStyle(.plain)
                .help("Open Archon to monitor all concurrent coding threads")
            }

            // Unified All-Provider, Subscription & Local Engine Route Picker
            Button {
                showModelPopover.toggle()
            } label: {
                HStack(spacing: 6) {
                    StatusDot(color: routeStatusColor, size: 6)
                    Image(systemName: activeRouteIconName)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                    Text(activeRouteLabel)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: 220, alignment: .leading)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9))
                        .foregroundStyle(Theme.textMuted)
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Choose Local Engine, Subscription (Claude Code / Codex / Cloud), or Cloud Provider model")
            .popover(isPresented: $showModelPopover, arrowEdge: .bottom) {
                StudioRoutePickerPopover(
                    title: store.executionMode == .swarm
                        ? "Choose Default Worker model"
                        : (store.executionMode == .orchestratorAndWorker ? "Choose Coder model" : "Choose coding model"),
                    selection: store.primaryRoute,
                    onSelect: { store.selectRoute($0) },
                    onOpenHuggingFaceDownloader: { showHuggingFaceDownloader = true },
                    dismiss: { showModelPopover = false }
                )
                .environment(app)
            }

            // Launch External CLI Popover
            if !engineStore.liveEngines.isEmpty {
                Button {
                    showCLILauncher.toggle()
                } label: {
                    Label("CLI", systemImage: "terminal")
                        .font(.system(size: 12))
                        .lineLimit(1)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
                .help("Configure and launch Claude Code, Codex, OpenCode, Antigravity or Hermes in Terminal")
                .popover(isPresented: $showCLILauncher, arrowEdge: .bottom) {
                    CLILauncherPopover(
                        initialEngineID: activeLiveEngine?.id ?? engineStore.liveEngines.first?.id,
                        workspaceURL: store.workspaceURL ?? WorkspaceManager.defaultProjectsParentURL,
                        dismiss: { showCLILauncher = false }
                    )
                    .environment(app)
                }
            }

            Spacer(minLength: 4)

            if shouldShowLiveContextPill {
                liveContextTelemetryPill
                    .fixedSize(horizontal: true, vertical: false)
                    .layoutPriority(1)
            }

            if store.executionTarget == .thisMac {
                Button {
                    Task { await store.compactSession(app: app) }
                } label: {
                    HStack(spacing: 4) {
                        if store.isCompacting {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "rectangle.compress.vertical")
                                .font(.system(size: 11))
                        }
                        Text("Compact")
                            .font(.system(size: 11.5, weight: .medium))
                            .lineLimit(1)
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(store.isRunning || store.isCompacting || store.messages.count < 2)
                .help("Compact earlier session turns into a structured rolling checkpoint (or type /compact in the composer)")
            }

            Button {
                showTopMemoryPopover.toggle()
            } label: {
                TelemetryHUDView(
                    telemetry: shouldShowLiveContextPill ? nil : store.liveTelemetry,
                    memory: engineStore.memory,
                    isStreaming: store.isRunning,
                    compact: shouldShowLiveContextPill,
                    broadcastMode: app.broadcastCleanMode
                )
            }
            .buttonStyle(.plain)
            .fixedSize(horizontal: true, vertical: false)
            .layoutPriority(1)
            .help("Click to inspect memory usage, view loaded models across local engines, and load or eject models")
            .popover(isPresented: $showTopMemoryPopover, arrowEdge: .bottom) {
                LoadedModelsPopover(dismiss: { showTopMemoryPopover = false })
                    .environment(app)
            }

            Menu {
                Button {
                    exportStudioChat(includeReasoning: store.showReasoning)
                } label: {
                    Label("Export Chat (.md)…", systemImage: "square.and.arrow.down")
                }

                if hasReasoningInConversation && !store.showReasoning {
                    Button {
                        exportStudioChat(includeReasoning: true)
                    } label: {
                        Label("Export Chat with Reasoning (.md)…", systemImage: "brain")
                    }
                }

                Button {
                    copyStudioChat(includeReasoning: store.showReasoning)
                } label: {
                    Label("Copy Entire Chat (Markdown)", systemImage: "doc.on.doc")
                }

                Divider()

                Button {
                    toggleMessageSelectionMode()
                } label: {
                    Label(
                        isSelectingMessages ? "Exit Message Selection" : "Select Messages…",
                        systemImage: "checklist"
                    )
                }

                if assistantExportableCount > 0 {
                    let count = min(5, assistantExportableCount)
                    Button {
                        copyLastAssistantMessages(count: count)
                    } label: {
                        Label("Copy Last \(count) Agent \(count == 1 ? "Message" : "Messages")", systemImage: "doc.on.doc")
                    }

                    Button {
                        saveLastAssistantMessages(count: count)
                    } label: {
                        Label("Save Last \(count) Agent \(count == 1 ? "Message" : "Messages") (.md)…", systemImage: "square.and.arrow.down")
                    }
                }
            } label: {
                Image(systemName: isSelectingMessages ? "checklist.checked" : "square.and.arrow.up")
                    .font(.system(size: 11.5))
                    .foregroundStyle(isSelectingMessages ? palette.accentInk : palette.textPrimary)
            }
            .menuStyle(.borderedButton)
            .controlSize(.small)
            .fixedSize(horizontal: true, vertical: false)
            .disabled(exportableMessages.isEmpty)
            .help("Export chat as Markdown, copy full transcript, or select multiple messages")

            Button {
                showAppearancePopover.toggle()
            } label: {
                Text("Aa")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(store.uiFontScale != 1.0 || store.themePreset != .system ? palette.accentInk : palette.textPrimary)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .fixedSize(horizontal: true, vertical: false)
            .help("Recording Mode (⌘⇧R), font scaling (⌘+ / ⌘- / ⌘0), and themes")
            .popover(isPresented: $showAppearancePopover, arrowEdge: .bottom) {
                StudioQuickAppearancePopover(dismiss: { showAppearancePopover = false })
                    .environment(app)
            }

            Button {
                withAnimation(.easeOut(duration: 0.16)) { store.rightInspectorVisible.toggle() }
            } label: {
                Image(systemName: "sidebar.right")
                    .foregroundStyle(store.rightInspectorVisible ? palette.textPrimary : palette.textMuted)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Toggle utility dock (Files, Diff, Preview, Terminal, Runs, Cloud, Logs)")
        }
        .padding(.horizontal, Theme.space3)
        .padding(.vertical, 7)
        .background(palette.cardBackground)
    }

    private var shouldShowLiveContextPill: Bool {
        store.liveContextTokens > 0
            || store.activeContextLimitTokens != nil
            || store.liveCacheHitRate != nil
            || (store.liveDecodeTPS ?? 0) > 0
    }

    private var liveContextTelemetryPill: some View {
        let used = store.liveContextTokens
        let limit = store.activeContextLimitTokens
        let fraction: Double? = {
            guard let limit, limit > 0, used > 0 else { return nil }
            return Double(used) / Double(limit)
        }()
        let ctxColor: Color = {
            guard let fraction else { return Theme.textSecondary }
            if fraction >= 0.90 { return Theme.danger }
            if fraction >= 0.75 { return Theme.working }
            return Theme.textPrimary
        }()
        let pillBorder: Color = {
            guard let fraction else { return Theme.hairline }
            if fraction >= 0.90 { return Theme.danger.opacity(0.42) }
            if fraction >= 0.75 { return Theme.working.opacity(0.42) }
            return Theme.hairline
        }()
        let pillBackground: Color = {
            guard let fraction else { return Theme.raisedBackground }
            if fraction >= 0.90 { return Theme.danger.opacity(0.08) }
            if fraction >= 0.75 { return Theme.working.opacity(0.08) }
            return Theme.raisedBackground
        }()

        return HStack(spacing: 6) {
            if used > 0 || limit != nil {
                let ctxText: String = {
                    if let limit, limit > 0 {
                        return "Ctx \(formatCompactTokenCount(used))/\(formatCompactTokenCount(limit))"
                    }
                    return "Ctx \(formatCompactTokenCount(used))"
                }()
                Text(ctxText)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(ctxColor)
            }

            if let cacheRate = store.liveCacheHitRate {
                if used > 0 || limit != nil {
                    Text("·")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.textMuted)
                }
                Text("Cache \(Int((cacheRate * 100.0).rounded()))%")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textSecondary)
            }

            if let tps = store.liveDecodeTPS, tps > 0 {
                if used > 0 || limit != nil || store.liveCacheHitRate != nil {
                    Text("·")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.textMuted)
                }
                Text(String(format: "%.0f tok/s", tps))
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(store.isRunning ? Theme.done : Theme.textPrimary)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(pillBackground, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.chipRadius)
                .strokeBorder(pillBorder, lineWidth: 0.75)
        )
        .help("Live session context occupancy, KV prefix cache hit rate, and decode speed (auto-compacts at 80% context)")
    }

    private func formatCompactTokenCount(_ count: Int) -> String {
        if count >= 1_000_000 {
            let m = Double(count) / 1_000_000.0
            return m == floor(m) ? String(format: "%.0fM", m) : String(format: "%.1fM", m)
        }
        if count >= 1_000 {
            let k = Double(count) / 1_000.0
            return k >= 10 ? String(format: "%.0fK", k) : String(format: "%.1fK", k)
        }
        return "\(count)"
    }

    // MARK: - Agent Control Strip (Strip 2: Mode Tooltips, Approval Policy, Execution Target, Handoff, Loop Settings)

    private var agentControlStrip: some View {
        HStack(spacing: Theme.space2) {
            // Mode Pill Group (Ask | Plan | Agent) with individual tooltips
            HStack(spacing: 2) {
                ForEach(CodingAgentMode.allCases) { mode in
                    let active = store.mode == mode
                    Button {
                        store.mode = mode
                    } label: {
                        Text(mode.rawValue)
                            .font(.system(size: 11.5, weight: active ? .medium : .regular))
                            .foregroundStyle(active ? Theme.textPrimary : Theme.textSecondary)
                            .lineLimit(1)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(
                                active ? Theme.accentSubtle : Color.clear,
                                in: RoundedRectangle(cornerRadius: Theme.tagRadius)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: Theme.tagRadius)
                                    .strokeBorder(active ? Theme.accent.opacity(0.45) : Color.clear, lineWidth: 0.75)
                            )
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .buttonStyle(.plain)
                    .help(modeTooltip(for: mode))
                }
            }
            .padding(2)
            .background(Theme.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
            .overlay(RoundedRectangle(cornerRadius: Theme.chipRadius).strokeBorder(Theme.hairline))
            .fixedSize(horizontal: true, vertical: false)

            // Explicit Approval Policy Pill Selector (Ask every time | Auto | Full Access)
            HStack(spacing: 2) {
                ForEach(AgentApprovalPolicy.allCases) { policy in
                    let active = store.approvalPolicy == policy
                    Button {
                        store.approvalPolicy = policy
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: approvalPolicyIcon(for: policy))
                                .font(.system(size: 10.5))
                            Text(policy.rawValue)
                                .font(.system(size: 11.5, weight: active ? .medium : .regular))
                                .lineLimit(1)
                        }
                        .foregroundStyle(active ? approvalPolicyAccent(for: policy) : Theme.textSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            active ? approvalPolicyFill(for: policy) : Color.clear,
                            in: RoundedRectangle(cornerRadius: Theme.tagRadius)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.tagRadius)
                                .strokeBorder(active ? approvalPolicyAccent(for: policy).opacity(0.4) : Color.clear, lineWidth: 0.75)
                        )
                        .fixedSize(horizontal: true, vertical: false)
                    }
                    .buttonStyle(.plain)
                    .help(approvalPolicyTooltip(for: policy))
                }
            }
            .padding(2)
            .background(Theme.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
            .overlay(RoundedRectangle(cornerRadius: Theme.chipRadius).strokeBorder(Theme.hairline))
            .fixedSize(horizontal: true, vertical: false)

            // Execution Target Switcher (This Mac | Cloud)
            HStack(spacing: 2) {
                executionTargetSegment(
                    target: .thisMac,
                    label: "This Mac",
                    icon: "laptopcomputer",
                    tooltip: "Runs locally on this Mac — stops if you shut down"
                )
                executionTargetSegment(
                    target: .maiaCloud,
                    label: "Cloud",
                    icon: "cloud.fill",
                    tooltip: "Runs on MaiaChat Cloud — keeps working even if you turn off your Mac"
                )
            }
            .padding(2)
            .background(Theme.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
            .overlay(RoundedRectangle(cornerRadius: Theme.chipRadius).strokeBorder(Theme.hairline))
            .fixedSize(horizontal: true, vertical: false)

            // 1-Click Local -> Cloud Handoff
            if store.executionTarget == .thisMac && store.workspaceURL != nil && app.signedIn {
                Button {
                    Task { await store.handoffLocalProjectToCloud(app: app) }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "cloud.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Theme.accentInk)
                        Text("Hand off → Cloud")
                            .font(.system(size: 11.5, weight: .medium))
                            .lineLimit(1)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize(horizontal: true, vertical: false)
                .help("Package this local project's branch, diff & context to continue running in MaiaChat Cloud while your Mac is off")
            }

            // Local Model Thinking Effort Quick Picker
            if store.executionTarget == .thisMac,
               (store.primaryRoute?.isLocal == true || store.primaryRoute == nil) {
                Menu {
                    ForEach(LocalThinkingEffort.allCases) { level in
                        Button {
                            store.localThinkingEffort = level
                        } label: {
                            HStack {
                                if store.localThinkingEffort == level {
                                    Image(systemName: "checkmark")
                                }
                                Text(level.displayName)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "brain")
                            .font(.system(size: 10.5))
                            .foregroundStyle(store.localThinkingEffort == .auto ? Theme.textMuted : Theme.accentInk)
                        Text("Thinking: \(store.localThinkingEffort.displayName)")
                            .font(.system(size: 11.5, weight: .medium))
                            .lineLimit(1)
                    }
                }
                .menuStyle(.borderedButton)
                .controlSize(.small)
                .fixedSize(horizontal: true, vertical: false)
                .help("Control local model reasoning budget (Off skips <think> chains for fast edits)")
            }

            // Show/Hide Model Reasoning Toggle across live and completed turns
            Button {
                withAnimation(.easeOut(duration: 0.14)) {
                    store.showReasoning.toggle()
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: store.showReasoning ? "eye" : "eye.slash")
                        .font(.system(size: 10.5))
                        .foregroundStyle(store.showReasoning ? Theme.accentInk : Theme.textMuted)
                    Text("Reasoning")
                        .font(.system(size: 11.5, weight: store.showReasoning ? .medium : .regular))
                        .foregroundStyle(store.showReasoning ? Theme.textPrimary : Theme.textSecondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    store.showReasoning ? Theme.accentSubtle : Theme.raisedBackground,
                    in: RoundedRectangle(cornerRadius: Theme.chipRadius)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.chipRadius)
                        .strokeBorder(store.showReasoning ? Theme.accent.opacity(0.45) : Theme.hairline, lineWidth: 0.75)
                )
                .fixedSize(horizontal: true, vertical: false)
            }
            .buttonStyle(.plain)
            .help(store.showReasoning
                ? "Reasoning is expanded across live and completed turns (click to collapse by default)"
                : "Show model reasoning across live and completed turns")

            // Agent Loop & Dual-Role Orchestrator Settings Popover
            Button {
                showLoopSettings.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 11))
                    Text(orchestrationSummaryLabel)
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                    if store.executionTarget == .maiaCloud {
                        Text("\(store.activeCloudMaxSteps)")
                            .font(.system(size: 11, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(Theme.textMuted)
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .fixedSize(horizontal: true, vertical: false)
            .help("Configure Single, Auto-Escalate, Orchestrator + Coder, or Swarm architecture, review rounds, and verification command")
            .popover(isPresented: $showLoopSettings, arrowEdge: .bottom) {
                AgentSettingsPopover(
                    onOpenHuggingFaceDownloader: { showHuggingFaceDownloader = true },
                    dismiss: { showLoopSettings = false }
                )
                .environment(app)
            }

            // Multi-Model Specialist Roster Toolbar Indicator (shows live loaded count & GB or assigned roles)
            if store.executionTarget == .thisMac {
                Button {
                    showLoopSettings.toggle()
                } label: {
                    HStack(spacing: 5) {
                        if store.rosterHasLiveModels {
                            StatusDot(color: Theme.done, size: 6)
                        } else {
                            Image(systemName: "square.grid.2x2")
                                .font(.system(size: 10.5))
                                .foregroundStyle(store.specialistAssignedCount > 0 ? Theme.accentInk : Theme.textMuted)
                        }
                        Text(store.rosterToolbarLabel)
                            .font(.system(size: 11.5, weight: .medium))
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize(horizontal: true, vertical: false)
                .help("Configure 4-role Specialist Roster (Planner, Coder, Computer Operator, Fast Utility) and warm co-resident local models")
            }

            // Local Agent Turn Limit Quick Picker ("Until done" default + optional manual caps 16/32/64/128)
            if store.executionTarget == .thisMac {
                Menu {
                    Button {
                        store.turnLimit = .untilDone
                    } label: {
                        HStack {
                            if store.turnLimit.isUntilDone {
                                Image(systemName: "checkmark")
                            }
                            Text("Until done (∞)")
                        }
                    }
                    Divider()
                    ForEach(AgentTurnLimit.fixedPresets, id: \.self) { cap in
                        Button {
                            store.turnLimit = .fixed(cap)
                        } label: {
                            HStack {
                                if store.turnLimit == .fixed(cap) {
                                    Image(systemName: "checkmark")
                                }
                                Text("\(cap) turns")
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: store.turnLimit.isUntilDone ? "infinity" : "number")
                            .font(.system(size: 10.5))
                            .foregroundStyle(store.turnLimit.isUntilDone ? Theme.accentInk : Theme.textSecondary)
                        Text(store.turnLimit.displayName)
                            .font(.system(size: 11.5, weight: .medium))
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                }
                .menuStyle(.borderedButton)
                .controlSize(.small)
                .fixedSize(horizontal: true, vertical: false)
                .help("Turn limit: Until done runs until finished (protected by doom-loop detection, mid-run compaction, and a 250-turn safety ceiling)")
            }

            if store.executionTarget == .thisMac,
               (store.executionMode == .orchestratorAndWorker || store.executionMode == .swarm),
               let orch = store.orchestratorRoute {
                HStack(spacing: 5) {
                    StudioTag(text: "Orchestrator", foreground: Theme.accentInk, background: Theme.accentSubtle)
                    Text(orch.shortLabel)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if ({
                        switch orch {
                        case .claudeCLISubscription, .standaloneOpenRouter, .geminiAPICLI: return true
                        default: return false
                        }
                    }()),
                       let effort = ClaudeEffortLevel(rawValue: store.claudeCLIEffort) {
                        StudioTag(
                            text: effort.displayName,
                            foreground: Theme.textSecondary,
                            background: Theme.raisedBackground,
                            monospaced: true
                        )
                        .fixedSize()
                    }
                }
                .frame(maxWidth: 340, alignment: .leading)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.space3)
        .padding(.vertical, 6)
        .background(palette.sidebarBackground)
    }

    private func executionTargetSegment(
        target: StudioExecutionTarget,
        label: String,
        icon: String,
        tooltip: String
    ) -> some View {
        let active = store.executionTarget == target
        return Button {
            store.setExecutionTarget(target, app: app)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10.5))
                    .foregroundStyle(active ? (target == .maiaCloud ? Theme.accentInk : Theme.textPrimary) : Theme.textSecondary)
                Text(label)
                    .font(.system(size: 11.5, weight: active ? .medium : .regular))
                    .foregroundStyle(active ? Theme.textPrimary : Theme.textSecondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                active ? (target == .maiaCloud ? Theme.accentSubtle : Theme.cardBackground) : Color.clear,
                in: RoundedRectangle(cornerRadius: Theme.tagRadius)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.tagRadius)
                    .strokeBorder(
                        active ? (target == .maiaCloud ? Theme.accent.opacity(0.45) : Theme.hairlineStrong) : Color.clear,
                        lineWidth: 0.75
                    )
            )
            .fixedSize(horizontal: true, vertical: false)
        }
        .buttonStyle(.plain)
        .help(tooltip)
    }

    private func modeTooltip(for mode: CodingAgentMode) -> String {
        switch mode {
        case .chat:
            "Direct conversation with any model — no coding tools or workspace edits"
        case .ask:
            "Read-only Q&A — inspects files without modifying code"
        case .plan:
            "Inspects repo and proposes a step-by-step plan before editing"
        case .agent:
            "Autonomously edits files, runs commands, and verifies tests"
        }
    }

    private func modeEmptyExplainer(for mode: CodingAgentMode) -> String {
        switch mode {
        case .chat:
            "Chat mode — Talk directly with any local, Colab, subscription, or cloud model"
        case .ask:
            "Ask mode — Read-only Q&A that inspects files without modifying code"
        case .plan:
            "Plan mode — Inspects the repository and proposes a step-by-step plan before editing"
        case .agent:
            "Agent mode — Autonomously edits files, runs commands, and verifies tests"
        }
    }

    private func approvalPolicyIcon(for policy: AgentApprovalPolicy) -> String {
        switch policy {
        case .askEveryTime: "hand.raised"
        case .autoWorkspace: "checkmark.shield"
        case .fullAccess: "bolt.fill"
        }
    }

    private func approvalPolicyAccent(for policy: AgentApprovalPolicy) -> Color {
        switch policy {
        case .askEveryTime: Theme.textPrimary
        case .autoWorkspace: Theme.accentInk
        case .fullAccess: Theme.working
        }
    }

    private func approvalPolicyFill(for policy: AgentApprovalPolicy) -> Color {
        switch policy {
        case .askEveryTime: Theme.cardBackground
        case .autoWorkspace: Theme.accentSubtle
        case .fullAccess: Theme.working.opacity(0.16)
        }
    }

    private func approvalPolicyTooltip(for policy: AgentApprovalPolicy) -> String {
        switch policy {
        case .askEveryTime:
            "Ask every time — prompts before every file write and shell command"
        case .autoWorkspace:
            "Auto — auto-approves safe workspace edits and tests; prompts only on destructive shell commands"
        case .fullAccess:
            "Full Access — runs hands-free inside the project folder until finished"
        }
    }

    private var orchestrationSummaryLabel: String {
        switch store.executionMode {
        case .single: "Single"
        case .escalationFallback: "Auto-Escalate"
        case .orchestratorAndWorker: "Orchestrator + Coder"
        case .swarm: "Swarm (\(store.swarmWorkerCount))"
        }
    }

    private var activeLiveEngine: EngineStatus? {
        if case .localEngine(let id, _) = store.primaryRoute {
            return engineStore.status(for: id).flatMap { $0.isLive ? $0 : nil }
        }
        guard let id = store.selectedEngineID else { return nil }
        return engineStore.status(for: id).flatMap { $0.isLive ? $0 : nil }
    }

    private var activeRouteIconName: String {
        if store.executionTarget == .maiaCloud {
            if let route = store.primaryRoute {
                switch route {
                case .maiaCloudProvider, .maiaCloudSubscription, .standaloneOpenRouter, .geminiAPICLI:
                    return route.iconName
                case .localEngine, .claudeCLISubscription, .codexCLISubscription, .googleColab:
                    return "cloud.fill"
                }
            }
            return "cloud.fill"
        }
        return store.primaryRoute?.iconName ?? "cpu"
    }

    private var routeStatusColor: Color {
        if store.executionTarget == .maiaCloud {
            guard app.signedIn else { return Theme.working }
            if let route = store.primaryRoute {
                switch route {
                case .maiaCloudSubscription, .maiaCloudProvider, .standaloneOpenRouter, .geminiAPICLI:
                    return Theme.accent
                case .localEngine, .claudeCLISubscription, .codexCLISubscription, .googleColab:
                    return app.catalog.defaultModel != nil ? Theme.accent : Theme.working
                }
            }
            return app.catalog.defaultModel != nil ? Theme.accent : Theme.textMuted
        }
        guard let route = store.primaryRoute else {
            return activeLiveEngine != nil ? Theme.done : Theme.textMuted
        }
        switch route {
        case .localEngine(let engineID, _):
            return engineStore.status(for: engineID)?.isLive == true ? Theme.done : Theme.working
        case .claudeCLISubscription:
            return LocalEngineController.resolveCLIExecutable(.claude) != nil ? Theme.done : Theme.working
        case .codexCLISubscription:
            return LocalEngineController.resolveCLIExecutable(.codex) != nil ? Theme.done : Theme.working
        case .googleColab:
            if app.colabStore.isShowingIdleWarning { return Theme.working }
            return app.colabStore.isConnected ? Theme.done : Theme.working
        case .standaloneOpenRouter:
            return app.hasStandaloneOpenRouterKey ? Theme.accent : Theme.working
        case .geminiAPICLI:
            return LocalDirectClient.resolveGeminiAPICLIExecutable() != nil ? Theme.done : Theme.working
        case .maiaCloudSubscription, .maiaCloudProvider:
            return app.signedIn ? Theme.accent : Theme.working
        }
    }

    private var activeRouteLabel: String {
        if store.executionTarget == .maiaCloud {
            if let route = store.primaryRoute {
                switch route {
                case .maiaCloudProvider, .maiaCloudSubscription, .standaloneOpenRouter, .geminiAPICLI:
                    return route.shortLabel
                case .localEngine, .claudeCLISubscription, .codexCLISubscription, .googleColab:
                    break
                }
            }
            if let def = app.catalog.defaultModel, !app.catalog.isLocalModel(def) {
                return "\(def.providerDisplayName) · \(def.displayName)"
            }
            return "Choose cloud model"
        }
        if let route = store.primaryRoute {
            return route.shortLabel
        }
        if let engine = activeLiveEngine {
            let model = store.selectedModelID ?? engineStore.defaultModelID(for: engine)
            return "\(engine.descriptor.displayName) · \(model)"
        }
        return "Choose model"
    }

    // MARK: - Left Collapsible Explorer Pane

    @ViewBuilder
    private var leftExplorerPane: some View {
        if store.executionTarget == .maiaCloud {
            cloudExplorerPane
        } else {
            localExplorerPane
        }
    }

    private var cloudExplorerPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: Theme.space2) {
                HStack(spacing: 6) {
                    Button {
                        showNewProject = true
                    } label: {
                        Label("New Project…", systemImage: "plus")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("New Cloud or Local Project…")

                    Button {
                        Task { await store.refreshCloudTasks(api: app.api, reportError: true) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!app.signedIn)
                    .help("Refresh cloud runs from \(app.api.serverLabel)")
                }

                if let project = store.activeCloudProject {
                    HStack(spacing: 6) {
                        Image(systemName: "cloud.fill")
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.accentInk)
                        Text(project.name)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    Text("cloud://\(project.workspaceSlug)")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(Theme.textMuted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let repo = project.gitRepoURL, !repo.isEmpty {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.triangle.branch")
                                .font(.system(size: 10))
                                .foregroundStyle(Theme.textMuted)
                            Text(repo.replacingOccurrences(of: "https://", with: ""))
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(Theme.textSecondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                } else {
                    HStack(spacing: 6) {
                        Image(systemName: "cloud.fill")
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.accentInk)
                        Text("MaiaChat Cloud")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Theme.textPrimary)
                    }
                    Text(app.api.serverLabel)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(Theme.textMuted)
                }

                Button {
                    store.rightInspectorVisible = true
                    store.inspectorTab = .computer
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "desktopcomputer")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.accentInk)
                        Text("Open Cloud Computer")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Theme.accentInk)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Image(systemName: "arrow.right")
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.textMuted)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(Theme.accentSubtle.opacity(0.65), in: RoundedRectangle(cornerRadius: Theme.tagRadius))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.tagRadius)
                            .strokeBorder(Theme.accent.opacity(0.28), lineWidth: 0.75)
                    )
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help("Open the persistent Linux Cloud Computer sandbox in the right inspector")
            }
            .padding(Theme.space3)

            Divider().overlay(Theme.hairline)

            Picker("", selection: $cloudExplorerMode) {
                Text(store.cloudFiles.isEmpty ? "Files" : "Files (\(store.cloudFiles.count))")
                    .tag(CloudExplorerMode.files)
                Text(store.cloudTasks.isEmpty ? "Runs" : "Runs (\(store.cloudTasks.count))")
                    .tag(CloudExplorerMode.runs)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .padding(.horizontal, Theme.space3)
            .padding(.vertical, 8)

            Divider().overlay(Theme.hairline)

            if cloudExplorerMode == .files {
                cloudFilesList
            } else {
                cloudRunsList
            }
        }
        .background(Theme.sidebarBackground)
    }

    @ViewBuilder
    private var cloudFilesList: some View {
        if store.cloudFiles.isEmpty {
            VStack(spacing: Theme.space2) {
                Spacer()
                Image(systemName: "doc.text")
                    .font(.system(size: 20))
                    .foregroundStyle(Theme.textMuted)
                Text("No cloud files yet")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                Text("Files created or modified by the cloud agent appear here for syntax-highlighted preview")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textMuted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 196)
                Spacer()
            }
            .frame(maxWidth: .infinity)
            .padding()
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(store.cloudFiles) { file in
                        let displayPath = file.path.isEmpty ? file.name : file.path
                        let isSelected = store.selectedFileRelativePath == displayPath
                        Button {
                            store.previewCloudFile(file)
                        } label: {
                            HStack(spacing: 8) {
                                Text(file.isNew == true ? "A" : "M")
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(file.isNew == true ? Theme.done : Theme.working)
                                    .frame(width: 14)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(file.name)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(isSelected ? Theme.accentInk : Theme.textPrimary)
                                        .lineLimit(1)
                                    Text(app.redactedDiagnostic(displayPath))
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(Theme.textMuted)
                                        .lineLimit(1)
                                        .truncationMode(.head)
                                }
                                Spacer(minLength: 4)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(
                                isSelected ? Theme.raisedBackground : Color.clear,
                                in: RoundedRectangle(cornerRadius: Theme.tagRadius)
                            )
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(Theme.space2)
            }
        }
    }

    @ViewBuilder
    private var cloudRunsList: some View {
        if !app.signedIn {
            VStack(spacing: Theme.space3) {
                Spacer()
                Image(systemName: "cloud")
                    .font(.system(size: 22))
                    .foregroundStyle(Theme.textMuted)
                Text("Sign in to view cloud runs")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                Text("Autonomous runs on \(app.api.serverLabel) stay active even when your Mac is off")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textMuted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 196)
                Button("Sign in to Cloud") {
                    app.presentingSignIn = true
                }
                .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))
                Spacer()
            }
            .frame(maxWidth: .infinity)
            .padding()
        } else if store.cloudTasks.isEmpty {
            VStack(spacing: Theme.space2) {
                Spacer()
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 20))
                    .foregroundStyle(Theme.textMuted)
                Text("No cloud runs yet")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                Text("Send a prompt to start an autonomous task on \(app.api.serverLabel)")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textMuted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 196)
                Spacer()
            }
            .frame(maxWidth: .infinity)
            .padding()
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(store.cloudTasks) { task in
                        let selected = store.activeCloudTaskKey == task.taskKey
                        Button {
                            store.selectCloudTask(task, api: app.api)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(alignment: .top, spacing: 6) {
                                    StatusDot(color: cloudTaskStatusColor(task), size: 6)
                                        .padding(.top, 4)
                                    Text(task.displayTitle)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(Theme.textPrimary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                    Spacer(minLength: 0)
                                }

                                HStack(spacing: 6) {
                                    Text("Step \(task.currentStep ?? 0)/\(task.maxSteps ?? 30)")
                                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                                        .monospacedDigit()
                                        .foregroundStyle(task.isActive ? Theme.done : Theme.textSecondary)
                                    if let model = task.modelId, !model.isEmpty {
                                        Text(shortCloudModelName(model))
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(Theme.textMuted)
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                    }
                                    Spacer(minLength: 2)
                                    let rel = RelativeDate.past(task.lastActivityAt ?? task.startedAt ?? task.createdAt)
                                    if !rel.isEmpty {
                                        Text(rel)
                                            .font(.system(size: 10))
                                            .foregroundStyle(Theme.textMuted)
                                            .lineLimit(1)
                                    }
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 7)
                            .background(
                                selected ? Theme.accentSubtle.opacity(0.6) : Theme.cardBackground.opacity(0.65),
                                in: RoundedRectangle(cornerRadius: Theme.tagRadius)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: Theme.tagRadius)
                                    .strokeBorder(selected ? Theme.accent.opacity(0.4) : Theme.hairline, lineWidth: 0.75)
                            )
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(Theme.space2)
            }
        }
    }

    private func cloudTaskStatusColor(_ task: CloudAutonomousTask) -> Color {
        if task.isActive { return Theme.done }
        switch task.status.lowercased() {
        case "completed", "complete": return Theme.done
        case "failed", "error": return Theme.danger
        case "paused", "timeout": return Theme.working
        default: return Theme.textMuted
        }
    }

    private func shortCloudModelName(_ modelID: String) -> String {
        if let last = modelID.split(separator: "/").last {
            return String(last)
        }
        return modelID
    }

    private var localExplorerPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: Theme.space2) {
                HStack(spacing: 6) {
                    Button {
                        showNewProject = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("New Project…")

                    Button {
                        store.pickWorkspaceFolder { url in
                            app.pendingSelection = .project(url.path)
                        }
                    } label: {
                        Label("Open Folder…", systemImage: "folder")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        Task { await store.refreshWorkspace() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Refresh file tree & git status")
                }

                if let url = store.workspaceURL {
                    Text(url.lastPathComponent)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    Text(app.redactedPath(url.path))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Theme.textMuted)
                        .lineLimit(1)
                        .truncationMode(.head)
                } else {
                    Text("No project selected")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textMuted)
                }

                // Git Branch & Worktree Bar
                if store.gitStatus.isGitRepository {
                    HStack(spacing: 6) {
                        Menu {
                            if !store.gitStatus.worktrees.isEmpty {
                                Section("Worktrees") {
                                    ForEach(store.gitStatus.worktrees) { wt in
                                        Button {
                                            Task { await store.openWorkspace(URL(fileURLWithPath: wt.path, isDirectory: true)) }
                                        } label: {
                                            HStack {
                                                if wt.path == store.workspaceURL?.path {
                                                    Image(systemName: "checkmark")
                                                }
                                                Text(wt.displayName)
                                            }
                                        }
                                    }
                                }
                            }
                            Divider()
                            Button("New worktree…") { showCreateWorktree = true }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "arrow.triangle.branch")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.accentInk)
                                Text(store.gitStatus.branch ?? "detached")
                                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                                    .lineLimit(1)
                                Spacer()
                                if store.gitStatus.dirtyCount > 0 {
                                    Text("\(store.gitStatus.dirtyCount)")
                                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                                        .monospacedDigit()
                                        .foregroundStyle(Theme.working)
                                }
                            }
                        }
                        .menuStyle(.borderedButton)
                        .controlSize(.small)

                        Button {
                            showCreateWorktree = true
                        } label: {
                            Image(systemName: "plus")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Create new git worktree")
                    }
                }
            }
            .padding(Theme.space3)

            Divider().overlay(Theme.hairline)

            Picker("", selection: $explorerMode) {
                Text("Files").tag(ExplorerMode.files)
                Text(store.gitStatus.dirtyCount > 0 ? "Changes (\(store.gitStatus.dirtyCount))" : "Changes")
                    .tag(ExplorerMode.changes)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .padding(.horizontal, Theme.space3)
            .padding(.vertical, 8)

            Divider().overlay(Theme.hairline)

            if store.workspaceURL == nil {
                VStack(spacing: Theme.space3) {
                    Spacer()
                    Image(systemName: "folder")
                        .font(.system(size: 22))
                        .foregroundStyle(Theme.textMuted)
                    Text("No project open")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                    VStack(spacing: Theme.space2) {
                        Button("New Project…") { showNewProject = true }
                            .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))
                        Button("Open Existing Folder…") {
                            store.pickWorkspaceFolder { url in
                                app.pendingSelection = .project(url.path)
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    Spacer()
                }
                .frame(maxWidth: .infinity)
                .padding()
            } else if explorerMode == .files {
                List {
                    OutlineGroup(store.fileTree, children: \.children) { node in
                        Button {
                            if !node.isDirectory {
                                Task { await store.previewFile(relativePath: node.relativePath) }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: node.isDirectory ? "folder" : "doc.text")
                                    .font(.system(size: 11))
                                    .foregroundStyle(node.isDirectory ? Theme.accentInk : Theme.textMuted)
                                    .frame(width: 14)
                                Text(node.name)
                                    .font(store.uiFont(12))
                                    .foregroundStyle(
                                        store.selectedFileRelativePath == node.relativePath
                                            ? palette.accentInk
                                            : palette.textPrimary
                                    )
                                    .lineLimit(1)
                                Spacer()
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .listStyle(.sidebar)
                .scrollContentBackground(.hidden)
                .background(palette.sidebarBackground)
            } else {
                if store.gitStatus.files.isEmpty {
                    VStack(spacing: 6) {
                        Spacer()
                        Image(systemName: "checkmark.circle")
                            .font(.system(size: 20))
                            .foregroundStyle(Theme.done)
                        Text("Working tree clean")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textSecondary)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(store.gitStatus.files) { file in
                                Button {
                                    Task {
                                        await store.focusDiff(forPath: file.path)
                                        await store.previewFile(relativePath: file.path)
                                    }
                                } label: {
                                    HStack(spacing: 8) {
                                        Text(gitStatusBadge(for: file.kind))
                                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(gitStatusColor(for: file.kind))
                                            .frame(width: 16)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(URL(fileURLWithPath: file.path).lastPathComponent)
                                                .font(store.uiFont(12, weight: .medium))
                                                .foregroundStyle(palette.textPrimary)
                                                .lineLimit(1)
                                            Text(app.redactedDiagnostic(file.path))
                                                .font(store.uiMonospacedFont(10))
                                                .foregroundStyle(palette.textMuted)
                                                .lineLimit(1)
                                                .truncationMode(.head)
                                        }
                                        Spacer()
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .background(
                                        store.diffPathFilter == file.path ? Theme.raisedBackground : Color.clear,
                                        in: RoundedRectangle(cornerRadius: Theme.tagRadius)
                                    )
                                    .contentShape(.rect)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(Theme.space2)
                    }
                }
            }
        }
        .background(palette.sidebarBackground)
    }

    private func gitStatusBadge(for kind: GitFileChangeKind) -> String {
        switch kind {
        case .modified: "M"
        case .added: "A"
        case .deleted: "D"
        case .renamed: "R"
        case .copied: "C"
        case .untracked: "?"
        case .conflicted: "!"
        }
    }

    private func gitStatusColor(for kind: GitFileChangeKind) -> Color {
        switch kind {
        case .added, .untracked: Theme.done
        case .deleted, .conflicted: Theme.danger
        case .modified, .renamed, .copied: Theme.working
        }
    }

    // MARK: - Center Chat & Agent Loop Pane

    private var centerChatPane: some View {
        VStack(spacing: 0) {
            if let filePath = store.selectedFileRelativePath {
                filePreviewDrawer(relativePath: filePath)
                Divider().overlay(Theme.hairline)
            }

            if isSelectingMessages && !exportableMessages.isEmpty {
                messageSelectionToolbar
                Divider().overlay(palette.hairline)
            }

            if store.messages.isEmpty && !store.isRunning {
                emptyStudioState
            } else {
                messageStream
            }

            VStack(spacing: Theme.space2) {
                if let approval = store.pendingApproval {
                    toolApprovalCard(approval)
                }
                if store.isCloudRunActive {
                    cloudRunningBanner
                }
                if store.executionTarget == .maiaCloud,
                   store.cloudHandoffSummary != nil,
                   (!store.messages.isEmpty || store.isRunning) {
                    cloudHandoffPill
                }
                if !store.isRunning, let paused = store.pausedRunNotice {
                    pausedRunBanner(paused)
                }
                if !store.isRunning,
                   store.pendingApproval == nil,
                   let active = store.activeSession,
                   !dismissedArchonOfferSessionIDs.contains(active.id),
                   let offer = app.archonStore.discoveryOffer(for: active) {
                    archonDelegateBanner(offer: offer, sessionID: active.id)
                }
                if let error = store.error {
                    VStack(alignment: .leading, spacing: Theme.space2) {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.danger)
                                .padding(.top, 1)
                            Text(app.redactedDiagnostic(error))
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.danger)
                                .textSelection(.enabled)
                            Spacer(minLength: 4)
                            Button { store.clearError() } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 10))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Theme.textMuted)
                        }

                        if store.isQuotaErrorBanner && !store.isRunning {
                            HStack(spacing: Theme.space2) {
                                if let fallback = store.fallbackOrchestratorRoute {
                                    Button {
                                        _ = store.switchToFallbackOrchestratorAndContinue(app: app)
                                    } label: {
                                        Label("Switch to \(fallback.shortLabel) & Continue", systemImage: "arrow.triangle.2.circlepath")
                                            .font(.system(size: 11.5, weight: .medium))
                                    }
                                    .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))

                                    Button("Change fallback…") {
                                        showFallbackPickerFromBanner = true
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                } else {
                                    Button {
                                        showFallbackPickerFromBanner = true
                                    } label: {
                                        Label("Choose Fallback Orchestrator…", systemImage: "arrow.triangle.branch")
                                            .font(.system(size: 11.5, weight: .medium))
                                    }
                                    .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))
                                }
                                Spacer(minLength: 0)
                            }
                            .popover(isPresented: $showFallbackPickerFromBanner, arrowEdge: .top) {
                                StudioRoutePickerPopover(
                                    title: "Choose Fallback Orchestrator",
                                    selection: store.fallbackOrchestratorRoute,
                                    onSelect: { selected in
                                        store.fallbackOrchestratorRoute = selected
                                    },
                                    onOpenHuggingFaceDownloader: {
                                        showFallbackPickerFromBanner = false
                                        showHuggingFaceDownloader = true
                                    },
                                    dismiss: { showFallbackPickerFromBanner = false }
                                )
                                .environment(app)
                            }
                        }
                    }
                    .padding(10)
                    .background(Theme.danger.opacity(0.09), in: RoundedRectangle(cornerRadius: Theme.controlRadius))
                    .overlay(RoundedRectangle(cornerRadius: Theme.controlRadius).strokeBorder(Theme.danger.opacity(0.28)))
                }
                studioComposer
            }
            .padding(.horizontal, Theme.space4)
            .padding(.bottom, Theme.space4)
            .padding(.top, Theme.space2)
        }
        .background(palette.windowBackground)
    }

    private func sessionMenuTitle(session: LocalSession, status: WatchedSessionStatus) -> String {
        var tags: [String] = []
        if session.pinned { tags.append("Pinned") }
        switch status {
        case .waitingApproval: tags.append("Approval")
        case .running: tags.append("Running")
        case .failed: tags.append("Failed")
        case .paused: tags.append("Paused")
        case .completed, .idle: break
        }
        if tags.isEmpty { return session.title }
        return "\(session.title) [\(tags.joined(separator: " · "))]"
    }

    private var concurrentSessionsBadgeLabel: String {
        let waiting = store.waitingApprovalSessionIDs.count
        let running = store.concurrentActiveCount
        if waiting > 0 && running > 0 {
            return "\(running) running · \(waiting) approval"
        }
        if waiting > 0 {
            return "\(waiting) waiting"
        }
        return "\(running) running"
    }

    private func archonDelegateBanner(offer: ArchonDiscoveryOffer, sessionID: String) -> some View {
        HStack(spacing: Theme.space2) {
            ArchonGlyph(
                style: app.archonStore.config.iconStyle,
                accent: app.archonStore.accentColor,
                size: 14
            )
            VStack(alignment: .leading, spacing: 1) {
                Text("Archon can handle this")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Text(offer.reason)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button("Delegate") {
                app.archonStore.delegateSession(sessionID, matchedRule: offer.matchedRuleTitle)
                app.pendingSelection = .archon
            }
            .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))
            .disabled(app.archonStore.isRunning)

            Button {
                dismissedArchonOfferSessionIDs.insert(sessionID)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.textMuted)
            }
            .buttonStyle(.plain)
            .help("Dismiss suggestion for this thread")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.controlRadius))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.controlRadius)
                .strokeBorder(app.archonStore.accentColor.opacity(0.32), lineWidth: 0.75)
        )
    }

    private func pausedRunBanner(_ paused: PausedRunNotice) -> some View {
        VStack(alignment: .leading, spacing: Theme.space2) {
            HStack(alignment: .top, spacing: 8) {
                StatusDot(color: Theme.working, size: 7)
                    .padding(.top, 4)
                VStack(alignment: .leading, spacing: 2) {
                    Text(paused.headline)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Text(paused.shortNote)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer(minLength: 4)
                Button {
                    store.clearPausedRunNotice()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.textMuted)
            }

            HStack(spacing: Theme.space2) {
                Button {
                    store.continuePausedRun(app: app)
                } label: {
                    Label("Continue", systemImage: "play.fill")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))

                if paused.reason == .fixedTurnLimitReached {
                    Button {
                        store.continuePausedRun(app: app, switchToUntilDone: true)
                    } label: {
                        Label("Until done & Continue", systemImage: "infinity")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Spacer(minLength: 0)
            }
        }
        .padding(10)
        .background(Theme.working.opacity(0.09), in: RoundedRectangle(cornerRadius: Theme.controlRadius))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.controlRadius)
                .strokeBorder(Theme.working.opacity(0.32), lineWidth: 1)
        )
    }

    private func filePreviewDrawer(relativePath: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "doc.text")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textMuted)
                Text(relativePath)
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Spacer()
                Button("Reference in prompt") {
                    let mention = "@\(relativePath) "
                    if !store.draft.contains(mention) {
                        store.draft = mention + store.draft
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                Button {
                    store.closeFilePreview()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.textMuted)
            }
            .padding(.horizontal, Theme.space3)
            .padding(.vertical, 6)
            .background(Theme.cardBackground)

            if let content = store.selectedFileContent {
                SyntaxCodeView(
                    code: content,
                    language: store.selectedFileLanguage ?? SyntaxHighlighter.inferLanguage(fromPath: relativePath),
                    showLineNumbers: true,
                    title: relativePath,
                    maxHeight: 220
                )
                .padding(Theme.space2)
            } else if let err = store.selectedFileError {
                Text(err)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.danger)
                    .padding(Theme.space3)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity)
        .background(Theme.windowBackground)
        .clipped()
    }

    private var emptyStudioState: some View {
        VStack(spacing: Theme.space4) {
            Spacer()
            if store.executionTarget == .maiaCloud {
                VStack(spacing: Theme.space2) {
                    Image(systemName: "cloud.fill")
                        .font(.system(size: 26, weight: .regular))
                        .foregroundStyle(Theme.accentInk)
                    Text(store.activeCloudProject?.name ?? "MaiaChat Cloud")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                    Text("Running on \(app.api.serverLabel) — autonomous runs keep working even when your Mac sleeps or shuts down")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 480)

                    if let project = store.activeCloudProject {
                        HStack(spacing: Theme.space2) {
                            StudioTag(
                                text: "cloud://\(project.workspaceSlug)",
                                foreground: Theme.accentInk,
                                background: Theme.accentSubtle,
                                border: Theme.accent.opacity(0.3),
                                monospaced: true
                            )
                            if let repo = project.gitRepoURL, !repo.isEmpty {
                                StudioTag(
                                    text: repo.replacingOccurrences(of: "https://", with: ""),
                                    monospaced: true
                                )
                            }
                        }
                        .padding(.top, 2)
                    }
                }

                if store.cloudHandoffSummary != nil {
                    cloudHandoffPill
                }

                if !app.signedIn {
                    HStack(spacing: Theme.space3) {
                        StatusDot(color: Theme.working, size: 6)
                        Text("Sign in to \(app.api.serverLabel) to launch persistent 24/7 runs")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textSecondary)
                        Button("Sign in to MaiaChat Cloud…") {
                            app.presentingSignIn = true
                        }
                        .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))
                    }
                    .padding(.horizontal, Theme.space3)
                    .padding(.vertical, 8)
                    .background(Theme.working.opacity(0.09), in: RoundedRectangle(cornerRadius: Theme.controlRadius))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.controlRadius)
                            .strokeBorder(Theme.working.opacity(0.32), lineWidth: 1)
                    )
                }

                HStack(spacing: Theme.space2) {
                    quickPromptChip("Audit & add tests", prompt: "Inspect the repository structure, identify untested core logic, write targeted unit tests, and verify they pass.")
                    quickPromptChip("Refactor module", prompt: "Audit the main module for complexity or edge-case bugs, refactor cleanly, and run the test suite.")
                    quickPromptChip("Overnight bug hunt", prompt: "Run the full test and lint suite, investigate any warnings or failures, fix root causes, and summarize all changes.")
                }
            } else {
                VStack(spacing: Theme.space2) {
                    Image(systemName: "chevron.left.forwardslash.chevron.right")
                        .font(.system(size: 26, weight: .regular))
                        .foregroundStyle(Theme.accentInk)
                    Text(store.workspaceURL?.lastPathComponent ?? "Code Studio")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                    Text(modeEmptyExplainer(for: store.mode))
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 480)
                }

                if store.workspaceURL == nil {
                    HStack(spacing: Theme.space2) {
                        Button {
                            showNewProject = true
                        } label: {
                            Label("New Project…", systemImage: "folder.badge.plus")
                        }
                        .buttonStyle(StudioPrimaryButtonStyle(controlSize: .regular))

                        Button {
                            store.pickWorkspaceFolder { url in
                                app.pendingSelection = .project(url.path)
                            }
                        } label: {
                            Label("Open Existing Folder…", systemImage: "folder")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                    }
                } else {
                    HStack(spacing: Theme.space2) {
                        quickPromptChip("Explain architecture", prompt: "List the files in this workspace and explain the core architecture concisely.")
                        quickPromptChip("Review git diff", prompt: "Inspect git_diff and review all current changes for bugs or edge cases.")
                        quickPromptChip("Write unit tests", prompt: "Inspect the codebase and propose targeted unit tests for the main module.")
                    }
                }
            }
            Spacer()
        }
        .padding(Theme.space6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var cloudHandoffPill: some View {
        HStack(spacing: Theme.space2) {
            Image(systemName: "arrow.up.forward.circle")
                .font(.system(size: 12))
                .foregroundStyle(Theme.accentInk)
            Text("Local handoff context attached")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.textPrimary)
            Button {
                store.clearCloudHandoff()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.textMuted)
            }
            .buttonStyle(.plain)
            .help("Remove attached local handoff context")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Theme.accentSubtle, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.chipRadius)
                .strokeBorder(Theme.accent.opacity(0.35), lineWidth: 1)
        )
    }

    private var cloudRunningBanner: some View {
        HStack(spacing: Theme.space2) {
            StatusDot(color: Theme.done, size: 6)
            Text("Running on \(app.api.serverLabel) · Step \(max(1, store.activeCloudStep))/\(store.activeCloudMaxSteps) · Safe to close or turn off your Mac")
                .font(.system(size: 11.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 4)
            if let statusText = store.cloudTaskStatusText,
               !statusText.isEmpty,
               !statusText.hasPrefix("Step "),
               !statusText.hasPrefix("Running on ") {
                Text(statusText)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Theme.done.opacity(0.10), in: RoundedRectangle(cornerRadius: Theme.chipRadius))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.chipRadius)
                .strokeBorder(Theme.done.opacity(0.32), lineWidth: 1)
        )
    }

    private func quickPromptChip(_ label: String, prompt: String) -> some View {
        Button(label) {
            store.draft = prompt
        }
        .buttonStyle(.bordered)
        .controlSize(.regular)
    }

    private var exportableMessages: [LocalChatMessage] {
        store.messages.filter(ChatTranscriptExporter.isVisibleForExport)
    }

    private var assistantExportableCount: Int {
        exportableMessages.count { $0.role == .assistant }
    }

    private var hasReasoningInConversation: Bool {
        exportableMessages.contains { !($0.reasoning ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private var selectedExportableMessages: [LocalChatMessage] {
        exportableMessages.filter { selectedMessageIDs.contains($0.id) }
    }

    private var groupedMessageEntries: [StudioMessageStreamEntry] {
        StudioMessageStreamGrouper.group(
            messages: store.messages,
            compactionHistory: store.compactionHistory,
            activeCompactionResult: store.activeCompactionResult,
            showReasoning: store.showReasoning,
            disableGrouping: isSelectingMessages
        )
    }

    private var messageSelectionToolbar: some View {
        let selectedCount = selectedExportableMessages.count
        let lastN = min(5, max(1, assistantExportableCount))
        return HStack(spacing: Theme.space2) {
            Image(systemName: "checklist")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(palette.accentInk)
            Text("\(selectedCount) selected")
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(palette.textPrimary)

            Button("Last \(lastN) Agent") {
                let ids = ChatTranscriptExporter.lastAssistantMessageIDs(in: store.messages, count: 5)
                selectedMessageIDs = Set(ids)
                lastSelectedMessageID = ids.last
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(assistantExportableCount == 0)
            .help("Select the last \(lastN) assistant messages in this conversation")

            Button("All Agent") {
                let ids = exportableMessages.filter { $0.role == .assistant }.map(\.id)
                selectedMessageIDs = Set(ids)
                lastSelectedMessageID = ids.last
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(assistantExportableCount == 0)

            Button("All") {
                let ids = exportableMessages.map(\.id)
                selectedMessageIDs = Set(ids)
                lastSelectedMessageID = ids.last
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            if !selectedMessageIDs.isEmpty {
                Button("Clear") {
                    selectedMessageIDs = []
                    lastSelectedMessageID = nil
                }
                .buttonStyle(.borderless)
                .font(.system(size: 11.5))
                .foregroundStyle(palette.textMuted)
            }

            Spacer(minLength: 4)

            Text("Shift-click for range")
                .font(.system(size: 10.5))
                .foregroundStyle(palette.textMuted)
                .lineLimit(1)

            Button {
                copySelectedMessages()
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(selectedCount == 0)
            .help("Copy selected messages as Markdown")

            Button {
                saveSelectedMessages()
            } label: {
                Label("Save…", systemImage: "square.and.arrow.down")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))
            .disabled(selectedCount == 0)
            .help("Save selected messages as Markdown (.md) or Plain Text (.txt)")

            Button("Done") {
                withAnimation(.easeOut(duration: 0.14)) {
                    isSelectingMessages = false
                    selectedMessageIDs = []
                    lastSelectedMessageID = nil
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, Theme.space4)
        .padding(.vertical, 8)
        .background(palette.accentSubtle.opacity(0.65))
    }

    private func toggleMessageSelectionMode(seedMessageID: String? = nil) {
        withAnimation(.easeOut(duration: 0.14)) {
            if let seedMessageID {
                isSelectingMessages = true
                toggleMessageSelection(id: seedMessageID)
            } else if isSelectingMessages {
                isSelectingMessages = false
                selectedMessageIDs = []
                lastSelectedMessageID = nil
            } else {
                isSelectingMessages = true
            }
        }
    }

    private func toggleMessageSelection(id: String) {
        if NSEvent.modifierFlags.contains(.shift),
           let anchorID = lastSelectedMessageID,
           let anchorIdx = exportableMessages.firstIndex(where: { $0.id == anchorID }),
           let targetIdx = exportableMessages.firstIndex(where: { $0.id == id }) {
            let low = min(anchorIdx, targetIdx)
            let high = max(anchorIdx, targetIdx)
            for idx in low...high {
                selectedMessageIDs.insert(exportableMessages[idx].id)
            }
        } else if selectedMessageIDs.contains(id) {
            selectedMessageIDs.remove(id)
        } else {
            selectedMessageIDs.insert(id)
        }
        lastSelectedMessageID = id
    }

    private func exportStudioChat(includeReasoning: Bool) {
        let title = store.activeSession?.title ?? store.activeWorkspaceName
        let md = ChatTranscriptExporter.exportLocalSessionMarkdown(
            title: title,
            messages: store.messages,
            includeReasoning: includeReasoning
        )
        if let url = ExportFileSaver.saveMarkdownOrText(
            md,
            suggestedTitle: title,
            fallbackBaseName: "maiachat-chat",
            panelTitle: "Export Chat as Markdown"
        ) {
            store.notice = "Exported \(url.lastPathComponent)"
        }
    }

    private func copyStudioChat(includeReasoning: Bool) {
        let title = store.activeSession?.title ?? store.activeWorkspaceName
        let md = ChatTranscriptExporter.exportLocalSessionMarkdown(
            title: title,
            messages: store.messages,
            includeReasoning: includeReasoning
        )
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(md, forType: .string)
        store.notice = "Copied entire chat as Markdown"
    }

    private func formattedSelectionMarkdown(_ subset: [LocalChatMessage], titleSuffix: String) -> String {
        if subset.count == 1, let only = subset.first {
            return ChatTranscriptExporter.exportMessageMarkdown(only, includeReasoning: store.showReasoning)
        }
        let baseTitle = store.activeSession?.title ?? store.activeWorkspaceName
        return ChatTranscriptExporter.exportLocalSessionMarkdown(
            title: "\(baseTitle) (\(titleSuffix))",
            messages: subset,
            includeReasoning: store.showReasoning
        )
    }

    private func copySelectedMessages() {
        let subset = selectedExportableMessages
        guard !subset.isEmpty else { return }
        let md = formattedSelectionMarkdown(subset, titleSuffix: "\(subset.count) selected")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(md, forType: .string)
        store.notice = "Copied \(subset.count) \(subset.count == 1 ? "message" : "messages") to clipboard"
    }

    private func saveSelectedMessages() {
        let subset = selectedExportableMessages
        guard !subset.isEmpty else { return }
        let baseTitle = store.activeSession?.title ?? store.activeWorkspaceName
        let md = formattedSelectionMarkdown(subset, titleSuffix: "\(subset.count) selected")
        if let url = ExportFileSaver.saveMarkdownOrText(
            md,
            suggestedTitle: "\(baseTitle)-selection",
            fallbackBaseName: "maiachat-selection",
            panelTitle: "Save Selected Messages"
        ) {
            store.notice = "Saved \(subset.count) \(subset.count == 1 ? "message" : "messages") to \(url.lastPathComponent)"
        }
    }

    private func copyLastAssistantMessages(count: Int) {
        let ids = Set(ChatTranscriptExporter.lastAssistantMessageIDs(in: store.messages, count: count))
        let subset = exportableMessages.filter { ids.contains($0.id) }
        guard !subset.isEmpty else { return }
        let md = formattedSelectionMarkdown(subset, titleSuffix: "Last \(subset.count) agent")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(md, forType: .string)
        store.notice = "Copied last \(subset.count) agent \(subset.count == 1 ? "message" : "messages")"
    }

    private func saveLastAssistantMessages(count: Int) {
        let ids = Set(ChatTranscriptExporter.lastAssistantMessageIDs(in: store.messages, count: count))
        let subset = exportableMessages.filter { ids.contains($0.id) }
        guard !subset.isEmpty else { return }
        let baseTitle = store.activeSession?.title ?? store.activeWorkspaceName
        let md = formattedSelectionMarkdown(subset, titleSuffix: "Last \(subset.count) agent")
        if let url = ExportFileSaver.saveMarkdownOrText(
            md,
            suggestedTitle: "\(baseTitle)-last-\(subset.count)-agent",
            fallbackBaseName: "maiachat-agent-messages",
            panelTitle: "Save Last \(subset.count) Agent Messages"
        ) {
            store.notice = "Saved \(url.lastPathComponent)"
        }
    }

    private func copySingleMessage(_ msg: LocalChatMessage) {
        let text = ChatTranscriptExporter.exportMessageMarkdown(msg, includeReasoning: store.showReasoning)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copiedMessageID = msg.id
        store.notice = "Copied message to clipboard"
    }

    private func saveSingleMessage(_ msg: LocalChatMessage) {
        let text = ChatTranscriptExporter.exportMessageMarkdown(msg, includeReasoning: store.showReasoning)
        let firstLine = msg.content
            .split(whereSeparator: \.isNewline)
            .first
            .map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: "#*` ")) }
        let suggested = (firstLine?.isEmpty == false ? firstLine! : nil)
            ?? store.activeSession?.title
            ?? "maiachat-message"
        if let url = ExportFileSaver.saveMarkdownOrText(
            text,
            suggestedTitle: suggested,
            fallbackBaseName: "maiachat-message",
            panelTitle: "Save Message"
        ) {
            store.notice = "Saved \(url.lastPathComponent)"
        }
    }

    private func messageActionButtons(for msg: LocalChatMessage) -> some View {
        let isCopied = copiedMessageID == msg.id
        let isMsgSelected = selectedMessageIDs.contains(msg.id)
        return HStack(spacing: 10) {
            Button {
                copySingleMessage(msg)
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 10.5))
                    if isCopied {
                        Text("Copied")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                }
                .foregroundStyle(isCopied ? palette.done : palette.textMuted)
            }
            .buttonStyle(.borderless)
            .help("Copy entire message")

            Button {
                saveSingleMessage(msg)
            } label: {
                Image(systemName: "square.and.arrow.down")
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.textMuted)
            }
            .buttonStyle(.borderless)
            .help("Save message as Markdown (.md) or Plain Text (.txt)")

            Button {
                toggleMessageSelectionMode(seedMessageID: msg.id)
            } label: {
                Image(systemName: isMsgSelected ? "checkmark.circle.fill" : "checklist")
                    .font(.system(size: 10.5))
                    .foregroundStyle(isMsgSelected ? palette.accent : palette.textMuted)
            }
            .buttonStyle(.borderless)
            .help(isSelectingMessages ? "Toggle message selection (Shift-click for range)" : "Select messages to copy or save together")
        }
    }

    private var messageStream: some View {
        @Bindable var studio = app.studioStore
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: Theme.space4) {
                ForEach(groupedMessageEntries) { entry in
                    switch entry {
                    case .single(let msg):
                        studioMessageRow(msg)
                    case .toolPhaseGroup(_, let roleLabel, let groupedMessages):
                        StudioToolPhaseGroupView(
                            roleLabel: roleLabel,
                            messages: groupedMessages,
                            renderMessage: { msg in
                                studioMessageRow(msg)
                            }
                        )
                    case .compactionCheckpoint(let result):
                        StudioCompactionCheckpointCard(result: result)
                    }
                }

                if !store.swarmWorkers.isEmpty {
                    StudioSwarmBoardView(
                        orchestratorLabel: store.orchestratorRoute?.shortLabel ?? "Orchestrator",
                        plan: store.activeSwarmPlan,
                        workers: store.swarmWorkers,
                        reviewNote: store.swarmReviewNote,
                        adaptiveActiveLimit: store.swarmAdaptiveActiveLimit,
                        adaptiveReason: store.swarmAdaptiveReason,
                        isRunning: store.isRunning,
                        selectedWorkerID: $studio.selectedSwarmWorkerID,
                        onSelectFile: { relativePath in
                            Task { await store.previewFile(relativePath: relativePath) }
                        }
                    )
                }

                if store.isRunning && store.swarmWorkers.isEmpty {
                    liveStreamingBlock
                }

                if let runMetrics = store.currentRunMetrics, runMetrics.hasMetrics {
                    RunTelemetryCardView(
                        metrics: runMetrics,
                        isRunning: store.isRunning,
                        onSelectFile: { relativePath in
                            Task { await store.previewFile(relativePath: relativePath) }
                        }
                    )
                }
            }
            .padding(Theme.space5)
            .frame(maxWidth: 860, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.bottom)
    }

    @ViewBuilder
    private func studioMessageRow(_ msg: LocalChatMessage) -> some View {
        let isSelected = selectedMessageIDs.contains(msg.id)
        if msg.role == .user {
            let isArchonTurn = msg.authorLabel?.hasPrefix("Archon") == true
            HStack(alignment: .top, spacing: 8) {
                if isSelectingMessages {
                    Button {
                        toggleMessageSelection(id: msg.id)
                    } label: {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 15))
                            .foregroundStyle(isSelected ? palette.accent : palette.textMuted)
                            .padding(.top, 10)
                    }
                    .buttonStyle(.plain)
                    .help("Toggle selection (Shift-click for range)")
                }
                Spacer(minLength: 60)
                VStack(alignment: .trailing, spacing: 4) {
                    if isArchonTurn {
                        Button {
                            app.pendingSelection = .archon
                        } label: {
                            HStack(spacing: 4) {
                                ArchonGlyph(
                                    style: app.archonStore.config.iconStyle,
                                    accent: app.archonStore.accentColor,
                                    size: 11
                                )
                                Text(msg.authorLabel ?? "Archon")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(app.archonStore.accentColor)
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(app.archonStore.accentColor.opacity(0.11), in: RoundedRectangle(cornerRadius: Theme.tagRadius))
                        }
                        .buttonStyle(.plain)
                        .help("Sent by Archon · Click to open Archon")
                    } else if msg.authorLabel == "Steered cloud agent" {
                        HStack(spacing: 4) {
                            Image(systemName: "cloud.fill")
                                .font(.system(size: 9.5))
                                .foregroundStyle(Theme.accentInk)
                            Text("Steered cloud agent")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(Theme.accentInk)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Theme.accentSubtle, in: RoundedRectangle(cornerRadius: Theme.tagRadius))
                    }
                    Text(msg.content)
                        .font(store.uiFont(14))
                        .foregroundStyle(palette.textPrimary)
                        .textSelection(.enabled)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(
                            isArchonTurn ? app.archonStore.accentColor.opacity(0.08) : palette.userBubble,
                            in: RoundedRectangle(cornerRadius: Theme.bubbleRadius)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.bubbleRadius)
                                .strokeBorder(isSelected ? palette.accent : Color.clear, lineWidth: 1.25)
                        )
                        .overlay(alignment: .leading) {
                            if isArchonTurn {
                                RoundedRectangle(cornerRadius: 1.5)
                                    .fill(app.archonStore.accentColor)
                                    .frame(width: 2.5)
                                    .padding(.vertical, 7)
                                    .padding(.leading, 1)
                            }
                        }

                    messageActionButtons(for: msg)
                        .padding(.trailing, 4)
                }
            }
        } else {
            let roleInfo = StudioMessageStreamGrouper.parseAuthorRole(for: msg)
            let toolBadges = StudioMessageStreamGrouper.summarizeToolCalls(msg.toolCalls ?? [])
            let isIntermediateToolTurn = !toolBadges.isEmpty && roleInfo.role != "Orchestrator"
            HStack(alignment: .top, spacing: 8) {
                if isSelectingMessages {
                    Button {
                        toggleMessageSelection(id: msg.id)
                    } label: {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 15))
                            .foregroundStyle(isSelected ? palette.accent : palette.textMuted)
                            .padding(.top, 12)
                    }
                    .buttonStyle(.plain)
                    .help("Toggle selection (Shift-click for range)")
                }

                VStack(alignment: .leading, spacing: Theme.space2) {
                    HStack(spacing: 6) {
                        if let roleName = roleInfo.role {
                            StudioTag(
                                text: roleName,
                                foreground: roleName == "Orchestrator" ? palette.accentInk : palette.done,
                                background: roleName == "Orchestrator" ? palette.accentSubtle : palette.done.opacity(0.14),
                                border: (roleName == "Orchestrator" ? palette.accent : palette.done).opacity(0.32)
                            )
                        } else {
                            StatusDot(color: isIntermediateToolTurn ? palette.done : palette.accent, size: 6)
                        }
                        Text(roleInfo.routeLabel)
                            .font(store.uiFont(12, weight: .medium))
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(1)
                        if isIntermediateToolTurn && toolBadges.count <= 2 {
                            Spacer(minLength: 4)
                            ForEach(toolBadges) { badge in
                                StudioTag(text: badge.label, monospaced: true)
                            }
                        }
                    }

                    if let reasoning = msg.reasoning, !reasoning.isEmpty {
                        StudioReasoningDisclosure(
                            reasoning: reasoning,
                            defaultExpanded: store.showReasoning
                        )
                    }

                    if !toolBadges.isEmpty && (!isIntermediateToolTurn || toolBadges.count > 2) {
                        WrappingTagLayout(spacing: 6) {
                            ForEach(toolBadges) { badge in
                                StudioTag(text: badge.label, monospaced: true)
                            }
                        }
                    }

                    if !msg.content.isEmpty {
                        MarkdownView(text: msg.content)
                    }

                    HStack(spacing: 8) {
                        if let telemetry = msg.telemetry, !telemetry.formattedSummary.isEmpty {
                            Text(telemetry.formattedSummary)
                                .font(.system(size: 11, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(Theme.textMuted)
                            if let engineID = telemetry.engineID {
                                Text("· \(EngineDescriptor.descriptor(for: engineID).displayName)")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.textMuted)
                            }
                        }
                        Spacer(minLength: 8)
                        messageActionButtons(for: msg)
                    }
                    .padding(.top, 2)
                }
                .studioCard(
                    padding: isIntermediateToolTurn ? Theme.space3 : Theme.space4,
                    cornerRadius: Theme.cardRadius,
                    background: isSelected ? palette.accentSubtle.opacity(0.38) : palette.cardBackground,
                    border: isSelected
                        ? palette.accent
                        : (roleInfo.role == "Orchestrator" ? palette.accent.opacity(0.35) : palette.hairline)
                )
            }
        }
    }

    private var activeStepLabel: String {
        if store.executionTarget == .maiaCloud {
            return "Step \(max(1, store.activeCloudStep))/\(store.activeCloudMaxSteps)"
        }
        if let maxIters = store.currentMaxIterations {
            return "Step \(store.currentIteration)/\(maxIters)"
        }
        return "Step \(store.currentIteration)"
    }

    private var liveStreamingBlock: some View {
        let isOrchestratorPhase = store.currentRole == "Orchestrator"
        let accentBorder = isOrchestratorPhase ? Theme.accent.opacity(0.45) : Theme.done.opacity(0.38)

        return VStack(alignment: .leading, spacing: Theme.space3) {
            HStack(spacing: Theme.space2) {
                ProgressView().controlSize(.mini)
                if let role = store.currentRole {
                    StudioTag(
                        text: role,
                        foreground: isOrchestratorPhase ? Theme.accentInk : Theme.done,
                        background: isOrchestratorPhase ? Theme.accentSubtle : Theme.done.opacity(0.14),
                        border: (isOrchestratorPhase ? Theme.accent : Theme.done).opacity(0.35)
                    )
                }
                Text(activeStepLabel)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(Theme.accentInk)
                if let route = store.currentRouteLabel {
                    Text("· \(route)")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
                if let t = store.liveTelemetry, !t.formattedSummary.isEmpty {
                    Text(t.formattedSummary)
                        .font(.system(size: 11, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(Theme.done)
                }
            }

            if let phaseSummary = store.currentPhaseSummary, !phaseSummary.isEmpty {
                Text(phaseSummary)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
            }

            if let statusNotice = store.runStatusNotice, !statusNotice.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: statusNotice.lowercased().contains("compact") ? "rectangle.compress.vertical" : "arrow.triangle.2.circlepath")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.textMuted)
                    Text(statusNotice)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textSecondary)
                }
            }

            if let escalation = store.escalationNote {
                Label(escalation, systemImage: "arrow.triangle.branch")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.working)
            }

            if !store.activeToolSteps.isEmpty {
                StudioLiveToolStepsSection(
                    steps: store.activeToolSteps,
                    roleLabel: store.currentRole == "Coder" ? "Local Coder" : (store.currentRole ?? "Agent"),
                    liveDecodeTPS: store.liveDecodeTPS
                )
            }

            if let verify = store.verificationNote {
                HStack(spacing: 6) {
                    StatusDot(color: verify.contains("failed") ? Theme.danger : Theme.done, size: 6)
                    Text(verify)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(Theme.textSecondary)
                }
            }

            if !store.streamingReasoning.isEmpty {
                StudioLiveReasoningDisclosure(
                    reasoning: store.streamingReasoning,
                    isExpanded: $liveReasoningExpanded
                )
            }

            if !store.streamingText.isEmpty {
                MarkdownView(text: store.streamingText)
            }
        }
        .studioCard(padding: Theme.space4, cornerRadius: Theme.cardRadius, border: accentBorder)
    }

    private func toolApprovalCard(_ pending: PendingToolApproval) -> some View {
        let req = pending.request
        return VStack(alignment: .leading, spacing: Theme.space3) {
            HStack(spacing: Theme.space2) {
                StatusDot(color: Theme.needsYou, size: 8)
                Text("Approval required before \(req.toolName)")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                StudioTag(text: req.isMutating ? "Mutating" : "Read-only", foreground: Theme.needsYou, background: Theme.needsYou.opacity(0.12))
            }

            Text(req.summary)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(Theme.textPrimary)
                .textSelection(.enabled)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.codeBackground, in: RoundedRectangle(cornerRadius: Theme.chipRadius))

            DisclosureGroup("Raw tool arguments") {
                Text(req.argumentsJSON)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.textSecondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 4)
            }
            .font(.system(size: 11))
            .foregroundStyle(Theme.textMuted)

            HStack(spacing: Theme.space2) {
                Button("Deny", role: .destructive) {
                    store.resolveApproval(.deny)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()

                Button("Allow in Workspace") {
                    store.resolveApproval(.allowInWorkspace)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Allow Once") {
                    store.resolveApproval(.allowOnce)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .studioCard(
            padding: Theme.space4,
            cornerRadius: Theme.cardRadius,
            background: Theme.cardBackground,
            border: Theme.needsYou.opacity(0.45)
        )
    }

    private var composerPlaceholder: String {
        if store.executionTarget == .maiaCloud {
            if store.canSteerActiveCloudTask {
                return "Steer running cloud agent…"
            }
            return "Start a 24/7 run on \(app.api.serverLabel) in \(store.activeWorkspaceName)…"
        }
        if store.mode == .chat {
            return "Message \(activeRouteLabel)…"
        }
        return "Ask \(activeRouteLabel) to inspect, plan, or edit \(store.activeWorkspaceName)…"
    }

    private var studioComposer: some View {
        @Bindable var studio = app.studioStore
        let isCloud = store.executionTarget == .maiaCloud
        let draftEmpty = store.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let isDarkSurface = store.themePreset.prefersDarkAppearance ?? (colorScheme == .dark)
        let restBorder = palette.textPrimary.opacity(isDarkSurface ? 0.28 : 0.24)
        let activeBorder = palette.accent.opacity(0.85)

        return VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topLeading) {
                TextField(
                    composerPlaceholder,
                    text: $studio.draft,
                    axis: .vertical
                )
                .textFieldStyle(.plain)
                .font(store.uiFont(14))
                .foregroundStyle(palette.textPrimary)
                .lineLimit(3...10)
                .focused($composerFocused)
                .focusEffectDisabled()
                .frame(minHeight: 56, alignment: .topLeading)
                .onKeyPress(.return, phases: .down) { press in
                    guard press.modifiers.contains(.shift),
                          let editor = NSApp.currentEvent?.window?.firstResponder else { return .ignored }
                    return editor.tryToPerform(#selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)), with: nil)
                        ? .handled : .ignored
                }
                .onSubmit {
                    if !NSEvent.modifierFlags.contains(.shift) {
                        store.send(app: app)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 10)
            .contentShape(.rect)
            .onTapGesture {
                composerFocused = true
            }

            Divider().overlay(palette.hairline)

            HStack(spacing: 6) {
                StudioTag(text: store.mode.rawValue, foreground: palette.accentInk, background: palette.accentSubtle)
                    .fixedSize(horizontal: true, vertical: false)
                StudioTag(
                    text: store.approvalPolicy.rawValue,
                    foreground: approvalPolicyAccent(for: store.approvalPolicy),
                    background: approvalPolicyFill(for: store.approvalPolicy)
                )
                .fixedSize(horizontal: true, vertical: false)

                // Clickable This Mac / MaiaChat Cloud status chip
                Button {
                    let next: StudioExecutionTarget = isCloud ? .thisMac : .maiaCloud
                    store.setExecutionTarget(next, app: app)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isCloud ? "cloud.fill" : "laptopcomputer")
                            .font(.system(size: 10))
                            .foregroundStyle(isCloud ? palette.accentInk : palette.textSecondary)
                        Text(isCloud ? "MaiaChat Cloud" : "This Mac")
                            .font(store.uiFont(11, weight: .medium))
                            .foregroundStyle(isCloud ? palette.accentInk : palette.textSecondary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(
                        isCloud ? palette.accentSubtle : palette.raisedBackground,
                        in: RoundedRectangle(cornerRadius: Theme.tagRadius)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.tagRadius)
                            .strokeBorder(isCloud ? palette.accent.opacity(0.38) : palette.hairlineStrong, lineWidth: 0.75)
                    )
                    .fixedSize(horizontal: true, vertical: false)
                }
                .buttonStyle(.plain)
                .help(isCloud
                      ? "Running in MaiaChat Cloud (keeps going when your Mac is off) — click to switch to This Mac"
                      : "Running on This Mac — click to switch to MaiaChat Cloud")

                if !isCloud {
                    let cuEnabled = store.computerUseEnabled
                    let nocaLive = app.nocaStore.clusterStatus.isComputerRunning
                    Menu {
                        Button {
                            store.setComputerUseMode(enabled: false, app: app)
                        } label: {
                            Label(cuEnabled ? "Turn Off Computer Use" : "Off (Current)", systemImage: cuEnabled ? "xmark.circle" : "checkmark")
                        }
                        Divider()
                        Button {
                            store.setComputerUseMode(enabled: true, scope: .browserOnly, app: app)
                        } label: {
                            Label(
                                "Browser Only",
                                systemImage: (cuEnabled && store.computerControlScope == .browserOnly) ? "checkmark" : "globe"
                            )
                        }
                        Button {
                            store.setComputerUseMode(enabled: true, scope: .allOpenApps, app: app)
                        } label: {
                            Label(
                                "Full Desktop (All Open Apps)",
                                systemImage: (cuEnabled && store.computerControlScope == .allOpenApps) ? "checkmark" : "macwindow.on.rectangle"
                            )
                        }
                        Divider()
                        Button {
                            app.pendingSelection = .computerUse
                        } label: {
                            Label("Computer Use Permissions & Setup…", systemImage: "gearshape")
                        }
                    } label: {
                        HStack(spacing: 4) {
                            if cuEnabled {
                                StatusDot(color: nocaLive ? Theme.done : Theme.working, size: 6)
                            } else {
                                Image(systemName: "macwindow.on.rectangle")
                                    .font(.system(size: 10))
                                    .foregroundStyle(palette.textSecondary)
                            }
                            Text(cuEnabled ? "Computer Use · \(store.computerControlScope == .allOpenApps ? "Full Desktop" : "Browser Only")" : "Computer Use")
                                .font(store.uiFont(11, weight: .medium))
                                .foregroundStyle(cuEnabled ? palette.accentInk : palette.textSecondary)
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(cuEnabled ? palette.accentInk : palette.textMuted)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(
                            cuEnabled ? palette.accentSubtle : palette.raisedBackground,
                            in: RoundedRectangle(cornerRadius: Theme.tagRadius)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.tagRadius)
                                .strokeBorder(cuEnabled ? palette.accent.opacity(0.38) : palette.hairlineStrong, lineWidth: 0.75)
                        )
                        .fixedSize(horizontal: true, vertical: false)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .help("Choose Computer Use scope for this session: Off, Browser Only, or Full Desktop (All Open Apps). Protected security apps stay blocked; Panic-Stop ⌃⌥⎋.")

                    let loadedCount = engineStore.totalLoadedLocalModelCount
                    let freeGB = Double(engineStore.memory.availableMemoryBytes) / 1_073_741_824.0
                    let lowRAM = freeGB < 16
                    let tightRAM = freeGB < 32
                    let memDotColor: Color = lowRAM ? Theme.danger : (tightRAM ? Theme.working : (loadedCount > 0 ? Theme.done : palette.textMuted))
                    Button {
                        showComposerMemoryPopover.toggle()
                    } label: {
                        HStack(spacing: 4) {
                            StatusDot(color: memDotColor, size: 6)
                            Text(
                                loadedCount > 0
                                    ? String(format: "Loaded (%d) · %.0f GB free", loadedCount, freeGB)
                                    : (lowRAM || tightRAM
                                        ? String(format: "Loaded (0) · %.0f GB free", freeGB)
                                        : "Loaded Models")
                            )
                            .font(store.uiFont(11, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(lowRAM ? Theme.danger : (loadedCount > 0 ? palette.textPrimary : palette.textSecondary))
                            .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(palette.textMuted)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(
                            lowRAM ? Theme.danger.opacity(0.10) : palette.raisedBackground,
                            in: RoundedRectangle(cornerRadius: Theme.tagRadius)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.tagRadius)
                                .strokeBorder(lowRAM ? Theme.danger.opacity(0.4) : palette.hairlineStrong, lineWidth: 0.75)
                        )
                        .fixedSize(horizontal: true, vertical: false)
                    }
                    .buttonStyle(.plain)
                    .help("View all loaded local models, see which engine holds RAM, and load or eject models")
                    .popover(isPresented: $showComposerMemoryPopover, arrowEdge: .top) {
                        LoadedModelsPopover(dismiss: { showComposerMemoryPopover = false })
                            .environment(app)
                    }
                }

                if isCloud, let project = store.activeCloudProject {
                    StudioTag(text: project.name, monospaced: true)
                } else if !isCloud, let folder = store.workspaceURL?.lastPathComponent {
                    StudioTag(text: folder, monospaced: true)
                }

                if !isCloud, !store.verificationCommand.trimmingCharacters(in: .whitespaces).isEmpty {
                    StudioTag(text: "Verify: \(store.verificationCommand)", monospaced: true)
                }

                Spacer(minLength: 4)

                ViewThatFits(in: .horizontal) {
                    Text("⇧↵ newline")
                        .font(store.uiMonospacedFont(10))
                        .foregroundStyle(palette.textMuted)
                    Color.clear.frame(width: 0, height: 0)
                }

                if isCloud && store.canSteerActiveCloudTask {
                    Button {
                        store.send(app: app)
                    } label: {
                        Label("Steer", systemImage: "arrow.up")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(draftEmpty)
                    .keyboardShortcut(.return, modifiers: .command)

                    Button {
                        store.stopCloudRun(api: app.api)
                    } label: {
                        Label("Stop", systemImage: "stop.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.danger)
                    .controlSize(.small)
                    .fixedSize(horizontal: true, vertical: false)
                    .keyboardShortcut(".", modifiers: .command)
                } else if store.isRunning {
                    Button {
                        if isCloud {
                            store.stopCloudRun(api: app.api)
                        } else {
                            store.stopRun()
                        }
                    } label: {
                        Label("Stop", systemImage: "stop.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.danger)
                    .controlSize(.small)
                    .fixedSize(horizontal: true, vertical: false)
                    .keyboardShortcut(".", modifiers: .command)
                } else {
                    Button {
                        store.send(app: app)
                    } label: {
                        Label("Send", systemImage: "arrow.up")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(draftEmpty || (isCloud && !app.signedIn))
                    .keyboardShortcut(.return, modifiers: .command)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(palette.raisedBackground.opacity(isDarkSurface ? 0.45 : 0.6))
        }
        .background(palette.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .strokeBorder(composerFocused ? activeBorder : restBorder, lineWidth: composerFocused ? 1.75 : 1.25)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cardRadius + 2, style: .continuous)
                .stroke(composerFocused ? palette.accent.opacity(0.18) : Color.clear, lineWidth: 3)
                .padding(-2)
        )
        .shadow(
            color: Color.black.opacity(isDarkSurface ? 0.28 : 0.08),
            radius: composerFocused ? 10 : 6,
            x: 0,
            y: 2
        )
    }

    // MARK: - Right Collapsible Utility Dock

    private var rightInspectorPane: some View {
        @Bindable var studio = app.studioStore
        return VStack(spacing: 0) {
            rightDockTabBar

            Divider().overlay(palette.hairline)

            switch store.inspectorTab {
            case .files:
                leftExplorerPane

            case .diff:
                GitDiffView(
                    diffText: store.diffText,
                    summary: store.diffSummary,
                    pathFilter: store.diffPathFilter,
                    staged: $studio.diffStaged,
                    onRefresh: { Task { await store.refreshDiff() } },
                    onClearPathFilter: { Task { await store.focusDiff(forPath: nil) } }
                )

            case .preview:
                if let modelURL = store.selected3DModelURL, !store.preferWebPreviewOver3D {
                    Studio3DViewerView(
                        modelURL: modelURL,
                        reloadToken: store.model3DReloadToken,
                        availableModels: store.workspace3DModels,
                        onSelectModel: { url in
                            store.open3DModel(at: url, focusPreviewTab: false)
                        },
                        onSwitchToWebPreview: {
                            store.preferWebPreviewOver3D = true
                        }
                    )
                } else {
                    VStack(spacing: 0) {
                        if let modelURL = store.selected3DModelURL {
                            HStack(spacing: 6) {
                                Image(systemName: "cube.transparent")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.accent)
                                Text("3D scene available: \(modelURL.lastPathComponent)")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.textSecondary)
                                    .lineLimit(1)
                                Spacer()
                                Button("Open 3D Studio") {
                                    store.preferWebPreviewOver3D = false
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                            .padding(.horizontal, Theme.space3)
                            .padding(.vertical, 6)
                            .background(Theme.cardBackground)
                            Divider().overlay(Theme.hairline)
                        }
                        StudioWebPreviewView(
                            urlString: $studio.previewURLString,
                            detectedURL: store.detectedPreviewURL,
                            onCommitURL: { store.setPreviewURL($0) }
                        )
                    }
                }

            case .terminal:
                inspectorTerminalView

            case .runs:
                StudioRunsHistoryView(
                    runs: store.runHistory,
                    workspaceURL: store.workspaceURL,
                    onRefresh: { store.refreshRunHistory() },
                    onSelectFile: { relativePath in
                        Task { await store.previewFile(relativePath: relativePath) }
                    }
                )

            case .schedules:
                ScheduledTasksView(
                    tasks: store.scheduledTasks,
                    runningTaskIDs: store.runningScheduledTaskIDs,
                    currentWorkspacePath: store.workspaceURL?.path,
                    onToggleEnabled: { id, enabled in
                        store.setScheduledTaskEnabled(id: id, isEnabled: enabled)
                    },
                    onRunNow: { id in
                        store.runScheduledTaskNow(id: id, app: app)
                    },
                    onSaveTask: { task in
                        store.saveScheduledTask(task)
                    },
                    onDeleteTask: { id in
                        store.deleteScheduledTask(id: id)
                    },
                    onAddStarterTemplate: {
                        store.addEbayStarterScheduledTask()
                    }
                )

            case .computer:
                inspectorCloudComputerView

            case .logs:
                inspectorEngineLogsView
            }
        }
        .background(palette.sidebarBackground)
    }

    private var rightDockTabBar: some View {
        let allTabs = StudioInspectorTab.allCases
        return HStack(spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(allTabs) { tab in
                        dockTabButton(for: tab)
                    }
                }
                .padding(.vertical, 1)
            }
            .frame(minWidth: 0, maxWidth: .infinity)

            Menu {
                Section("Switch panel") {
                    ForEach(allTabs) { tab in
                        Button {
                            store.inspectorTab = tab
                            if tab == .runs {
                                store.refreshRunHistory()
                            }
                        } label: {
                            Label(dockOverflowTitle(for: tab), systemImage: tab.iconName)
                        }
                    }
                }

                Divider()

                Section("Dock width") {
                    Button("Narrow (240 pt)") {
                        withAnimation(.easeOut(duration: 0.16)) { store.rightInspectorWidth = 240 }
                    }
                    Button("Compact (320 pt)") {
                        withAnimation(.easeOut(duration: 0.16)) { store.rightInspectorWidth = 320 }
                    }
                    Button("Standard (480 pt)") {
                        withAnimation(.easeOut(duration: 0.16)) { store.rightInspectorWidth = 480 }
                    }
                    Button("Wide (640 pt)") {
                        withAnimation(.easeOut(duration: 0.16)) { store.rightInspectorWidth = 640 }
                    }
                    Divider()
                    Button("Hide right column") {
                        withAnimation(.easeOut(duration: 0.16)) { store.rightInspectorVisible = false }
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 13))
                    .foregroundStyle(palette.textSecondary)
                    .frame(width: 24, height: 24)
                    .background(palette.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.tagRadius))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.tagRadius)
                            .strokeBorder(palette.hairline, lineWidth: 0.75)
                    )
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("All dock panels and width presets")

            Button {
                withAnimation(.easeOut(duration: 0.16)) {
                    store.rightInspectorVisible = false
                }
            } label: {
                Image(systemName: "sidebar.right")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.textSecondary)
                    .frame(width: 24, height: 24)
                    .background(palette.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.tagRadius))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.tagRadius)
                            .strokeBorder(palette.hairline, lineWidth: 0.75)
                    )
            }
            .buttonStyle(.plain)
            .help("Hide right column")
        }
        .padding(.horizontal, Theme.space2)
        .padding(.vertical, 6)
        .background(palette.cardBackground)
    }

    private func dockTabButton(for tab: StudioInspectorTab) -> some View {
        let active = store.inspectorTab == tab
        return Button {
            store.inspectorTab = tab
            if tab == .runs {
                store.refreshRunHistory()
            }
        } label: {
            dockTabPillLabel(for: tab, active: active)
        }
        .buttonStyle(.plain)
        .fixedSize()
    }

    private func dockTabPillLabel(for tab: StudioInspectorTab, active: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: tab.iconName)
                .font(.system(size: max(10, 10.5 * store.uiFontScale)))
                .foregroundStyle(active ? palette.textPrimary : palette.textMuted)
            Text(tab.rawValue)
                .font(store.uiFont(11.5, weight: active ? .medium : .regular))
                .foregroundStyle(active ? palette.textPrimary : palette.textSecondary)
                .lineLimit(1)

            if tab == .files && store.gitStatus.dirtyCount > 0 {
                Text("\(store.gitStatus.dirtyCount)")
                    .font(store.uiMonospacedFont(9.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(palette.working)
            } else if tab == .preview && (store.detectedPreviewURL != nil || store.selected3DModelURL != nil) {
                StatusDot(color: palette.done, size: 5)
            } else if tab == .runs && !store.runHistory.isEmpty {
                Text("\(store.runHistory.count)")
                    .font(store.uiMonospacedFont(9.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(palette.textMuted)
            } else if tab == .schedules && !store.scheduledTasks.isEmpty {
                let activeCount = store.scheduledTasks.filter(\.isEnabled).count
                Text("\(activeCount > 0 ? activeCount : store.scheduledTasks.count)")
                    .font(store.uiMonospacedFont(9.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(activeCount > 0 ? palette.done : palette.textMuted)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            active ? palette.raisedBackground : Color.clear,
            in: RoundedRectangle(cornerRadius: Theme.tagRadius)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.tagRadius)
                .strokeBorder(active ? palette.hairlineStrong : Color.clear, lineWidth: 0.75)
        )
        .contentShape(.rect)
    }

    private func dockOverflowTitle(for tab: StudioInspectorTab) -> String {
        switch tab {
        case .files where store.gitStatus.dirtyCount > 0:
            return "\(tab.rawValue) (\(store.gitStatus.dirtyCount))"
        case .runs where !store.runHistory.isEmpty:
            return "\(tab.rawValue) (\(store.runHistory.count))"
        case .schedules where !store.scheduledTasks.isEmpty:
            let activeCount = store.scheduledTasks.filter(\.isEnabled).count
            return "\(tab.rawValue) (\(activeCount)/\(store.scheduledTasks.count))"
        case .preview where store.selected3DModelURL != nil && !store.preferWebPreviewOver3D:
            return "\(tab.rawValue) · 3D"
        case .preview where store.detectedPreviewURL != nil:
            return "\(tab.rawValue) · Live"
        default:
            return tab.rawValue
        }
    }

    private var inspectorTerminalView: some View {
        @Bindable var studio = app.studioStore
        return VStack(spacing: 0) {
            HStack(spacing: 6) {
                ForEach(["git status", "swift test", "npm test"], id: \.self) { cmd in
                    Button(cmd) {
                        store.runTerminalCommand(cmd)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(store.terminalRunning)
                }
                Spacer()
                if store.terminalRunning {
                    Button("Stop") { store.stopTerminalCommand() }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                }
                Button("Clear") { store.clearTerminal() }
                    .buttonStyle(.borderless)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textMuted)
            }
            .padding(.horizontal, Theme.space3)
            .padding(.vertical, 8)
            .background(Theme.cardBackground)

            Divider().overlay(Theme.hairline)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        if store.terminalLines.isEmpty {
                            Text("Interactive workspace shell — \(store.activeWorkspaceName)")
                                .font(store.codeFont(sizeDelta: -1))
                                .foregroundStyle(palette.textMuted)
                                .padding(.bottom, 4)
                        } else {
                            ForEach(Array(store.terminalLines.enumerated()), id: \.offset) { idx, line in
                                Text(app.redactedDiagnostic(line))
                                    .font(store.codeFont(sizeDelta: -1))
                                    .foregroundStyle(line.hasPrefix("$ ") ? palette.accentInk : palette.textPrimary)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .id(idx)
                            }
                        }

                        // Inline interactive command prompt right inside the terminal surface
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("$")
                                .font(store.codeFont(sizeDelta: -0.5, weight: .semibold))
                                .foregroundStyle(palette.accentInk)
                                .fixedSize()
                            TextField("Type a command…", text: $studio.terminalCommand)
                                .textFieldStyle(.plain)
                                .font(store.codeFont(sizeDelta: -0.5))
                                .foregroundStyle(palette.textPrimary)
                                .focused($terminalInputFocused)
                                .onSubmit {
                                    store.runTerminalCommand()
                                    terminalInputFocused = true
                                }
                            if !store.terminalCommand.trimmingCharacters(in: .whitespaces).isEmpty {
                                Button {
                                    store.runTerminalCommand()
                                    terminalInputFocused = true
                                } label: {
                                    Image(systemName: "return")
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(palette.accentInk)
                                }
                                .buttonStyle(.plain)
                                .help("Run command (Return)")
                            }
                        }
                        .padding(.top, store.terminalLines.isEmpty ? 0 : 6)
                        .id("terminal-inline-prompt")
                    }
                    .padding(Theme.space3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(palette.codeBackground)
                .contentShape(.rect)
                .onTapGesture {
                    terminalInputFocused = true
                }
                .onAppear {
                    terminalInputFocused = true
                }
                .onChange(of: store.terminalLines.count) { _, _ in
                    proxy.scrollTo("terminal-inline-prompt", anchor: .bottom)
                }
            }
        }
    }

    @ViewBuilder
    private var inspectorCloudComputerView: some View {
        VStack(spacing: 0) {
            // Concise 1-line Cloud Computer explainer
            HStack(spacing: 6) {
                Image(systemName: "desktopcomputer")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.accentInk)
                Text("Persistent Linux cloud sandbox for overnight background runs & live browser automation — Wake to watch or Take Over to click and type")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.space3)
            .padding(.vertical, 8)
            .background(Theme.cardBackground)

            Divider().overlay(Theme.hairline)

            if !app.signedIn {
                VStack(spacing: Theme.space3) {
                    Spacer()
                    Image(systemName: "desktopcomputer")
                        .font(.system(size: 26))
                        .foregroundStyle(Theme.textMuted)
                    Text("MaiaChat Cloud Computers")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                    Text("Sign in to MaiaChat Cloud to wake, watch, or take over your agents' persistent Linux sandboxes alongside your local Code Studio.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 280)
                    Button("Sign in to MaiaChat Cloud") {
                        app.presentingSignIn = true
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(Theme.space4)
            } else {
                let routes = availableComputerRoutes
                if let activeRoute = routes.first(where: { $0.computerId == selectedComputerID }) ?? routes.first {
                    VStack(spacing: 0) {
                        if routes.count > 1 {
                            HStack {
                                Text("Computer")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.textMuted)
                                Picker("Computer", selection: Binding(
                                    get: { activeRoute.computerId },
                                    set: { selectedComputerID = $0 }
                                )) {
                                    ForEach(routes, id: \.computerId) { route in
                                        Text(route.name).tag(route.computerId)
                                    }
                                }
                                .labelsHidden()
                                .controlSize(.small)
                                Spacer()
                            }
                            .padding(.horizontal, Theme.space3)
                            .padding(.vertical, 6)
                            .background(Theme.cardBackground)
                            Divider().overlay(Theme.hairline)
                        }
                        ComputerView(route: activeRoute, isEmbedded: true)
                            .id(activeRoute.computerId)
                    }
                } else {
                    VStack(spacing: 8) {
                        Spacer()
                        Image(systemName: "desktopcomputer")
                            .font(.system(size: 22))
                            .foregroundStyle(Theme.textMuted)
                        Text("No Cloud Computer active")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Theme.textSecondary)
                        Text("Hire a bot or start Maia in the sidebar to wake and inspect its persistent Linux cloud sandbox here")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textMuted)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 260)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    private var availableComputerRoutes: [ComputerRoute] {
        var routes: [ComputerRoute] = []
        if let maiaID = app.me?.maiaComputerId {
            routes.append(ComputerRoute(computerId: maiaID, name: "Maia"))
        }
        for bot in app.bots where !routes.contains(where: { $0.computerId == bot.id }) {
            routes.append(ComputerRoute(computerId: bot.id, name: bot.name))
        }
        return routes
    }

    private var inspectorEngineLogsView: some View {
        let activeID = store.selectedLogEngineID ?? store.selectedEngineID ?? .omlx
        let entries = engineStore.engineLogs[activeID] ?? []

        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Picker("Engine", selection: Binding(
                    get: { activeID },
                    set: { next in
                        store.selectedLogEngineID = next
                        engineStore.subscribeToLogs(for: next)
                        Task { await engineStore.refreshLogs(for: next) }
                    }
                )) {
                    ForEach(EngineDescriptor.all) { desc in
                        Text(desc.displayName).tag(desc.id)
                    }
                }
                .labelsHidden()
                .controlSize(.small)

                Spacer()

                Button("Refresh") {
                    Task { await engineStore.refreshLogs(for: activeID) }
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                Button("Clear") {
                    Task { await engineStore.clearLogs(for: activeID) }
                }
                .buttonStyle(.borderless)
                .font(.system(size: 11))
                .foregroundStyle(Theme.textMuted)
            }
            .padding(.horizontal, Theme.space3)
            .padding(.vertical, 8)
            .background(Theme.cardBackground)

            Divider().overlay(Theme.hairline)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    if entries.isEmpty {
                        Text("No managed logs captured for \(EngineDescriptor.descriptor(for: activeID).displayName) yet")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(Theme.textMuted)
                            .padding(Theme.space3)
                    } else {
                        ForEach(entries) { entry in
                            HStack(alignment: .top, spacing: 6) {
                                Text(entry.stream.rawValue.prefix(3).uppercased())
                                    .font(store.codeFont(sizeDelta: -3, weight: .semibold))
                                    .foregroundStyle(entry.stream == .stderr ? palette.danger : entry.stream == .system ? palette.accentInk : palette.textMuted)
                                    .frame(width: 28, alignment: .leading)
                                Text(app.redactedDiagnostic(entry.line))
                                    .font(store.codeFont(sizeDelta: -1.5))
                                    .foregroundStyle(palette.textPrimary)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }
                .padding(Theme.space3)
            }
            .background(palette.codeBackground)
        }
    }
}

/// Quiet expandable inline card rendered in Code Studio when Hermes-style session compaction occurs.
/// Keeps the full scrollable transcript intact while letting the user inspect the rolling Markdown checkpoint.
private struct StudioCompactionCheckpointCard: View {
    let result: CompactionResult
    @ViewState private var expanded = false

    private var tokenTransition: String {
        "\(formatCompact(result.beforeTokensEstimate)) → \(formatCompact(result.afterTokensEstimate)) tokens"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: expanded ? Theme.space3 : 0) {
            Button {
                withAnimation(.easeOut(duration: 0.14)) { expanded.toggle() }
            } label: {
                HStack(spacing: Theme.space2) {
                    Image(systemName: "rectangle.compress.vertical")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.accentInk)

                    Text("Session compacted")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)

                    Text("·")
                        .foregroundStyle(Theme.textMuted)

                    Text(tokenTransition)
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(Theme.done)

                    Spacer(minLength: 8)

                    Text("\(result.messagesCompacted) msgs · \(result.summarizerModel)")
                        .font(.system(size: 10.5, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(Theme.textMuted)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Theme.textMuted)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)

            if expanded {
                Divider().overlay(Theme.hairline)
                MarkdownView(text: result.summaryMarkdown)
            }
        }
        .studioCard(
            padding: expanded ? Theme.space3 : 10,
            cornerRadius: Theme.controlRadius,
            background: Theme.cardBackground,
            border: Theme.accent.opacity(0.28)
        )
    }

    private func formatCompact(_ count: Int) -> String {
        if count >= 1_000_000 { return String(format: "%.1fM", Double(count) / 1_000_000.0) }
        if count >= 1_000 { return String(format: "%.0fK", Double(count) / 1_000.0) }
        return "\(count)"
    }
}

/// Collapsible phase group summarizing 3+ consecutive completed tool-calling turns
/// so long local coding runs never bury Orchestrator plans or reviews.
private struct StudioToolPhaseGroupView<RowContent: View>: View {
    let roleLabel: String
    let messages: [LocalChatMessage]
    let renderMessage: (LocalChatMessage) -> RowContent

    @ViewState private var expanded = false

    private var summaryText: String {
        var edits = 0
        var commands = 0
        var reads = 0
        var other = 0
        var weightedTPSNum = 0.0
        var weightedTPSDenom = 0.0
        var fallbackTPSSum = 0.0
        var fallbackTPSCount = 0

        for msg in messages {
            for call in msg.toolCalls ?? [] {
                switch call.name {
                case "write_file", "edit_file":
                    edits += 1
                case "run_command", "shell":
                    commands += 1
                case "read_file", "list_files", "search_files", "git_diff":
                    reads += 1
                default:
                    other += 1
                }
            }
            if let t = msg.telemetry, let tps = t.decodeTokensPerSecond, tps > 0 {
                let weight = Double(max(0, t.completionTokens))
                if weight > 0 {
                    weightedTPSNum += tps * weight
                    weightedTPSDenom += weight
                }
                fallbackTPSSum += tps
                fallbackTPSCount += 1
            }
        }

        var parts: [String] = [roleLabel]
        if edits > 0 {
            parts.append("\(edits) \(edits == 1 ? "edit" : "edits")")
        }
        if commands > 0 {
            parts.append("\(commands) \(commands == 1 ? "command" : "commands")")
        }
        if reads > 0 {
            parts.append("\(reads) \(reads == 1 ? "read" : "reads")")
        }
        if edits == 0 && commands == 0 && reads == 0 && other > 0 {
            parts.append("\(other) \(other == 1 ? "tool call" : "tool calls")")
        }
        if weightedTPSDenom > 0 {
            parts.append(String(format: "%.0f tok/s", weightedTPSNum / weightedTPSDenom))
        } else if fallbackTPSCount > 0 {
            parts.append(String(format: "%.0f tok/s", fallbackTPSSum / Double(fallbackTPSCount)))
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space2) {
            Button {
                withAnimation(.easeOut(duration: 0.14)) { expanded.toggle() }
            } label: {
                HStack(spacing: Theme.space2) {
                    StatusDot(color: Theme.done, size: 6)
                    Text(summaryText)
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 8)
                    Text("\(messages.count) turns")
                        .font(.system(size: 10.5, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(Theme.textMuted)
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Theme.textMuted)
                }
                .padding(.horizontal, Theme.space3)
                .padding(.vertical, 8)
                .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.controlRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.controlRadius)
                        .strokeBorder(Theme.hairline, lineWidth: 0.75)
                )
                .contentShape(.rect)
            }
            .buttonStyle(.plain)

            if expanded {
                VStack(alignment: .leading, spacing: Theme.space3) {
                    ForEach(messages) { msg in
                        renderMessage(msg)
                    }
                }
                .padding(.leading, Theme.space3)
            }
        }
    }
}

/// Live tool execution section inside `liveStreamingBlock`: collapses 3+ completed tool calls
/// into a single quiet disclosure pill while keeping the active running call visible as a live ticker.
private struct StudioLiveToolStepsSection: View {
    let steps: [StudioToolStep]
    let roleLabel: String
    let liveDecodeTPS: Double?

    @ViewState private var completedExpanded = false

    private var completedSteps: [StudioToolStep] {
        steps.filter { $0.state == .completed || $0.state == .failed || $0.state == .denied }
    }

    private var activeSteps: [StudioToolStep] {
        steps.filter { $0.state == .running || $0.state == .pendingApproval }
    }

    private var collapsedSummary: String {
        var edits = 0
        var assets = 0
        var commands = 0
        var reads = 0
        var failed = 0
        for step in completedSteps {
            if step.state == .failed || step.state == .denied { failed += 1 }
            switch step.name {
            case "write_file", "edit_file": edits += 1
            case MediaStudioToolBridge.generateImageToolName, MediaStudioToolBridge.generateVideoToolName: assets += 1
            case "run_command", "shell": commands += 1
            case "read_file", "list_files", "search_files", "git_diff", MediaStudioToolBridge.listModelsToolName: reads += 1
            default: break
            }
        }
        var parts: [String] = [roleLabel]
        if edits > 0 { parts.append("\(edits) \(edits == 1 ? "edit" : "edits")") }
        if assets > 0 { parts.append("\(assets) \(assets == 1 ? "asset" : "assets")") }
        if commands > 0 { parts.append("\(commands) \(commands == 1 ? "command" : "commands")") }
        if reads > 0 { parts.append("\(reads) \(reads == 1 ? "read" : "reads")") }
        if edits == 0 && assets == 0 && commands == 0 && reads == 0 {
            parts.append("\(completedSteps.count) \(completedSteps.count == 1 ? "step" : "steps")")
        }
        if failed > 0 { parts.append("\(failed) failed") }
        if let tps = liveDecodeTPS, tps > 0 {
            parts.append(String(format: "%.0f tok/s", tps))
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if completedSteps.count >= 3 {
                Button {
                    withAnimation(.easeOut(duration: 0.14)) { completedExpanded.toggle() }
                } label: {
                    HStack(spacing: 8) {
                        StatusDot(color: Theme.done, size: 6)
                        Text(collapsedSummary)
                            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 4)
                        Image(systemName: completedExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(Theme.textMuted)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Theme.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.chipRadius)
                            .strokeBorder(Theme.hairline, lineWidth: 0.75)
                    )
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)

                if completedExpanded {
                    ForEach(completedSteps) { step in
                        StudioToolStepRow(step: step)
                    }
                }

                ForEach(activeSteps) { step in
                    liveTickerRow(step)
                }
            } else {
                ForEach(steps) { step in
                    StudioToolStepRow(step: step)
                }
            }
        }
    }

    private func liveTickerRow(_ step: StudioToolStep) -> some View {
        HStack(spacing: 8) {
            StatusDot(color: step.state == .pendingApproval ? Theme.needsYou : Theme.working, size: 6)
            Text(step.name)
                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                .foregroundStyle(Theme.textPrimary)
            if let argSummary = conciseArgPreview(step.argumentsJSON) {
                Text(argSummary)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 4)
            Text(step.state == .pendingApproval ? "Awaiting approval" : "Running…")
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.textMuted)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Theme.raisedBackground.opacity(0.85), in: RoundedRectangle(cornerRadius: Theme.chipRadius))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.chipRadius)
                .strokeBorder(Theme.working.opacity(0.32), lineWidth: 0.75)
        )
    }

    private func conciseArgPreview(_ raw: String) -> String? {
        guard let data = raw.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : String(trimmed.prefix(80))
        }
        if let path = dict["path"] as? String, !path.isEmpty { return path }
        if let cmd = dict["command"] as? String, !cmd.isEmpty { return String(cmd.prefix(80)) }
        if let pattern = dict["pattern"] as? String, !pattern.isEmpty { return pattern }
        return nil
    }
}

/// Expandable inline tool execution row inside the Code Studio agent stream.
private struct StudioToolStepRow: View {
    @Environment(AppModel.self) private var app
    let step: StudioToolStep
    @ViewState private var expanded = false
    @ViewState private var cachedImagePreview: (image: NSImage, relativePath: String, fileURL: URL)?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                expanded.toggle()
            } label: {
                HStack(spacing: 8) {
                    StatusDot(color: dotColor, size: 6)
                    Text(step.name)
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(Theme.textPrimary)
                    Text(stateLabel)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textMuted)
                    Spacer()
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.textMuted)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)

            if let previewImage = cachedImagePreview {
                HStack(spacing: 8) {
                    Image(nsImage: previewImage.image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 72, height: 48)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .strokeBorder(Theme.hairline, lineWidth: 0.75)
                        )
                    VStack(alignment: .leading, spacing: 2) {
                        Text(previewImage.relativePath)
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text("Saved to workspace & Media Studio Library")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Theme.textMuted)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Button("Reveal") {
                        NSWorkspace.shared.activateFileViewerSelecting([previewImage.fileURL])
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
                .padding(.top, 4)
            }

            if expanded {
                VStack(alignment: .leading, spacing: 4) {
                    Text(app.redactedDiagnostic(step.argumentsJSON))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Theme.textSecondary)
                        .textSelection(.enabled)
                    if let output = step.output, !output.isEmpty {
                        Divider().overlay(Theme.hairline)
                        Text(app.redactedDiagnostic(String(output.prefix(2000))))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Theme.textPrimary)
                            .textSelection(.enabled)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.codeBackground, in: RoundedRectangle(cornerRadius: Theme.tagRadius))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Theme.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
        .task(id: step.state) {
            guard step.name == MediaStudioToolBridge.generateImageToolName,
                  step.state == .completed,
                  cachedImagePreview == nil else {
                return
            }
            cachedImagePreview = loadGeneratedImagePreview()
        }
    }

    private func loadGeneratedImagePreview() -> (image: NSImage, relativePath: String, fileURL: URL)? {
        guard let workspaceURL = app.studioStore.workspaceURL,
              let data = step.argumentsJSON.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawPath = dict["path"] as? String,
              !rawPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let ext = (trimmed as NSString).pathExtension.lowercased()
        let candidates: [String]
        if ext == "png" || ext == "jpg" || ext == "jpeg" {
            candidates = [trimmed]
        } else if ext.isEmpty {
            candidates = ["\(trimmed).png", trimmed]
        } else {
            let stem = (trimmed as NSString).deletingPathExtension
            candidates = ["\(stem).png", trimmed]
        }
        for candidate in candidates {
            if let fileURL = LocalAgentLoopRunner.resolveSafePath(candidate, within: workspaceURL),
               FileManager.default.isReadableFile(atPath: fileURL.path),
               let image = NSImage(contentsOf: fileURL) {
                return (image, candidate, fileURL)
            }
        }
        return nil
    }

    private var dotColor: Color {
        switch step.state {
        case .pendingApproval: Theme.needsYou
        case .running: Theme.working
        case .completed: Theme.done
        case .failed, .denied: Theme.danger
        }
    }

    private var stateLabel: String {
        switch step.state {
        case .pendingApproval: "Awaiting approval"
        case .running: "Running…"
        case .completed: "Completed"
        case .failed: "Failed"
        case .denied: "Denied"
        }
    }
}

/// Modal sheet for creating a new isolated git worktree directly from Code Studio.
private struct CreateWorktreeSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @ViewState private var branchName = ""
    @ViewState private var baseRef = ""
    @ViewState private var destinationPath = ""
    @ViewState private var busy = false
    @ViewState private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space4) {
            Text("New git worktree")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Theme.textPrimary)

            VStack(alignment: .leading, spacing: Theme.space2) {
                Text("Branch name")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textMuted)
                TextField("e.g. feat/local-engine-bench", text: $branchName)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))
                    .onChange(of: branchName) { _, newVal in
                        updateDefaultPath(for: newVal)
                    }

                Text("Destination folder")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textMuted)
                HStack(spacing: 6) {
                    PrivateTextField(title: "Path", text: $destinationPath)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                    Button("Choose…") { pickDestination() }
                        .controlSize(.small)
                }

                Text("Base ref (optional)")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textMuted)
                TextField("HEAD (leave blank for current commit)", text: $baseRef)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))
            }

            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.danger)
            }

            HStack {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button(busy ? "Creating…" : "Create Worktree") {
                    create()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(busy || branchName.trimmingCharacters(in: .whitespaces).isEmpty || destinationPath.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(Theme.space5)
        .frame(width: 460)
        .background(Theme.windowBackground)
    }

    private func updateDefaultPath(for branch: String) {
        guard let root = app.studioStore.workspaceURL else { return }
        let sanitized = branch
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
        guard !sanitized.isEmpty else { return }
        let parent = root.deletingLastPathComponent()
        destinationPath = parent.appending(path: "\(root.lastPathComponent)-\(sanitized)").path
    }

    private func pickDestination() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Select Parent Folder"
        panel.directoryURL = WorkspaceManager.defaultProjectsParentURL
        if panel.runModal() == .OK, let url = panel.url {
            let suffix = branchName.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "/", with: "-")
            destinationPath = suffix.isEmpty ? url.path : url.appending(path: suffix).path
        }
    }

    private func create() {
        busy = true
        error = nil
        let dest = URL(fileURLWithPath: destinationPath, isDirectory: true)
        Task {
            do {
                try await app.studioStore.createWorktree(
                    branch: branchName.trimmingCharacters(in: .whitespacesAndNewlines),
                    destinationURL: dest,
                    baseRef: baseRef
                )
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
            busy = false
        }
    }
}

/// Expandable reasoning block for completed turns that syncs with the studio-wide `showReasoning`
/// preference while still allowing independent per-message expand/collapse.
private struct StudioReasoningDisclosure: View {
    let reasoning: String
    let defaultExpanded: Bool

    @ViewState private var expanded: Bool

    init(reasoning: String, defaultExpanded: Bool) {
        self.reasoning = reasoning
        self.defaultExpanded = defaultExpanded
        self._expanded = State(initialValue: defaultExpanded)
    }

    var body: some View {
        StudioReasoningDisclosureBody(
            title: "Reasoning",
            reasoning: reasoning,
            isExpanded: $expanded
        )
        .onChange(of: defaultExpanded) { _, newValue in
            withAnimation(.easeOut(duration: 0.14)) {
                expanded = newValue
            }
        }
    }
}

/// Live streaming reasoning block bound to view-level state so opening it persists across turns.
private struct StudioLiveReasoningDisclosure: View {
    let reasoning: String
    @Binding var isExpanded: Bool

    var body: some View {
        StudioReasoningDisclosureBody(
            title: "Reasoning",
            reasoning: reasoning,
            isExpanded: $isExpanded
        )
    }
}

private struct StudioReasoningDisclosureBody: View {
    let title: String
    let reasoning: String
    @Binding var isExpanded: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeOut(duration: 0.14)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text(title)
                        .font(.system(size: 12, weight: .medium))
                }
                .foregroundStyle(Theme.textMuted)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)

            if isExpanded {
                HStack(alignment: .top, spacing: 8) {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(Theme.hairlineStrong)
                        .frame(width: 2)
                    Text(reasoning)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 8)
                .background(Theme.raisedBackground.opacity(0.65), in: RoundedRectangle(cornerRadius: Theme.chipRadius))
            }
        }
    }
}

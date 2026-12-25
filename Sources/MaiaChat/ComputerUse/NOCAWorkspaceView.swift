import AppKit
import MaiaCore
import SwiftUI

/// Native macOS Computer Control workspace powered by NVIDIA NOCA (Apache-2.0).
/// Runs strictly on loopback HTTPS (`127.0.0.1:18800 / 18801`), gated by `ComputerUseSafetyGuard`,
/// macOS Accessibility + Screen Recording checks, and the global Panic-Stop (`⌃⌥⎋`) kill switch.
struct NOCAWorkspaceView: View {
    @Environment(AppModel.self) private var app
    @ViewState private var pickingPrimaryModel = false
    @ViewState private var pickingPlannerModel = false
    @ViewState private var pickingVisionModel = false
    @ViewState private var showingHFDownloader = false
    @FocusState private var composerFocused: Bool

    private var store: NOCAStore { app.nocaStore }
    private var studio: WorkspaceStudioStore { app.studioStore }

    private var isPanicked: Bool {
        studio.computerUsePanicked || ComputerUseSafetyGuard.shared.isPanicked
    }

    var body: some View {
        @Bindable var bindableStore = app.nocaStore
        VStack(spacing: 0) {
            headerBar
            Divider().overlay(Theme.hairline)

            if isPanicked {
                panicBanner
                Divider().overlay(Theme.hairline)
            }

            HStack(spacing: 0) {
                mainTaskColumn
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                Divider().overlay(Theme.hairline)

                inspectorRail
                    .frame(width: 316)
                    .frame(maxHeight: .infinity)
                    .background(Theme.sidebarBackground.opacity(0.65))
            }
        }
        .background(Theme.windowBackground)
        .navigationTitle("Computer Use")
        .overlay(alignment: .bottom) {
            if !app.broadcastCleanMode {
                NoticeBar(text: $bindableStore.notice)
                    .padding(.bottom, 16)
            }
        }
        .sheet(isPresented: $showingHFDownloader) {
            HuggingFaceDownloaderSheet()
                .environment(app)
        }
        .task {
            await store.refreshStatus()
        }
    }

    // MARK: - Header Bar

    private var headerBar: some View {
        @Bindable var bindableStudio = app.studioStore
        return HStack(spacing: Theme.space3) {
            HStack(spacing: Theme.space2) {
                Image(systemName: "macwindow.on.rectangle")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 20)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: Theme.space2) {
                        Text("Computer Use")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Theme.textPrimary)

                        StudioTag(
                            text: "NVIDIA NOCA",
                            foreground: Theme.textSecondary,
                            background: Theme.raisedBackground,
                            border: Theme.hairline
                        )

                        servicePill(
                            label: "Computer",
                            port: store.config.computerPort,
                            healthy: store.clusterStatus.isComputerRunning
                        )

                        if store.config.enableBrowserController {
                            servicePill(
                                label: "Browser",
                                port: store.config.browserPort,
                                healthy: store.clusterStatus.isBrowserRunning
                            )
                        }
                    }
                    Text("Direct native macOS Accessibility & Chromium control on 127.0.0.1 · Available to all models in Code Studio & Chat once enabled")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textMuted)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: Theme.space2)

            Picker("Scope", selection: $bindableStudio.computerControlScope) {
                Text("Browser Only").tag(ComputerControlScope.browserOnly)
                Text("All Open Apps").tag(ComputerControlScope.allOpenApps)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 212)
            .controlSize(.small)

            if store.clusterStatus.isFullyInstalled {
                Button {
                    Task {
                        if store.clusterStatus.isAnyRunning {
                            await store.stopControllers()
                        } else {
                            await store.startControllers()
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        if store.isStartingControllers {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: store.clusterStatus.isAnyRunning ? "stop.fill" : "play.fill")
                                .font(.system(size: 10.5))
                        }
                        Text(store.clusterStatus.isAnyRunning ? "Stop Controllers" : "Start Controllers")
                            .font(.system(size: 12, weight: .medium))
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(store.isStartingControllers)
            }

            panicStopButton
        }
        .padding(.horizontal, Theme.space4)
        .padding(.vertical, Theme.space3)
        .background(Theme.cardBackground)
    }

    private func servicePill(label: String, port: Int, healthy: Bool) -> some View {
        HStack(spacing: 4) {
            StatusDot(color: healthy ? Theme.done : Theme.textMuted.opacity(0.45), size: 6)
            Text("\(label) :\(String(port))")
                .font(.system(size: 11, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(healthy ? Theme.textPrimary : Theme.textMuted)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(Theme.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.tagRadius))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.tagRadius)
                .strokeBorder(Theme.hairline, lineWidth: 0.75)
        )
    }

    private var panicStopButton: some View {
        Button {
            if isPanicked {
                studio.resetComputerUsePanicStop()
            } else {
                studio.triggerComputerUsePanicStop(reason: "Panic-Stop clicked in Computer Use")
                store.handlePanicStop()
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isPanicked ? "arrow.counterclockwise" : "hand.raised.fill")
                    .font(.system(size: 11))
                Text(isPanicked ? "Reset Panic" : "Panic Stop")
                    .font(.system(size: 11.5, weight: .medium))
                Text("⌃⌥⎋")
                    .font(.system(size: 10, design: .monospaced))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
            }
        }
        .buttonStyle(.bordered)
        .tint(isPanicked ? Theme.done : Theme.danger)
        .controlSize(.small)
        .help("Immediately halts all desktop and browser automation from any app")
    }

    private var panicBanner: some View {
        HStack(spacing: Theme.space2) {
            StatusDot(color: Theme.danger, size: 6)
            Text("Panic-Stop is active. All mouse, keyboard, and NOCA agent actions are halted.")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.danger)
            Spacer()
            Button("Reset Panic-Stop") {
                studio.resetComputerUsePanicStop()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, Theme.space4)
        .padding(.vertical, Theme.space2)
        .background(Theme.danger.opacity(0.08))
    }

    // MARK: - Main Task Column

    private var mainTaskColumn: some View {
        VStack(spacing: 0) {
            if let err = store.error, !err.isEmpty {
                HStack(spacing: Theme.space2) {
                    StatusDot(color: Theme.danger, size: 6)
                    Text(err)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.danger)
                        .lineLimit(3)
                    Spacer()
                    Button {
                        store.error = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Theme.textMuted)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, Theme.space4)
                .padding(.vertical, Theme.space2)
                .background(Theme.danger.opacity(0.06))
                Divider().overlay(Theme.hairline)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: Theme.space4) {
                    if !store.clusterStatus.isFullyInstalled {
                        setupInstallCard
                    }

                    if !store.clusterStatus.permissions.allGranted {
                        permissionsBannerCard
                    }

                    if let task = store.selectedTask {
                        activeTaskView(task)
                    } else {
                        desktopOverviewPlaceholder
                    }

                    if store.lastScreenshot != nil || !store.observedWindows.isEmpty {
                        liveObservationCard
                    }
                }
                .padding(Theme.space5)
                .frame(maxWidth: 920, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
            }

            Divider().overlay(Theme.hairline)
            taskComposerBar
        }
    }

    private var setupInstallCard: some View {
        VStack(alignment: .leading, spacing: Theme.space3) {
            HStack(spacing: Theme.space2) {
                StatusDot(color: Theme.working, size: 6)
                Text("Install NVIDIA NOCA runtime")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                Text("~/.maiachat/tools/noca")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.textMuted)
            }

            Text("Clones NVIDIA/NOCA (Apache-2.0) into an isolated Python 3.12 environment via uv so MaiaChat can inspect macOS Accessibility trees, drive Chromium, and run Planner → Executor → Assessor desktop tasks with zero Docker or VMs.")
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: Theme.space3) {
                prerequisiteItem(label: "uv", met: store.clusterStatus.uvAvailable)
                prerequisiteItem(label: "openssl", met: store.clusterStatus.opensslAvailable)
                prerequisiteItem(label: "Chrome / Chromium", met: store.clusterStatus.chromeAvailable)
                Spacer()
                Button {
                    Task { await store.installRuntime() }
                } label: {
                    HStack(spacing: 6) {
                        if store.isInstalling {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.down.circle")
                                .font(.system(size: 12))
                        }
                        Text(store.isInstalling ? "Installing NOCA…" : "Install NOCA")
                    }
                }
                .buttonStyle(StudioPrimaryButtonStyle(controlSize: .regular))
                .disabled(store.isInstalling || !store.clusterStatus.opensslAvailable)
            }

            if !store.installLogLines.isEmpty {
                ScrollView {
                    Text(store.installLogLines.suffix(18).joined(separator: "\n"))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(maxHeight: 132)
                .padding(Theme.space3)
                .background(Theme.codeBackground, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.chipRadius)
                        .strokeBorder(Theme.hairline, lineWidth: 0.75)
                )
            }
        }
        .studioCard(padding: Theme.space5, cornerRadius: Theme.cardRadius)
    }

    private func prerequisiteItem(label: String, met: Bool) -> some View {
        HStack(spacing: 5) {
            StatusDot(color: met ? Theme.done : Theme.working, size: 6)
            Text(label)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(met ? Theme.textPrimary : Theme.textSecondary)
        }
    }

    private var permissionsBannerCard: some View {
        let perms = store.clusterStatus.permissions
        return HStack(spacing: Theme.space3) {
            VStack(alignment: .leading, spacing: 4) {
                Text("macOS permissions required for desktop actions")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                Text("Once Accessibility and Screen Recording are enabled, every model in Code Studio and Chat can also use Computer Use (Browser Only or Full Desktop — All Open Apps) from the bottom toolbar.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: Theme.space3) {
                    prerequisiteItem(label: "Accessibility", met: perms.accessibilityGranted)
                    prerequisiteItem(label: "Screen Recording", met: perms.screenRecordingGranted)
                }
            }
            Spacer()
            if !perms.accessibilityGranted {
                Button("Open Accessibility") {
                    store.openSystemSettings(MacComputerUsePermissions.accessibilitySettingsURL)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            if !perms.screenRecordingGranted {
                Button("Open Screen Recording") {
                    store.openSystemSettings(MacComputerUsePermissions.screenRecordingSettingsURL)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            Button {
                Task { await store.refreshStatus() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11.5))
            }
            .buttonStyle(.borderless)
            .foregroundStyle(Theme.textSecondary)
            .help("Re-check macOS permissions")
        }
        .studioCard(padding: Theme.space4, cornerRadius: Theme.cardRadius, background: Theme.raisedBackground)
    }

    private var desktopOverviewPlaceholder: some View {
        VStack(alignment: .leading, spacing: Theme.space4) {
            VStack(alignment: .leading, spacing: Theme.space2) {
                Text("Control your Mac with NOCA")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                Text("Describe a desktop or browser task below. NOCA reads the macOS Accessibility tree, captures state-bound screenshots, plans steps with your chosen model, and pauses for approval before mutating actions unless you opt into auto-approval.")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: Theme.space3) {
                quickExampleButton(
                    title: "Inspect active browser tab",
                    prompt: "Inspect the currently active browser window and summarize its visible tabs and controls without clicking anything"
                )
                quickExampleButton(
                    title: "Research in Chromium",
                    prompt: "Open Chromium, navigate to https://github.com/NVIDIA/NOCA, and summarize the latest release notes and architecture"
                )
            }

            HStack(spacing: Theme.space2) {
                StatusDot(color: store.clusterStatus.isComputerRunning ? Theme.done : Theme.textMuted.opacity(0.5), size: 6)
                Text(store.clusterStatus.isComputerRunning
                     ? "Controllers live on 127.0.0.1:\(String(store.config.computerPort)) — ready for tasks or Desktop Probe"
                     : "Click Start Controllers above or Run Task below to launch NOCA on 127.0.0.1:\(String(store.config.computerPort))")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.textMuted)
            }
        }
        .studioCard(padding: Theme.space5, cornerRadius: Theme.cardRadius)
    }

    private func quickExampleButton(title: String, prompt: String) -> some View {
        Button {
            store.taskDraft = prompt
            composerFocused = true
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                Text(prompt)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Theme.space3)
            .background(Theme.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.controlRadius))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.controlRadius)
                    .strokeBorder(Theme.hairline, lineWidth: 0.75)
            )
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func activeTaskView(_ task: NOCATaskRecord) -> some View {
        VStack(alignment: .leading, spacing: Theme.space4) {
            VStack(alignment: .leading, spacing: Theme.space2) {
                HStack(spacing: Theme.space2) {
                    statusTag(for: task.status)
                    Text(task.modelLabel)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(Theme.textSecondary)
                    Spacer()
                    Text(task.id)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Theme.textMuted)
                }

                Text(task.query)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                    .textSelection(.enabled)
            }
            .studioCard(padding: Theme.space4, cornerRadius: Theme.cardRadius)

            if let pending = task.pendingApproval {
                pendingApprovalCard(pending)
            }

            if let finalAnswer = task.finalAnswer, !finalAnswer.isEmpty {
                VStack(alignment: .leading, spacing: Theme.space2) {
                    Text("Result")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                    Text(finalAnswer)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.textPrimary)
                        .textSelection(.enabled)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .studioCard(padding: Theme.space4, cornerRadius: Theme.cardRadius)
            }

            if let err = task.errorMessage, !err.isEmpty {
                HStack(alignment: .top, spacing: Theme.space2) {
                    StatusDot(color: Theme.danger, size: 6)
                        .padding(.top, 5)
                    Text(err)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(Theme.danger)
                        .textSelection(.enabled)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .studioCard(
                    padding: Theme.space3,
                    cornerRadius: Theme.controlRadius,
                    background: Theme.danger.opacity(0.06),
                    border: Theme.danger.opacity(0.25)
                )
            }

            // Live Step Timeline
            VStack(alignment: .leading, spacing: Theme.space2) {
                HStack {
                    Text("Execution trace")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                    Spacer()
                    Text("\(task.events.count) events")
                        .font(.system(size: 11, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(Theme.textMuted)
                }

                ForEach(task.events) { event in
                    HStack(alignment: .top, spacing: Theme.space2) {
                        StatusDot(color: event.isError ? Theme.danger : Theme.accentInk, size: 6)
                            .padding(.top, 5)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: Theme.space2) {
                                Text(event.title)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(Theme.textPrimary)
                                if let stepID = event.stepID {
                                    Text(stepID)
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(Theme.textMuted)
                                }
                            }
                            if !event.detail.isEmpty {
                                Text(event.detail)
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundStyle(Theme.textSecondary)
                                    .textSelection(.enabled)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 6)
                    .padding(.horizontal, Theme.space3)
                    .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.chipRadius)
                            .strokeBorder(Theme.hairline, lineWidth: 0.75)
                    )
                }
            }
        }
    }

    private func pendingApprovalCard(_ pending: NOCAPendingApproval) -> some View {
        @Bindable var bindableStore = app.nocaStore
        return VStack(alignment: .leading, spacing: Theme.space3) {
            HStack(spacing: Theme.space2) {
                StatusDot(color: Theme.needsYou, size: 6)
                Text(pending.kind == "question" ? "NOCA needs your answer" : "Approve desktop action")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                if let tool = pending.toolName {
                    StudioTag(text: tool, monospaced: true)
                }
                Spacer()
            }

            Text(pending.summary)
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.textSecondary)

            if let args = pending.argumentsJSON, !args.isEmpty {
                Text(args)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.textPrimary)
                    .padding(Theme.space2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.codeBackground, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
            }

            if pending.kind == "question" {
                HStack(spacing: Theme.space2) {
                    TextField("Type your reply for NOCA", text: $bindableStore.approvalReplyDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
                    Button("Send Answer") {
                        store.respondToPendingApproval(
                            taskID: pending.taskID,
                            approve: true,
                            answer: store.approvalReplyDraft
                        )
                    }
                    .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))
                    .disabled(store.approvalReplyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            } else {
                HStack(spacing: Theme.space2) {
                    Button("Approve & Continue") {
                        store.respondToPendingApproval(taskID: pending.taskID, approve: true)
                    }
                    .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))

                    Button("Deny") {
                        store.respondToPendingApproval(taskID: pending.taskID, approve: false)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
        .studioCard(
            padding: Theme.space4,
            cornerRadius: Theme.cardRadius,
            background: Theme.needsYou.opacity(0.07),
            border: Theme.needsYou.opacity(0.35)
        )
    }

    private var liveObservationCard: some View {
        VStack(alignment: .leading, spacing: Theme.space3) {
            HStack {
                Text("Live desktop observation")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                if let snap = store.lastAccessibilitySnapshot, let stateID = snap.stateID {
                    Text(stateID)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Theme.textMuted)
                }
                Button("Refresh") {
                    Task { await store.inspectDesktop(captureScreenshot: true) }
                }
                .buttonStyle(.borderless)
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.accentInk)
                .disabled(store.isInspectingDesktop)
            }

            if let data = store.lastScreenshot?.imageData, let nsImage = NSImage(data: data) {
                Image(nsImage: nsImage)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 240)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.chipRadius))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.chipRadius)
                            .strokeBorder(Theme.hairline, lineWidth: 0.75)
                    )
            }

            if !store.observedWindows.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Visible windows (\(store.observedWindows.count))")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                    ForEach(store.observedWindows.prefix(8)) { win in
                        HStack(spacing: Theme.space2) {
                            StatusDot(color: win.focused ? Theme.done : Theme.textMuted.opacity(0.4), size: 6)
                            Text(win.appName)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(Theme.textPrimary)
                            Text(win.title.isEmpty ? win.id : win.title)
                                .font(.system(size: 11.5))
                                .foregroundStyle(Theme.textSecondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Spacer()
                            Text(win.id)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(Theme.textMuted)
                        }
                    }
                }
            }

            if let ax = store.lastAccessibilitySnapshot, !ax.summaryText.isEmpty {
                ScrollView {
                    Text(ax.summaryText)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(maxHeight: 160)
                .padding(Theme.space3)
                .background(Theme.codeBackground, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
            }
        }
        .studioCard(padding: Theme.space4, cornerRadius: Theme.cardRadius)
    }

    // MARK: - Task Composer Bar

    private var taskComposerBar: some View {
        @Bindable var bindableStore = app.nocaStore
        return HStack(spacing: Theme.space2) {
            TextField("Describe a task for NOCA to perform on your Mac", text: $bindableStore.taskDraft)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($composerFocused)
                .onSubmit {
                    if !store.isRunningTask {
                        store.runTaskFromDraft()
                    }
                }
                .padding(.horizontal, Theme.space3)
                .padding(.vertical, 10)
                .background(Theme.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.controlRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.controlRadius)
                        .strokeBorder(Theme.hairline, lineWidth: 1)
                )

            if store.isRunningTask {
                Button {
                    store.stopActiveTask()
                } label: {
                    Label("Stop", systemImage: "stop.fill")
                }
                .buttonStyle(.bordered)
                .tint(Theme.danger)
            } else {
                Button {
                    store.runTaskFromDraft()
                } label: {
                    Label("Run Task", systemImage: "arrow.up")
                }
                .buttonStyle(StudioPrimaryButtonStyle(controlSize: .regular))
                .disabled(
                    store.taskDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || isPanicked
                        || !store.clusterStatus.isFullyInstalled
                )
            }
        }
        .padding(.horizontal, Theme.space4)
        .padding(.vertical, Theme.space3)
        .background(Theme.cardBackground)
    }

    // MARK: - Right Inspector Rail

    private var inspectorRail: some View {
        @Bindable var bindableStore = app.nocaStore
        return ScrollView {
            VStack(alignment: .leading, spacing: Theme.space4) {
                // Model routing
                VStack(alignment: .leading, spacing: Theme.space2) {
                    Text("Model routing")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)

                    routePickerRow(
                        label: "Default",
                        target: store.primaryRouteTarget,
                        placeholder: "Choose OpenAI-compatible model",
                        isPresented: $pickingPrimaryModel,
                        onSelect: { store.setRoute($0, for: .default) },
                        onClear: store.config.defaultRoute != nil ? { store.setRoute(nil, for: .default) } : nil
                    )

                    if store.primaryRouteRequiresHTTPNotice {
                        Text("NOCA agent requires a Local Engine, OpenRouter, or Cloud API model (not a CLI-only route)")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.working)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    routePickerRow(
                        label: "Planner",
                        target: store.plannerRouteTarget,
                        placeholder: "Inherits Default",
                        isPresented: $pickingPlannerModel,
                        onSelect: { store.setRoute($0, for: .planner) },
                        onClear: store.config.plannerRoute != nil ? { store.setRoute(nil, for: .planner) } : nil
                    )

                    routePickerRow(
                        label: "Vision",
                        target: store.visionRouteTarget,
                        placeholder: "Inherits Default",
                        isPresented: $pickingVisionModel,
                        onSelect: { store.setRoute($0, for: .vision) },
                        onClear: store.config.visionRoute != nil ? { store.setRoute(nil, for: .vision) } : nil
                    )
                }

                Divider().overlay(Theme.hairline)

                // Execution controls
                VStack(alignment: .leading, spacing: Theme.space3) {
                    Text("Execution policy")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Run mode")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.textSecondary)
                        Picker("Run mode", selection: $bindableStore.config.executionMode) {
                            ForEach(NOCAExecutionMode.allCases) { mode in
                                Text(mode.displayName).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .controlSize(.small)
                    }

                    VStack(alignment: .leading, spacing: Theme.space2) {
                        alignedToggleRow(
                            "Auto-approve mutating actions",
                            isOn: $bindableStore.config.autoApproveTools
                        )
                        alignedToggleRow(
                            "Browser controller (:18801)",
                            isOn: $bindableStore.config.enableBrowserController
                        )
                        alignedToggleRow(
                            "Terminal controller (:18802)",
                            isOn: $bindableStore.config.enableTerminalController
                        )
                    }
                }

                Divider().overlay(Theme.hairline)

                // Quick Desktop Inspector trigger
                VStack(alignment: .leading, spacing: Theme.space2) {
                    Text("Desktop probe")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                    Button {
                        Task { await store.inspectDesktop(captureScreenshot: true) }
                    } label: {
                        HStack(spacing: 6) {
                            if store.isInspectingDesktop {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "viewfinder")
                                    .font(.system(size: 11.5))
                            }
                            Text(store.isInspectingDesktop ? "Inspecting…" : "Inspect Windows & AX Tree")
                                .font(.system(size: 12, weight: .medium))
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!store.clusterStatus.controllersInstalled || store.isInspectingDesktop)
                }

                Divider().overlay(Theme.hairline)

                // Recent tasks list
                VStack(alignment: .leading, spacing: Theme.space2) {
                    HStack {
                        Text("Recent tasks")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(Theme.textPrimary)
                        Spacer()
                        if store.tasks.contains(where: { $0.status.isTerminal }) {
                            Button("Clear") {
                                store.clearCompletedTasks()
                            }
                            .buttonStyle(.borderless)
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.textMuted)
                        }
                    }

                    if store.tasks.isEmpty {
                        Text("No NOCA desktop tasks yet")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.textMuted)
                    } else {
                        ForEach(store.tasks.prefix(12)) { task in
                            let selected = store.selectedTask?.id == task.id
                            Button {
                                store.selectedTaskID = task.id
                                Task { await store.rehydrateSelectedTaskFromStore() }
                            } label: {
                                HStack(spacing: Theme.space2) {
                                    StatusDot(color: statusColor(for: task.status), size: 6)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(task.query)
                                            .font(.system(size: 12, weight: selected ? .medium : .regular))
                                            .foregroundStyle(Theme.textPrimary)
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                        Text("\(task.status.displayName) · \(task.events.count) events")
                                            .font(.system(size: 10.5, design: .monospaced))
                                            .monospacedDigit()
                                            .foregroundStyle(Theme.textMuted)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, Theme.space2)
                                .padding(.vertical, 6)
                                .background(
                                    selected ? Theme.raisedBackground : Color.clear,
                                    in: RoundedRectangle(cornerRadius: Theme.chipRadius)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: Theme.chipRadius)
                                        .strokeBorder(selected ? Theme.hairlineStrong : Color.clear, lineWidth: 0.75)
                                )
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(Theme.space4)
        }
    }

    private func alignedToggleRow(_ title: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: Theme.space2) {
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
            Spacer(minLength: Theme.space2)
            Toggle("", isOn: isOn)
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
        }
    }

    private func routePickerRow(
        label: String,
        target: StudioRouteTarget?,
        placeholder: String,
        isPresented: Binding<Bool>,
        onSelect: @escaping (StudioRouteTarget) -> Void,
        onClear: (() -> Void)?
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                if let onClear {
                    Button("Clear", action: onClear)
                        .buttonStyle(.borderless)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.textMuted)
                }
            }
            Button {
                isPresented.wrappedValue.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: target?.iconName ?? "cpu")
                        .font(.system(size: 11.5))
                        .foregroundStyle(target != nil ? Theme.accentInk : Theme.textMuted)
                        .frame(width: 14)
                    Text(target?.shortLabel ?? placeholder)
                        .font(.system(size: 11.5, weight: target != nil ? .medium : .regular))
                        .foregroundStyle(target != nil ? Theme.textPrimary : Theme.textMuted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9))
                        .foregroundStyle(Theme.textMuted)
                }
                .padding(.horizontal, Theme.space2)
                .padding(.vertical, 6)
                .background(Theme.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.chipRadius)
                        .strokeBorder(Theme.hairline, lineWidth: 0.75)
                )
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .popover(isPresented: isPresented, arrowEdge: .leading) {
                StudioRoutePickerPopover(
                    title: "Choose \(label) model",
                    selection: target,
                    onSelect: onSelect,
                    onOpenHuggingFaceDownloader: {
                        isPresented.wrappedValue = false
                        showingHFDownloader = true
                    },
                    dismiss: { isPresented.wrappedValue = false }
                )
                .environment(app)
            }
        }
    }

    private func statusTag(for status: NOCATaskStatus) -> some View {
        let color = statusColor(for: status)
        return StudioTag(
            text: status.displayName,
            foreground: color,
            background: color.opacity(0.12),
            border: color.opacity(0.3)
        )
    }

    private func statusColor(for status: NOCATaskStatus) -> Color {
        switch status {
        case .succeeded: Theme.done
        case .running, .queued: Theme.accentInk
        case .waitingApproval, .waitingInput, .paused: Theme.needsYou
        case .failed, .stopped: Theme.danger
        }
    }
}

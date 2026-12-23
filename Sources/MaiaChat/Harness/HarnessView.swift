import AppKit
import MaiaCore
import SwiftUI

/// Native Agent Harness & Director Watchdog control center:
/// manages durable ACP coding harness sessions (with native NSOpenPanel folder chooser)
/// and the deterministic Director watchdog.
struct HarnessView: View {
    @Environment(AppModel.self) private var app
    @ViewState private var selectedHarness = ""
    @ViewState private var workspacePath = ""
    @ViewState private var selectedModel: String?
    @ViewState private var promptDrafts: [String: String] = [:]
    @ViewState private var directorEnabled = false
    @ViewState private var directorInterval = 60
    @ViewState private var busy = false
    @ViewState private var feedback: String?
    @ViewState private var error: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.space4) {
                directorCard
                newSessionCard
                sessionsCard
            }
            .padding(Theme.space5)
            .frame(maxWidth: 960, alignment: .leading)
        }
        .background(Theme.windowBackground)
        .navigationTitle("Harnesses")
        .toolbar {
            ToolbarItemGroup {
                Button("Sleep Idle", systemImage: "moon.zzz") { sleepIdle() }
                    .disabled(busy)
                Button("Refresh", systemImage: "arrow.clockwise") {
                    Task { await app.loadHarnessesAndDirector() }
                }
            }
        }
        .task {
            await app.loadHarnessesAndDirector()
            syncFromApp()
        }
        .onChange(of: app.director) { syncFromApp() }
    }

    private var directorCard: some View {
        VStack(alignment: .leading, spacing: Theme.space3) {
            HStack {
                ArchonGlyph(style: app.archonStore.config.iconStyle, accent: app.archonStore.accentColor, size: 16)
                Text("Cloud Director Watchdog")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                Button("Open Archon Command Center") {
                    app.pendingSelection = .archon
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Toggle("Enabled", isOn: $directorEnabled)
                    .toggleStyle(.switch)
                    .onChange(of: directorEnabled) { _, on in
                        guard on != app.director.enabled else { return }
                        saveDirector()
                    }
            }

            Text("Zero-LLM watchdog that monitors stalled or failed autonomous tasks, respects pending approvals and questions, and alerts you when intervention is needed.")
                .font(.system(size: 13))
                .foregroundStyle(Theme.textSecondary)

            HStack(spacing: Theme.space3) {
                Picker("Check interval", selection: $directorInterval) {
                    Text("Every 15 min").tag(15)
                    Text("Every 30 min").tag(30)
                    Text("Every 60 min").tag(60)
                    Text("Every 4 hours").tag(240)
                }
                .frame(width: 220)
                .onChange(of: directorInterval) { _, val in
                    guard val != app.director.intervalMinutes else { return }
                    saveDirector()
                }

                Button(busy ? "Running…" : "Run Director Check", systemImage: "play.fill") {
                    runDirectorNow()
                }
                .buttonStyle(.borderedProminent)
                .disabled(busy || app.offline)

                Spacer()
                if let ping = app.director.lastPingAt {
                    Text("Last check: \(RelativeDate.past(ping))")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textMuted)
                }
            }

            if let action = app.director.lastAction, !action.isEmpty {
                Text("Last decision: \(action)")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .studioCard()
    }

    private var newSessionCard: some View {
        VStack(alignment: .leading, spacing: Theme.space3) {
            Text("Start ACP agent harness session")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Theme.textPrimary)

            if app.harnessCatalog.harnesses.isEmpty {
                Text("Loading available harnesses from \(app.api.serverLabel)…")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.textSecondary)
            } else {
                HStack(spacing: Theme.space3) {
                    Picker("Harness", selection: $selectedHarness) {
                        ForEach(app.harnessCatalog.harnesses) { item in
                            Text("\(item.displayName)\(item.protocolName.map { " (\($0))" } ?? "")").tag(item.id)
                        }
                    }
                    .frame(maxWidth: 280)

                    ModelPickerButton(selectedModelId: $selectedModel)
                }

                HStack(spacing: Theme.space2) {
                    PrivateTextField(title: "Workspace directory", text: $workspacePath)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                    Button("Choose Folder…", systemImage: "folder") {
                        chooseWorkspaceFolder()
                    }
                    .buttonStyle(.bordered)
                    Button("Start Session") { createSession() }
                        .buttonStyle(.borderedProminent)
                        .disabled(busy || selectedHarness.isEmpty || workspacePath.trimmingCharacters(in: .whitespaces).isEmpty || app.offline)
                }
            }

            if let feedback {
                Label(feedback, systemImage: "checkmark.circle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.done)
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.danger)
            }
        }
        .studioCard()
    }

    private var sessionsCard: some View {
        VStack(alignment: .leading, spacing: Theme.space3) {
            HStack {
                Text("Active harness sessions")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                StudioTag(text: "\(app.harnessCatalog.sessions.count)", monospaced: true)
                Spacer()
            }

            if app.harnessCatalog.sessions.isEmpty {
                ContentUnavailableView(
                    "No active harness sessions",
                    systemImage: "terminal",
                    description: Text("Start a durable ACP coding session above, or use Code Studio for local autonomous coding loops.")
                )
                .frame(height: 150)
            } else {
                VStack(spacing: Theme.space2) {
                    ForEach(app.harnessCatalog.sessions) { session in
                        VStack(alignment: .leading, spacing: Theme.space2) {
                            HStack {
                                StatusDot(color: session.state == "closed" ? Theme.textMuted : Theme.done, size: 6)
                                Text(session.harness)
                                    .font(.system(size: 13, weight: .medium))
                                StudioTag(
                                    text: session.state.capitalized,
                                    foreground: session.state == "closed" ? Theme.textMuted : Theme.accentInk,
                                    background: session.state == "closed" ? Theme.raisedBackground : Theme.accentSubtle
                                )
                                if let queued = session.queuedCount, queued > 0 {
                                    Text("\(queued) queued")
                                        .font(.system(size: 11, design: .monospaced))
                                        .monospacedDigit()
                                        .foregroundStyle(Theme.textMuted)
                                }
                                Spacer()
                                Button("Recover") { performSessionAction("recover", session.sessionId) }
                                    .controlSize(.small)
                                    .disabled(busy)
                                Button("Close", role: .destructive) { performSessionAction("close", session.sessionId) }
                                    .controlSize(.small)
                                    .disabled(busy || session.state == "closed")
                            }
                            Text(app.redactedPath(session.workspace))
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(Theme.textSecondary)

                            if session.state != "closed" {
                                HStack(spacing: 8) {
                                    TextField("Enqueue prompt to this session…", text: Binding(
                                        get: { promptDrafts[session.sessionId] ?? "" },
                                        set: { promptDrafts[session.sessionId] = $0 }
                                    ))
                                    .textFieldStyle(.roundedBorder)
                                    Button("Send Prompt") { sendPrompt(session.sessionId) }
                                        .disabled(busy || (promptDrafts[session.sessionId] ?? "").trimmingCharacters(in: .whitespaces).isEmpty)
                                }
                            }
                        }
                        .padding(Theme.space3)
                        .background(Theme.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.controlRadius))
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.controlRadius)
                                .strokeBorder(Theme.hairline, lineWidth: 0.75)
                        )
                    }
                }
            }
        }
        .studioCard()
    }

    private func chooseWorkspaceFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose Workspace Folder"
        panel.prompt = "Select Folder"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        if !workspacePath.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: workspacePath)
        } else if let studioURL = app.studioStore.workspaceURL {
            panel.directoryURL = studioURL
        }
        if panel.runModal() == .OK, let url = panel.url {
            workspacePath = url.path
        }
    }

    private func syncFromApp() {
        directorEnabled = app.director.enabled
        directorInterval = app.director.intervalMinutes
        if selectedHarness.isEmpty { selectedHarness = app.harnessCatalog.harnesses.first?.id ?? "" }
        if selectedModel == nil { selectedModel = app.defaultModel() }
        if workspacePath.isEmpty, let studioPath = app.studioStore.workspaceURL?.path {
            workspacePath = studioPath
        }
    }

    private func saveDirector() {
        busy = true
        error = nil
        Task {
            do {
                try await app.updateDirector(enabled: directorEnabled, intervalMinutes: directorInterval)
                feedback = "Updated Director settings."
            } catch {
                self.error = (error as? APIError)?.message ?? error.localizedDescription
            }
            busy = false
        }
    }

    private func runDirectorNow() {
        busy = true
        error = nil
        feedback = nil
        Task {
            do {
                feedback = try await app.runDirectorNow()
            } catch {
                self.error = (error as? APIError)?.message ?? error.localizedDescription
            }
            busy = false
        }
    }

    private func createSession() {
        busy = true
        error = nil
        feedback = nil
        Task {
            do {
                try await app.createHarnessSession(harness: selectedHarness, workspace: workspacePath, model: selectedModel)
                feedback = "Started \(selectedHarness) session."
            } catch {
                self.error = (error as? APIError)?.message ?? error.localizedDescription
            }
            busy = false
        }
    }

    private func sendPrompt(_ sessionId: String) {
        let text = (promptDrafts[sessionId] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        busy = true
        error = nil
        Task {
            do {
                try await app.promptHarnessSession(sessionId, text: text)
                promptDrafts[sessionId] = ""
                feedback = "Prompt queued on session."
            } catch {
                self.error = (error as? APIError)?.message ?? error.localizedDescription
            }
            busy = false
        }
    }

    private func performSessionAction(_ action: String, _ sessionId: String) {
        busy = true
        error = nil
        Task {
            do {
                try await app.harnessAction(action, sessionId: sessionId)
                feedback = "Session \(action) completed."
            } catch {
                self.error = (error as? APIError)?.message ?? error.localizedDescription
            }
            busy = false
        }
    }

    private func sleepIdle() {
        busy = true
        error = nil
        Task {
            do {
                try await app.harnessAction("sleep_idle")
                feedback = "Put idle sessions to sleep."
            } catch {
                self.error = (error as? APIError)?.message ?? error.localizedDescription
            }
            busy = false
        }
    }
}

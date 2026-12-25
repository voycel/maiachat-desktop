import MaiaCore
import SwiftUI

/// The main window: Local Studio (Local Engines, Code Studio) plus MaiaChat Cloud
/// (agents, rooms, harnesses, routines, activity and chats) in the sidebar, detail on the right.
struct MainWindow: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @ViewState private var selection: SidebarItem? = .localEngines
    /// A fresh id per "New Chat", so each one gets its own draft model.
    @ViewState private var draft = UUID()
    @ViewState private var didChooseInitialSelection = false

    var body: some View {
        @Bindable var app = app
        @Bindable var archon = app.archonStore
        Group {
            if app.isWorkspaceOpen {
                NavigationSplitView {
                    SidebarView(selection: $selection)
                } detail: {
                    detail
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Theme.windowBackground)
                        .overlay(alignment: .bottom) {
                            ColabIdleWarningBanner()
                        }
                }
                .sheet(item: $app.reviewing) { ApprovalReviewSheet(approval: $0) }
                .sheet(isPresented: $archon.presentingSettings) {
                    ArchonSettingsSheet()
                        .environment(app)
                }
                .sheet(isPresented: $app.presentingSignIn) {
                    SignInView(isSheet: true)
                        .environment(app)
                }
                .overlay(alignment: .bottom) {
                    if !app.broadcastCleanMode {
                        NoticeBar(text: $app.message)
                    }
                }
            } else {
                SignInView(isSheet: false)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.windowBackground)
            }
        }
        .frame(minWidth: 960, minHeight: 620)
        .focusedSceneValue(\.newChat, newChat)
        .onAppear {
            app.openWindow = openWindow
            app.openSettingsAction = { openSettings() }
            if !didChooseInitialSelection {
                didChooseInitialSelection = true
                if app.pendingSelection == nil {
                    selection = app.signedIn ? .maia : .localEngines
                }
            }
            applyPending()
        }
        .onChange(of: app.pendingSelection) { applyPending() }
        .onChange(of: selection) { _, next in
            let showingCodeStudio: Bool = switch next {
            case .codeStudio, .session, .project, .cloudProject: true
            default: false
            }
            app.studioStore.isCodeStudioVisible = showingCodeStudio
            if showingCodeStudio, let activeID = app.studioStore.activeSessionID {
                app.studioStore.markSessionRead(activeID)
            }
            switch next {
            case .session(let sessionID):
                _ = app.studioStore.openSessionByID(sessionID)
                app.studioStore.markSessionRead(sessionID)
            case .project(let path):
                if app.studioStore.workspaceURL?.path != path || app.studioStore.executionTarget != .thisMac {
                    Task {
                        await app.studioStore.openWorkspace(URL(fileURLWithPath: path, isDirectory: true))
                    }
                }
            case .cloudProject(let id):
                if let project = app.studioStore.cloudProjects.first(where: { $0.id == id }),
                   app.studioStore.activeCloudProjectID != id || app.studioStore.executionTarget != .maiaCloud {
                    Task {
                        await app.studioStore.openCloudProject(
                            project,
                            api: app.signedIn ? app.api : nil,
                            catalog: app.catalog
                        )
                    }
                }
            default:
                break
            }
        }
        .onChange(of: app.signedIn) { _, isSignedIn in
            if !isSignedIn && app.localMode {
                switch selection {
                case .archon, .plugins, .localEngines, .googleColab, .codeStudio, .mediaStudio, .computerUse, .session, .project, .cloudProject:
                    break
                default:
                    selection = .localEngines
                }
            }
        }
    }

    @ViewBuilder private var detail: some View {
        switch selection {
        case .archon:
            ArchonWorkspaceView()
        case .plugins:
            PluginsSettingsTab()
                .navigationTitle("Plugins")
        case .localEngines:
            LocalEngineHubView()
        case .googleColab:
            GoogleColabStudioView(
                onOpenCodeStudio: { selection = .codeStudio },
                onOpenMediaStudio: { selection = .mediaStudio }
            )
        case .mediaStudio:
            MediaStudioView(store: app.mediaStore)
        case .computerUse:
            NOCAWorkspaceView()
        case .codeStudio, .session, .project, .cloudProject:
            WorkspaceStudioView()
        case .harnesses:
            HarnessView()
        case .routines:
            RoutinesView()
        case .activity:
            ActivityView()
        case let item?:
            if !app.signedIn {
                LocalEngineHubView()
            } else if let chat = app.chat(for: item, draft: draft) {
                ChatView(chat: chat)
                    .id(ObjectIdentifier(chat))
                    .onChange(of: chat.conversationId) { _, id in
                        if item == .newChat || (item == .maia && app.maiaBot == nil), let id {
                            selection = .chat(id)
                            draft = UUID()
                        }
                    }
            } else {
                ProgressView()
            }
        case nil:
            ContentUnavailableView("Select a workspace", systemImage: "cpu")
        }
    }

    private func newChat() {
        if app.signedIn {
            draft = UUID()
            selection = .newChat
        } else {
            selection = .codeStudio
            Task { await app.studioStore.createNewSession(engineStore: app.engineStore) }
        }
    }

    private func applyPending() {
        guard let item = app.pendingSelection else { return }
        selection = item
        app.pendingSelection = nil
    }
}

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
            switch next {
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
                case .archon, .localEngines, .codeStudio, .mediaStudio, .computerUse, .project, .cloudProject:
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
        case .localEngines:
            LocalEngineHubView()
        case .mediaStudio:
            MediaStudioView(store: app.mediaStore)
        case .computerUse:
            NOCAWorkspaceView()
        case .codeStudio, .project, .cloudProject:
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

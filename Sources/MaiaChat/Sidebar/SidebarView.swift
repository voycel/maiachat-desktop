import AppKit
import MaiaCore
import SwiftUI

/// Sidebar: Local Studio (Local Engines, Code Studio), Projects (with New Project / Open Folder),
/// plus Cloud Agents, Rooms, Cloud Workspace, and Chats when signed in to MaiaChat Cloud.
struct SidebarView: View {
    @Binding var selection: SidebarItem?
    @Environment(AppModel.self) private var app
    @Environment(\.openWindow) private var openWindow
    @ViewState private var query = ""
    @ViewState private var results: [SearchHit] = []
    @ViewState private var searchError: String?
    @ViewState private var hiring = false
    @ViewState private var creatingRoom = false
    @ViewState private var creatingProject = false
    @ViewState private var editingAgent: Bot?
    @ViewState private var renamingChat: Conversation?
    @ViewState private var renameDraft = ""
    @ViewState private var renamingSession: LocalSession?
    @ViewState private var renameSessionDraft = ""
    @ViewState private var hoveredSessionID: String?
    @ViewState private var expandedProjectPaths: Set<String> = []
    @ViewState private var showArchivedSessions = false
    @ViewState private var confirmingClearAllChats = false
    @ViewState private var clearingAllChats = false
    @ViewState private var showAllIdleSessions = false
    @ViewState private var showAllProjects = false
    @ViewState private var hoveringSettings = false
    @ViewState private var showMemoryPopover = false

    var body: some View {
        List(selection: $selection) {
            if query.isEmpty { sections } else { searchResults }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.sidebarBackground)
        .searchable(text: $query, placement: .sidebar, prompt: "Search")
        .task(id: query) { await search() }
        .task {
            await app.studioStore.loadRecentWorkspaces()
            await app.studioStore.preloadSessionsForArchon()
            app.reloadPlugins()
        }
        .safeAreaInset(edge: .bottom) { footerBar }
        .sheet(isPresented: $hiring) { HireAgentSheet(selection: $selection) }
        .sheet(isPresented: $creatingRoom) { NewRoomSheet(selection: $selection) }
        .sheet(isPresented: $creatingProject) {
            NewProjectSheet(
                onCreatedLocal: { projectURL in
                    selection = .project(projectURL.path)
                },
                onCreatedCloud: { project in
                    selection = .cloudProject(project.id)
                }
            )
            .environment(app)
        }
        .sheet(item: $editingAgent) { AgentEditorSheet(bot: $0) }
        .alert("Rename chat", isPresented: Binding(
            get: { renamingChat != nil },
            set: { if !$0 { renamingChat = nil } }
        )) {
            TextField("Title", text: $renameDraft)
            Button("Cancel", role: .cancel) { renamingChat = nil }
            Button("Save") {
                if let chat = renamingChat {
                    let title = renameDraft
                    Task { await app.renameConversation(chat, title: title) }
                }
                renamingChat = nil
            }
        }
        .alert("Rename session", isPresented: Binding(
            get: { renamingSession != nil },
            set: { if !$0 { renamingSession = nil } }
        )) {
            TextField("Session title", text: $renameSessionDraft)
            Button("Cancel", role: .cancel) { renamingSession = nil }
            Button("Save") {
                if let sess = renamingSession {
                    app.studioStore.renameSession(id: sess.id, title: renameSessionDraft)
                }
                renamingSession = nil
            }
        }
        .alert(
            "Clear all \(app.plainConversations.count) \(app.plainConversations.count == 1 ? "chat" : "chats")?",
            isPresented: $confirmingClearAllChats
        ) {
            Button("Cancel", role: .cancel) {}
            Button("Clear All", role: .destructive) {
                let targetIDs = Set(app.plainConversations.map(\.id))
                if case .chat(let activeID) = selection, targetIDs.contains(activeID) {
                    selection = .maia
                }
                clearingAllChats = true
                Task {
                    await app.deleteAllPlainConversations()
                    clearingAllChats = false
                }
            }
        } message: {
            Text("This permanently deletes all conversations in Chats. Agents, rooms, and local Code Studio threads are kept.")
        }
        .frame(minWidth: 256)
    }

    @ViewBuilder private var sections: some View {
        // Primary top actions (Chat vs Code clarity)
        Section {
            Button {
                Task {
                    await app.studioStore.createNewChatSession(engineStore: app.engineStore)
                    if let sid = app.studioStore.activeSessionID {
                        selection = .session(sid)
                    } else {
                        selection = .codeStudio
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.accentInk)
                        .frame(width: 18)
                    Text("New Chat")
                        .font(app.studioStore.uiFont(13, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                    Spacer(minLength: 0)
                    Text("⌘N")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(Theme.textMuted)
                }
                .padding(.vertical, 2)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Start a fresh direct Chat session (no coding workspace required)")

            ArchonSidebarRow(selection: $selection)
                .tag(SidebarItem.archon)

            pluginsRow
                .tag(SidebarItem.plugins)
        }

        Section("Local Studio") {
            localEnginesRow
                .tag(SidebarItem.localEngines)
            HStack(spacing: 8) {
                Image(systemName: "cloud.bolt")
                    .font(.system(size: 14))
                    .foregroundStyle(app.colabStore.isConnected ? Theme.accentInk : Theme.textSecondary)
                    .frame(width: 18)
                Text("Google Colab")
                    .font(app.studioStore.uiFont(13, weight: .medium))
                Spacer()
                if !app.recordingMode {
                    if app.colabStore.isShowingIdleWarning {
                        Text(app.colabStore.formattedCountdown)
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(Theme.working)
                        StatusDot(color: Theme.working, size: 6)
                    } else if let conn = app.colabStore.activeConnection {
                        Text(conn.accelerator.rawValue)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(Theme.textMuted)
                        StatusDot(color: Theme.done, size: 6)
                    }
                }
            }
            .padding(.vertical, 2)
            .tag(SidebarItem.googleColab)
            codeStudioRow
                .tag(SidebarItem.codeStudio)
            HStack(spacing: 8) {
                Image(systemName: "photo.on.rectangle")
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 18)
                Text("Media Studio")
                    .font(app.studioStore.uiFont(13, weight: .medium))
                Spacer()
                if !app.recordingMode && app.mediaStore.isDownloadingModel {
                    StatusDot(color: Theme.accentInk, size: 6)
                        .help("Downloading \(app.mediaStore.activeDownloadRepoID ?? "media model") in background")
                }
            }
            .padding(.vertical, 2)
            .tag(SidebarItem.mediaStudio)

            HStack(spacing: 8) {
                Image(systemName: "macwindow.on.rectangle")
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 18)
                Text("Computer Use")
                    .font(app.studioStore.uiFont(13, weight: .medium))
                Spacer()
                if !app.recordingMode {
                    if app.nocaStore.isRunningTask {
                        StatusDot(color: Theme.accentInk, size: 6)
                    } else if app.nocaStore.clusterStatus.isAnyRunning {
                        StatusDot(color: Theme.done, size: 6)
                    }
                }
            }
            .padding(.vertical, 2)
            .tag(SidebarItem.computerUse)
        }

        // Antigravity / Codex session lifecycle: Pinned → Active → Idle with blue unread dots
        let pinned = app.studioStore.pinnedSidebarSessions
        if !pinned.isEmpty {
            Section("Pinned") {
                ForEach(pinned) { session in
                    studioSessionRow(session, group: .pinned)
                        .tag(SidebarItem.session(session.id))
                        .contextMenu { sessionContextMenu(session) }
                }
            }
        }

        let active = app.studioStore.activeSidebarSessions
        if !active.isEmpty {
            Section("Active") {
                ForEach(active) { session in
                    studioSessionRow(session, group: .active)
                        .tag(SidebarItem.session(session.id))
                        .contextMenu { sessionContextMenu(session) }
                }
            }
        }

        let idle = app.studioStore.idleSidebarSessions
        if !idle.isEmpty {
            let visibleIdle = showAllIdleSessions ? idle : Array(idle.prefix(10))
            Section("Idle") {
                ForEach(visibleIdle) { session in
                    studioSessionRow(session, group: .idle)
                        .tag(SidebarItem.session(session.id))
                        .contextMenu { sessionContextMenu(session) }
                }
                if idle.count > 10 {
                    Button {
                        showAllIdleSessions.toggle()
                    } label: {
                        Text(showAllIdleSessions ? "Show fewer" : "Show all \(idle.count) sessions")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Theme.textMuted)
                            .padding(.vertical, 2)
                    }
                    .buttonStyle(.plain)
                }
            }
        }

        let archived = app.studioStore.archivedSidebarSessions
        if !archived.isEmpty {
            Section {
                Button {
                    showArchivedSessions.toggle()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: showArchivedSessions ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Theme.textMuted)
                            .frame(width: 12)
                        Image(systemName: "archivebox")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.textMuted)
                        Text("Archived (\(archived.count))")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Theme.textMuted)
                        Spacer()
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)

                if showArchivedSessions {
                    ForEach(archived) { session in
                        studioSessionRow(session, group: .idle)
                            .tag(SidebarItem.session(session.id))
                            .contextMenu { sessionContextMenu(session) }
                    }
                }
            }
        }

        Section("Projects") {
            ForEach(app.studioStore.cloudProjects) { project in
                cloudProjectRow(project)
                    .tag(SidebarItem.cloudProject(project.id))
                    .contextMenu {
                        Button("New Cloud Run") {
                            Task {
                                await app.studioStore.createNewCloudSession(
                                    for: project,
                                    api: app.signedIn ? app.api : nil,
                                    catalog: app.catalog
                                )
                                selection = .cloudProject(project.id)
                            }
                        }
                        Divider()
                        Button("Remove from Projects", role: .destructive) {
                            let wasSelected = selection == .cloudProject(project.id)
                            Task {
                                await app.studioStore.removeCloudProject(id: project.id)
                                if wasSelected {
                                    selection = .codeStudio
                                }
                            }
                        }
                    }
            }

            let workspaces = app.studioStore.recentWorkspaces
            let visibleWorkspaces = showAllProjects ? workspaces : Array(workspaces.prefix(6))
            ForEach(visibleWorkspaces) { bookmark in
                let projectSessions = app.studioStore.sessions(forWorkspacePath: bookmark.path)
                let isExpanded = expandedProjectPaths.contains(bookmark.path)

                projectRow(bookmark, sessionCount: projectSessions.count, isExpanded: isExpanded)
                    .tag(SidebarItem.project(bookmark.path))
                    .contextMenu {
                        Button("New Coding Session") {
                            Task {
                                await app.studioStore.openWorkspace(bookmark.url, syncSession: false)
                                await app.studioStore.createNewCodeSession(engineStore: app.engineStore)
                                expandedProjectPaths.insert(bookmark.path)
                                if let sid = app.studioStore.activeSessionID {
                                    selection = .session(sid)
                                } else {
                                    selection = .project(bookmark.path)
                                }
                            }
                        }
                        if !projectSessions.isEmpty {
                            Button(isExpanded ? "Collapse Sessions" : "Show \(projectSessions.count) Sessions") {
                                if isExpanded {
                                    expandedProjectPaths.remove(bookmark.path)
                                } else {
                                    expandedProjectPaths.insert(bookmark.path)
                                }
                            }
                        }
                        Button("Reveal in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([bookmark.url])
                        }
                        Divider()
                        Button("Remove from Projects", role: .destructive) {
                            let wasSelected = selection == .project(bookmark.path)
                            Task {
                                await app.studioStore.removeWorkspace(bookmark.url)
                                if wasSelected {
                                    selection = .codeStudio
                                }
                            }
                        }
                    }

                if isExpanded {
                    if projectSessions.isEmpty {
                        Text("No sessions in this project yet")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.textMuted)
                            .padding(.leading, 26)
                            .padding(.vertical, 2)
                    } else {
                        ForEach(projectSessions.prefix(12)) { sess in
                            studioSessionRow(sess, group: sess.pinned ? .pinned : (app.studioStore.isSessionActive(sess) ? .active : .idle))
                                .padding(.leading, 18)
                                .tag(SidebarItem.session(sess.id))
                                .contextMenu { sessionContextMenu(sess) }
                        }
                    }
                }
            }

            if workspaces.count > 6 {
                Button {
                    showAllProjects.toggle()
                } label: {
                    Text(showAllProjects ? "Show fewer projects" : "Show all \(workspaces.count) projects")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Theme.textMuted)
                        .padding(.vertical, 1)
                }
                .buttonStyle(.plain)
            }

            Button {
                creatingProject = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.accentInk)
                        .frame(width: 18)
                    Text("New Project…")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Theme.accentInk)
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)

            Button {
                app.studioStore.pickWorkspaceFolder { url in
                    selection = .project(url.path)
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "folder")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: 18)
                    Text("Open Folder…")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.textSecondary)
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }

        if app.signedIn {
            Section("Agents") {
                AgentRow(
                    name: "Maia",
                    emoji: AgentRef.maia.emoji,
                    color: AgentRef.maia.color,
                    preview: app.maiaBot?.lastMessage?.preview ?? "Your assistant",
                    status: app.status(of: app.maiaBot),
                    unread: app.maiaBot?.unreadCount ?? 0
                )
                .tag(SidebarItem.maia)
                .contextMenu {
                    if let maia = app.maiaBot {
                        Button("Edit Maia…") { editingAgent = maia }
                    }
                }
                ForEach(app.agents) { bot in
                    AgentRow(
                        name: bot.name,
                        emoji: bot.profile?.emoji,
                        color: bot.profile?.color,
                        preview: bot.lastMessage?.preview ?? bot.profile?.tagline ?? bot.role ?? "",
                        status: app.status(of: bot),
                        unread: bot.unreadCount ?? 0,
                        pinned: bot.isPinned
                    )
                    .tag(SidebarItem.agent(bot.id))
                    .contextMenu {
                        Button("Open in New Window") { openWindow(id: "chat", value: ChatRoute(botId: bot.id)) }
                        Button("Edit Agent…") { editingAgent = bot }
                        Button(bot.isPinned ? "Unpin" : "Pin") { Task { await app.togglePinAgent(bot) } }
                        Divider()
                        Button("Delete Agent", role: .destructive) {
                            if selection == .agent(bot.id) { selection = .maia }
                            Task { await app.deleteAgent(bot) }
                        }
                    }
                }
                Button {
                    hiring = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "plus")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.accentInk)
                            .frame(width: 18)
                        Text("Hire or create agent")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(Theme.accentInk)
                        Spacer(minLength: 0)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }

            Section("Rooms") {
                ForEach(app.rooms) { room in
                    AgentRow(
                        name: room.name,
                        emoji: room.emoji,
                        color: room.color,
                        preview: room.lastMessage?.preview ?? "\(room.members?.count ?? 0) agents",
                        status: .idle,
                        unread: room.unreadCount ?? 0
                    )
                    .tag(SidebarItem.room(room.conversationId))
                    .contextMenu {
                        Button("Open in New Window") { openWindow(id: "chat", value: ChatRoute(conversationId: room.conversationId)) }
                        Divider()
                        Button("Delete Room", role: .destructive) {
                            if selection == .room(room.conversationId) { selection = .maia }
                            Task { await app.deleteRoom(room) }
                        }
                    }
                }
                Button {
                    creatingRoom = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "bubble.left.and.bubble.right")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.accentInk)
                            .frame(width: 18)
                        Text("New agent room")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(Theme.accentInk)
                        Spacer(minLength: 0)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }

            Section("Cloud Workspace") {
                Label("New Chat", systemImage: "square.and.pencil").tag(SidebarItem.newChat)
                Label("Harnesses", systemImage: "terminal")
                    .badge(app.recordingMode ? 0 : app.harnessCatalog.sessions.count { $0.state != "closed" })
                    .tag(SidebarItem.harnesses)
                Label("Routines", systemImage: "clock.arrow.circlepath")
                    .badge(app.recordingMode ? 0 : app.routines.count { $0.enabled })
                    .tag(SidebarItem.routines)
                Label("Activity", systemImage: "bell")
                    .badge(app.recordingMode ? 0 : app.unread + app.approvals.count)
                    .tag(SidebarItem.activity)
            }

            let plain = app.plainConversations
            let sorted = plain.sorted { lhs, rhs in
                if lhs.pinned != rhs.pinned { return lhs.pinned }
                return (lhs.updatedAt ?? "") > (rhs.updatedAt ?? "")
            }
            Section {
                ForEach(sorted) { conversation in
                    let detail = conversation.preview.flatMap { $0.isEmpty ? nil : $0 } ?? RelativeDate.past(conversation.updatedAt)
                    ChatRow(title: conversation.title, detail: detail, pinned: conversation.pinned)
                        .tag(SidebarItem.chat(conversation.id))
                        .contextMenu {
                            Button("Open in New Window") { openWindow(id: "chat", value: ChatRoute(conversationId: conversation.id)) }
                            Button("Rename…") {
                                renameDraft = conversation.title ?? ""
                                renamingChat = conversation
                            }
                            Button(conversation.pinned ? "Unpin" : "Pin") {
                                Task { await app.togglePinConversation(conversation) }
                            }
                            Divider()
                            Button("Delete Chat", role: .destructive) {
                                if selection == .chat(conversation.id) { selection = .maia }
                                Task { await app.deleteConversation(conversation) }
                            }
                        }
                }
            } header: {
                HStack(spacing: 6) {
                    Text("Chats")
                    Spacer(minLength: 4)
                    if !plain.isEmpty {
                        Button(clearingAllChats ? "Clearing…" : "Clear All") {
                            confirmingClearAllChats = true
                        }
                        .buttonStyle(.borderless)
                        .textCase(nil)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textMuted)
                        .disabled(clearingAllChats)
                        .help("Delete all \(plain.count) \(plain.count == 1 ? "chat" : "chats")")
                    }
                }
            }
        }
    }

    private func cloudProjectRow(_ project: CloudProjectBookmark) -> some View {
        let isActiveCloud = app.studioStore.executionTarget == .maiaCloud
            && app.studioStore.activeCloudProjectID == project.id
        let activeProgress = app.studioStore.activeCloudRunProgress(for: project)

        return HStack(spacing: 8) {
            Image(systemName: "cloud.fill")
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.accentInk)
                .frame(width: 18)
            Text(project.name)
                .font(.system(size: 13, weight: isActiveCloud ? .medium : .regular))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 4)
            if let progress = activeProgress {
                HStack(spacing: 4) {
                    StatusDot(color: Theme.done, size: 6)
                    Text("Step \(progress.step)/\(progress.maxSteps)")
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(Theme.done)
                        .lineLimit(1)
                }
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(Theme.done.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
                .fixedSize(horizontal: true, vertical: false)
            } else {
                Text("Cloud")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(Theme.textMuted)
                    .lineLimit(1)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Theme.raisedBackground.opacity(0.8), in: RoundedRectangle(cornerRadius: 4))
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        .padding(.vertical, 2)
        .help("cloud://\(project.workspaceSlug) · \(app.api.serverLabel)")
    }

    private func projectRow(_ bookmark: WorkspaceBookmark, sessionCount: Int, isExpanded: Bool) -> some View {
        let isActiveProject = app.studioStore.executionTarget == .thisMac
            && app.studioStore.workspaceURL?.path == bookmark.path
        let branch = app.studioStore.workspaceBranches[bookmark.path]
            ?? (isActiveProject ? app.studioStore.gitStatus.branch : nil)

        return HStack(spacing: 6) {
            Button {
                if isExpanded {
                    expandedProjectPaths.remove(bookmark.path)
                } else {
                    expandedProjectPaths.insert(bookmark.path)
                }
            } label: {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Theme.textMuted)
                    .frame(width: 12, height: 18)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(isExpanded ? "Collapse project sessions" : "Expand project sessions")

            Image(systemName: isActiveProject ? "folder.fill" : "folder")
                .font(.system(size: 13))
                .foregroundStyle(isActiveProject ? Theme.accentInk : Theme.textSecondary)
                .frame(width: 16)
            Text(bookmark.name)
                .font(.system(size: 13, weight: isActiveProject ? .medium : .regular))
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(1)
            Spacer(minLength: 4)
            if sessionCount > 0 {
                Text("\(sessionCount)")
                    .font(.system(size: 10, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textMuted)
            }
            if let branch, !branch.isEmpty {
                Text(branch)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Theme.textMuted)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(Theme.raisedBackground.opacity(0.8), in: RoundedRectangle(cornerRadius: 4))
                    .frame(maxWidth: 46, alignment: .trailing)
            }
            Button {
                Task {
                    await app.studioStore.openWorkspace(bookmark.url, syncSession: false)
                    await app.studioStore.createNewCodeSession(engineStore: app.engineStore)
                    expandedProjectPaths.insert(bookmark.path)
                    if let sid = app.studioStore.activeSessionID {
                        selection = .session(sid)
                    }
                }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Theme.textMuted)
                    .frame(width: 16, height: 16)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("New session in \(bookmark.name)")
        }
        .padding(.vertical, 2)
        .help(app.redactedPath(bookmark.path))
    }

    private var localEnginesRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "cpu")
                .font(.system(size: 14))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 18)
            Text("Local Engines")
                .font(app.studioStore.uiFont(13, weight: .medium))
            Spacer()
            if !app.recordingMode, app.engineStore.availableUpdateCount > 0 {
                StatusDot(color: Theme.working, size: 6)
                    .help("\(app.engineStore.availableUpdateCount) engine update(s) available")
            }
            if !app.recordingMode, app.engineStore.liveCount > 0 {
                HStack(spacing: 4) {
                    StatusDot(color: Theme.done, size: 6)
                    Text("\(app.engineStore.liveCount)")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(Theme.textSecondary)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private var codeStudioRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "chevron.left.forwardslash.chevron.right")
                .font(.system(size: 13))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 18)
            Text("Code Studio")
                .font(app.studioStore.uiFont(13, weight: .medium))
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(1)
            Spacer(minLength: 4)
            if !app.recordingMode && app.studioStore.concurrentActiveCount > 0 {
                HStack(spacing: 4) {
                    StatusDot(color: Theme.done, size: 6)
                    Text("\(app.studioStore.concurrentActiveCount)")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(Theme.textSecondary)
                }
                .help("\(app.studioStore.concurrentActiveCount) coding thread(s) running concurrently")
            } else if !app.broadcastCleanMode, let branch = app.studioStore.sidebarBranchBadge {
                Text(branch)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(Theme.textMuted)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: 48, alignment: .trailing)
            }
            Button {
                Task {
                    await app.studioStore.createNewCodeSession(engineStore: app.engineStore)
                    if let sid = app.studioStore.activeSessionID {
                        selection = .session(sid)
                    } else {
                        selection = .codeStudio
                    }
                }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 18, height: 18)
                    .background(Theme.raisedBackground.opacity(0.75), in: RoundedRectangle(cornerRadius: 4))
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Start a new Code Studio session")
        }
        .padding(.vertical, 2)
    }

    private enum SessionSidebarGroup {
        case pinned, active, idle
    }

    private var pluginsRow: some View {
        let enabledCount = app.installedPlugins.count { $0.enabled && $0.trusted }
        return HStack(spacing: 8) {
            Image(systemName: "puzzlepiece.extension")
                .font(.system(size: 14))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 18)
            Text("Plugins")
                .font(app.studioStore.uiFont(13, weight: .medium))
            Spacer()
            if enabledCount > 0 {
                Text("\(enabledCount)")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Theme.raisedBackground, in: RoundedRectangle(cornerRadius: 4))
            }
        }
        .padding(.vertical, 2)
    }

    private func studioSessionRow(_ session: LocalSession, group: SessionSidebarGroup) -> some View {
        let status = app.studioStore.sessionStatus(for: session)
        let isRunning = status == .running
        let needsApproval = status == .waitingApproval
        let showUnreadBlueDot = !app.recordingMode && (session.hasUnread || needsApproval)
        let isHovered = hoveredSessionID == session.id

        return HStack(spacing: 6) {
            if group == .pinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.accentInk)
                    .frame(width: 12)
            } else if isRunning {
                StatusDot(color: Theme.done, size: 6)
                    .frame(width: 12)
            } else if needsApproval {
                StatusDot(color: Theme.working, size: 6)
                    .frame(width: 12)
            } else if session.mode == .chat {
                Image(systemName: "bubble.left")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.textMuted)
                    .frame(width: 12)
            }

            Text(session.title)
                .font(.system(size: 12.5, weight: showUnreadBlueDot || isRunning ? .medium : .regular))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 4)

            if isHovered {
                HStack(spacing: 2) {
                    Button {
                        app.studioStore.setSessionArchived(session.id, archived: !session.archived)
                    } label: {
                        Image(systemName: session.archived ? "tray.and.arrow.up" : "archivebox")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.textSecondary)
                            .frame(width: 20, height: 20)
                            .background(Theme.raisedBackground.opacity(0.9), in: RoundedRectangle(cornerRadius: 4))
                    }
                    .buttonStyle(.plain)
                    .help(session.archived ? "Restore Conversation" : "Archive Conversation")

                    Menu {
                        sessionContextMenu(session)
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.textSecondary)
                            .frame(width: 20, height: 20)
                            .contentShape(.rect)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Session actions")
                }
            } else if showUnreadBlueDot {
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 7, height: 7)
                    .help(needsApproval ? "Waiting for tool approval" : "Unread reply")
            } else if isRunning {
                Text("Live")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.done)
            } else {
                Text(compactRelativeAge(session.updatedAt))
                    .font(.system(size: 10.5, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textMuted)
            }
        }
        .padding(.vertical, 2)
        .contentShape(.rect)
        .onHover { hovering in
            if hovering {
                hoveredSessionID = session.id
            } else if hoveredSessionID == session.id {
                hoveredSessionID = nil
            }
        }
        .help(session.workspacePath.map { "\(session.title) · \(URL(fileURLWithPath: $0).lastPathComponent)" } ?? session.title)
    }

    @ViewBuilder
    private func sessionContextMenu(_ session: LocalSession) -> some View {
        Button {
            renameSessionDraft = session.title
            renamingSession = session
        } label: {
            Label("Rename", systemImage: "pencil")
        }

        Button {
            app.studioStore.togglePinSession(session.id)
        } label: {
            Label(session.pinned ? "Unpin" : "Pin", systemImage: session.pinned ? "pin.slash" : "pin")
        }

        Button {
            app.studioStore.toggleUnreadSession(session.id)
        } label: {
            Label(session.hasUnread ? "Mark Read" : "Mark Unread", systemImage: "text.bubble")
        }

        Divider()

        Button {
            app.studioStore.exportSessionAsMarkdown(session.id)
        } label: {
            Label("Export Chat (.md)…", systemImage: "square.and.arrow.down")
        }

        Menu {
            Button("Copy Transcript (Markdown)") {
                app.studioStore.copySessionTranscript(session.id)
            }
            Button("Copy Last Reply") {
                app.studioStore.copyLastAssistantReply(session.id)
            }
            if let path = session.workspacePath, !path.isEmpty {
                Button("Copy Project Path") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(path, forType: .string)
                    app.studioStore.notice = "Copied project path"
                }
            }
        } label: {
            Label("Copy", systemImage: "doc.on.doc")
        }

        Button {
            Task {
                if let forked = await app.studioStore.forkSession(session.id) {
                    selection = .session(forked.id)
                }
            }
        } label: {
            Label("Fork", systemImage: "arrow.triangle.branch")
        }

        Button {
            Task {
                if let split = await app.studioStore.splitSession(session.id) {
                    selection = .session(split.id)
                }
            }
        } label: {
            Label("Split", systemImage: "rectangle.split.2x1")
        }

        if app.studioStore.isSessionActive(session) {
            Divider()
            Button {
                app.studioStore.stopSessionRun(sessionID: session.id)
            } label: {
                Label("Stop Run", systemImage: "stop.circle")
            }
        }

        Divider()

        Button {
            app.studioStore.setSessionArchived(session.id, archived: !session.archived)
        } label: {
            Label(session.archived ? "Unarchive" : "Archive", systemImage: session.archived ? "tray.and.arrow.up" : "archivebox")
        }

        Button(role: .destructive) {
            let wasSelected = selection == .session(session.id)
            Task {
                await app.studioStore.deleteSession(session)
                if wasSelected {
                    selection = .codeStudio
                }
            }
        } label: {
            Label("Delete", systemImage: "trash")
        }
    }

    private func compactRelativeAge(_ date: Date) -> String {
        let elapsed = max(0, Int(Date().timeIntervalSince(date)))
        if elapsed < 60 { return "now" }
        if elapsed < 3_600 { return "\(elapsed / 60)m" }
        if elapsed < 86_400 { return "\(elapsed / 3_600)h" }
        let days = elapsed / 86_400
        if days < 30 { return "\(days)d" }
        return "\(days / 30)mo"
    }

    private var settingsFooterRow: some View {
        Button {
            app.openSettings(tab: .account)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "gearshape")
                    .font(.system(size: 13.5))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 18)
                Text("Settings")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 4)
                Text("⌘,")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(Theme.textMuted)
            }
            .padding(.horizontal, Theme.space3)
            .padding(.vertical, 7)
            .background(hoveringSettings ? Theme.raisedBackground : Color.clear)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hoveringSettings = $0 }
        .help("Open MaiaChat Settings (Account, MaiaChat Cloud, API Keys, Appearance, Local API Server) · ⌘,")
    }

    private var appearanceButton: some View {
        Button {
            app.toggleDarkMode()
        } label: {
            Image(systemName: app.appearance.iconName)
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 24, height: 24)
        }
        .buttonStyle(.borderless)
        .help("Appearance: \(app.appearance.title) (click to switch · ⌘⇧D)")
    }

    @ViewBuilder private var footerBar: some View {
        VStack(spacing: 0) {
            Divider().overlay(Theme.hairline)
            if !app.signedIn {
                let loadedCount = app.engineStore.totalLoadedLocalModelCount
                HStack(alignment: .center, spacing: Theme.space2) {
                    Button {
                        showMemoryPopover.toggle()
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                StatusDot(color: app.engineStore.liveCount > 0 ? Theme.done : Theme.accent, size: 6)
                                Text(loadedCount > 0 ? "Local Studio · \(loadedCount) loaded" : "Local Studio")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(Theme.textPrimary)
                                    .lineLimit(1)
                            }
                            Text("\(app.engineStore.memory.compactBadgeText) UMA")
                                .font(.system(size: 11, weight: .regular, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(Theme.textSecondary)
                                .lineLimit(1)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .help("Click to inspect memory usage and load or eject local models")
                    .popover(isPresented: $showMemoryPopover, arrowEdge: .trailing) {
                        LoadedModelsPopover(dismiss: { showMemoryPopover = false })
                            .environment(app)
                    }
                    Spacer(minLength: 4)
                    appearanceButton
                    Button("Sign in") { app.presentingSignIn = true }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                .padding(.horizontal, Theme.space3)
                .padding(.vertical, 8)
                .background(Theme.sidebarBackground)
            } else if app.offline {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Label("Offline · \(app.api.serverLabel)", systemImage: "wifi.slash")
                            .font(.callout)
                            .foregroundStyle(Theme.danger)
                        Spacer()
                        appearanceButton
                    }
                    Button("Retry") { Task { await app.refresh() } }
                        .controlSize(.small)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Theme.space3)
                .padding(.vertical, 8)
                .background(Theme.sidebarBackground)
            } else if app.isCustomServer {
                HStack(spacing: 6) {
                    Label(app.api.serverLabel, systemImage: "server.rack")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                    Spacer()
                    appearanceButton
                }
                .padding(.horizontal, Theme.space3)
                .padding(.vertical, 8)
                .background(Theme.sidebarBackground)
            } else {
                let loadedCount = app.engineStore.totalLoadedLocalModelCount
                HStack(spacing: 8) {
                    Button {
                        showMemoryPopover.toggle()
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                StatusDot(color: app.engineStore.liveCount > 0 ? Theme.done : Theme.textMuted, size: 6)
                                Text(
                                    loadedCount > 0
                                        ? "\(app.engineStore.memory.compactBadgeText) UMA · \(loadedCount) loaded"
                                        : "\(app.engineStore.memory.compactBadgeText) UMA"
                                )
                                    .font(.system(size: 11, design: .monospaced))
                                    .monospacedDigit()
                                    .foregroundStyle(Theme.textSecondary)
                                    .lineLimit(1)
                            }
                            if let wallet = app.cloudWallet {
                                Text(wallet.formattedBalance)
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .monospacedDigit()
                                    .foregroundStyle(Theme.accentInk)
                                    .lineLimit(1)
                            }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .help("Click to inspect memory usage and load or eject local models")
                    .popover(isPresented: $showMemoryPopover, arrowEdge: .trailing) {
                        LoadedModelsPopover(dismiss: { showMemoryPopover = false })
                            .environment(app)
                    }
                    Spacer()
                    appearanceButton
                }
                .padding(.horizontal, Theme.space3)
                .padding(.vertical, 8)
                .background(Theme.sidebarBackground)
            }
            Divider().overlay(Theme.hairline)
            settingsFooterRow
                .background(Theme.sidebarBackground)
        }
    }

    @ViewBuilder private var searchResults: some View {
        Section("Results") {
            if !app.signedIn {
                let matching = app.studioStore.sessions.filter {
                    $0.title.localizedCaseInsensitiveContains(query) || $0.previewText.localizedCaseInsensitiveContains(query)
                }
                if matching.isEmpty {
                    Text("No local threads match “\(query)”").foregroundStyle(.secondary)
                }
                ForEach(matching) { session in
                    Button {
                        app.studioStore.selectSession(session)
                        selection = .codeStudio
                        query = ""
                    } label: {
                        ChatRow(title: session.title, detail: session.previewText)
                    }
                    .buttonStyle(.plain)
                }
            } else if let searchError {
                Text(searchError).foregroundStyle(.secondary)
            } else if results.isEmpty {
                Text("No chats match “\(query)”").foregroundStyle(.secondary)
            } else {
                ForEach(results) { hit in
                    ChatRow(title: hit.title, detail: hit.snippet ?? RelativeDate.past(hit.updatedAt))
                        .tag(SidebarItem.chat(hit.id))
                }
            }
        }
    }

    private func search() async {
        guard app.signedIn else { return }
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        do {
            results = try await app.search(text)
            searchError = nil
        } catch {
            searchError = "Search failed: \(error.localizedDescription)"
        }
    }
}

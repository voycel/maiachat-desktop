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
    @ViewState private var confirmingClearAllChats = false
    @ViewState private var clearingAllChats = false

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
        Section {
            ArchonSidebarRow(selection: $selection)
                .tag(SidebarItem.archon)
        }

        Section("Local Studio") {
            localEnginesRow
                .tag(SidebarItem.localEngines)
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

            ForEach(app.studioStore.recentWorkspaces) { bookmark in
                projectRow(bookmark)
                    .tag(SidebarItem.project(bookmark.path))
                    .contextMenu {
                        Button("New Coding Thread") {
                            Task {
                                await app.studioStore.openWorkspace(bookmark.url, syncSession: false)
                                await app.studioStore.createNewSession(engineStore: app.engineStore)
                                selection = .project(bookmark.path)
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

    private func projectRow(_ bookmark: WorkspaceBookmark) -> some View {
        let isActiveProject = app.studioStore.executionTarget == .thisMac
            && app.studioStore.workspaceURL?.path == bookmark.path
        let branch = app.studioStore.workspaceBranches[bookmark.path]
            ?? (isActiveProject ? app.studioStore.gitStatus.branch : nil)

        return HStack(spacing: 8) {
            Image(systemName: isActiveProject ? "folder.fill" : "folder")
                .font(.system(size: 13))
                .foregroundStyle(isActiveProject ? Theme.accentInk : Theme.textSecondary)
                .frame(width: 18)
            Text(bookmark.name)
                .font(.system(size: 13, weight: isActiveProject ? .medium : .regular))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 4)
            if let branch, !branch.isEmpty {
                Text(branch)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(Theme.textMuted)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Theme.raisedBackground.opacity(0.8), in: RoundedRectangle(cornerRadius: 4))
                    .frame(maxWidth: 84, alignment: .trailing)
            }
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
            Spacer()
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
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.textMuted)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: 88, alignment: .trailing)
            }
        }
        .padding(.vertical, 2)
    }

    private var appearanceButton: some View {
        Button {
            app.toggleDarkMode()
        } label: {
            Image(systemName: app.appearance.iconName)
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 22, height: 22)
        }
        .buttonStyle(.borderless)
        .help("Appearance: \(app.appearance.title) (click to switch · ⌘⇧D)")
    }

    @ViewBuilder private var footerBar: some View {
        VStack(spacing: 0) {
            Divider().overlay(Theme.hairline)
            if !app.signedIn {
                HStack(alignment: .center, spacing: Theme.space2) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            StatusDot(color: app.engineStore.liveCount > 0 ? Theme.done : Theme.accent, size: 6)
                            Text("Local Studio")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Theme.textPrimary)
                        }
                        Text("\(app.engineStore.memory.compactBadgeText) UMA")
                            .font(.system(size: 11, weight: .regular, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    appearanceButton
                    Button("Sign in") { app.presentingSignIn = true }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                .padding(.horizontal, Theme.space3)
                .padding(.vertical, 10)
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
                    HStack(spacing: 8) {
                        Button("Retry") { Task { await app.refresh() } }
                            .controlSize(.small)
                        Button("Settings") { app.openSettings(tab: .account) }
                            .controlSize(.small)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(Theme.sidebarBackground)
            } else if app.isCustomServer {
                HStack(spacing: 6) {
                    Label(app.api.serverLabel, systemImage: "server.rack")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                    Spacer()
                    appearanceButton
                    Button("Settings") { app.openSettings(tab: .account) }
                        .buttonStyle(.link)
                        .font(.caption)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Theme.sidebarBackground)
            } else {
                HStack(spacing: 8) {
                    StatusDot(color: app.engineStore.liveCount > 0 ? Theme.done : Theme.textMuted, size: 6)
                    Text("\(app.engineStore.memory.compactBadgeText) UMA")
                        .font(.system(size: 11, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                    Spacer()
                    appearanceButton
                    Button {
                        app.openSettings(tab: .account)
                    } label: {
                        Image(systemName: "gearshape")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .buttonStyle(.borderless)
                    .help("Settings")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Theme.sidebarBackground)
            }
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

import AppKit
import MaiaCore
import SwiftUI

/// A chat with Maia, a hired agent, or a multi-agent room: messages, live progress,
/// approvals, interactive question/secret cards, searchable model picker, Side Chat,
/// docked Cloud Computer pane, and live UMA/speed telemetry.
struct ChatView: View {
    @Bindable var chat: ChatModel
    @Environment(AppModel.self) private var app
    @Environment(\.openWindow) private var openWindow
    /// The green ring shows for two seconds after a reply finishes.
    @ViewState private var justFinished = false
    @ViewState private var showSideChat = false
    @ViewState private var showDockedComputer = false
    @ViewState private var showMemoryPopover = false
    @ViewState private var sideChatQuote = ""
    @ViewState private var isSelectingMessages = false
    @ViewState private var selectedMessageIDs: Set<String> = []
    @ViewState private var lastSelectedMessageID: String?

    /// Maia's quick actions; a prompt ending in a space is filled in for the user to finish.
    private static let quickActions = [
        ("Plan my day", "Plan my day. Ask me what's on first if you don't know."),
        ("Summarise a link", "Summarise this link for me: "),
        ("Set a reminder", "Remind me "),
    ]

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                if isSelectingMessages && !chat.messages.isEmpty {
                    chatSelectionToolbar
                    Divider().overlay(Theme.hairline)
                }
                if chat.messages.isEmpty && !chat.loading {
                    empty
                } else {
                    messages
                }
                VStack(spacing: 10) {
                    if let approval = chat.approval {
                        ApprovalCard(approval: approval) { chat.decide(approve: $0) }
                    }
                    if !chat.pendingSecrets.isEmpty || !chat.pendingQuestions.isEmpty {
                        ChatActiveCardsView(chat: chat)
                    }
                    Composer(chat: chat, placeholder: chat.agent.isRoom ? "Message \(chat.agent.name) (@mention an agent)" : "Message \(chat.agent.name)")
                }
                .frame(maxWidth: 820)
                .padding([.horizontal, .bottom], 16)
            }
            .overlay(alignment: .bottom) { NoticeBar(text: $chat.notice).padding(.bottom, 90) }

            if showDockedComputer, let computer {
                Divider().overlay(Theme.hairline)
                VStack(spacing: 0) {
                    HStack {
                        Text("\(computer.name)'s Computer")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.textPrimary)
                        Spacer()
                        Button {
                            openWindow(id: "computer", value: computer)
                        } label: {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 11))
                        }
                        .buttonStyle(.borderless)
                        .help("Pop out into separate window")

                        Button {
                            showDockedComputer = false
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 11))
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(Theme.textMuted)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Theme.cardBackground)
                    Divider().overlay(Theme.hairline)
                    ComputerView(route: computer, isEmbedded: true)
                        .id(computer.computerId)
                }
                .frame(width: 440)
            }

            if showSideChat {
                Divider().overlay(Theme.hairline)
                SideChatView(
                    quotedText: sideChatQuote,
                    threadTitle: chat.title ?? chat.agent.name,
                    modelId: chat.model,
                    onClose: { showSideChat = false }
                )
            }
        }
        .background(Theme.windowBackground)
        .navigationTitle(chat.title ?? chat.agent.name)
        .navigationSubtitle(subtitle)
        .toolbar { toolbar }
        .task(id: chat.conversationId) {
            isSelectingMessages = false
            selectedMessageIDs = []
            lastSelectedMessageID = nil
            await chat.load()
        }
        .task(id: app.catalog.usable.count) {
            if chat.model == nil { chat.model = app.defaultModel(for: app.bots.first { $0.id == chat.agent.botId }) }
        }
        .onChange(of: chat.streaming) { _, streaming in
            if !streaming { justFinished = true }
        }
        .task(id: justFinished) {
            guard justFinished else { return }
            try? await Task.sleep(for: .seconds(2))
            justFinished = false
        }
    }

    private var subtitle: String {
        if let step = chat.liveStep { return step }
        if chat.agent.isRoom {
            if let room = app.rooms.first(where: { $0.conversationId == chat.conversationId }),
               let members = room.members, !members.isEmpty {
                return members.compactMap { $0.handle.map { "@\($0)" } ?? $0.name }.joined(separator: " · ")
            }
            return "Agent room"
        }
        return chat.agent.botId == nil ? "Your assistant" : chat.agent.name
    }

    private var status: AgentAvatar.Status {
        if chat.approval != nil || !chat.pendingSecrets.isEmpty || !chat.pendingQuestions.isEmpty { return .needsYou }
        if chat.streaming { return .working }
        if chat.lastReply?.error != nil && justFinished { return .blocked }
        return justFinished ? .done : .idle
    }

    private var messages: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                if chat.loading { ProgressView().frame(maxWidth: .infinity) }
                ForEach(chat.messages) { message in row(message) }
            }
            .frame(maxWidth: 820)
            .padding(20)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.bottom)
    }

    private func row(_ message: ChatMessage) -> MessageView {
        let last = message.id == chat.messages.last?.id
        return MessageView(
            message: message,
            agent: chat.agent,
            working: last && chat.streaming,
            regenerate: last && !message.isUser && !chat.streaming ? { chat.regenerate() } : nil,
            openSideChat: !message.isUser && !message.text.isEmpty ? {
                sideChatQuote = message.text
                showSideChat = true
            } : nil,
            isSelecting: isSelectingMessages,
            isSelected: selectedMessageIDs.contains(message.id),
            onToggleSelect: { toggleSelection(for: message.id) },
            onStartSelecting: {
                withAnimation(.easeOut(duration: 0.14)) {
                    isSelectingMessages = true
                    toggleSelection(for: message.id)
                }
            }
        )
    }

    private var selectedChatMessages: [ChatMessage] {
        chat.messages.filter { selectedMessageIDs.contains($0.id) }
    }

    private var agentMessageCount: Int {
        chat.messages.count { !$0.isUser && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private var chatSelectionToolbar: some View {
        let selectedCount = selectedChatMessages.count
        let lastN = min(5, max(1, agentMessageCount))
        return HStack(spacing: Theme.space2) {
            Image(systemName: "checklist")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Theme.accentInk)
            Text("\(selectedCount) selected")
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(Theme.textPrimary)

            Button("Last \(lastN) Agent") {
                let ids = chat.messages
                    .filter { !$0.isUser && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                    .map(\.id)
                    .suffix(5)
                selectedMessageIDs = Set(ids)
                lastSelectedMessageID = ids.last
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(agentMessageCount == 0)

            Button("All Agent") {
                let ids = chat.messages
                    .filter { !$0.isUser && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                    .map(\.id)
                selectedMessageIDs = Set(ids)
                lastSelectedMessageID = ids.last
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(agentMessageCount == 0)

            Button("All") {
                let ids = chat.messages.map(\.id)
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
                .foregroundStyle(Theme.textMuted)
            }

            Spacer(minLength: 4)

            Button {
                let subset = selectedChatMessages
                guard !subset.isEmpty else { return }
                let md = exportGenericMarkdown(for: subset, suffix: "\(subset.count) selected")
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(md, forType: .string)
                chat.notice = "Copied \(subset.count) \(subset.count == 1 ? "message" : "messages") to clipboard"
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(selectedCount == 0)

            Button {
                let subset = selectedChatMessages
                guard !subset.isEmpty else { return }
                let md = exportGenericMarkdown(for: subset, suffix: "\(subset.count) selected")
                if let url = ExportFileSaver.saveMarkdownOrText(
                    md,
                    suggestedTitle: "\(chat.title ?? chat.agent.name)-selection",
                    fallbackBaseName: "maiachat-selection",
                    panelTitle: "Save Selected Messages"
                ) {
                    chat.notice = "Saved \(url.lastPathComponent)"
                }
            } label: {
                Label("Save…", systemImage: "square.and.arrow.down")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))
            .disabled(selectedCount == 0)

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
        .background(Theme.accentSubtle.opacity(0.65))
    }

    private func toggleSelection(for id: String) {
        if NSEvent.modifierFlags.contains(.shift),
           let anchorID = lastSelectedMessageID,
           let anchorIdx = chat.messages.firstIndex(where: { $0.id == anchorID }),
           let targetIdx = chat.messages.firstIndex(where: { $0.id == id }) {
            let low = min(anchorIdx, targetIdx)
            let high = max(anchorIdx, targetIdx)
            for idx in low...high {
                selectedMessageIDs.insert(chat.messages[idx].id)
            }
        } else if selectedMessageIDs.contains(id) {
            selectedMessageIDs.remove(id)
        } else {
            selectedMessageIDs.insert(id)
        }
        lastSelectedMessageID = id
    }

    private func exportGenericMarkdown(for subset: [ChatMessage], suffix: String?) -> String {
        if subset.count == 1, let only = subset.first {
            return only.text
        }
        let base = chat.title ?? chat.agent.name
        let title = suffix.map { "\(base) (\($0))" } ?? base
        return ChatTranscriptExporter.exportGenericChatMarkdown(
            title: title,
            messages: subset.map { ($0.isUser, $0.agentName ?? chat.agent.name, $0.text, $0.reasoning) },
            includeReasoning: false
        )
    }

    private var empty: some View {
        let bot = app.bots.first { $0.id == chat.agent.botId }
        let preset = bot.flatMap(app.preset(for:))
        return VStack(spacing: 14) {
            Spacer()
            AgentAvatar(emoji: chat.agent.emoji, color: chat.agent.color, status: status, size: 72)
            Text(chat.agent.name).font(.largeTitle).bold()
            Text(chat.agent.isRoom
                 ? "Collaborate with multiple agents in one room. Use @handle to call a specific agent."
                 : (bot?.profile?.tagline ?? preset?.tagline ?? "Ask anything, or hand me a job to do."))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            HStack {
                if chat.agent.botId == nil && !chat.agent.isRoom {
                    ForEach(Self.quickActions, id: \.0) { label, prompt in
                        Button(label) { start(prompt) }
                    }
                } else if !chat.agent.isRoom {
                    ForEach(preset?.starters ?? [], id: \.self) { starter in
                        Button(starter) { start(starter) }
                    }
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            Spacer()
        }
        .padding()
        .frame(maxWidth: .infinity)
    }

    private func start(_ prompt: String) {
        chat.draft = prompt
        if !prompt.hasSuffix(" ") { chat.send() }
    }

    /// The computer this chat can watch: the one the last reply used, Maia's own, or the hired bot's computer.
    private var computer: ComputerRoute? {
        if let preview = chat.messages.last(where: { $0.computer != nil })?.computer {
            return ComputerRoute(computerId: preview.computerId, name: preview.name)
        }
        if let botId = chat.agent.botId {
            return ComputerRoute(computerId: botId, name: chat.agent.name)
        }
        if let id = app.me?.maiaComputerId {
            return ComputerRoute(computerId: id, name: "Maia")
        }
        return nil
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            AgentAvatar(emoji: chat.agent.emoji, color: chat.agent.color, status: status, size: 26)
        }
        ToolbarItemGroup {
            ModelPickerButton(selectedModelId: $chat.model)

            Button {
                showMemoryPopover.toggle()
            } label: {
                TelemetryHUDView(
                    telemetry: app.studioStore.liveTelemetry,
                    memory: app.engineStore.memory,
                    isStreaming: chat.streaming,
                    compact: true,
                    broadcastMode: app.broadcastCleanMode
                )
            }
            .buttonStyle(.plain)
            .help("Click to inspect memory usage, view loaded models across local engines, and load or eject models")
            .popover(isPresented: $showMemoryPopover, arrowEdge: .bottom) {
                LoadedModelsPopover(dismiss: { showMemoryPopover = false })
                    .environment(app)
            }

            if computer != nil {
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        showDockedComputer.toggle()
                        if showDockedComputer { showSideChat = false }
                    }
                } label: {
                    Label("Dock Computer", systemImage: showDockedComputer ? "desktopcomputer.and.arrow.down" : "desktopcomputer")
                }
                .help("Dock or hide the bot's live Cloud Computer beside this chat")
            }

            Button("Side Chat", systemImage: "sidebar.right") {
                if !showSideChat, let text = chat.lastReply?.text, !text.isEmpty {
                    sideChatQuote = text
                }
                withAnimation(.easeOut(duration: 0.16)) {
                    showSideChat.toggle()
                    if showSideChat { showDockedComputer = false }
                }
            }
            .help("Open ephemeral Side Chat without polluting this thread")

            Menu {
                Button {
                    let md = ChatTranscriptExporter.exportGenericChatMarkdown(
                        title: chat.title ?? chat.agent.name,
                        messages: chat.messages.map { ($0.isUser, $0.agentName ?? chat.agent.name, $0.text, $0.reasoning) },
                        includeReasoning: false
                    )
                    if let url = ExportFileSaver.saveMarkdownOrText(
                        md,
                        suggestedTitle: chat.title ?? chat.agent.name,
                        fallbackBaseName: "maiachat-chat",
                        panelTitle: "Export Chat as Markdown"
                    ) {
                        chat.notice = "Exported \(url.lastPathComponent)"
                    }
                } label: {
                    Label("Export Chat (.md)…", systemImage: "square.and.arrow.down")
                }

                Button {
                    let md = ChatTranscriptExporter.exportGenericChatMarkdown(
                        title: chat.title ?? chat.agent.name,
                        messages: chat.messages.map { ($0.isUser, $0.agentName ?? chat.agent.name, $0.text, $0.reasoning) },
                        includeReasoning: false
                    )
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(md, forType: .string)
                    chat.notice = "Copied entire chat as Markdown"
                } label: {
                    Label("Copy Entire Chat (Markdown)", systemImage: "doc.on.doc")
                }

                Divider()

                Button {
                    withAnimation(.easeOut(duration: 0.14)) {
                        isSelectingMessages.toggle()
                        if !isSelectingMessages {
                            selectedMessageIDs = []
                            lastSelectedMessageID = nil
                        }
                    }
                } label: {
                    Label(isSelectingMessages ? "Exit Message Selection" : "Select Messages…", systemImage: "checklist")
                }

                if agentMessageCount > 0 {
                    let count = min(5, agentMessageCount)
                    Button {
                        let subset = Array(chat.messages.filter { !$0.isUser && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.suffix(count))
                        let md = exportGenericMarkdown(for: subset, suffix: "Last \(subset.count) agent")
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(md, forType: .string)
                        chat.notice = "Copied last \(subset.count) agent \(subset.count == 1 ? "message" : "messages")"
                    } label: {
                        Label("Copy Last \(count) Agent \(count == 1 ? "Message" : "Messages")", systemImage: "doc.on.doc")
                    }

                    Button {
                        let subset = Array(chat.messages.filter { !$0.isUser && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.suffix(count))
                        let md = exportGenericMarkdown(for: subset, suffix: "Last \(subset.count) agent")
                        if let url = ExportFileSaver.saveMarkdownOrText(
                            md,
                            suggestedTitle: "\(chat.title ?? chat.agent.name)-last-\(subset.count)-agent",
                            fallbackBaseName: "maiachat-agent-messages",
                            panelTitle: "Save Last \(subset.count) Agent Messages"
                        ) {
                            chat.notice = "Saved \(url.lastPathComponent)"
                        }
                    } label: {
                        Label("Save Last \(count) Agent \(count == 1 ? "Message" : "Messages") (.md)…", systemImage: "square.and.arrow.down")
                    }
                }
            } label: {
                Label("Export", systemImage: "square.and.arrow.up")
            }
            .disabled(chat.messages.isEmpty)
            .help("Export or copy the entire chat as Markdown")

            if let computer {
                Button("Open Computer Window", systemImage: "macwindow") {
                    openWindow(id: "computer", value: computer)
                }
                .help("Open \(computer.name)'s computer in its own window")
            }

            Button("Open in New Window", systemImage: "macwindow.badge.plus") {
                openWindow(id: "chat", value: ChatRoute(conversationId: chat.conversationId, botId: chat.agent.botId))
            }
            .disabled(chat.conversationId == nil && chat.agent.botId == nil)
            .help("Open this chat in its own window")
        }
    }
}

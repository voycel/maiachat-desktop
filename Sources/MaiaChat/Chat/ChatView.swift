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
    @ViewState private var sideChatQuote = ""

    /// Maia's quick actions; a prompt ending in a space is filled in for the user to finish.
    private static let quickActions = [
        ("Plan my day", "Plan my day. Ask me what's on first if you don't know."),
        ("Summarise a link", "Summarise this link for me: "),
        ("Set a reminder", "Remind me "),
    ]

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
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
        .task(id: chat.conversationId) { await chat.load() }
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
            } : nil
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

            TelemetryHUDView(
                telemetry: app.studioStore.liveTelemetry,
                memory: app.engineStore.memory,
                isStreaming: chat.streaming,
                compact: true,
                broadcastMode: app.broadcastCleanMode
            )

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

import SwiftUI

/// The ⌥Space and menu-bar panel: ask Maia something without opening the main window.
struct QuickAskView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        let chat = app.quickAsk
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                AgentAvatar(emoji: chat.agent.emoji, color: chat.agent.color,
                            status: chat.approval != nil ? .needsYou : chat.streaming ? .working : .idle, size: 24)
                Text(chat.liveStep ?? "Ask Maia").font(app.studioStore.uiFont(14, weight: .semibold))
                Spacer()
                Button("New Question", systemImage: "square.and.pencil") { app.newQuickAsk() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .disabled(chat.messages.isEmpty || chat.streaming)
                    .help("Start a new question")
            }
            if !app.signedIn {
                VStack(alignment: .leading, spacing: 8) {
                    Text(app.localMode
                         ? "Running in Local Studio mode. Open Code Studio for direct local model chat, or sign in for Cloud Quick Ask."
                         : "Sign in to MaiaChat or enter Local Studio in the main window.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        Button("Open Code Studio") {
                            app.enterLocalStudio(destination: .codeStudio)
                            app.show(.codeStudio)
                            dismissWindow(id: "quick-ask")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        Button("Sign in") {
                            app.presentingSignIn = true
                            app.show(.localEngines)
                            dismissWindow(id: "quick-ask")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            } else {
                // Some models open with blank lines, which would use up the three-line preview.
                if let reply = chat.lastReply, case let text = reply.text.trimmingCharacters(in: .whitespacesAndNewlines),
                   !text.isEmpty || reply.error != nil {
                    Text(reply.error ?? text)
                        .lineLimit(3)
                        .foregroundStyle(reply.error == nil ? Theme.textPrimary : Theme.danger)
                        .textSelection(.enabled)
                    if chat.approval != nil {
                        Text("Maia needs your approval to run a command.").foregroundStyle(Theme.needsYou)
                    }
                }
                Composer(chat: chat, placeholder: "Ask Maia")
                if !app.broadcastCleanMode, let notice = chat.notice { Text(notice).font(.callout).foregroundStyle(.secondary) }
                if chat.conversationId != nil {
                    Button("Open in Window") {
                        if let id = chat.conversationId { openWindow(id: "chat", value: ChatRoute(conversationId: id)) }
                        dismissWindow(id: "quick-ask")
                    }
                    .buttonStyle(.link)
                }
            }
        }
        .padding(16)
        .frame(width: 440)
        .background(Theme.cardBackground)
        .onAppear { app.openWindow = openWindow }
    }
}

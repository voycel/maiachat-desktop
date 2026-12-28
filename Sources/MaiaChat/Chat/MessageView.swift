import AppKit
import MaiaCore
import SwiftUI

/// One message: the user's on the right in a bubble, the agent's on the left under its avatar and name.
struct MessageView: View {
    let message: ChatMessage
    let agent: AgentRef
    /// The reply still streaming in.
    let working: Bool
    /// Only the latest reply can be regenerated.
    let regenerate: (() -> Void)?
    /// Opens an ephemeral side-chat seeded with this reply.
    var openSideChat: (() -> Void)? = nil
    var isSelecting: Bool = false
    var isSelected: Bool = false
    var onToggleSelect: (() -> Void)? = nil
    var onStartSelecting: (() -> Void)? = nil
    @Environment(AppModel.self) private var app
    @ViewState private var showReasoning = false
    @ViewState private var copied = false

    var body: some View {
        if message.isUser { user } else { reply }
    }

    private var user: some View {
        HStack(alignment: .top, spacing: 8) {
            if isSelecting {
                Button { onToggleSelect?() } label: {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 15))
                        .foregroundStyle(isSelected ? Theme.accent : Theme.textMuted)
                        .padding(.top, 10)
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 80)
            VStack(alignment: .trailing, spacing: 6) {
                if !message.images.isEmpty {
                    HStack {
                        ForEach(Array(message.images.enumerated()), id: \.offset) { _, image in
                            Image(nsImage: image)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                                .frame(width: 120, height: 90)
                                .clipShape(.rect(cornerRadius: Theme.controlRadius))
                                .accessibilityLabel("Attached image")
                        }
                    }
                }
                if !message.text.isEmpty {
                    Text(message.text)
                        .textSelection(.enabled)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Theme.userBubble, in: .rect(cornerRadius: Theme.bubbleRadius))
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.bubbleRadius)
                                .strokeBorder(isSelected ? Theme.accent : Color.clear, lineWidth: 1.25)
                        )
                }
            }
            .frame(maxWidth: 560, alignment: .trailing)
        }
    }

    private var reply: some View {
        HStack(alignment: .top, spacing: 12) {
            if isSelecting {
                Button { onToggleSelect?() } label: {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 15))
                        .foregroundStyle(isSelected ? Theme.accent : Theme.textMuted)
                        .padding(.top, 8)
                }
                .buttonStyle(.plain)
            }
            AgentAvatar(emoji: agent.emoji, color: agent.color, status: working ? .working : .idle)
            VStack(alignment: .leading, spacing: 8) {
                Text(message.agentName ?? agent.name).font(.headline)
                if !message.reasoning.isEmpty {
                    DisclosureGroup("Thinking", isExpanded: $showReasoning) {
                        Text(message.reasoning).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    .foregroundStyle(.secondary)
                }
                if !message.tools.isEmpty { ToolStepsView(tools: message.tools, working: working) }
                if !message.text.isEmpty {
                    MarkdownView(text: message.text)
                } else if working {
                    ProgressView().controlSize(.small).accessibilityLabel("\(agent.name) is working")
                }
                if let computer = message.computer { ComputerCard(preview: computer) }
                if let error = message.error {
                    errorView(error)
                }
                if !working && !message.text.isEmpty { actions }
            }
            .frame(maxWidth: 720, alignment: .leading)
            .padding(isSelected ? 10 : 0)
            .background(
                isSelected ? Theme.accentSubtle.opacity(0.35) : Color.clear,
                in: RoundedRectangle(cornerRadius: Theme.cardRadius)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.cardRadius)
                    .strokeBorder(isSelected ? Theme.accent : Color.clear, lineWidth: 1.25)
            )
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private func errorView(_ error: String) -> some View {
        if APIError.isCredentialMessage(error) {
            VStack(alignment: .leading, spacing: 8) {
                Label("Model needs an API key or subscription", systemImage: "key.fill")
                    .font(.headline)
                    .foregroundStyle(Theme.needsYou)
                Text(error)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                HStack(spacing: 8) {
                    Button("Add API Key…") { app.openSettings(tab: .apiKeys) }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    Button("Connect Subscription…") { app.openSettings(tab: .subscriptions) }
                        .controlSize(.small)
                    if let regenerate {
                        Button("Try Again", action: regenerate)
                            .controlSize(.small)
                    }
                }
            }
            .padding(12)
            .background(Theme.needsYou.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.controlRadius))
            .overlay(RoundedRectangle(cornerRadius: Theme.controlRadius).stroke(Theme.needsYou.opacity(0.3)))
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
                if let regenerate {
                    Button("Try Again", systemImage: "arrow.clockwise", action: regenerate)
                        .controlSize(.small)
                }
            }
        }
    }

    private var actions: some View {
        HStack(spacing: 14) {
            Button(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(message.text, forType: .string)
                copied = true
            }
            .foregroundStyle(copied ? Theme.done : .secondary)
            .help("Copy entire message")

            Button("Save…", systemImage: "square.and.arrow.down") {
                let firstLine = message.text.split(whereSeparator: \.isNewline).first.map(String.init) ?? agent.name
                _ = ExportFileSaver.saveMarkdownOrText(
                    message.text,
                    suggestedTitle: firstLine,
                    fallbackBaseName: "maiachat-message",
                    panelTitle: "Save Message"
                )
            }
            .help("Save message as Markdown (.md) or Plain Text (.txt)")

            if let onStartSelecting {
                Button("Select Messages", systemImage: isSelected ? "checkmark.circle.fill" : "checklist", action: onStartSelecting)
                    .foregroundStyle(isSelected ? Theme.accent : .secondary)
                    .help("Select messages to copy or save together")
            }

            ShareLink(item: message.text) { Label("Share", systemImage: "square.and.arrow.up") }
            Button("Read Aloud", systemImage: "speaker.wave.2") { app.readAloud(message.text) }
            if let openSideChat {
                Button("Side Chat", systemImage: "sidebar.right", action: openSideChat)
            }
            if let regenerate { Button("Regenerate", systemImage: "arrow.clockwise", action: regenerate) }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(1.8))
            copied = false
        }
    }
}

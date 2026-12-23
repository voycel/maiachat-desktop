import MaiaCore
import SwiftUI

/// Stateless Side-Chat inspector drawer: ask quick follow-ups about a reply without polluting the main thread.
struct SideChatView: View {
    struct Turn: Identifiable {
        let id = UUID()
        let role: String
        var content: String
    }

    let quotedText: String
    let threadTitle: String?
    let modelId: String?
    let onClose: () -> Void

    @Environment(AppModel.self) private var app
    @ViewState private var turns: [Turn] = []
    @ViewState private var draft = ""
    @ViewState private var streaming = false
    @ViewState private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("Side Chat", systemImage: "sidebar.right").font(.headline)
                Spacer()
                if !turns.isEmpty {
                    Button("Clear") { turns = []; error = nil }.buttonStyle(.borderless).font(.callout)
                }
                Button("Close", systemImage: "xmark") { onClose() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
            }
            .padding(12)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if !quotedText.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Context from main thread").font(.caption).foregroundStyle(.secondary)
                            Text(quotedText)
                                .font(.callout)
                                .lineLimit(5)
                                .foregroundStyle(.secondary)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.quinary, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
                    }

                    if turns.isEmpty {
                        Text("Ask an off-the-record question here. Side chat is ephemeral and never modifies your main conversation.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(.top, 8)
                    }

                    ForEach(turns) { turn in
                        VStack(alignment: turn.role == "user" ? .trailing : .leading, spacing: 4) {
                            Text(turn.role == "user" ? "You" : "Side Chat")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(turn.content)
                                .textSelection(.enabled)
                                .padding(10)
                                .background(
                                    turn.role == "user" ? Theme.userBubble : Color.secondary.opacity(0.12),
                                    in: RoundedRectangle(cornerRadius: Theme.controlRadius)
                                )
                        }
                        .frame(maxWidth: .infinity, alignment: turn.role == "user" ? .trailing : .leading)
                    }

                    if let error {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.callout)
                            .foregroundStyle(.red)
                    }
                }
                .padding(12)
            }

            Divider()

            HStack(spacing: 8) {
                TextField("Ask a side question…", text: $draft, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...4)
                    .onSubmit(send)
                Button("Send", systemImage: "arrow.up.circle.fill") { send() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .font(.title2)
                    .disabled(streaming || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(10)
        }
        .frame(minWidth: 280, idealWidth: 320, maxWidth: 380)
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !streaming else { return }
        draft = ""
        error = nil
        turns.append(Turn(role: "user", content: text))
        let history = turns.map { ["role": $0.role, "content": $0.content] }
        turns.append(Turn(role: "assistant", content: ""))
        let replyIndex = turns.count - 1
        streaming = true

        Task {
            defer { streaming = false }
            var seed: [String: Any] = ["quotedText": String(quotedText.prefix(12_000))]
            if let threadTitle { seed["threadTitle"] = String(threadTitle.prefix(240)) }
            var body: [String: Any] = ["seed": seed, "turns": history]
            if let model = modelId ?? app.defaultModel() { body["modelId"] = model }
            do {
                let bytes = try await app.api.textStream("/api/chat/side-chat", body: body)
                var buffer = Data()
                for try await byte in bytes {
                    buffer.append(byte)
                    if let decoded = String(data: buffer, encoding: .utf8) {
                        turns[replyIndex].content += decoded
                        buffer.removeAll(keepingCapacity: true)
                    }
                }
                if !buffer.isEmpty, let tail = String(data: buffer, encoding: .utf8) {
                    turns[replyIndex].content += tail
                }
            } catch {
                self.error = (error as? APIError)?.message ?? error.localizedDescription
                if turns[replyIndex].content.isEmpty { turns.remove(at: replyIndex) }
            }
        }
    }
}

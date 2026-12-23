import MaiaCore
import SwiftUI

/// Modal sheet for editing an existing agent's instructions, model, avatar, mode, and tool permissions.
struct AgentEditorSheet: View {
    let bot: Bot
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                AgentAvatar(emoji: bot.profile?.emoji, color: bot.profile?.color, size: 30)
                Text("Edit \(bot.name)").font(.title2).bold()
                Spacer()
            }
            .padding()
            Divider()
            AgentEditorForm(editing: bot) { _ in dismiss() }
        }
        .frame(width: 540, height: 580)
    }
}

/// Shared form used for both creating custom agents and editing existing bots.
struct AgentEditorForm: View {
    let editing: Bot?
    let onSaved: (Bot) -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @ViewState private var name = ""
    @ViewState private var emoji = "🤖"
    @ViewState private var color = "blue"
    @ViewState private var role = "assistant"
    @ViewState private var tagline = ""
    @ViewState private var personality = ""
    @ViewState private var modelId: String?
    @ViewState private var mode = "agent"
    @ViewState private var memory = true
    @ViewState private var pinned = false
    @ViewState private var selectedTools: Set<String> = ["web_search", "url_fetch", "computer", "memory"]
    @ViewState private var useAllWorkspaceTools = false
    @ViewState private var saving = false
    @ViewState private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Identity") {
                    HStack {
                        TextField("Name", text: $name, prompt: Text("e.g. Ops Agent"))
                        TextField("Emoji", text: $emoji).frame(width: 56)
                    }
                    HStack {
                        Picker("Color", selection: $color) {
                            ForEach(BotToolCatalog.colors, id: \.self) { Text($0.capitalized).tag($0) }
                        }
                        Picker("Role", selection: $role) {
                            ForEach(BotToolCatalog.roles, id: \.self) { Text($0.capitalized).tag($0) }
                        }
                    }
                    TextField("One-line tagline", text: $tagline, prompt: Text("What this agent owns"))
                }

                Section("Model & Behavior") {
                    HStack {
                        Text("Model")
                        Spacer()
                        ModelPickerButton(selectedModelId: $modelId)
                    }
                    Picker("Mode", selection: $mode) {
                        Text("Agent (can run tools & cloud computer)").tag("agent")
                        Text("Chat only (no tools)").tag("chat")
                    }
                    Toggle("Remember facts across chats (Memory)", isOn: $memory)
                    if editing != nil {
                        Toggle("Pin to top of Agents", isOn: $pinned)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Instructions / Personality").font(.callout).foregroundStyle(.secondary)
                        TextEditor(text: $personality)
                            .font(.body)
                            .frame(minHeight: 90)
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
                    }
                }

                if mode == "agent" {
                    Section("Tool Permissions") {
                        Toggle("Allow every workspace tool", isOn: $useAllWorkspaceTools)
                        if !useAllWorkspaceTools {
                            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 6) {
                                ForEach(BotToolCatalog.common) { tool in
                                    Toggle(isOn: Binding(
                                        get: { selectedTools.contains(tool.id) },
                                        set: { on in if on { selectedTools.insert(tool.id) } else { selectedTools.remove(tool.id) } }
                                    )) {
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(tool.label).font(.callout)
                                            Text(tool.detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                        }
                                    }
                                    .toggleStyle(.checkbox)
                                }
                            }
                        }
                    }
                }

                if let error {
                    Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(saving ? "Saving…" : (editing == nil ? "Create Agent" : "Save Changes")) {
                    save()
                }
                .buttonStyle(.borderedProminent)
                .disabled(saving || name.trimmingCharacters(in: .whitespaces).isEmpty || app.offline)
            }
            .padding()
        }
        .onAppear { populate() }
    }

    private func populate() {
        if let bot = editing {
            name = bot.name
            emoji = bot.profile?.emoji ?? "🤖"
            color = bot.profile?.color ?? "blue"
            role = bot.role ?? "assistant"
            tagline = bot.profile?.tagline ?? ""
            personality = bot.personality ?? ""
            modelId = bot.modelId ?? app.defaultModel(for: bot)
            mode = bot.profile?.mode ?? "agent"
            memory = bot.profile?.memory ?? true
            pinned = bot.isPinned
            let existingTools = bot.profile?.tools ?? []
            useAllWorkspaceTools = existingTools.isEmpty
            selectedTools = existingTools.isEmpty ? Set(["web_search", "url_fetch", "computer", "memory"]) : Set(existingTools)
        } else if modelId == nil {
            modelId = app.defaultModel()
        }
    }

    private func save() {
        saving = true
        error = nil
        let tools = (mode == "chat" || useAllWorkspaceTools) ? [] : Array(selectedTools).sorted()
        Task {
            do {
                let bot: Bot
                if let editing {
                    bot = try await app.updateAgent(
                        editing, name: name, emoji: emoji, color: color, role: role,
                        tagline: tagline, personality: personality, modelId: modelId,
                        mode: mode, tools: tools, memory: memory, pinned: pinned
                    )
                } else {
                    bot = try await app.createAgent(
                        name: name, emoji: emoji, color: color, role: role,
                        tagline: tagline, personality: personality, modelId: modelId,
                        mode: mode, tools: tools, memory: memory
                    )
                }
                onSaved(bot)
            } catch {
                self.error = (error as? APIError)?.message ?? error.localizedDescription
            }
            saving = false
        }
    }
}

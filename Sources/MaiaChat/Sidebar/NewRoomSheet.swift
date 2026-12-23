import MaiaCore
import SwiftUI

/// Create a multi-agent Room where hired agents collaborate using @mentions, lead routing, or auto routing.
struct NewRoomSheet: View {
    @Binding var selection: SidebarItem?
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @ViewState private var name = ""
    @ViewState private var emoji = "💬"
    @ViewState private var color = "blue"
    @ViewState private var selectedIds: Set<String> = []
    @ViewState private var leadId = ""
    @ViewState private var routing = "auto"
    @ViewState private var saving = false
    @ViewState private var error: String?

    private var availableBots: [Bot] { app.bots }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("New Multi-Agent Room").font(.title2).bold().padding()
            Divider()
            Form {
                Section("Room Details") {
                    HStack {
                        TextField("Room name", text: $name, prompt: Text("e.g. Launch War Room"))
                        TextField("Emoji", text: $emoji).frame(width: 56)
                    }
                    Picker("Color", selection: $color) {
                        ForEach(BotToolCatalog.colors, id: \.self) { Text($0.capitalized).tag($0) }
                    }
                    Picker("Who responds?", selection: $routing) {
                        Text("Auto (best matching agent or @mention)").tag("auto")
                        Text("Lead agent (unless @mentioned)").tag("lead")
                        Text("Only when @mentioned").tag("mention")
                    }
                }

                Section("Agents in this Room") {
                    if availableBots.isEmpty {
                        Text("Hire at least one agent first so you can add them to a room.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(availableBots) { bot in
                            Toggle(isOn: Binding(
                                get: { selectedIds.contains(bot.id) },
                                set: { on in
                                    if on { selectedIds.insert(bot.id) } else { selectedIds.remove(bot.id) }
                                    if !selectedIds.contains(leadId) { leadId = selectedIds.first ?? "" }
                                }
                            )) {
                                HStack(spacing: 8) {
                                    AgentAvatar(emoji: bot.profile?.emoji, color: bot.profile?.color, size: 22)
                                    Text(bot.name)
                                    if let handle = bot.handleLabel {
                                        Text(handle).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .toggleStyle(.checkbox)
                        }

                        if !selectedIds.isEmpty {
                            Picker("Lead Agent", selection: $leadId) {
                                ForEach(availableBots.filter { selectedIds.contains($0.id) }) { bot in
                                    Text(bot.name).tag(bot.id)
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
                Button(saving ? "Creating…" : "Create Room") { create() }
                    .buttonStyle(.borderedProminent)
                    .disabled(saving || name.trimmingCharacters(in: .whitespaces).isEmpty || selectedIds.isEmpty || app.offline)
            }
            .padding()
        }
        .frame(width: 480, height: 500)
        .onAppear {
            if selectedIds.isEmpty {
                for bot in availableBots.prefix(2) { selectedIds.insert(bot.id) }
                leadId = availableBots.first?.id ?? ""
            }
        }
    }

    private func create() {
        saving = true
        error = nil
        Task {
            do {
                let ids = availableBots.map(\.id).filter { selectedIds.contains($0) }
                let roomId = try await app.createRoom(
                    name: name, emoji: emoji, color: color,
                    memberIds: ids, leadId: leadId.isEmpty ? ids.first : leadId,
                    routing: routing
                )
                selection = .room(roomId)
                dismiss()
            } catch {
                self.error = (error as? APIError)?.message ?? error.localizedDescription
            }
            saving = false
        }
    }
}

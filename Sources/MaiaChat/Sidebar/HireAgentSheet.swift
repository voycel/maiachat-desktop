import MaiaCore
import SwiftUI

/// Hire a starter agent preset OR create a custom Grok Bot / OpenBot-style agent from scratch.
struct HireAgentSheet: View {
    @Binding var selection: SidebarItem?
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @ViewState private var mode = 0
    @ViewState private var hiring: String?
    @ViewState private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Add an Agent").font(.title2).bold()
                Spacer()
                Picker("Mode", selection: $mode) {
                    Text("Starter Presets").tag(0)
                    Text("Custom Agent").tag(1)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 240)
            }
            .padding()

            if app.offline {
                HStack(spacing: 8) {
                    Image(systemName: "wifi.slash").foregroundStyle(.red)
                    Text("Offline — cannot reach \(app.api.serverLabel). Check your connection or Settings before hiring.")
                        .font(.callout)
                    Spacer()
                    Button("Settings…") {
                        dismiss()
                        app.openSettings(tab: .account)
                    }
                    .controlSize(.small)
                }
                .padding(.horizontal)
                .padding(.vertical, 8)
                .background(Color.red.opacity(0.12))
            }

            if let error {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    Text(error).font(.callout).foregroundStyle(.red)
                    Spacer()
                    Button("Dismiss") { self.error = nil }.buttonStyle(.borderless).font(.callout)
                }
                .padding(.horizontal)
                .padding(.vertical, 8)
                .background(Color.red.opacity(0.1))
            }

            Divider()

            if mode == 0 {
                presetsList
            } else {
                AgentEditorForm(editing: nil) { bot in
                    selection = bot.isMaia ? .maia : .agent(bot.id)
                    dismiss()
                }
            }

            if mode == 0 {
                Divider()
                HStack {
                    Button("Refresh") { Task { await app.loadBots() } }
                    Spacer()
                    Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
                }
                .padding()
            }
        }
        .frame(width: 540, height: 560)
    }

    private var presetsList: some View {
        List(available) { preset in
            HStack(spacing: 12) {
                AgentAvatar(emoji: preset.emoji, color: preset.color, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(preset.name).font(.headline)
                    if let tagline = preset.tagline { Text(tagline).foregroundStyle(.secondary).lineLimit(2) }
                }
                Spacer()
                if hiring == preset.key {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Hire") { hire(preset) }
                        .buttonStyle(.borderedProminent)
                        .disabled(hiring != nil || app.offline)
                }
            }
            .padding(.vertical, 4)
        }
        .overlay {
            if available.isEmpty {
                ContentUnavailableView {
                    Label(app.presets.isEmpty ? "No presets loaded" : "Everyone's already on your team", systemImage: "person.2")
                } description: {
                    Text(app.presets.isEmpty
                         ? "Check your server connection or create a Custom Agent above."
                         : "You can still create a Custom Agent with your own prompt, model, and tools.")
                } actions: {
                    Button("Create Custom Agent") { mode = 1 }
                }
            }
        }
    }

    /// Presets the user hasn't hired yet. Hiring "chief" turns Maia into a bot with its own thread.
    private var available: [Preset] {
        let hired = Set(app.bots.compactMap(\.profile?.presetKey))
        return app.presets.filter { !hired.contains($0.key) }
    }

    private func hire(_ preset: Preset) {
        hiring = preset.key
        error = nil
        Task {
            do {
                let bot = try await app.hire(preset)
                selection = bot.isMaia ? .maia : .agent(bot.id)
                dismiss()
            } catch {
                self.error = "Couldn't hire \(preset.name): \((error as? APIError)?.message ?? error.localizedDescription)"
            }
            hiring = nil
        }
    }
}

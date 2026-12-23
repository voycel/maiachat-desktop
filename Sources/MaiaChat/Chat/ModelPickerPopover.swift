import MaiaCore
import SwiftUI

/// Toolbar button + searchable, provider-grouped popover for picking any usable model
/// (Subscriptions, OpenRouter, Ollama Cloud, direct API keys, or paired/local models).
struct ModelPickerButton: View {
    @Binding var selectedModelId: String?
    @Environment(AppModel.self) private var app
    @ViewState private var presented = false

    private var selectedModel: ModelCatalog.Model? {
        guard let id = selectedModelId else { return app.catalog.defaultModel }
        return app.catalog.models.first { $0.id == id }
    }

    var body: some View {
        Button {
            presented.toggle()
        } label: {
            HStack(spacing: 6) {
                if let model = selectedModel {
                    Text(model.displayName)
                        .lineLimit(1)
                    Text(app.catalog.providerTitle(for: model))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
                } else if app.catalog.usable.isEmpty && !app.catalog.models.isEmpty {
                    Label("Add Model Key", systemImage: "key.fill")
                        .foregroundStyle(Theme.needsYou)
                } else {
                    Text("Choose Model")
                }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: 280)
        }
        .popover(isPresented: $presented, arrowEdge: .bottom) {
            ModelPickerPopover(selectedModelId: $selectedModelId, dismiss: { presented = false })
                .environment(app)
        }
        .help("Choose model (Subscriptions, OpenRouter, Ollama Cloud, API keys, or Local)")
    }
}

struct ModelPickerPopover: View {
    @Binding var selectedModelId: String?
    let dismiss: () -> Void
    @Environment(AppModel.self) private var app
    @ViewState private var query = ""
    @ViewState private var category: ModelCatalog.Category = .all
    @ViewState private var showLocked = false
    @ViewState private var refreshing = false

    private var sections: [ModelCatalog.ProviderSection] {
        app.catalog.sections(query: query, category: category, recent: app.recentModels, includeLocked: showLocked)
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search models (OpenRouter, Ollama Cloud, Claude, GPT…)", text: $query)
                        .textFieldStyle(.plain)
                    if !query.isEmpty {
                        Button("Clear", systemImage: "xmark.circle.fill") { query = "" }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(.quinary, in: RoundedRectangle(cornerRadius: Theme.chipRadius))

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(ModelCatalog.Category.allCases) { item in
                            Button(item.rawValue) { category = item }
                                .buttonStyle(.plain)
                                .font(.callout)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(
                                    category == item ? Theme.accent.opacity(0.2) : Color.secondary.opacity(0.12),
                                    in: RoundedRectangle(cornerRadius: Theme.chipRadius)
                                )
                                .foregroundStyle(category == item ? Theme.accentInk : Theme.textPrimary)
                        }
                    }
                }
            }
            .padding(12)

            Divider()

            if sections.isEmpty {
                VStack(spacing: 10) {
                    Spacer()
                    Image(systemName: app.catalog.usable.isEmpty ? "key.fill" : "magnifyingglass")
                        .font(.title)
                        .foregroundStyle(.secondary)
                    Text(app.catalog.usable.isEmpty ? "No usable models on this account yet" : "No models match this filter")
                        .font(.headline)
                    Text(emptyHelp)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 20)
                    HStack(spacing: 8) {
                        Button("Add API Key…") {
                            dismiss()
                            app.openSettings(tab: .apiKeys)
                        }
                        .buttonStyle(.borderedProminent)
                        Button("Subscriptions…") {
                            dismiss()
                            app.openSettings(tab: .subscriptions)
                        }
                        .buttonStyle(.bordered)
                    }
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(sections) { section in
                        Section {
                            ForEach(section.models) { model in
                                modelRow(model)
                            }
                        } header: {
                            HStack {
                                Text(section.title)
                                Spacer()
                                Text("\(section.models.count)").foregroundStyle(.tertiary)
                            }
                        }
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
            }

            Divider()

            HStack(spacing: 10) {
                Toggle("Show locked", isOn: $showLocked)
                    .toggleStyle(.checkbox)
                    .font(.callout)
                    .help("Show models that need an API key added first")
                Spacer()
                Button {
                    refresh()
                } label: {
                    if refreshing {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                }
                .buttonStyle(.borderless)
                .font(.callout)
                .disabled(refreshing)

                Button("Keys & Subs…") {
                    dismiss()
                    app.openSettings(tab: .apiKeys)
                }
                .buttonStyle(.borderless)
                .font(.callout)
                .foregroundStyle(Theme.accent)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .frame(width: 420, height: 480)
        .background(Theme.cardBackground)
    }

    private var emptyHelp: String {
        switch category {
        case .openrouter:
            return "Add your OpenRouter API key in Settings › API Keys to unlock 200+ models."
        case .ollamaCloud:
            return "Add your Ollama Cloud API key in Settings › API Keys to use hosted Ollama models."
        case .subscription:
            return "Connect GitHub Copilot, Codex CLI, Claude Code, or another subscription in Settings › Subscriptions."
        case .local:
            return "Pair this Mac in Settings › This Mac to use LM Studio or Ollama models running locally."
        default:
            return "Add an OpenRouter, Ollama Cloud, or provider API key — or connect a subscription in Settings."
        }
    }

    @ViewBuilder
    private func modelRow(_ model: ModelCatalog.Model) -> some View {
        let locked = model.needsKey == true
        let isSelected = (selectedModelId ?? app.catalog.defaultModel?.id) == model.id
        Button {
            if locked {
                dismiss()
                app.openSettings(tab: .apiKeys)
            } else {
                selectedModelId = model.id
                app.rememberModel(model.id)
                dismiss()
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : (locked ? "lock.fill" : "circle"))
                    .foregroundStyle(isSelected ? Theme.accent : (locked ? Color.secondary : Color.secondary.opacity(0.45)))
                    .font(.callout)
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.displayName)
                        .lineLimit(1)
                        .foregroundStyle(locked ? .secondary : .primary)
                    Text(model.id)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                Spacer()
                if locked {
                    Text("Add Key")
                        .font(.caption)
                        .foregroundStyle(Theme.accent)
                } else {
                    Text(app.catalog.providerTitle(for: model))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func refresh() {
        refreshing = true
        Task {
            await app.loadModels(refresh: true)
            refreshing = false
        }
    }
}

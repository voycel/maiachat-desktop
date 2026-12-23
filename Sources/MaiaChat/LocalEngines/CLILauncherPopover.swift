import MaiaCore
import SwiftUI

/// Structured Launch CLI popover used by both Code Studio (`CLI`) and Local Engine cards (`Launch CLI`):
/// pick CLI tool, live local engine, model (preferring already-loaded chat models with green `Loaded` badge),
/// optional auto-load if unloaded, and launch in Terminal with full context env vars (`CLAUDE_CODE_MAX_CONTEXT_TOKENS`).
struct CLILauncherPopover: View {
    var initialEngineID: EngineID?
    var workspaceURL: URL
    let dismiss: () -> Void

    @Environment(AppModel.self) private var app
    @ViewState private var selectedCLI: ExternalCodingCLI = .claude
    @ViewState private var selectedEngineID: EngineID?
    @ViewState private var selectedModelID: String = ""
    @ViewState private var autoLoadIfUnloaded = true
    @ViewState private var launching = false
    @ViewState private var error: String?
    @ViewState private var didInitialize = false

    private var engineStore: LocalEngineStore { app.engineStore }

    private var liveEngines: [EngineStatus] {
        engineStore.liveEngines.sorted { lhs, rhs in
            let lHas = !chatModels(for: lhs).isEmpty
            let rHas = !chatModels(for: rhs).isEmpty
            if lHas != rHas { return lHas && !rHas }
            return lhs.descriptor.displayName.localizedCaseInsensitiveCompare(rhs.descriptor.displayName) == .orderedAscending
        }
    }

    private var selectedEngine: EngineStatus? {
        if let selectedEngineID,
           let match = liveEngines.first(where: { $0.id == selectedEngineID }) {
            return match
        }
        return liveEngines.first
    }

    private func chatModels(for engine: EngineStatus) -> [String] {
        var ordered: [String] = []
        for id in engine.loadedModelIDs where LocalModelEntry.isChatCapableModelID(id) && !ordered.contains(id) {
            ordered.append(id)
        }
        for id in engine.availableModelIDs where LocalModelEntry.isChatCapableModelID(id) && !ordered.contains(id) {
            ordered.append(id)
        }
        if ordered.isEmpty {
            for id in engine.loadedModelIDs + engine.availableModelIDs where !ordered.contains(id) {
                ordered.append(id)
            }
        }
        return ordered
    }

    private var isSelectedModelLoaded: Bool {
        guard let engine = selectedEngine, !selectedModelID.isEmpty else { return false }
        return engine.loadedModelIDs.contains(selectedModelID)
    }

    private var supportsAutoLoadToggle: Bool {
        guard let id = selectedEngine?.id else { return true }
        return [.omlx, .lmstudio, .ollama, .sushi].contains(id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space3) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Launch coding CLI")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                    Text("Pre-wired to your local engine with 131k context")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
            }

            if liveEngines.isEmpty {
                VStack(spacing: Theme.space2) {
                    Image(systemName: "cpu")
                        .font(.system(size: 20))
                        .foregroundStyle(Theme.textMuted)
                    Text("No live local engines running")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                    Text("Start an engine in Local Engines first, then launch a CLI against it")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textMuted)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, Theme.space4)
            } else {
                // CLI Tool Selector
                VStack(alignment: .leading, spacing: 6) {
                    Text("CLI tool")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textMuted)
                    WrappingTagLayout(spacing: 6) {
                        ForEach(ExternalCodingCLI.allCases) { cli in
                            let installed = LocalEngineController.resolveCLIExecutable(cli) != nil
                            let active = selectedCLI == cli
                            Button {
                                selectedCLI = cli
                            } label: {
                                HStack(spacing: 5) {
                                    StatusDot(
                                        color: installed ? (active ? Theme.accent : Theme.done) : Theme.textMuted.opacity(0.45),
                                        size: 5
                                    )
                                    Text(cli.displayName)
                                        .font(.system(size: 11.5, weight: active ? .medium : .regular))
                                        .lineLimit(1)
                                }
                                .foregroundStyle(active ? Theme.textPrimary : Theme.textSecondary)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(
                                    active ? Theme.accentSubtle : Theme.raisedBackground,
                                    in: RoundedRectangle(cornerRadius: Theme.chipRadius)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: Theme.chipRadius)
                                        .strokeBorder(active ? Theme.accent.opacity(0.55) : Theme.hairline, lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                            .help(installed ? "\(cli.displayName) detected on this Mac" : "\(cli.binaryName) not found in PATH")
                        }
                    }
                }

                // Engine Picker
                VStack(alignment: .leading, spacing: 6) {
                    Text("Local engine")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textMuted)
                    Picker("Engine", selection: Binding(
                        get: { selectedEngine?.id ?? .omlx },
                        set: { newID in
                            selectedEngineID = newID
                            syncDefaultModel(for: newID)
                        }
                    )) {
                        ForEach(liveEngines) { engine in
                            HStack {
                                Text("\(engine.descriptor.displayName) (:\(String(engine.effectivePort)))")
                            }
                            .tag(engine.id)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.regular)
                }

                // Model Picker (Loaded chat models first with green Loaded badge)
                if let engine = selectedEngine {
                    let models = chatModels(for: engine)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Model")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Theme.textMuted)
                            Spacer()
                            if isSelectedModelLoaded {
                                StudioTag(
                                    text: "Loaded",
                                    foreground: Theme.done,
                                    background: Theme.done.opacity(0.12),
                                    border: Theme.done.opacity(0.3)
                                )
                            } else if !selectedModelID.isEmpty {
                                StudioTag(text: "Unloaded")
                            }
                        }

                        if models.isEmpty {
                            Text("No chat models reported by \(engine.descriptor.displayName)")
                                .font(.system(size: 11.5))
                                .foregroundStyle(Theme.textMuted)
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Theme.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
                        } else {
                            ScrollView {
                                LazyVStack(alignment: .leading, spacing: 3) {
                                    ForEach(models, id: \.self) { modelID in
                                        let loaded = engine.loadedModelIDs.contains(modelID)
                                        let active = selectedModelID == modelID
                                        Button {
                                            selectedModelID = modelID
                                        } label: {
                                            HStack(spacing: 8) {
                                                Image(systemName: active ? "checkmark.circle.fill" : "circle")
                                                    .font(.system(size: 12))
                                                    .foregroundStyle(active ? Theme.accent : Theme.textMuted.opacity(0.5))
                                                Text(modelID)
                                                    .font(.system(size: 11.5, design: .monospaced))
                                                    .foregroundStyle(Theme.textPrimary)
                                                    .lineLimit(1)
                                                    .truncationMode(.middle)
                                                Spacer(minLength: 4)
                                                if loaded {
                                                    StudioTag(
                                                        text: "Loaded",
                                                        foreground: Theme.done,
                                                        background: Theme.done.opacity(0.12),
                                                        border: Theme.done.opacity(0.3)
                                                    )
                                                }
                                            }
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 5)
                                            .background(
                                                active ? Theme.accentSubtle.opacity(0.75) : Color.clear,
                                                in: RoundedRectangle(cornerRadius: Theme.tagRadius)
                                            )
                                            .contentShape(.rect)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(4)
                            }
                            .frame(maxHeight: 148)
                            .background(Theme.raisedBackground.opacity(0.6), in: RoundedRectangle(cornerRadius: Theme.chipRadius))
                            .overlay(RoundedRectangle(cornerRadius: Theme.chipRadius).strokeBorder(Theme.hairline))
                        }
                    }

                    if supportsAutoLoadToggle {
                        Toggle("Auto-load model if unloaded", isOn: $autoLoadIfUnloaded)
                            .toggleStyle(.checkbox)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textPrimary)
                    }
                }

                // Workspace indicator
                HStack(spacing: 6) {
                    Image(systemName: "folder")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textMuted)
                    Text(app.redactedPath(workspaceURL.path))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Theme.textMuted)
                        .lineLimit(1)
                        .truncationMode(.head)
                }

                if let error {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.danger)
                }

                Divider().overlay(Theme.hairline)

                HStack {
                    Button("Cancel") { dismiss() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(launching)
                    Spacer()
                    Button {
                        launch()
                    } label: {
                        if launching {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.mini)
                                Text(isSelectedModelLoaded ? "Launching…" : "Loading & Launching…")
                            }
                        } else {
                            Label("Launch in Terminal", systemImage: "terminal")
                        }
                    }
                    .buttonStyle(StudioPrimaryButtonStyle(controlSize: .regular))
                    .disabled(launching || selectedEngine == nil || selectedModelID.isEmpty)
                }
            }
        }
        .padding(Theme.space4)
        .frame(width: 400)
        .onAppear {
            if !didInitialize {
                didInitialize = true
                let defaultID = initialEngineID
                    .flatMap { id in liveEngines.first(where: { $0.id == id })?.id }
                    ?? liveEngines.first?.id
                selectedEngineID = defaultID
                if let defaultID {
                    syncDefaultModel(for: defaultID)
                    autoLoadIfUnloaded = [.omlx, .lmstudio, .ollama, .sushi].contains(defaultID)
                }
            }
        }
    }

    private func syncDefaultModel(for engineID: EngineID) {
        guard let engine = liveEngines.first(where: { $0.id == engineID }) else {
            selectedModelID = ""
            return
        }
        selectedModelID = LocalEngineController.preferredChatModelID(for: engine)
            ?? engineStore.defaultModelID(for: engine)
    }

    private func launch() {
        guard let engine = selectedEngine, !selectedModelID.isEmpty else { return }
        launching = true
        error = nil
        let targetCLI = selectedCLI
        let targetModelID = selectedModelID
        let shouldAutoLoad = autoLoadIfUnloaded && !engine.loadedModelIDs.contains(targetModelID)

        Task {
            var liveEngine = engine
            if shouldAutoLoad {
                let entry = engineStore.models.first(where: {
                    $0.id == targetModelID || $0.name == targetModelID
                }) ?? LocalModelEntry(
                    id: targetModelID,
                    name: targetModelID,
                    path: targetModelID,
                    sizeBytes: 0,
                    format: engine.id == .ollama ? .ollama : (engine.id == .llamaCpp ? .gguf : .mlx),
                    storageLocation: .engineManaged,
                    compatibleEngines: [engine.id]
                )
                let opts = engine.descriptor.bestSpeedOptions(for: entry, availableModels: engineStore.models)
                let ok = await engineStore.loadModel(entry, on: engine.id, options: opts)
                if !ok {
                    self.error = engineStore.error ?? "Failed to load \(targetModelID) on \(engine.descriptor.displayName)"
                    launching = false
                    return
                }
                if let refreshed = engineStore.status(for: engine.id) {
                    liveEngine = refreshed
                }
            }

            await engineStore.launchExternalCLI(
                targetCLI,
                workspace: workspaceURL,
                engine: liveEngine,
                modelID: targetModelID
            )
            if let err = engineStore.error {
                self.error = err
                launching = false
            } else {
                app.studioStore.notice = engineStore.notice
                launching = false
                dismiss()
            }
        }
    }
}

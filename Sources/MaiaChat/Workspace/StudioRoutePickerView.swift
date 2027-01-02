import AppKit
import MaiaCore
import SwiftUI

/// Unified searchable model route picker covering ALL 3 sources:
/// 1. Local Engines (live Apple Silicon engines + green `Loaded` badges + Download from Hugging Face)
/// 2. Subscriptions (Direct Mac CLIs: Claude Code Opus/Sonnet/Haiku & Codex CLI + MaiaChat Cloud Subscriptions)
/// 3. Cloud Providers (OpenRouter combining standalone Keychain 434+ & Cloud catalog, Anthropic, OpenAI,
///    Google Gemini, xAI Grok, DeepSeek, Ollama Cloud, MiniMax, Perplexity, and all usable account providers).
struct StudioRoutePickerPopover: View {
    let title: String
    let selection: StudioRouteTarget?
    let onSelect: (StudioRouteTarget) -> Void
    let onOpenHuggingFaceDownloader: () -> Void
    let dismiss: () -> Void

    @Environment(AppModel.self) private var app
    @ViewState private var category: StudioRouteCategory = .localEngines
    @ViewState private var query = ""
    @ViewState private var loadingOpenRouter = false
    @ViewState private var refreshingCloud = false
    @ViewState private var didInitCategory = false

    private var engineStore: LocalEngineStore { app.engineStore }
    private var studioStore: WorkspaceStudioStore { app.studioStore }

    private var claudeCLIInstalled: Bool {
        LocalEngineController.resolveCLIExecutable(.claude) != nil
    }

    private var codexCLIInstalled: Bool {
        LocalEngineController.resolveCLIExecutable(.codex) != nil
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: Theme.space2) {
                HStack {
                    Text(title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                    Spacer()
                    if category != .localEngines {
                        Button {
                            refreshCatalogs()
                        } label: {
                            if refreshingCloud || loadingOpenRouter {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 11))
                            }
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(Theme.textSecondary)
                        .help("Refresh model catalog")
                    }
                }

                Picker("Source", selection: $category) {
                    ForEach(orderedCategories) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textMuted)
                    TextField(searchPlaceholder, text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.textMuted)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(Theme.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
                .overlay(RoundedRectangle(cornerRadius: Theme.chipRadius).strokeBorder(Theme.hairline))
            }
            .padding(Theme.space3)

            Divider().overlay(Theme.hairline)

            Group {
                switch category {
                case .localEngines:
                    localEnginesList
                case .subscriptions:
                    subscriptionsList
                case .googleColab:
                    googleColabList
                case .cloudProviders:
                    cloudProvidersList
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider().overlay(Theme.hairline)

            footerStrip
        }
        .frame(width: 470, height: 480)
        .onAppear {
            Task { await engineStore.refreshLiveEngines() }
            if !didInitCategory {
                didInitCategory = true
                if studioStore.executionTarget == .maiaCloud {
                    if let selection, !selection.isLocal {
                        category = selection.category
                    } else if !cloudSubscriptionModels.isEmpty && app.catalog.usable.allSatisfy({ app.catalog.isSubscriptionModel($0) || app.catalog.isLocalModel($0) }) {
                        category = .subscriptions
                    } else {
                        category = .cloudProviders
                    }
                } else if let selection {
                    category = selection.category
                } else if !engineStore.liveEngines.isEmpty {
                    category = .localEngines
                } else if claudeCLIInstalled || codexCLIInstalled || !cloudSubscriptionModels.isEmpty {
                    category = .subscriptions
                } else {
                    category = .cloudProviders
                }
            }
        }
        .task(id: category) {
            if category == .googleColab {
                await app.colabStore.refreshStatus(silent: true)
            } else if category == .cloudProviders {
                if app.signedIn && (app.cloudWallet == nil || app.cloudGatewayModels.isEmpty) {
                    await app.loadCloudCredits()
                }
                if app.openRouterModels.isEmpty {
                    loadingOpenRouter = true
                    await app.loadOpenRouterModels()
                    loadingOpenRouter = false
                }
            }
        }
    }

    private var orderedCategories: [StudioRouteCategory] {
        if studioStore.executionTarget == .maiaCloud {
            return [.cloudProviders, .subscriptions, .googleColab, .localEngines]
        }
        return StudioRouteCategory.allCases
    }

    private var searchPlaceholder: String {
        switch category {
        case .localEngines: "Filter local engines and models…"
        case .subscriptions: "Filter Claude Code, Codex, Copilot, subscriptions…"
        case .googleColab: "Filter Colab GPU models…"
        case .cloudProviders: "Search OpenRouter, Anthropic, OpenAI, Gemini, DeepSeek…"
        }
    }

    // MARK: - Tab 1: Local Engines

    private var unloadedDiskModels: [LocalModelEntry] {
        let listedIDs = Set(
            engineStore.liveEngines.flatMap { engine in
                studioStore.availableModels(for: engine).map { $0.lowercased() }
            }
        )
        return engineStore.models.filter { model in
            guard model.isChatCapable, !model.isDraftModel, !model.isLoaded else { return false }
            guard let targetEngine = model.preferredEngineID,
                  engineStore.status(for: targetEngine)?.isInstalled == true else { return false }
            if listedIDs.contains(model.id.lowercased()) || listedIDs.contains(model.name.lowercased()) {
                return false
            }
            if !trimmedQuery.isEmpty {
                let engineName = EngineDescriptor.descriptor(for: targetEngine).displayName
                return model.name.localizedCaseInsensitiveContains(trimmedQuery)
                    || model.id.localizedCaseInsensitiveContains(trimmedQuery)
                    || engineName.localizedCaseInsensitiveContains(trimmedQuery)
            }
            return true
        }
    }

    private var localEnginesList: some View {
        let live = engineStore.liveEngines
        let diskReady = unloadedDiskModels
        return VStack(spacing: 0) {
            if studioStore.executionTarget == .maiaCloud {
                HStack(spacing: 8) {
                    Image(systemName: "laptopcomputer")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textMuted)
                    Text("Local engines run on This Mac — switch target to This Mac to use them")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                }
                .padding(.horizontal, Theme.space3)
                .padding(.vertical, 8)
                .background(Theme.raisedBackground)
                Divider().overlay(Theme.hairline)
            }

            if live.isEmpty && diskReady.isEmpty {
                VStack(spacing: Theme.space3) {
                    Spacer()
                    Image(systemName: "cpu")
                        .font(.system(size: 24))
                        .foregroundStyle(Theme.textMuted)
                    Text("No live local engines running")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                    Text("Start an engine in Local Engines, download a model from Hugging Face, or switch to Subscriptions / Cloud Providers")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 320)
                    HStack(spacing: Theme.space2) {
                        Button("Open Local Engines") {
                            dismiss()
                            app.pendingSelection = .localEngines
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)

                        Button("Download from HF…") {
                            dismiss()
                            onOpenHuggingFaceDownloader()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    Spacer()
                }
                .padding()
            } else {
                localMemoryStatusStrip
                Divider().overlay(Theme.hairline)

                if let err = engineStore.error, !err.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.danger)
                        Text(err)
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.danger)
                            .lineLimit(2)
                        Spacer(minLength: 4)
                    }
                    .padding(.horizontal, Theme.space3)
                    .padding(.vertical, 6)
                    .background(Theme.danger.opacity(0.08))
                    Divider().overlay(Theme.hairline)
                }

                List {
                    ForEach(live) { engine in
                        let chatModels = studioStore.availableChatModels(for: engine)
                        let allModels = chatModels.isEmpty ? studioStore.availableModels(for: engine) : chatModels
                        let filtered = allModels.filter { modelID in
                            trimmedQuery.isEmpty
                                || modelID.localizedCaseInsensitiveContains(trimmedQuery)
                                || engine.descriptor.displayName.localizedCaseInsensitiveContains(trimmedQuery)
                        }
                        let catalogOnly = LocalEngineStore.usesServerCatalogOnly(engine.id)
                        let shouldShowSection = !filtered.isEmpty
                            || (trimmedQuery.isEmpty && (!allModels.isEmpty || catalogOnly))

                        if shouldShowSection {
                            Section {
                                if !filtered.isEmpty {
                                    ForEach(filtered, id: \.self) { modelID in
                                        let loaded = engine.loadedModelIDs.contains(modelID)
                                        localModelRouteRow(engine: engine, modelID: modelID, loaded: loaded)
                                    }
                                } else if catalogOnly {
                                    Text("No models installed in \(engine.descriptor.displayName)")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(Theme.textMuted)
                                        .padding(.vertical, 2)
                                } else if let fallbackModel = engineStore.resolvedDefaultModelID(for: engine) {
                                    let loaded = engine.loadedModelIDs.contains(fallbackModel)
                                    localModelRouteRow(engine: engine, modelID: fallbackModel, loaded: loaded)
                                }
                            } header: {
                                HStack(spacing: 6) {
                                    StatusDot(color: Theme.done, size: 6)
                                    Text(engine.descriptor.displayName)
                                        .font(.system(size: 11.5, weight: .medium))
                                    if !engine.loadedModelIDs.isEmpty {
                                        Text("· \(engine.loadedModelIDs.count) loaded")
                                            .font(.system(size: 10.5, design: .monospaced))
                                            .monospacedDigit()
                                            .foregroundStyle(Theme.done)
                                    }
                                    Spacer()
                                    Text(":\(String(engine.effectivePort))")
                                        .font(.system(size: 11, design: .monospaced))
                                        .monospacedDigit()
                                        .foregroundStyle(Theme.textMuted)
                                }
                            }
                        }
                    }

                    if !diskReady.isEmpty {
                        Section {
                            ForEach(diskReady) { model in
                                if let targetEngine = model.preferredEngineID {
                                    diskModelLoadRow(model: model, targetEngine: targetEngine)
                                }
                            }
                        } header: {
                            HStack(spacing: 6) {
                                Image(systemName: "internaldrive")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(Theme.textMuted)
                                Text("On Disk · Ready to Load")
                                    .font(.system(size: 11.5, weight: .medium))
                                Spacer()
                                Text("\(diskReady.count)")
                                    .font(.system(size: 11, design: .monospaced))
                                    .monospacedDigit()
                                    .foregroundStyle(Theme.textMuted)
                            }
                        }
                    }
                }
                .listStyle(.inset)
            }
        }
    }

    private func diskModelLoadRow(model: LocalModelEntry, targetEngine: EngineID) -> some View {
        let desc = EngineDescriptor.descriptor(for: targetEngine)
        let isLoading = engineStore.isLoadingModel(model.id, on: targetEngine)
        let isBusy = engineStore.busyEngineIDs.contains(targetEngine)
        let target = StudioRouteTarget.localEngine(engineID: targetEngine, modelID: model.id)

        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.name)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 5) {
                    Text(desc.displayName)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                    if model.sizeBytes > 0 {
                        Text("· \(model.formattedSize)")
                            .font(.system(size: 10.5, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(Theme.textMuted)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                let opts = desc.bestSpeedOptions(for: model, availableModels: engineStore.models)
                Task {
                    let ok = await engineStore.loadModel(model, on: targetEngine, options: opts)
                    if ok {
                        onSelect(target)
                        dismiss()
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    if isLoading {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "play.fill")
                            .font(.system(size: 9))
                    }
                    Text(isLoading ? "Loading…" : "Load")
                        .font(.system(size: 11, weight: .medium))
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .disabled(isLoading || isBusy)
            .help("Start \(desc.displayName) with \(model.name) and select it")
        }
    }

    private var localMemoryStatusStrip: some View {
        let mem = engineStore.memory
        let freeGB = Double(mem.availableMemoryBytes) / 1_073_741_824.0
        let loadedCount = engineStore.totalLoadedLocalModelCount
        let dotColor: Color = freeGB < 12 ? Theme.danger : (freeGB < 32 ? Theme.working : Theme.done)
        let isEjectingAny = !engineStore.unloadingModelKeys.isEmpty

        return HStack(spacing: 8) {
            StatusDot(color: dotColor, size: 6)
            Text(String(format: "Free: %.1f / %.0f GB UMA", freeGB, mem.totalGB))
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(freeGB < 12 ? Theme.danger : Theme.textSecondary)
            Text("· \(loadedCount) loaded")
                .font(.system(size: 11, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(loadedCount > 0 ? Theme.done : Theme.textMuted)
            Spacer(minLength: 4)
            if loadedCount > 0 {
                Button {
                    Task { await engineStore.unloadAllModels() }
                } label: {
                    HStack(spacing: 4) {
                        if isEjectingAny {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "eject.fill")
                                .font(.system(size: 10))
                        }
                        Text(loadedCount > 1 ? "Eject All" : "Eject")
                            .font(.system(size: 11, weight: .medium))
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(isEjectingAny)
                .help("Eject all loaded local models to free unified memory")
            }
        }
        .padding(.horizontal, Theme.space3)
        .padding(.vertical, 7)
        .background(Theme.cardBackground)
    }

    private func localModelRouteRow(engine: EngineStatus, modelID: String, loaded: Bool) -> some View {
        let target = StudioRouteTarget.localEngine(engineID: engine.id, modelID: modelID)
        let isSelected = selection == target
        let isUnloading = engineStore.isUnloadingModel(modelID, on: engine.id)
        let isLoading = engineStore.isLoadingModel(modelID, on: engine.id)
        let canCoLoad = LocalEngineStore.supportsMultiModelCoResidency(engine.id)

        return HStack(spacing: 8) {
            Button {
                onSelect(target)
                dismiss()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 12.5))
                        .foregroundStyle(isSelected ? Theme.accent : Theme.textMuted.opacity(0.45))

                    Text(modelID)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Spacer(minLength: 4)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)

            if loaded {
                StudioTag(
                    text: "Loaded",
                    foreground: Theme.done,
                    background: Theme.done.opacity(0.12),
                    border: Theme.done.opacity(0.3)
                )

                Button {
                    Task { await engineStore.unloadModel(modelID, on: engine.id) }
                } label: {
                    if isUnloading {
                        ProgressView()
                            .controlSize(.mini)
                            .frame(width: 13, height: 13)
                    } else {
                        Image(systemName: "eject.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(isUnloading)
                .help("Eject \(modelID) from memory")
            } else if canCoLoad {
                Button {
                    Task { _ = await engineStore.loadModelByID(modelID, on: engine.id, exclusiveGPUSlot: false) }
                } label: {
                    if isLoading {
                        ProgressView()
                            .controlSize(.mini)
                            .frame(width: 13, height: 13)
                    } else {
                        Image(systemName: "arrow.down.circle")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.textMuted)
                    }
                }
                .buttonStyle(.borderless)
                .disabled(isLoading)
                .help("Load \(modelID) into memory alongside other loaded models")
            }
        }
    }

    // MARK: - Tab 2: Subscriptions

    private var directMacCLITargets: [(target: StudioRouteTarget, subtitle: String, badge: String)] {
        var items: [(StudioRouteTarget, String, String)] = []
        if claudeCLIInstalled {
            items.append((
                .claudeCLISubscription(modelID: "opus", displayName: "Claude Code · Opus 5.5"),
                "Direct local Claude CLI subscription",
                "Mac CLI"
            ))
            items.append((
                .claudeCLISubscription(modelID: "fable", displayName: "Claude Code · Fable 5.2"),
                "Direct local Claude CLI subscription",
                "Mac CLI"
            ))
            items.append((
                .claudeCLISubscription(modelID: "sonnet", displayName: "Claude Code · Sonnet 5.5"),
                "Direct local Claude CLI subscription",
                "Mac CLI"
            ))
            items.append((
                .claudeCLISubscription(modelID: "haiku", displayName: "Claude Code · Haiku 5.5"),
                "Direct local Claude CLI subscription",
                "Mac CLI"
            ))
        }
        if codexCLIInstalled {
            items.append((
                .codexCLISubscription(modelID: "", displayName: "OpenAI Codex"),
                "Direct local Codex CLI subscription",
                "Mac CLI"
            ))
        }
        guard !trimmedQuery.isEmpty else { return items }
        return items.filter {
            $0.0.shortLabel.localizedCaseInsensitiveContains(trimmedQuery)
                || $0.1.localizedCaseInsensitiveContains(trimmedQuery)
        }
    }

    private var cloudSubscriptionModels: [ModelCatalog.Model] {
        app.catalog.usable.filter { model in
            guard app.catalog.isSubscriptionModel(model) else { return false }
            guard !trimmedQuery.isEmpty else { return true }
            return model.displayName.localizedCaseInsensitiveContains(trimmedQuery)
                || model.id.localizedCaseInsensitiveContains(trimmedQuery)
        }
    }

    private var subscriptionsList: some View {
        let cliTargets = directMacCLITargets
        let cloudSubs = cloudSubscriptionModels

        return Group {
            if cliTargets.isEmpty && cloudSubs.isEmpty {
                VStack(spacing: Theme.space3) {
                    Spacer()
                    Image(systemName: "person.badge.key")
                        .font(.system(size: 24))
                        .foregroundStyle(Theme.textMuted)
                    Text(trimmedQuery.isEmpty ? "No subscriptions ready yet" : "No subscriptions match “\(trimmedQuery)”")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                    Text("Install Claude Code or Codex CLI on this Mac, or connect subscriptions in Settings › Subscriptions")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 320)
                    HStack(spacing: Theme.space2) {
                        if !app.signedIn {
                            Button("Sign in to Cloud") {
                                dismiss()
                                app.presentingSignIn = true
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        } else {
                            Button("Open Subscriptions…") {
                                dismiss()
                                app.openSettings(tab: .subscriptions)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
                    Spacer()
                }
                .padding()
            } else {
                List {
                    if studioStore.executionTarget == .maiaCloud {
                        cloudSubscriptionsSection(cloudSubs)
                        directMacCLISection(cliTargets, showLocalHint: true)
                    } else {
                        directMacCLISection(cliTargets, showLocalHint: false)
                        cloudSubscriptionsSection(cloudSubs)
                    }
                }
                .listStyle(.inset)
            }
        }
    }

    @ViewBuilder
    private func directMacCLISection(
        _ cliTargets: [(target: StudioRouteTarget, subtitle: String, badge: String)],
        showLocalHint: Bool
    ) -> some View {
        if !cliTargets.isEmpty {
            Section {
                ForEach(Array(cliTargets.enumerated()), id: \.offset) { _, item in
                    routeRow(
                        target: item.target,
                        title: item.target.modelDisplayName,
                        subtitle: item.subtitle,
                        badgeText: item.badge,
                        badgeColor: Theme.done
                    )
                }
            } header: {
                HStack(spacing: 6) {
                    Image(systemName: "terminal")
                        .font(.system(size: 11))
                    Text("Direct Mac CLI Subscriptions")
                        .font(.system(size: 11.5, weight: .medium))
                    if showLocalHint {
                        Spacer()
                        Text("This Mac")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(Theme.textMuted)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func cloudSubscriptionsSection(_ cloudSubs: [ModelCatalog.Model]) -> some View {
        if !cloudSubs.isEmpty {
            Section {
                ForEach(cloudSubs) { model in
                    let target = StudioRouteTarget.maiaCloudSubscription(
                        modelID: model.id,
                        displayName: model.displayName
                    )
                    routeRow(
                        target: target,
                        title: model.displayName,
                        subtitle: model.id,
                        badgeText: "Cloud",
                        badgeColor: Theme.accentInk
                    )
                }
            } header: {
                HStack(spacing: 6) {
                    Image(systemName: "person.badge.key")
                        .font(.system(size: 11))
                    Text("MaiaChat Cloud Subscriptions")
                        .font(.system(size: 11.5, weight: .medium))
                    Spacer()
                    Text("\(cloudSubs.count)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Theme.textMuted)
                }
            }
        }
    }

    // MARK: - Tab 3: Cloud Providers

    private struct CloudProviderBucket: Identifiable {
        let id: String
        let providerKey: String
        let providerName: String
        let iconName: String
        let items: [(target: StudioRouteTarget, subtitle: String, badge: String?)]
    }

    private var cloudProviderBuckets: [CloudProviderBucket] {
        var buckets: [String: (key: String, items: [(StudioRouteTarget, String, String?)])] = [:]
        var seenOpenRouterIDs = Set<String>()

        // 00. MaiaChat Cloud Credits (shown cleanly only when signed in — zero login wall for Local Studio)
        if app.signedIn && !app.cloudGatewayModels.isEmpty {
            let filteredCloud = app.cloudGatewayModels.filter { model in
                trimmedQuery.isEmpty
                    || model.id.localizedCaseInsensitiveContains(trimmedQuery)
                    || model.name.localizedCaseInsensitiveContains(trimmedQuery)
                    || model.category.rawValue.localizedCaseInsensitiveContains(trimmedQuery)
                    || "maiachat cloud credits uncensored zdr".contains(trimmedQuery.lowercased())
            }
            for model in filteredCloud {
                let target = StudioRouteTarget.maiaCloudProvider(
                    providerKey: "maiachat-cloud",
                    providerName: "MaiaChat Cloud",
                    modelID: model.id,
                    displayName: model.name
                )
                buckets["MaiaChat Cloud Credits", default: ("maiachat-cloud", [])].items.append(
                    (target, model.id, model.formattedRateBadge)
                )
            }
        }

        // 0. Official Google `gemini-api` CLI (uses configured Google Gemini API key, zero Keychain lock)
        if LocalDirectClient.resolveGeminiAPICLIExecutable() != nil {
            let geminiModels: [(id: String, name: String, badge: String)] = [
                ("gemini-4-neon", "Gemini 4 Neon", "$3/$15"),
                ("gemini-4-carbon", "Gemini 4 Carbon", "$4/$20"),
                ("gemini-4-hydrogen", "Gemini 4 Hydrogen", "$1.5/$7.5"),
            ]
            for gm in geminiModels {
                let matches = trimmedQuery.isEmpty
                    || gm.id.localizedCaseInsensitiveContains(trimmedQuery)
                    || gm.name.localizedCaseInsensitiveContains(trimmedQuery)
                    || "google gemini api".contains(trimmedQuery.lowercased())
                if matches {
                    let target = StudioRouteTarget.geminiAPICLI(modelID: gm.id, displayName: gm.name)
                    buckets["Google Gemini API", default: ("google", [])].items.append((target, gm.id, gm.badge))
                }
            }
        }

        // 1. Standalone OpenRouter Keychain catalog (434+ models sorted newest first)
        let includeStandaloneOR = app.hasStandaloneOpenRouterKey || app.openRouterKeyNeedsUnlock || !app.signedIn
        if includeStandaloneOR && !app.openRouterModels.isEmpty {
            let filteredOR = app.openRouterModels.filter { model in
                trimmedQuery.isEmpty
                    || model.id.localizedCaseInsensitiveContains(trimmedQuery)
                    || model.name.localizedCaseInsensitiveContains(trimmedQuery)
                    || "openrouter".contains(trimmedQuery.lowercased())
            }
            let capped = Array(filteredOR.prefix(trimmedQuery.isEmpty ? 60 : 100))
            for model in capped {
                seenOpenRouterIDs.insert(model.id)
                let target = StudioRouteTarget.standaloneOpenRouter(modelID: model.id, displayName: model.name)
                let badge = model.isFree ? "Free" : model.formattedPricing
                buckets["OpenRouter", default: ("openrouter", [])].items.append((target, model.id, badge))
            }
        }

        // 2. All usable Cloud Providers from MaiaChat Cloud catalog
        for model in app.catalog.usable {
            if app.catalog.isSubscriptionModel(model) || app.catalog.isLocalModel(model) {
                continue
            }
            let rawKey = model.providerKey.isEmpty ? "cloud" : model.providerKey
            let displayProvider = StudioProviderPresentation.displayName(for: rawKey, fallback: model.providerDisplayName)

            if !trimmedQuery.isEmpty {
                let matches = model.displayName.localizedCaseInsensitiveContains(trimmedQuery)
                    || model.id.localizedCaseInsensitiveContains(trimmedQuery)
                    || displayProvider.localizedCaseInsensitiveContains(trimmedQuery)
                    || rawKey.localizedCaseInsensitiveContains(trimmedQuery)
                if !matches { continue }
            }

            if rawKey == "openrouter" {
                let normalizedID = model.id.hasPrefix("openrouter/") ? String(model.id.dropFirst("openrouter/".count)) : model.id
                if seenOpenRouterIDs.contains(normalizedID) || seenOpenRouterIDs.contains(model.id) {
                    continue
                }
                seenOpenRouterIDs.insert(model.id)
            }

            let target = StudioRouteTarget.maiaCloudProvider(
                providerKey: rawKey,
                providerName: displayProvider,
                modelID: model.id,
                displayName: model.displayName
            )
            buckets[displayProvider, default: (rawKey, [])].items.append((target, model.id, nil))
        }

        // Also show live OpenRouter list as discoverable even when signed in without standalone key if Cloud had no OpenRouter models
        if !includeStandaloneOR && buckets["OpenRouter"] == nil && !app.openRouterModels.isEmpty {
            let filteredOR = app.openRouterModels.filter { model in
                trimmedQuery.isEmpty
                    || model.id.localizedCaseInsensitiveContains(trimmedQuery)
                    || model.name.localizedCaseInsensitiveContains(trimmedQuery)
                    || "openrouter".contains(trimmedQuery.lowercased())
            }
            for model in filteredOR.prefix(trimmedQuery.isEmpty ? 40 : 80) {
                let target = StudioRouteTarget.standaloneOpenRouter(modelID: model.id, displayName: model.name)
                buckets["OpenRouter", default: ("openrouter", [])].items.append((target, model.id, model.isFree ? "Free" : model.formattedPricing))
            }
        }

        let sortedNames = buckets.keys.sorted { lhs, rhs in
            let li = StudioProviderPresentation.providerPriority.firstIndex(of: lhs) ?? Int.max
            let ri = StudioProviderPresentation.providerPriority.firstIndex(of: rhs) ?? Int.max
            if li != ri { return li < ri }
            return lhs.localizedCaseInsensitiveCompare(rhs) == .orderedAscending
        }

        return sortedNames.compactMap { name in
            guard let entry = buckets[name], !entry.items.isEmpty else { return nil }
            return CloudProviderBucket(
                id: name,
                providerKey: entry.key,
                providerName: name,
                iconName: StudioProviderPresentation.iconName(for: entry.key),
                items: entry.items
            )
        }
    }

    private var cloudProvidersList: some View {
        let buckets = cloudProviderBuckets
        return VStack(spacing: 0) {
            if app.signedIn {
                HStack(spacing: 8) {
                    Image(systemName: "cloud.bolt")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.accentInk)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Text("MaiaChat Cloud Credits")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(Theme.textPrimary)
                            if let wallet = app.cloudWallet {
                                Text(wallet.planDisplayName)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(Theme.textMuted)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Theme.raisedBackground, in: RoundedRectangle(cornerRadius: 4))
                            }
                        }
                        Text(app.cloudWallet?.formattedBalance ?? "Loading balance…")
                            .font(.system(size: 11, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                    Button("Top up $10") {
                        NSWorkspace.shared.open(app.cloudTopUpURL(amountUSD: 10))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help("Open https://maiachat.com/pricing?topup=10 to add non-expiring Cloud Credits")
                }
                .padding(.horizontal, Theme.space3)
                .padding(.vertical, 8)
                .background(Theme.cardBackground)
                Divider().overlay(Theme.hairline)
            }

            if app.openRouterKeyNeedsUnlock {
                HStack(spacing: 8) {
                    StatusDot(color: Theme.working, size: 6)
                    Text("OpenRouter key is locked in Keychain after rebuild")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(2)
                    Spacer()
                    Button("Unlock Key") {
                        _ = app.unlockStandaloneOpenRouterKey()
                    }
                    .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))
                    .fixedSize()
                }
                .padding(.horizontal, Theme.space3)
                .padding(.vertical, 8)
                .background(Theme.working.opacity(0.1))
                Divider().overlay(Theme.hairline)
            } else if !app.hasStandaloneOpenRouterKey && !app.signedIn {
                HStack(spacing: 8) {
                    StatusDot(color: Theme.working, size: 6)
                    Text("Add an OpenRouter key or sign in to MaiaChat Cloud to run cloud models")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(2)
                    Spacer()
                    Button("API Keys") {
                        dismiss()
                        app.openSettings(tab: .apiKeys)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                }
                .padding(.horizontal, Theme.space3)
                .padding(.vertical, 8)
                .background(Theme.working.opacity(0.1))
                Divider().overlay(Theme.hairline)
            }

            if loadingOpenRouter && buckets.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    ProgressView()
                    Text("Loading cloud provider catalogs…")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if buckets.isEmpty {
                VStack(spacing: Theme.space3) {
                    Spacer()
                    Image(systemName: "network")
                        .font(.system(size: 24))
                        .foregroundStyle(Theme.textMuted)
                    Text(trimmedQuery.isEmpty ? "No cloud providers available" : "No models match “\(trimmedQuery)”")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                    Button("Configure API Keys…") {
                        dismiss()
                        app.openSettings(tab: .apiKeys)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    Spacer()
                }
                .padding()
            } else {
                List {
                    ForEach(buckets) { bucket in
                        Section {
                            ForEach(Array(bucket.items.enumerated()), id: \.offset) { _, item in
                                routeRow(
                                    target: item.target,
                                    title: item.target.modelDisplayName,
                                    subtitle: item.subtitle,
                                    badgeText: item.badge,
                                    badgeColor: item.badge == "Free" ? Theme.done : nil
                                )
                            }
                        } header: {
                            HStack(spacing: 6) {
                                Image(systemName: bucket.iconName)
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.textSecondary)
                                Text(bucket.providerName)
                                    .font(.system(size: 11.5, weight: .medium))
                                Spacer()
                                Text("\(bucket.items.count)")
                                    .font(.system(size: 11, design: .monospaced))
                                    .monospacedDigit()
                                    .foregroundStyle(Theme.textMuted)
                            }
                        }
                    }
                }
                .listStyle(.inset)
            }
        }
    }

    // MARK: - Shared Row & Footer

    private func routeRow(
        target: StudioRouteTarget,
        title: String,
        subtitle: String?,
        badgeText: String?,
        badgeColor: Color?,
        monospacedTitle: Bool = false
    ) -> some View {
        let isSelected = selection == target
        return Button {
            onSelect(target)
            dismiss()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 12.5))
                    .foregroundStyle(isSelected ? Theme.accent : Theme.textMuted.opacity(0.45))

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(monospacedTitle
                              ? .system(size: 12, design: .monospaced)
                              : .system(size: 12.5, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let subtitle, !subtitle.isEmpty, subtitle != title {
                        Text(subtitle)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(Theme.textMuted)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }

                Spacer(minLength: 4)

                if let badgeText {
                    if let badgeColor {
                        StudioTag(
                            text: badgeText,
                            foreground: badgeColor,
                            background: badgeColor.opacity(0.12),
                            border: badgeColor.opacity(0.3)
                        )
                    } else {
                        Text(badgeText)
                            .font(.system(size: 10, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(Theme.textMuted)
                    }
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private var footerStrip: some View {
        HStack(spacing: Theme.space2) {
            Button {
                dismiss()
                onOpenHuggingFaceDownloader()
            } label: {
                Label("Download from Hugging Face…", systemImage: "square.and.arrow.down")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.borderless)
            .foregroundStyle(Theme.accentInk)

            Spacer()

            Button("Keys & Subs…") {
                dismiss()
                if category == .googleColab {
                    app.pendingSelection = .googleColab
                } else {
                    app.openSettings(tab: category == .subscriptions ? .subscriptions : .apiKeys)
                }
            }
            .buttonStyle(.borderless)
            .font(.system(size: 11.5))
            .foregroundStyle(Theme.textSecondary)
        }
        .padding(.horizontal, Theme.space3)
        .padding(.vertical, 8)
        .background(Theme.cardBackground)
    }

    // MARK: - Tab 3: Google Colab GPU

    private var googleColabList: some View {
        @Bindable var colab = app.colabStore
        return VStack(spacing: 0) {
            // Live balance & GPU summary strip
            HStack(spacing: 8) {
                StatusDot(
                    color: colab.isShowingIdleWarning ? Theme.working : (colab.isConnected ? Theme.done : Theme.textMuted),
                    size: 7
                )
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(colab.isConnected ? "Google Colab · \(colab.activeConnection?.accelerator.shortTag ?? "GPU")" : "Google Colab GPU")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.textPrimary)
                        if let usage = colab.usage, !app.broadcastCleanMode {
                            StudioTag(
                                text: String(format: "%.1f CU", usage.currentBalance),
                                foreground: usage.meetsPaidToSRequirement ? Theme.done : Theme.working,
                                monospaced: true
                            )
                        }
                    }
                    Text(colab.isConnected
                         ? "127.0.0.1 tunnel · Idle stop after \(colab.config.idleTimeoutMinutes)m + \(colab.config.warningCountdownSeconds / 60)m countdown"
                         : "Use Google AI Pro / Ultra Compute Units for chat, coding, images & video")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Button("Colab Studio") {
                    dismiss()
                    app.pendingSelection = .googleColab
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
            .padding(.horizontal, Theme.space3)
            .padding(.vertical, 8)
            .background(Theme.cardBackground)
            Divider().overlay(Theme.hairline)

            if colab.isConnected {
                let filteredChat = colab.chatModels.filter { model in
                    trimmedQuery.isEmpty || model.id.localizedCaseInsensitiveContains(trimmedQuery)
                }
                List {
                    if !filteredChat.isEmpty {
                        Section("Chat & Coding on Colab") {
                            ForEach(filteredChat) { model in
                                let target = StudioRouteTarget.googleColab(modelID: model.id, displayName: model.id)
                                routeRow(
                                    target: target,
                                    title: model.id,
                                    subtitle: "Google Colab \(colab.activeConnection?.accelerator.rawValue ?? "GPU") · streaming & tools",
                                    badgeText: model.ready ? "Ready" : "Loading",
                                    badgeColor: model.ready ? Theme.done : Theme.working,
                                    monospacedTitle: true
                                )
                            }
                        }
                    }
                    if !colab.mediaModels.isEmpty {
                        Section("Image & Video Tools Ready") {
                            ForEach(colab.mediaModels, id: \.id) { media in
                                HStack(spacing: 8) {
                                    Image(systemName: media.modality == .video ? "film" : "photo")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(Theme.accentInk)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(media.remoteID ?? media.name)
                                            .font(.system(size: 12, design: .monospaced))
                                            .foregroundStyle(Theme.textPrimary)
                                            .lineLimit(1)
                                        Text("Available in chat via \(media.modality == .video ? "generate_video" : "generate_image") and Media Studio")
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(Theme.textMuted)
                                    }
                                    Spacer()
                                    StudioTag(text: media.modality == .video ? "Video" : "Image", foreground: Theme.done)
                                }
                            }
                        }
                    }
                }
                .listStyle(.inset)
            } else {
                // Quick-configure & start right inside the model picker!
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.space3) {
                        if !colab.cliStatus.isInstalled {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Google Colab CLI not installed")
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(Theme.textPrimary)
                                Text("Install Google's official Apache-2.0 Colab CLI once to connect your paid Colab Compute Units.")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(Theme.textSecondary)
                                Button(colab.isInstallingCLI ? "Installing…" : "Install Colab CLI") {
                                    colab.installOrUpdateCLI()
                                }
                                .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))
                                .disabled(colab.isInstallingCLI)
                            }
                        } else {
                            VStack(alignment: .leading, spacing: 10) {
                                Picker("GPU", selection: $colab.config.accelerator) {
                                    ForEach(ColabAccelerator.allCases.filter(\.isGPU)) { gpu in
                                        Text("\(gpu.displayName) (\(gpu.vramGB) GB · ~\(String(format: "%.1f", gpu.estimatedCURatePerHour)) CU/hr)")
                                            .tag(gpu)
                                    }
                                }
                                .controlSize(.small)

                                Picker("Workload", selection: $colab.config.workloadMode) {
                                    ForEach(ColabWorkloadMode.allCases) { mode in
                                        Text(mode.displayName).tag(mode)
                                    }
                                }
                                .controlSize(.small)

                                Picker("Storage", selection: $colab.config.storageMode) {
                                    ForEach(ColabModelStorageMode.allCases) { mode in
                                        Text(mode.displayName).tag(mode)
                                    }
                                }
                                .controlSize(.small)

                                if colab.config.workloadMode.enablesChat {
                                    Picker("Chat model", selection: $colab.config.chatModelRepoID) {
                                        ForEach(ColabModelCatalog.chatPresets) { preset in
                                            Text("\(preset.displayName) (\(preset.minimumVRAMGB) GB+)").tag(preset.repoID)
                                        }
                                    }
                                    .controlSize(.small)
                                }

                                if colab.isStarting, let msg = colab.startProgressMessage {
                                    HStack(spacing: 6) {
                                        ProgressView().controlSize(.mini)
                                        Text(msg)
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(Theme.accentInk)
                                    }
                                } else if let err = colab.error {
                                    Text(app.redactedDiagnostic(err))
                                        .font(.system(size: 11))
                                        .foregroundStyle(Theme.danger)
                                }

                                HStack(spacing: 8) {
                                    if colab.usage == nil {
                                        Button("Sign in with Google…") {
                                            colab.launchOfficialGoogleSignIn()
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                    }
                                    if colab.isStarting {
                                        Button("Cancel", role: .cancel) { colab.cancelStart() }
                                            .buttonStyle(.bordered)
                                            .controlSize(.small)
                                    } else {
                                        Button("Start Colab Runtime") {
                                            colab.startRuntime()
                                        }
                                        .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))
                                        .disabled(app.broadcastCleanMode || colab.usage?.meetsPaidToSRequirement == false)
                                    }
                                    Spacer()
                                    Button("Full Setup…") {
                                        dismiss()
                                        app.pendingSelection = .googleColab
                                    }
                                    .buttonStyle(.borderless)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(Theme.accentInk)
                                }
                            }
                        }
                    }
                    .padding(Theme.space3)
                }
            }
        }
    }

    private func refreshCatalogs() {
        refreshingCloud = true
        Task {
            if category == .googleColab {
                await app.colabStore.refreshStatus(silent: false)
                refreshingCloud = false
                return
            }
            if app.signedIn {
                await app.loadModels(refresh: true)
                await app.loadCloudCredits()
            }
            await app.loadOpenRouterModels(force: true)
            refreshingCloud = false
        }
    }
}

/// Redesigned Agent Loop & Dual-Role Hybrid Orchestrator Settings Popover:
/// Mode selector (`Single | Auto-Escalate | Orchestrator + Coder`), ZERO raw text model IDs,
/// structured dropdown pickers for both Orchestrator and Coder across Subscriptions, Cloud Providers,
/// and Local Engines (with `"Download from Hugging Face…"`), Max Review Rounds (1-6),
/// Max Coder Iterations (1-60), and Verification Command.
struct AgentSettingsPopover: View {
    let onOpenHuggingFaceDownloader: () -> Void
    let dismiss: () -> Void

    @Environment(AppModel.self) private var app
    @ViewState private var pickingOrchestrator = false
    @ViewState private var pickingFallbackOrchestrator = false
    @ViewState private var pickingCoder = false
    @ViewState private var pickingEscalation = false
    @ViewState private var pickingSwarmWorkerSlot: Int?
    @ViewState private var showPerWorkerCustomization = false
    @ViewState private var pickingSpecialistRole: SpecialistRole?
    @ViewState private var showOptionalTools = false

    private var store: WorkspaceStudioStore { app.studioStore }

    private static let autoCompactOptions: [(label: String, value: Double)] = [
        ("Off", 0.0),
        ("60%", 0.60),
        ("75%", 0.75),
        ("80%", 0.80),
        ("85%", 0.85),
    ]

    var body: some View {
        @Bindable var studio = app.studioStore
        VStack(alignment: .leading, spacing: Theme.space3) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Agent loop & orchestration")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                    Text(modeDescription)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
            }

            // Mode Selector: Single | Auto-Escalate | Orchestrator + Coder | Swarm
            Picker("Execution architecture", selection: $studio.executionMode) {
                Text("Single").tag(HybridExecutionMode.single)
                Text("Auto-Escalate").tag(HybridExecutionMode.escalationFallback)
                Text("Orchestrator + Coder").tag(HybridExecutionMode.orchestratorAndWorker)
                Text("Swarm").tag(HybridExecutionMode.swarm)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Divider().overlay(Theme.hairline)

            ScrollView {
                VStack(alignment: .leading, spacing: Theme.space3) {
                    // Structured Role Pickers (ZERO raw model text fields)
                    if store.executionMode == .swarm {
                        rolePickerCard(
                            badge: "Orchestrator",
                            badgeColor: Theme.accentInk,
                            badgeFill: Theme.accentSubtle,
                            subtitle: "Decomposes slices & reviews combined diff",
                            route: store.orchestratorRoute,
                            placeholder: "Choose Orchestrator (e.g. Claude Opus 5.5, Fable 5.2, Codex)…",
                            isPresented: $pickingOrchestrator,
                            onSelect: { store.orchestratorRoute = $0 }
                        )

                        rolePickerCard(
                            badge: "Fallback",
                            badgeColor: Theme.working,
                            badgeFill: Theme.working.opacity(0.14),
                            subtitle: "1-click switch on quota or rate limit",
                            route: store.fallbackOrchestratorRoute,
                            placeholder: "Optional fallback (e.g. Codex, OpenRouter, Gemini)…",
                            isPresented: $pickingFallbackOrchestrator,
                            onSelect: { store.fallbackOrchestratorRoute = $0 },
                            onClear: store.fallbackOrchestratorRoute != nil ? { store.fallbackOrchestratorRoute = nil } : nil
                        )

                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Text("Parallel workers")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(Theme.textSecondary)
                                Spacer()
                                Text("\(store.swarmWorkerCount) concurrent slices")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .monospacedDigit()
                                    .foregroundStyle(Theme.textMuted)
                            }
                            Picker("Parallel workers", selection: $studio.swarmWorkerCount) {
                                Text("2").tag(2)
                                Text("3").tag(3)
                                Text("4").tag(4)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .controlSize(.small)
                        }

                        rolePickerCard(
                            badge: "Default Worker",
                            badgeColor: Theme.done,
                            badgeFill: Theme.done.opacity(0.14),
                            subtitle: "Used by all workers (Local Engine or Cloud API)",
                            route: store.primaryRoute,
                            placeholder: "Choose Default Worker (oMLX, Ollama, OpenRouter, Cloud)…",
                            isPresented: $pickingCoder,
                            onSelect: { store.selectRoute($0) }
                        )

                        Toggle("Enforce disjoint file ownership per worker", isOn: $studio.swarmEnforceFileOwnership)
                            .toggleStyle(.checkbox)
                            .font(.system(size: 12))

                        Toggle("Adaptive concurrency (auto 4→1 on KV slowdown)", isOn: $studio.swarmAdaptiveConcurrency)
                            .toggleStyle(.checkbox)
                            .font(.system(size: 12))
                            .help("Starts at full parallel Swarm speed, then automatically steps active local workers down (4→2→1) if deep context saturates memory bandwidth.")

                        DisclosureGroup(isExpanded: $showPerWorkerCustomization) {
                            VStack(alignment: .leading, spacing: Theme.space2) {
                                ForEach(0..<store.swarmWorkerCount, id: \.self) { slot in
                                    let overrideRoute = store.swarmWorkerOverrides[slot]
                                    let slotBinding = Binding<Bool>(
                                        get: { pickingSwarmWorkerSlot == slot },
                                        set: { isOpen in
                                            pickingSwarmWorkerSlot = isOpen ? slot : nil
                                        }
                                    )
                                    rolePickerCard(
                                        badge: "worker-\(slot + 1)",
                                        badgeColor: overrideRoute != nil ? Theme.accentInk : Theme.textSecondary,
                                        badgeFill: overrideRoute != nil ? Theme.accentSubtle : Theme.raisedBackground,
                                        subtitle: overrideRoute == nil ? "Inherits Default Worker" : "Custom worker override",
                                        route: overrideRoute ?? store.primaryRoute,
                                        placeholder: "Use Default Worker",
                                        isPresented: slotBinding,
                                        onSelect: { store.setSwarmWorkerOverride($0, forSlot: slot) },
                                        onClear: overrideRoute != nil ? { store.setSwarmWorkerOverride(nil, forSlot: slot) } : nil
                                    )
                                }
                            }
                            .padding(.top, 6)
                        } label: {
                            HStack(spacing: 6) {
                                Text("Customize per-worker models")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(Theme.textSecondary)
                                if !store.swarmWorkerOverrides.isEmpty {
                                    StudioTag(
                                        text: "\(store.swarmWorkerOverrides.count) custom",
                                        foreground: Theme.accentInk,
                                        background: Theme.accentSubtle,
                                        monospaced: true
                                    )
                                }
                            }
                        }

                        Stepper(
                            "Max review rounds: \(store.maxReviewRounds)",
                            value: $studio.maxReviewRounds,
                            in: 1...6
                        )
                        .font(.system(size: 12))
                        .monospacedDigit()
                    } else if store.executionMode == .orchestratorAndWorker {
                        rolePickerCard(
                            badge: "Orchestrator",
                            badgeColor: Theme.accentInk,
                            badgeFill: Theme.accentSubtle,
                            subtitle: "Plans & Reviews — Does Not Write Code",
                            route: store.orchestratorRoute,
                            placeholder: "Choose Orchestrator (e.g. Claude Opus 5.5, Fable 5.2, Codex)…",
                            isPresented: $pickingOrchestrator,
                            onSelect: { store.orchestratorRoute = $0 }
                        )

                        rolePickerCard(
                            badge: "Fallback",
                            badgeColor: Theme.working,
                            badgeFill: Theme.working.opacity(0.14),
                            subtitle: "1-click switch on quota or rate limit",
                            route: store.fallbackOrchestratorRoute,
                            placeholder: "Optional fallback (e.g. Codex, OpenRouter, Gemini)…",
                            isPresented: $pickingFallbackOrchestrator,
                            onSelect: { store.fallbackOrchestratorRoute = $0 },
                            onClear: store.fallbackOrchestratorRoute != nil ? { store.fallbackOrchestratorRoute = nil } : nil
                        )

                        rolePickerCard(
                            badge: "Coder",
                            badgeColor: Theme.done,
                            badgeFill: Theme.done.opacity(0.14),
                            subtitle: "Writes Code & Runs Tests",
                            route: store.primaryRoute,
                            placeholder: "Choose Coder (e.g. Local Engine, Subscription, Cloud)…",
                            isPresented: $pickingCoder,
                            onSelect: { store.selectRoute($0) }
                        )

                        Stepper(
                            "Max review rounds: \(store.maxReviewRounds)",
                            value: $studio.maxReviewRounds,
                            in: 1...6
                        )
                        .font(.system(size: 12))
                        .monospacedDigit()
                    } else if store.executionMode == .escalationFallback {
                        rolePickerCard(
                            badge: "Primary",
                            badgeColor: Theme.done,
                            badgeFill: Theme.done.opacity(0.14),
                            subtitle: "Primary Coder Route",
                            route: store.primaryRoute,
                            placeholder: "Choose Primary model…",
                            isPresented: $pickingCoder,
                            onSelect: { store.selectRoute($0) }
                        )

                        rolePickerCard(
                            badge: "Escalation",
                            badgeColor: Theme.working,
                            badgeFill: Theme.working.opacity(0.15),
                            subtitle: "Fallback on errors or failed verification",
                            route: store.escalationRoute,
                            placeholder: "Choose Escalation target…",
                            isPresented: $pickingEscalation,
                            onSelect: { store.escalationRoute = $0 }
                        )

                        Toggle("Use escalation model for Plan mode", isOn: $studio.useCloudForPlanning)
                            .toggleStyle(.checkbox)
                            .font(.system(size: 12))
                        Toggle("Escalate automatically if verification fails", isOn: $studio.escalateOnVerificationFailure)
                            .toggleStyle(.checkbox)
                            .font(.system(size: 12))
                    } else {
                        rolePickerCard(
                            badge: "Active Model",
                            badgeColor: Theme.accentInk,
                            badgeFill: Theme.accentSubtle,
                            subtitle: "Single model handles planning, edits, and tests",
                            route: store.primaryRoute,
                            placeholder: "Choose active model…",
                            isPresented: $pickingCoder,
                            onSelect: { store.selectRoute($0) }
                        )
                    }

                    if usesOrchestratorEffort {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Text("Orchestrator effort")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(Theme.textSecondary)
                                Spacer()
                                Text(usesClaudeCLI ? "--effort \(store.claudeCLIEffort)" : "reasoning.effort: \(store.claudeCLIEffort)")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(Theme.textMuted)
                            }
                            Picker("Orchestrator effort", selection: $studio.claudeCLIEffort) {
                                ForEach(ClaudeEffortLevel.allCases) { level in
                                    Text(level.displayName).tag(level.rawValue)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .controlSize(.small)
                        }
                    }

                    if usesLocalEngine {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Text("Local thinking effort")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(Theme.textSecondary)
                                Spacer()
                                Text(localThinkingHint)
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(Theme.textMuted)
                            }
                            Picker("Local thinking effort", selection: $studio.localThinkingEffort) {
                                ForEach(LocalThinkingEffort.allCases) { level in
                                    Text(level.displayName).tag(level)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .controlSize(.small)
                        }
                    }

                    // Auto-compact context threshold
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Text("Auto-compact context")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(Theme.textSecondary)
                            Spacer()
                            Text(store.autoCompactThreshold <= 0
                                 ? "manual (/compact)"
                                 : "triggers at \(Int((store.autoCompactThreshold * 100).rounded()))%")
                                .font(.system(size: 10.5, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(Theme.textMuted)
                        }
                        Picker("Auto-compact context", selection: $studio.autoCompactThreshold) {
                            ForEach(Self.autoCompactOptions, id: \.value) { opt in
                                Text(opt.label).tag(opt.value)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .controlSize(.small)
                    }

                    Divider().overlay(Theme.hairline)

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Text(store.executionMode == .swarm ? "Turn limit per worker" : "Turn limit")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(Theme.textSecondary)
                            Spacer()
                            Text(store.turnLimit.isUntilDone
                                 ? "runs until finished (250-turn safety net)"
                                 : "pauses at \(store.turnLimit.displayName) with Continue")
                                .font(.system(size: 10.5, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(Theme.textMuted)
                        }
                        Picker("Turn limit", selection: $studio.turnLimit) {
                            Text("Until done").tag(AgentTurnLimit.untilDone)
                            ForEach(AgentTurnLimit.fixedPresets, id: \.self) { cap in
                                Text("\(cap)").tag(AgentTurnLimit.fixed(cap))
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .controlSize(.small)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Verification command (optional)")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Theme.textMuted)
                        TextField("e.g. swift test or npm test", text: $studio.verificationCommand)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                    }

                    Toggle("Auto-approve read-only tools (read_file, list_files, git_diff)", isOn: $studio.autoApproveReadOnly)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 12))

                    if store.primaryRoute?.isLocal == true {
                        Toggle("Prefer Anthropic /v1/messages dialect for local engine", isOn: $studio.preferAnthropicDialect)
                            .toggleStyle(.checkbox)
                            .font(.system(size: 12))
                    }

                    Divider().overlay(Theme.hairline)

                    specialistRosterSection

                    Divider().overlay(Theme.hairline)

                    computerControlSection

                    Divider().overlay(Theme.hairline)

                    optionalToolsSection
                }
                .padding(.vertical, 2)
            }
            .frame(maxHeight: 540)
            .task {
                await store.refreshOMLXPoolStatus(engineStore: app.engineStore)
            }

            Divider().overlay(Theme.hairline)

            HStack {
                Button {
                    dismiss()
                    onOpenHuggingFaceDownloader()
                } label: {
                    Label("Download Local Model…", systemImage: "square.and.arrow.down")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(.borderless)
                .foregroundStyle(Theme.accentInk)

                Spacer()

                Button("Done") { dismiss() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        .padding(Theme.space4)
        .frame(width: 452)
    }

    private var usesLocalEngine: Bool {
        store.primaryRoute?.isLocal == true
            || store.primaryRoute == nil
            || store.swarmWorkerOverrides.values.contains(where: \.isLocal)
    }

    private var localThinkingHint: String {
        switch store.localThinkingEffort {
        case .auto: "server default"
        case .off: "enable_thinking: false"
        case .low, .medium, .high, .max: "reasoning_effort: \(store.localThinkingEffort.rawValue)"
        }
    }

    private var usesOrchestratorEffort: Bool {
        if usesClaudeCLI { return true }
        switch store.primaryRoute {
        case .standaloneOpenRouter, .geminiAPICLI: return true
        default: break
        }
        if store.executionMode == .orchestratorAndWorker || store.executionMode == .swarm {
            switch store.orchestratorRoute {
            case .standaloneOpenRouter, .geminiAPICLI: return true
            default: break
            }
            switch store.fallbackOrchestratorRoute {
            case .standaloneOpenRouter, .geminiAPICLI: return true
            default: break
            }
        }
        return false
    }

    private var usesClaudeCLI: Bool {
        if case .claudeCLISubscription = store.primaryRoute {
            return true
        }
        if store.executionMode == .orchestratorAndWorker || store.executionMode == .swarm {
            if case .claudeCLISubscription = store.orchestratorRoute { return true }
            if case .claudeCLISubscription = store.fallbackOrchestratorRoute { return true }
        }
        if store.executionMode == .escalationFallback,
           case .claudeCLISubscription = store.escalationRoute {
            return true
        }
        return false
    }

    private var modeDescription: String {
        switch store.executionMode {
        case .single:
            "One model runs the full loop end to end"
        case .escalationFallback:
            "Starts on Primary and escalates automatically if a run or verification fails"
        case .orchestratorAndWorker:
            "Orchestrator plans & reviews read-only; Coder edits files and runs tests"
        case .swarm:
            "Orchestrator splits work into disjoint slices; 2–4 local or cloud workers build in parallel"
        }
    }

    private var specialistRosterSection: some View {
        @Bindable var studio = app.studioStore
        let pool = store.omlxPoolStatus
        let coResidentBinding = Binding<Bool>(
            get: { !store.specialistExclusiveGPUSlot },
            set: { store.specialistExclusiveGPUSlot = !$0 }
        )

        return VStack(alignment: .leading, spacing: Theme.space2) {
            HStack(spacing: 6) {
                Text("Specialist Roster")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)

                if let pool, pool.isReachable {
                    StudioTag(
                        text: pool.formattedMemorySummary,
                        foreground: pool.loadedCount > 0 ? Theme.done : Theme.textSecondary,
                        background: (pool.loadedCount > 0 ? Theme.done : Theme.textSecondary).opacity(0.12),
                        border: (pool.loadedCount > 0 ? Theme.done : Theme.textSecondary).opacity(0.28),
                        monospaced: true
                    )
                } else {
                    Text("oMLX offline")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(Theme.textMuted)
                }

                Spacer(minLength: 4)

                Toggle("", isOn: $studio.specialistRosterEnabled)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .labelsHidden()
                    .help("Enable 4-role Multi-Model Specialist Roster")
            }

            Text("Assign separate local or cloud models per role. Co-resident mode keeps 2–4 models loaded in unified memory.")
                .font(.system(size: 11))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: Theme.space2) {
                ForEach(SpecialistRole.allCases) { role in
                    let assigned = store.specialistRoute(for: role)
                    let presented = Binding<Bool>(
                        get: { pickingSpecialistRole == role },
                        set: { isOpen in
                            pickingSpecialistRole = isOpen ? role : nil
                        }
                    )
                    let badgeTint: Color = switch role {
                    case .planner: Theme.accentInk
                    case .coder: Theme.done
                    case .computerOperator: Theme.working
                    case .fastUtility: Theme.textSecondary
                    }
                    rolePickerCard(
                        badge: role.displayName,
                        badgeColor: badgeTint,
                        badgeFill: badgeTint.opacity(0.13),
                        subtitle: role.subtitle,
                        route: assigned,
                        placeholder: "Assign \(role.shortLabel) model…",
                        isPresented: presented,
                        onSelect: { store.setSpecialistRoute($0, for: role) },
                        onClear: assigned != nil ? { store.setSpecialistRoute(nil, for: role) } : nil
                    )
                }
            }

            Toggle("Keep models co-resident in GPU memory (multi-model)", isOn: coResidentBinding)
                .toggleStyle(.checkbox)
                .font(.system(size: 11.5))
                .help("Leaves exclusiveGPUSlot off so oMLX keeps Planner, Coder, and Utility resident together.")

            HStack(spacing: Theme.space2) {
                Button {
                    Task { await store.warmSpecialistRoster(engineStore: app.engineStore) }
                } label: {
                    HStack(spacing: 5) {
                        if store.isWarmingRoster {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "flame")
                                .font(.system(size: 11))
                        }
                        Text(store.isWarmingRoster ? "Warming…" : "Warm Loaded Models")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(store.isWarmingRoster)

                if let statusLine = store.rosterStatusMessage ?? pool?.formattedMemorySummary {
                    Text(statusLine)
                        .font(.system(size: 10.5, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(Theme.textMuted)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Spacer(minLength: 0)
            }
        }
    }

    private var computerControlSection: some View {
        @Bindable var studio = app.studioStore
        let perms = MacKeyboardBridge.permissionStatus()
        let isPanicked = store.computerUsePanicked || ComputerUseSafetyGuard.shared.isPanicked

        return VStack(alignment: .leading, spacing: Theme.space2) {
            HStack(spacing: 6) {
                Text("Local Computer Use")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)

                StudioTag(
                    text: isPanicked ? "PANIC STOP" : store.computerControlScope.displayName,
                    foreground: isPanicked ? Theme.danger : Theme.accentInk,
                    background: (isPanicked ? Theme.danger : Theme.accentInk).opacity(0.12),
                    border: (isPanicked ? Theme.danger : Theme.accentInk).opacity(0.30)
                )

                Spacer(minLength: 4)

                Button {
                    if isPanicked {
                        store.resetComputerUsePanicStop()
                    } else {
                        store.triggerComputerUsePanicStop(reason: "Panic-Stop clicked in Studio settings")
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isPanicked ? "arrow.counterclockwise" : "hand.raised.fill")
                            .font(.system(size: 10))
                        Text(isPanicked ? "Reset Panic" : "Panic Stop (⌃⌥⎋)")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                }
                .buttonStyle(.bordered)
                .tint(isPanicked ? Theme.done : Theme.danger)
                .controlSize(.mini)
                .help("Global Carbon Panic-Stop hotkey (⌃⌥⎋) halts local mouse & keyboard automation from any app.")
            }

            Picker("Computer Control Scope", selection: $studio.computerControlScope) {
                Text("Browser Only").tag(ComputerControlScope.browserOnly)
                Text("All Open Apps").tag(ComputerControlScope.allOpenApps)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)

            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    StatusDot(color: perms.accessibilityGranted ? Theme.done : Theme.working, size: 6)
                    Text(perms.accessibilityGranted ? "Accessibility OK" : "Accessibility needed")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.textSecondary)
                }
                HStack(spacing: 4) {
                    StatusDot(color: perms.screenRecordingGranted ? Theme.done : Theme.working, size: 6)
                    Text(perms.screenRecordingGranted ? "Screen Recording OK" : "Screen Recording needed")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer(minLength: 0)
                Button("Open NOCA Console") {
                    dismiss()
                    app.pendingSelection = .computerUse
                }
                .buttonStyle(.borderless)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Theme.accentInk)
            }
        }
    }

    private var optionalToolsSection: some View {
        DisclosureGroup(isExpanded: $showOptionalTools) {
            VStack(alignment: .leading, spacing: Theme.space2) {
                mediaStudioToolRow
                optionalToolRow(store.nocaToolStatus)
                optionalToolRow(store.scultaToolStatus)
                optionalToolRow(store.dexterToolStatus)
                if let log = store.toolInstallLog, !log.isEmpty {
                    Text(log)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(Theme.textMuted)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
            }
            .padding(.top, 6)
        } label: {
            HStack(spacing: 6) {
                Text("Built-in & Optional Local Tools")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                let mediaReady = app.mediaStore.images.contains(where: { $0.status == .ready })
                    || app.mediaStore.videos.contains(where: { $0.status == .ready })
                let installedCount = (mediaReady ? 1 : 0)
                    + (store.nocaToolStatus.isInstalled ? 1 : 0)
                    + (store.scultaToolStatus.isInstalled ? 1 : 0)
                    + (store.dexterToolStatus.isInstalled ? 1 : 0)
                Text("\(installedCount)/4 ready")
                    .font(.system(size: 10.5, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textMuted)
            }
        }
    }

    private var mediaStudioToolRow: some View {
        let readyImages = app.mediaStore.images.filter { $0.status == .ready }.count
        let readyVideos = app.mediaStore.videos.filter { $0.status == .ready }.count
        let isReady = readyImages > 0 || readyVideos > 0
        let detail: String = {
            if !app.mediaStore.hasCompletedInitialScan && !isReady {
                return "Auto-scans local & Remote GPU image/video models on first use"
            }
            if isReady {
                return "\(readyImages) image · \(readyVideos) video ready for generate_image / generate_video"
            }
            return "Download or pick an image/video model in Media Studio"
        }()
        return HStack(spacing: 8) {
            StatusDot(color: isReady ? Theme.done : Theme.textMuted.opacity(0.5), size: 6)
            VStack(alignment: .leading, spacing: 1) {
                Text("Media Studio (Image & Video)")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                Text(detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textMuted)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 4)
            Button(isReady ? "Open" : "Setup") {
                dismiss()
                app.pendingSelection = .mediaStudio
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
        }
    }

    private func optionalToolRow(_ status: OptionalToolInstallStatus) -> some View {
        let isInstalling = store.installingTool == status.tool
        return HStack(spacing: 8) {
            StatusDot(color: status.isInstalled ? Theme.done : Theme.textMuted.opacity(0.5), size: 6)
            VStack(alignment: .leading, spacing: 1) {
                Text(status.tool.displayName)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                Text(status.isInstalled ? "Installed in ~/.maiachat/tools/\(status.tool.rawValue)" : (status.prerequisiteNote ?? status.tool.tagline))
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textMuted)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 4)
            if status.isInstalled {
                StudioTag(
                    text: "Ready",
                    foreground: Theme.done,
                    background: Theme.done.opacity(0.12),
                    border: Theme.done.opacity(0.28)
                )
            } else {
                Button {
                    Task { await store.installOptionalTool(status.tool, engineStore: app.engineStore) }
                } label: {
                    if isInstalling {
                        ProgressView().controlSize(.mini)
                    } else {
                        Text(status.tool.installButtonTitle)
                            .font(.system(size: 11, weight: .medium))
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(store.installingTool != nil || !status.prerequisitesMet)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Theme.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
        .overlay(RoundedRectangle(cornerRadius: Theme.chipRadius).strokeBorder(Theme.hairline))
    }

    private func rolePickerCard(
        badge: String,
        badgeColor: Color,
        badgeFill: Color,
        subtitle: String,
        route: StudioRouteTarget?,
        placeholder: String,
        isPresented: Binding<Bool>,
        onSelect: @escaping (StudioRouteTarget) -> Void,
        onClear: (() -> Void)? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                StudioTag(
                    text: badge,
                    foreground: badgeColor,
                    background: badgeFill,
                    border: badgeColor.opacity(0.32)
                )
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textMuted)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let onClear {
                    Button("Clear", action: onClear)
                        .buttonStyle(.borderless)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.textMuted)
                }
            }

            Button {
                isPresented.wrappedValue.toggle()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: route?.iconName ?? "cpu")
                        .font(.system(size: 12))
                        .foregroundStyle(route != nil ? badgeColor : Theme.textMuted)
                        .frame(width: 14)
                    Text(route?.shortLabel ?? placeholder)
                        .font(.system(size: 12, weight: route != nil ? .medium : .regular))
                        .foregroundStyle(route != nil ? Theme.textPrimary : Theme.textMuted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9.5))
                        .foregroundStyle(Theme.textMuted)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Theme.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
                .overlay(RoundedRectangle(cornerRadius: Theme.chipRadius).strokeBorder(Theme.hairline))
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .popover(isPresented: isPresented, arrowEdge: .trailing) {
                StudioRoutePickerPopover(
                    title: "Choose \(badge) model",
                    selection: route,
                    onSelect: onSelect,
                    onOpenHuggingFaceDownloader: {
                        isPresented.wrappedValue = false
                        dismiss()
                        onOpenHuggingFaceDownloader()
                    },
                    dismiss: { isPresented.wrappedValue = false }
                )
                .environment(app)
            }
        }
    }
}

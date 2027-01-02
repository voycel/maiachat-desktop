import AppKit
import MaiaCore
import SwiftUI

/// 1-Click Apple Silicon Local Engine Hub:
/// Hero Hardware UMA Telemetry Strip + 14-Engine Control Deck + Unified `~/AI-Models` & External Drive Model Library.
struct LocalEngineHubView: View {
    @Environment(AppModel.self) private var app

    enum EngineFilter: String, CaseIterable, Identifiable {
        case all = "All (13)"
        case live = "Live"
        case installed = "Installed"

        var id: String { rawValue }
    }

    enum StorageFilter: String, CaseIterable, Identifiable {
        case all = "All Storage"
        case internalSSD = "Internal SSD"
        case externalM2HDD = "External Drive"

        var id: String { rawValue }
    }

    enum FormatFilter: String, CaseIterable, Identifiable {
        case all = "All Formats"
        case mlx = "MLX"
        case gguf = "GGUF"
        case stq = "STQ"
        case hf = "HF"

        var id: String { rawValue }
    }

    struct LoaderSheetTarget: Identifiable {
        let id = UUID()
        let model: LocalModelEntry?
        let engineID: EngineID?
    }

    @ViewState private var engineFilter: EngineFilter = .all
    @ViewState private var storageFilter: StorageFilter = .all
    @ViewState private var formatFilter: FormatFilter = .all
    @ViewState private var modelQuery = ""
    @ViewState private var loaderTarget: LoaderSheetTarget?
    @ViewState private var cliLauncherEngineID: EngineID?
    @ViewState private var showHuggingFaceDownloader = false
    @ViewState private var pendingTrashModel: LocalModelEntry?

    private var store: LocalEngineStore { app.engineStore }

    private var filteredEngines: [EngineStatus] {
        let sorted = store.engines.sorted { lhs, rhs in
            if lhs.isLive != rhs.isLive { return lhs.isLive && !rhs.isLive }
            if lhs.isInstalled != rhs.isInstalled { return lhs.isInstalled && !rhs.isInstalled }
            return lhs.descriptor.displayName.localizedCaseInsensitiveCompare(rhs.descriptor.displayName) == .orderedAscending
        }
        switch engineFilter {
        case .all: return sorted
        case .live: return sorted.filter(\.isLive)
        case .installed: return sorted.filter(\.isInstalled)
        }
    }

    private var filteredModels: [LocalModelEntry] {
        store.models.filter { entry in
            switch storageFilter {
            case .all: break
            case .internalSSD: if entry.storageLocation != .internalSSD { return false }
            case .externalM2HDD: if entry.storageLocation != .externalM2HDD { return false }
            }
            switch formatFilter {
            case .all: break
            case .mlx: if entry.format != .mlx { return false }
            case .gguf: if entry.format != .gguf { return false }
            case .stq: if entry.format != .stq { return false }
            case .hf: if entry.format != .hf { return false }
            }
            let q = modelQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            if !q.isEmpty {
                let inName = entry.name.localizedCaseInsensitiveContains(q)
                let inQuant = entry.quantization?.localizedCaseInsensitiveContains(q) == true
                if !inName && !inQuant { return false }
            }
            return true
        }
    }

    var body: some View {
        @Bindable var engineStore = app.engineStore
        GeometryReader { space in
            ScrollView([.horizontal, .vertical]) {
                VStack(alignment: .leading, spacing: Theme.space6) {
                    hardwareHeroStrip
                    GoogleColabHubEntry(onOpenColabStudio: { app.pendingSelection = .googleColab })
                    RemoteGPUEntry(store: app.mediaStore.remote)
                    engineDeckSection
                    modelLibrarySection
                }
                .padding(Theme.space6)
                .frame(width: min(1360, max(820, space.size.width)), alignment: .leading)
                .frame(minWidth: space.size.width)
            }
        }
        .background(Theme.windowBackground)
        .navigationTitle("Local Engines")
        .overlay(alignment: .bottom) {
            if !app.broadcastCleanMode {
                NoticeBar(text: $engineStore.notice)
            }
        }
        .sheet(item: $loaderTarget) { target in
            ModelLoaderSheet(initialModel: target.model, initialEngineID: target.engineID)
                .environment(app)
        }
        .sheet(isPresented: $showHuggingFaceDownloader) {
            HuggingFaceDownloaderSheet()
                .environment(app)
        }
        .sheet(item: $engineStore.actionLog) { _ in
            EngineActionLogSheet()
                .environment(app)
        }
        .confirmationDialog(
            "Move \(pendingTrashModel?.name ?? "model") to Trash?",
            isPresented: Binding(get: { pendingTrashModel != nil }, set: { if !$0 { pendingTrashModel = nil } }),
            titleVisibility: .visible,
            presenting: pendingTrashModel
        ) { item in
            Button("Move to Trash", role: .destructive) {
                Task { await store.trashModel(item) }
            }
        } message: { item in
            Text("Moves \(item.name) (\(item.formattedSize)) from ~/AI-Models/ to macOS Trash to reclaim disk space.")
        }
        .task {
            if store.lastScanDate == nil {
                await store.rescan()
            }
        }
    }

    // MARK: - Hero Hardware Telemetry Strip

    private var hardwareHeroStrip: some View {
        let mem = store.memory
        return VStack(alignment: .leading, spacing: Theme.space4) {
            HStack(alignment: .top, spacing: Theme.space4) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: Theme.space2) {
                        Text(mem.chipName)
                            .font(.system(size: 20, weight: .medium))
                            .foregroundStyle(Theme.textPrimary)
                        StudioTag(text: "\(mem.cpuCoreCount) cores", monospaced: true)
                        if mem.gpuRecommendedMaxGB > 0 {
                            StudioTag(
                                text: String(format: "GPU ceiling %.0f GB", mem.gpuRecommendedMaxGB),
                                monospaced: true
                            )
                        }
                    }
                    Text("\(store.liveCount) live · \(store.installedCount) of \(store.engines.count) installed · \(store.models.count) local models indexed")
                        .font(.system(size: 13))
                        .monospacedDigit()
                        .foregroundStyle(Theme.textSecondary)
                }

                Spacer()

                HStack(spacing: Theme.space2) {
                    if !app.recordingMode, store.availableUpdateCount > 0 {
                        StudioTag(
                            text: "\(store.availableUpdateCount) \(store.availableUpdateCount == 1 ? "update" : "updates")",
                            foreground: Theme.working,
                            background: Theme.working.opacity(0.14),
                            border: Theme.working.opacity(0.35),
                            monospaced: true
                        )
                    }
                    if store.totalLoadedLocalModelCount > 0 {
                        let count = store.totalLoadedLocalModelCount
                        let isEjecting = !store.unloadingModelKeys.isEmpty
                        Button {
                            Task { await store.unloadAllModels() }
                        } label: {
                            Label(
                                isEjecting ? "Ejecting…" : (count > 1 ? "Eject All (\(count))" : "Eject Model"),
                                systemImage: "eject.fill"
                            )
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                        .disabled(isEjecting)
                        .help("Eject all loaded local models to release unified memory")
                    }

                    Button {
                        Task { await store.checkUpdates(forceRefresh: true) }
                    } label: {
                        Label(store.isCheckingUpdates ? "Checking…" : "Check Updates", systemImage: "arrow.down.circle")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .disabled(store.isCheckingUpdates)

                    Button {
                        Task { await store.rescan() }
                    } label: {
                        Label(store.isScanning ? "Scanning…" : "Rescan", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                    .disabled(store.isScanning)
                }
            }

            // Proportional UMA Memory Bar
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Unified Memory Architecture")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                    Spacer()
                    Text(String(format: "%.1f / %.0f GB UMA", mem.usedGB, mem.totalGB))
                        .font(.system(size: 14, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(Theme.textPrimary)
                    Text(String(format: "(%.0f%%)", mem.utilizationFraction * 100))
                        .font(.system(size: 12, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(Theme.textMuted)
                }

                GeometryReader { geo in
                    let total = max(1, Double(mem.totalMemoryBytes))
                    let wiredFrac = Double(mem.wiredMemoryBytes) / total
                    let activeFrac = Double(mem.activeMemoryBytes) / total
                    let compressedFrac = Double(mem.compressedMemoryBytes) / total
                    let w = geo.size.width

                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Theme.raisedBackground)
                        HStack(spacing: 1) {
                            Rectangle()
                                .fill(Theme.accent)
                                .frame(width: max(0, w * wiredFrac))
                            Rectangle()
                                .fill(Theme.accentInk.opacity(0.7))
                                .frame(width: max(0, w * activeFrac))
                            Rectangle()
                                .fill(Theme.working.opacity(0.8))
                                .frame(width: max(0, w * compressedFrac))
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                }
                .frame(height: 8)

                HStack(spacing: Theme.space4) {
                    memoryLegendItem(color: Theme.accent, label: "Wired", value: String(format: "%.1f GB", mem.wiredGB))
                    memoryLegendItem(color: Theme.accentInk.opacity(0.7), label: "Active", value: MacMemoryTelemetry.formatBytesGB(mem.activeMemoryBytes))
                    memoryLegendItem(color: Theme.working.opacity(0.8), label: "Compressed", value: MacMemoryTelemetry.formatBytesGB(mem.compressedMemoryBytes))
                    memoryLegendItem(color: Theme.textMuted.opacity(0.4), label: "Available", value: MacMemoryTelemetry.formatBytesGB(mem.availableMemoryBytes))
                    Spacer()
                    if let error = store.error {
                        Text(error)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.danger)
                            .lineLimit(1)
                    }
                }
            }
        }
        .studioCard(padding: Theme.space5, cornerRadius: Theme.cardRadius)
    }

    private func memoryLegendItem(color: Color, label: String, value: String) -> some View {
        HStack(spacing: 5) {
            StatusDot(color: color, size: 6)
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(Theme.textMuted)
            Text(value)
                .font(.system(size: 11, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(Theme.textSecondary)
        }
    }

    // MARK: - 13-Engine Control Deck

    private var engineDeckSection: some View {
        VStack(alignment: .leading, spacing: Theme.space3) {
            HStack {
                Text("Apple Silicon engines")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                Picker("Filter engines", selection: $engineFilter) {
                    ForEach(EngineFilter.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 260)
            }

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 340, maximum: 480), spacing: Theme.space3)],
                alignment: .leading,
                spacing: Theme.space3
            ) {
                ForEach(filteredEngines) { engine in
                    engineCard(engine)
                }
            }
        }
    }

    private func engineCard(_ status: EngineStatus) -> some View {
        let descriptor = status.descriptor
        let update = store.updateStatus(for: status.id)
        let isBusy = store.busyEngineIDs.contains(status.id)
        let requiresModelToStart: Bool = [.splash, .tensorfold, .rapidMlx, .llamaCpp].contains(status.id)

        return VStack(alignment: .leading, spacing: Theme.space3) {
            // Row 1: Status dot, single-line Name, single-line Port pill
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .center, spacing: Theme.space2) {
                    StatusDot(color: statusDotColor(for: status), size: 6)
                    Text(descriptor.displayName)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                        .layoutPriority(1)

                    Spacer(minLength: 4)

                    StudioTag(
                        text: ":\(String(status.effectivePort))",
                        foreground: status.isLive ? Theme.done : Theme.textMuted,
                        background: status.isLive ? Theme.done.opacity(0.12) : Theme.raisedBackground,
                        border: status.isLive ? Theme.done.opacity(0.3) : Theme.hairline,
                        monospaced: true
                    )
                    .lineLimit(1)
                    .fixedSize()
                }

                // Row 2: Installed version + compact single-line update pill
                HStack(alignment: .center, spacing: 6) {
                    if let version = status.installedVersion {
                        Text("v\(version)")
                            .font(.system(size: 11, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(Theme.textMuted)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    } else if !status.isInstalled {
                        StudioTag(text: (store.lastScanDate == nil && store.isScanning) ? "Checking…" : "Not installed")
                            .fixedSize()
                    }

                    if !app.recordingMode, let update, update.hasUpdate, let latest = update.latestVersion {
                        Button {
                            store.updateEngine(status.id)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.up.circle.fill")
                                    .font(.system(size: 10.5))
                                Text("Update → v\(latest)")
                                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                                    .monospacedDigit()
                                    .lineLimit(1)
                            }
                            .foregroundStyle(Theme.working)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Theme.working.opacity(0.15), in: RoundedRectangle(cornerRadius: Theme.tagRadius))
                            .overlay(
                                RoundedRectangle(cornerRadius: Theme.tagRadius)
                                    .strokeBorder(Theme.working.opacity(0.42), lineWidth: 0.75)
                            )
                            .fixedSize()
                        }
                        .buttonStyle(.plain)
                        .disabled(isBusy)
                        .help("Update to latest version v\(latest) (\(descriptor.updateCommand))")
                    }

                    Spacer(minLength: 0)
                }
                .frame(minHeight: 18)
            }

            // Tagline
            Text(descriptor.tagline)
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(2)
                .frame(minHeight: 32, alignment: .topLeading)

            // Live loaded models & metrics strip (with individual 1-click Eject buttons)
            if status.isLive {
                VStack(alignment: .leading, spacing: 5) {
                    if !status.loadedModelIDs.isEmpty {
                        ForEach(Array(status.loadedModelIDs.prefix(6)), id: \.self) { loadedModelID in
                            let unloading = store.isUnloadingModel(loadedModelID, on: status.id)
                            HStack(spacing: 6) {
                                StatusDot(color: Theme.done, size: 5)
                                Text(app.redactedDiagnostic(loadedModelID))
                                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                                    .foregroundStyle(Theme.textPrimary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer(minLength: 4)
                                Button {
                                    Task { await store.unloadModel(loadedModelID, on: status.id) }
                                } label: {
                                    if unloading {
                                        ProgressView()
                                            .controlSize(.mini)
                                            .frame(width: 12, height: 12)
                                    } else {
                                        Image(systemName: "eject.fill")
                                            .font(.system(size: 10))
                                            .foregroundStyle(Theme.textSecondary)
                                    }
                                }
                                .buttonStyle(.borderless)
                                .disabled(unloading)
                                .help("Eject \(loadedModelID) from memory")
                            }
                        }
                        if status.loadedModelIDs.count > 6 {
                            Text("+\(status.loadedModelIDs.count - 6) more loaded")
                                .font(.system(size: 10.5, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(Theme.textMuted)
                        }
                        if let tps = status.metrics?.avgGenerationTPS, tps > 0 {
                            HStack {
                                Spacer()
                                Text(String(format: "%.1f tok/s", tps))
                                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                    .monospacedDigit()
                                    .foregroundStyle(Theme.done)
                            }
                        }
                    } else {
                        HStack(spacing: Theme.space2) {
                            if !status.availableModelIDs.isEmpty {
                                Text("\(status.availableModelIDs.count) models ready")
                                    .font(.system(size: 11))
                                    .monospacedDigit()
                                    .foregroundStyle(Theme.textSecondary)
                            } else {
                                Text("Listening · idle")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.textMuted)
                            }
                            Spacer()
                            if let tps = status.metrics?.avgGenerationTPS, tps > 0 {
                                Text(String(format: "%.1f tok/s", tps))
                                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                                    .monospacedDigit()
                                    .foregroundStyle(Theme.done)
                            }
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(Theme.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
            }

            // Capability pills (wrapping cleanly so none ever clip in compact cards)
            let capLabels = Array(descriptor.capabilities.labels.prefix(4))
            if !capLabels.isEmpty {
                WrappingTagLayout(spacing: 4) {
                    ForEach(capLabels, id: \.self) { label in
                        StudioTag(text: label)
                    }
                }
            }

            Spacer(minLength: 0)

            Divider().overlay(Theme.hairline)

            // Action Controls — compact icon-only utilities + fixedSize text buttons so zero truncation occurs
            HStack(spacing: 6) {
                if status.isLive {
                    Button {
                        Task { await store.stopEngine(status.id) }
                    } label: {
                        Image(systemName: "stop.fill")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isBusy)
                    .help("Stop \(descriptor.displayName)")

                    let resolvedModelID = store.resolvedDefaultModelID(for: status)
                    Button {
                        if let modelID = resolvedModelID {
                            app.openInCodeStudio(engineID: status.id, modelID: modelID)
                        }
                    } label: {
                        Label("Code", systemImage: "chevron.left.forwardslash.chevron.right")
                            .lineLimit(1)
                    }
                    .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(resolvedModelID == nil)
                    .help(resolvedModelID == nil
                        ? "No models installed in \(descriptor.displayName)"
                        : "Open \(descriptor.displayName) in Code Studio")
                } else if status.isInstalled {
                    Button {
                        if requiresModelToStart {
                            loaderTarget = LoaderSheetTarget(model: nil, engineID: status.id)
                        } else {
                            let bestOpts = descriptor.bestSpeedOptions(for: nil, availableModels: store.models)
                            Task { _ = await store.startEngine(descriptor, model: nil, options: bestOpts) }
                        }
                    } label: {
                        Label(requiresModelToStart ? "Load & Start…" : "Start", systemImage: "play.fill")
                            .lineLimit(1)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(isBusy)

                    if let firstCompatible = store.models.first(where: { $0.isChatCapable && !$0.isDraftModel && $0.compatibleEngines.contains(status.id) }) {
                        Button {
                            let bestOpts = descriptor.bestSpeedOptions(for: firstCompatible, availableModels: store.models)
                            Task {
                                let ok = await store.loadModel(firstCompatible, on: status.id, options: bestOpts)
                                if ok {
                                    app.openInCodeStudio(engineID: status.id, modelID: firstCompatible.id)
                                }
                            }
                        } label: {
                            Image(systemName: "gauge.with.dots.needle.67percent")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(isBusy)
                        .help("Best Speed: start \(descriptor.displayName) with \(firstCompatible.name)")
                    }
                } else if store.lastScanDate == nil && store.isScanning {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text("Checking…")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.textMuted)
                    }
                } else if LocalEngineStore.isBrowserDownloadInstall(descriptor) {
                    Button {
                        store.runInstall(for: descriptor)
                    } label: {
                        Label("Download…", systemImage: "arrow.up.right.square")
                            .lineLimit(1)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize(horizontal: true, vertical: false)
                    .help("Open \(LocalEngineStore.browserDownloadURL(for: descriptor).absoluteString)")
                } else {
                    Button {
                        store.runInstall(for: descriptor)
                    } label: {
                        Label("Install", systemImage: "square.and.arrow.down")
                            .lineLimit(1)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(isBusy)
                    .help(descriptor.installCommand ?? "Install \(descriptor.displayName)")
                }

                if status.isInstalled {
                    Button {
                        store.runUpdate(for: descriptor)
                    } label: {
                        Image(systemName: "arrow.down.circle")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isBusy)
                    .help("Update \(descriptor.displayName) (\(descriptor.updateCommand))")
                }

                if status.isLive, let webUI = status.webUIURL {
                    Button {
                        NSWorkspace.shared.open(webUI)
                    } label: {
                        Image(systemName: "safari")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Open WebUI (\(webUI.absoluteString))")
                }

                if let repoURL = descriptor.repoURL ?? Optional(descriptor.websiteURL) {
                    Link(destination: repoURL) {
                        Image(systemName: "arrow.up.right.square")
                            .font(.system(size: 12))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Open repository: \(repoURL.absoluteString)")
                }

                Spacer(minLength: 4)

                if status.isLive {
                    Button {
                        cliLauncherEngineID = status.id
                    } label: {
                        Label("Launch CLI", systemImage: "terminal")
                            .font(.system(size: 11, weight: .medium))
                            .lineLimit(1)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize(horizontal: true, vertical: false)
                    .help("Configure and launch Claude Code, Codex, OpenCode, Antigravity or Hermes on \(descriptor.displayName)")
                    .popover(
                        isPresented: Binding(
                            get: { cliLauncherEngineID == status.id },
                            set: { if !$0 && cliLauncherEngineID == status.id { cliLauncherEngineID = nil } }
                        ),
                        arrowEdge: .bottom
                    ) {
                        CLILauncherPopover(
                            initialEngineID: status.id,
                            workspaceURL: app.studioStore.workspaceURL ?? WorkspaceManager.defaultProjectsParentURL,
                            dismiss: { cliLauncherEngineID = nil }
                        )
                        .environment(app)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .studioCard(
            padding: Theme.space4,
            cornerRadius: Theme.cardRadius,
            border: status.isLive ? Theme.done.opacity(0.28) : Theme.hairline
        )
    }

    private func statusDotColor(for status: EngineStatus) -> Color {
        switch status.state {
        case .running: Theme.done
        case .starting, .stopping: Theme.working
        case .error: Theme.danger
        case .idle, .notInstalled: Theme.textMuted.opacity(0.5)
        }
    }

    // MARK: - Unified ~/AI-Models + External Drive Model Library

    private var modelLibrarySection: some View {
        VStack(alignment: .leading, spacing: Theme.space3) {
            HStack(spacing: Theme.space3) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Model library")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                    Text("~/AI-Models & external drives · \(filteredModels.count) shown")
                        .font(.system(size: 12))
                        .monospacedDigit()
                        .foregroundStyle(Theme.textMuted)
                }

                Spacer()

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textMuted)
                    TextField("Filter models", text: $modelQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .frame(width: 170)
                    if !modelQuery.isEmpty {
                        Button { modelQuery = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.textMuted)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Theme.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
                .overlay(RoundedRectangle(cornerRadius: Theme.chipRadius).strokeBorder(Theme.hairline))

                Picker("Storage", selection: $storageFilter) {
                    ForEach(StorageFilter.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .labelsHidden()
                .frame(width: 132)

                Picker("Format", selection: $formatFilter) {
                    ForEach(FormatFilter.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .labelsHidden()
                .frame(width: 118)

                Button {
                    showHuggingFaceDownloader = true
                } label: {
                    Label("Hugging Face…", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Download MLX or GGUF models from Hugging Face into ~/AI-Models/")

                Button {
                    Task { await store.scanExternalM2HDD() }
                } label: {
                    Label(
                        store.isScanningExternalVolume ? "Scanning External…" : (store.didScanExternalVolume ? "Rescan External" : "Scan External"),
                        systemImage: "externaldrive"
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(store.isScanning)
                .help("Scan external model folders (MAIACHAT_EXTERNAL_MODELS_DIR or mounted volumes; may prompt macOS Removable Volumes access on first run)")
            }

            if filteredModels.isEmpty {
                VStack(spacing: 8) {
                    if store.lastScanDate == nil && store.isScanning {
                        ProgressView()
                            .controlSize(.small)
                        Text("Scanning local models…")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Theme.textSecondary)
                        Text("Indexing ~/AI-Models and live local engine APIs")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textMuted)
                    } else {
                        Image(systemName: "externaldrive")
                            .font(.system(size: 22))
                            .foregroundStyle(Theme.textMuted)
                        Text("No models match this filter")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Theme.textSecondary)
                        Text("Place MLX, GGUF, or STQ weights under ~/AI-Models/ or click Scan External")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textMuted)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(Theme.space6)
                .studioCard()
            } else {
                VStack(spacing: 0) {
                    // Column header
                    HStack(spacing: Theme.space3) {
                        Text("Model").frame(maxWidth: .infinity, alignment: .leading)
                        Text("Format").frame(width: 72, alignment: .leading)
                        Text("Storage").frame(width: 96, alignment: .leading)
                        Text("Size").frame(width: 74, alignment: .trailing)
                        Text("Compatible").frame(width: 170, alignment: .leading)
                        Text("Action").frame(width: 184, alignment: .trailing)
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.textMuted)
                    .padding(.horizontal, Theme.space4)
                    .padding(.vertical, 10)
                    .background(Theme.raisedBackground.opacity(0.6))

                    Divider().overlay(Theme.hairline)

                    ForEach(filteredModels) { entry in
                        modelRow(entry)
                        if entry.id != filteredModels.last?.id {
                            Divider().overlay(Theme.hairline)
                        }
                    }
                }
                .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.cardRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.cardRadius)
                        .strokeBorder(Theme.hairline, lineWidth: 1)
                )
            }
        }
    }

    private func modelRow(_ model: LocalModelEntry) -> some View {
        HStack(spacing: Theme.space3) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    if model.isLoaded {
                        StatusDot(color: Theme.done, size: 6)
                    }
                    Text(model.name)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let quant = model.quantization {
                        StudioTag(text: quant, monospaced: true)
                    }
                    if model.isDraftModel {
                        StudioTag(text: "Draft", foreground: Theme.accentInk, background: Theme.accentSubtle)
                    } else if !model.isChatCapable {
                        StudioTag(text: "Embedding")
                    }
                }
                if model.isLoaded, let engineID = model.activeEngineID {
                    Text("Loaded on \(EngineDescriptor.descriptor(for: engineID).displayName)")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.done)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            StudioTag(text: model.format.rawValue)
                .frame(width: 72, alignment: .leading)

            Text(model.storageLocation.rawValue)
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 96, alignment: .leading)

            Text(model.formattedSize)
                .font(.system(size: 12, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 74, alignment: .trailing)

            Text(model.compatibleEngines.prefix(3).map { EngineDescriptor.descriptor(for: $0).displayName }.joined(separator: ", "))
                .font(.system(size: 11))
                .foregroundStyle(Theme.textMuted)
                .lineLimit(1)
                .frame(width: 170, alignment: .leading)

            HStack(spacing: 6) {
                if model.isLoaded, let activeEngine = model.activeEngineID {
                    let unloading = store.isUnloadingModel(model.id, on: activeEngine)
                    Button {
                        Task { await store.unloadModel(model.id, on: activeEngine) }
                    } label: {
                        HStack(spacing: 4) {
                            if unloading {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "eject.fill")
                                    .font(.system(size: 10.5))
                            }
                            Text(unloading ? "Ejecting" : "Eject")
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(unloading)
                    .help("Eject \(model.name) from \(EngineDescriptor.descriptor(for: activeEngine).displayName) memory")

                    if model.isChatCapable {
                        Button("Code") {
                            app.openInCodeStudio(engineID: activeEngine, modelID: model.id)
                        }
                        .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))
                    }
                } else {
                    if model.isChatCapable, let targetEngine = model.preferredEngineID {
                        let loading = store.isLoadingModel(model.id, on: targetEngine)
                        Button {
                            let desc = EngineDescriptor.descriptor(for: targetEngine)
                            var opts = desc.bestSpeedOptions(for: model, availableModels: store.models)
                            if LocalEngineStore.supportsMultiModelCoResidency(targetEngine) {
                                // Keep co-resident small models loaded when plenty of UMA headroom exists.
                                let estimated = Double(model.sizeBytes) * 1.25
                                if model.sizeBytes > 0 && estimated < Double(store.memory.availableMemoryBytes) * 0.75 {
                                    opts.exclusiveGPUSlot = false
                                }
                            }
                            Task {
                                let ok = await store.loadModel(model, on: targetEngine, options: opts)
                                if ok {
                                    app.openInCodeStudio(engineID: targetEngine, modelID: model.id)
                                }
                            }
                        } label: {
                            if loading {
                                ProgressView().controlSize(.mini)
                            } else {
                                Text("Best Speed")
                            }
                        }
                        .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))
                        .disabled(loading)
                        .help("Load on \(EngineDescriptor.descriptor(for: targetEngine).displayName) with Best Speed preset")
                    }
                    Button("Load…") {
                        loaderTarget = LoaderSheetTarget(model: model, engineID: model.preferredEngineID)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    if !app.broadcastCleanMode && store.canTrashModel(model) {
                        Button(role: .destructive) {
                            pendingTrashModel = model
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Move \(model.name) to macOS Trash")
                    }
                }
            }
            .frame(width: 228, alignment: .trailing)
        }
        .padding(.horizontal, Theme.space4)
        .padding(.vertical, 10)
    }
}

/// Live streaming output modal for 1-click engine updates and installs.
struct EngineActionLogSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    private var log: EngineActionLog? { app.engineStore.actionLog }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let log {
                HStack(spacing: Theme.space3) {
                    StatusDot(
                        color: log.isRunning ? Theme.working : (log.finishedSuccessfully == true ? Theme.done : Theme.danger),
                        size: 8
                    )
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(log.kind.rawValue) \(log.descriptor.displayName)")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(Theme.textPrimary)
                        Text(app.redactedDiagnostic(log.command))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Theme.textMuted)
                            .lineLimit(1)
                    }
                    Spacer()
                    if log.isRunning {
                        ProgressView().controlSize(.small)
                    }
                    if let url = log.releaseURL {
                        Link("Release notes", destination: url)
                            .font(.system(size: 12))
                    }
                }
                .padding(Theme.space4)
                .background(Theme.cardBackground)

                Divider().overlay(Theme.hairline)

                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 3) {
                            ForEach(Array(log.lines.enumerated()), id: \.offset) { index, line in
                                Text(app.redactedDiagnostic(line))
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundStyle(line.hasPrefix("$ ") ? Theme.accentInk : Theme.textPrimary)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .id(index)
                            }
                        }
                        .padding(Theme.space4)
                    }
                    .background(Theme.codeBackground)
                    .onChange(of: log.lines.count) { _, count in
                        if count > 0 { proxy.scrollTo(count - 1, anchor: .bottom) }
                    }
                }

                Divider().overlay(Theme.hairline)

                HStack {
                    Button("Copy command") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(log.command, forType: .string)
                    }
                    .buttonStyle(.bordered)
                    Spacer()
                    if log.isRunning {
                        Button("Cancel", role: .destructive) {
                            app.engineStore.cancelActiveAction()
                        }
                    } else {
                        Button("Done") {
                            app.engineStore.actionLog = nil
                            dismiss()
                        }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                    }
                }
                .padding(Theme.space4)
                .background(Theme.cardBackground)
            }
        }
        .frame(width: 620, height: 420)
    }
}

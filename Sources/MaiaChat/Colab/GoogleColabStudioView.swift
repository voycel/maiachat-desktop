import AppKit
import MaiaCore
import SwiftUI

/// Dedicated Google Colab GPU Studio inside MaiaChat Desktop:
/// - Connects to the user's paid Google AI Plus/Pro/Ultra or Colab Pro/Pro+ account via `google-colab-cli`.
/// - Displays live Compute Unit balance, hourly burn rate, and GPU VRAM telemetry.
/// - Lets users pick GPU, workload (All-in-One, Chat/Coding, Images/Video, Python), Hugging Face models,
///   and storage mode (Fast VM SSD `hf_transfer` or persistent Google Drive Cache).
/// - Manages automatic idle Compute-Unit protection with an on-screen 5-minute countdown and optional
///   small local Apple Silicon model advisor.
struct GoogleColabStudioView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var colorScheme
    var onOpenCodeStudio: (() -> Void)?
    var onOpenMediaStudio: (() -> Void)?

    @ViewState private var customChatRepo = ""
    @ViewState private var customImageRepo = ""
    @ViewState private var customVideoRepo = ""
    @ViewState private var hfTokenDraft = ""
    @ViewState private var loadRepoDraft = ""
    @ViewState private var loadModality: ColabModelModality = .chat
    @ViewState private var loadSaveToDrive = true
    @ViewState private var pythonCode = """
    import torch
    print("CUDA available:", torch.cuda.is_available())
    if torch.cuda.is_available():
        print("GPU:", torch.cuda.get_device_name(0))
        free, total = torch.cuda.mem_get_info()
        print(f"VRAM: {(total - free)/1e9:.1f} / {total/1e9:.1f} GB")
    """
    @ViewState private var showAdvancedCompliance = false

    private var store: ColabStore { app.colabStore }
    private var clean: Bool { app.broadcastCleanMode }

    var body: some View {
        @Bindable var store = app.colabStore
        GeometryReader { space in
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.space6) {
                    heroTelemetryCard
                    if store.isConnected {
                        liveOperationsDeck
                    }
                    configurationDeck
                    modelAndStorageDeck
                    idleProtectionDeck
                    if store.isConnected {
                        pythonRunnerDeck
                    }
                    if !store.remoteSessions.isEmpty {
                        activeRemoteSessionsCard
                    }
                    termsAndComplianceFooter
                }
                .padding(Theme.space6)
                .frame(width: min(1320, max(780, space.size.width)), alignment: .leading)
                .frame(minWidth: space.size.width)
            }
        }
        .background(Theme.windowBackground)
        .navigationTitle("Google Colab")
        .overlay(alignment: .bottom) {
            if !clean {
                NoticeBar(text: $store.notice)
            }
        }
        .task {
            await store.refreshStatus(silent: true)
        }
    }

    // MARK: - 1. Hero Telemetry & Connection Deck

    private var heroTelemetryCard: some View {
        VStack(alignment: .leading, spacing: Theme.space4) {
            HStack(alignment: .top, spacing: Theme.space4) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: Theme.space2) {
                        StatusDot(color: statusColor, size: 8)
                        Text("Google Colab GPU")
                            .font(.system(size: 20, weight: .medium))
                            .foregroundStyle(Theme.textPrimary)
                        StudioTag(
                            text: statusBadgeText,
                            foreground: statusColor,
                            background: statusColor.opacity(0.12),
                            border: statusColor.opacity(0.32),
                            monospaced: true
                        )
                        if let version = store.cliStatus.version {
                            StudioTag(text: "CLI \(version)", monospaced: true)
                        }
                    }

                    Text("Run open-weight chat, coding agents, image & video generation, and Python on your Google AI Pro / Ultra Colab GPUs over a private 127.0.0.1 SSH tunnel.")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: Theme.space4)

                HStack(spacing: Theme.space2) {
                    Button {
                        Task { await store.refreshStatus(silent: false) }
                    } label: {
                        Label(store.isChecking ? "Checking…" : "Refresh", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .disabled(store.isChecking)

                    if !store.cliStatus.isInstalled {
                        Button {
                            store.installOrUpdateCLI()
                        } label: {
                            Label(store.isInstallingCLI ? "Installing…" : "Install Colab CLI", systemImage: "arrow.down.circle")
                        }
                        .buttonStyle(StudioPrimaryButtonStyle(controlSize: .regular))
                        .disabled(store.isInstallingCLI)
                    } else if store.isConnected {
                        Button("Stop Runtime", role: .destructive) {
                            store.stopRuntime()
                        }
                        .buttonStyle(.bordered)
                        .disabled(store.isStopping)
                    } else if store.isStarting {
                        Button("Cancel", role: .cancel) {
                            store.cancelStart()
                        }
                        .buttonStyle(.bordered)
                    } else {
                        Button {
                            store.startRuntime()
                        } label: {
                            Label("Start Colab Runtime", systemImage: "play.fill")
                        }
                        .buttonStyle(StudioPrimaryButtonStyle(controlSize: .regular))
                        .disabled(clean || store.usage?.meetsPaidToSRequirement == false)
                    }
                }
            }

            if store.isStarting, let progressMsg = store.startProgressMessage {
                HStack(spacing: Theme.space2) {
                    ProgressView().controlSize(.small)
                    Text(progressMsg)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Theme.accentInk)
                }
                .padding(.horizontal, Theme.space3)
                .padding(.vertical, Theme.space2)
                .background(Theme.accentSubtle, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
            }

            if let err = store.error {
                HStack(alignment: .top, spacing: Theme.space2) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.danger)
                        .padding(.top, 1)
                    Text(app.redactedDiagnostic(err))
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.danger)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Dismiss") { store.error = nil }
                        .buttonStyle(.borderless)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textSecondary)
                }
                .padding(Theme.space3)
                .background(Theme.danger.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.chipRadius))
                .overlay(RoundedRectangle(cornerRadius: Theme.chipRadius).strokeBorder(Theme.danger.opacity(0.28)))
            }

            // Compute Units & Hardware Telemetry Strip
            Divider().overlay(Theme.hairline)

            HStack(spacing: Theme.space4) {
                telemetryFigure(
                    label: "Compute unit balance",
                    value: clean ? "Hidden" : (store.usage.map { String(format: "%.1f CU", $0.currentBalance) } ?? "Not signed in"),
                    detail: balanceDetailText,
                    accent: store.usage?.meetsPaidToSRequirement == true ? Theme.done : Theme.textSecondary
                )

                Divider().frame(height: 44).overlay(Theme.hairline)

                telemetryFigure(
                    label: "Burn rate",
                    value: String(format: "%.2f CU/hr", store.isConnected ? store.liveBurnRatePerHour : (store.usage?.usageRatePerHour ?? 0)),
                    detail: store.isConnected
                        ? "Active on \(store.activeConnection?.accelerator.displayName ?? "Colab")"
                        : "Est. ~\(String(format: "%.1f", store.config.accelerator.estimatedCURatePerHour)) CU/hr on \(store.config.accelerator.rawValue)",
                    accent: store.isConnected ? Theme.working : Theme.textPrimary
                )

                Divider().frame(height: 44).overlay(Theme.hairline)

                telemetryFigure(
                    label: "Estimated hours left",
                    value: clean ? "Hidden" : estimatedHoursLabel,
                    detail: "On \(store.config.accelerator.shortTag)",
                    accent: Theme.textPrimary
                )

                Divider().frame(height: 44).overlay(Theme.hairline)

                telemetryFigure(
                    label: "Idle protection",
                    value: store.isShowingIdleWarning
                        ? store.formattedCountdown
                        : (store.isConnected
                           ? (store.idleElapsedMinutes == 0 ? "Active" : "Idle \(store.idleElapsedMinutes)/\(store.config.idleTimeoutMinutes)m")
                           : "\(store.config.idleTimeoutMinutes)m + \(store.config.warningCountdownSeconds / 60)m"),
                    detail: store.isShowingIdleWarning
                        ? "Auto-stopping soon"
                        : (store.config.useLocalAIIdleAdvisor ? "Watchdog + local AI advisor" : "Automatic idle stop"),
                    accent: store.isShowingIdleWarning ? Theme.working : (store.isConnected ? Theme.done : Theme.accentInk)
                )

                Spacer(minLength: 0)

                VStack(alignment: .trailing, spacing: 6) {
                    if store.cliStatus.isInstalled {
                        Button(store.usage == nil ? "Sign in with Google…" : "Switch Account…") {
                            store.launchOfficialGoogleSignIn()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    if store.cliStatus.hasUpdateAvailable {
                        Button("Update CLI to \(store.cliStatus.latestVersion ?? "")") {
                            store.installOrUpdateCLI()
                        }
                        .buttonStyle(.borderless)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.accentInk)
                    } else {
                        Button("Manage Colab Units") {
                            store.openColabBillingPage()
                        }
                        .buttonStyle(.borderless)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textSecondary)
                    }
                }
            }

            // Live GPU VRAM bar when connected
            if let ws = store.workerStatus, ws.vramTotalMB > 0 {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(clean ? "Google Colab GPU" : ws.gpuName)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.textSecondary)
                        Spacer()
                        Text(ws.vramLabel)
                            .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(Theme.textPrimary)
                        Text(String(format: "(%.0f%%)", ws.vramFraction * 100))
                            .font(.system(size: 11.5, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(Theme.textMuted)
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 3).fill(Theme.raisedBackground)
                            RoundedRectangle(cornerRadius: 3)
                                .fill(ws.vramFraction > 0.9 ? Theme.working : Theme.accent)
                                .frame(width: max(4, geo.size.width * ws.vramFraction))
                        }
                    }
                    .frame(height: 6)
                }
            }
        }
        .studioCard()
    }

    // MARK: - 2. Live Operations Deck (Visible When Connected)

    private var liveOperationsDeck: some View {
        VStack(alignment: .leading, spacing: Theme.space4) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Active runtime controls")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Text(liveSessionSummary)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                HStack(spacing: Theme.space2) {
                    if let firstChat = store.chatModels.first {
                        Button {
                            app.studioStore.selectRoute(.googleColab(modelID: firstChat.id, displayName: firstChat.id))
                            if let onOpenCodeStudio {
                                onOpenCodeStudio()
                            } else {
                                app.pendingSelection = .codeStudio
                            }
                        } label: {
                            Label("Code Studio", systemImage: "chevron.left.forwardslash.chevron.right")
                        }
                        .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))
                        .fixedSize()
                    }

                    if !store.mediaModels.isEmpty || store.discoveredModels.contains(where: { $0.capabilities.contains(.images) || $0.capabilities.contains(.videos) }) {
                        Button {
                            if let firstImg = store.mediaModels.first(where: { $0.modality == .image }) {
                                app.mediaStore.useModel(firstImg)
                            } else if let firstVid = store.mediaModels.first(where: { $0.modality == .video }) {
                                app.mediaStore.useModel(firstVid)
                            }
                            if let onOpenMediaStudio {
                                onOpenMediaStudio()
                            } else {
                                app.pendingSelection = .mediaStudio
                            }
                        } label: {
                            Label("Media Studio", systemImage: "photo.on.rectangle")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .fixedSize()
                    }

                    Button {
                        store.syncCacheToGoogleDrive()
                    } label: {
                        Label(store.isSyncingDrive ? "Syncing…" : "Sync Drive", systemImage: "externaldrive.badge.icloud")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize()
                    .disabled(store.isSyncingDrive || store.workerStatus?.driveMounted != true)
                }
            }

            // Ready endpoints discovered over the tunnel
            if !store.discoveredModels.isEmpty {
                VStack(alignment: .leading, spacing: Theme.space2) {
                    Text("Available models on this runtime")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                    ForEach(store.discoveredModels) { model in
                        HStack(spacing: Theme.space3) {
                            StatusDot(color: model.ready ? Theme.done : Theme.working, size: 6)
                            Text(clean ? "Colab model" : model.id)
                                .font(.system(size: 12.5, design: .monospaced))
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            StudioTag(
                                text: model.capabilities.map { $0.rawValue.capitalized }.sorted().joined(separator: " · "),
                                monospaced: true
                            )
                            Text(model.ready ? "Ready" : "Loading…")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(model.ready ? Theme.done : Theme.working)
                            if model.capabilities.contains(.chat) {
                                Button("Select for Chat") {
                                    app.studioStore.selectRoute(.googleColab(modelID: model.id, displayName: model.id))
                                    app.pendingSelection = .codeStudio
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                        }
                        .padding(.horizontal, Theme.space3)
                        .padding(.vertical, 8)
                        .background(Theme.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
                    }
                }
            }

            // On-demand Hugging Face downloader on the running Colab VM
            Divider().overlay(Theme.hairline)

            VStack(alignment: .leading, spacing: Theme.space2) {
                Text("Download and load another model onto this Colab GPU")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                HStack(spacing: Theme.space2) {
                    TextField("Hugging Face repo ID (e.g. Qwen/Qwen3-32B or black-forest-labs/FLUX.1-schnell)", text: $loadRepoDraft)
                        .textFieldStyle(.roundedBorder)
                    Picker("Type", selection: $loadModality) {
                        Text("Chat").tag(ColabModelModality.chat)
                        Text("Image").tag(ColabModelModality.image)
                        Text("Video").tag(ColabModelModality.video)
                    }
                    .labelsHidden()
                    .frame(width: 96)
                    .id(colorScheme)
                    Toggle("Save to Drive", isOn: $loadSaveToDrive)
                        .toggleStyle(.checkbox)
                        .disabled(store.workerStatus?.driveMounted != true)
                    Button("Download & Load") {
                        store.downloadAndLoadModel(repoID: loadRepoDraft, modality: loadModality, saveToDrive: loadSaveToDrive)
                        loadRepoDraft = ""
                    }
                    .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))
                    .disabled(!ColabValidation.isValidHuggingFaceRepoID(loadRepoDraft))
                }

                if !store.downloadJobs.isEmpty {
                    ForEach(store.downloadJobs.prefix(4)) { job in
                        HStack(spacing: Theme.space2) {
                            if job.isActive {
                                ProgressView().controlSize(.mini)
                            } else {
                                StatusDot(color: job.status == "completed" ? Theme.done : Theme.danger, size: 6)
                            }
                            Text(job.repoID)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(Theme.textPrimary)
                            Text(job.message)
                                .font(.system(size: 11.5))
                                .foregroundStyle(Theme.textSecondary)
                                .lineLimit(1)
                            Spacer()
                            if job.savedToDrive {
                                StudioTag(text: "Saved to Drive", foreground: Theme.done, monospaced: true)
                            }
                        }
                    }
                }

                if let cached = store.workerStatus?.cachedModels, !cached.isEmpty {
                    HStack(spacing: Theme.space2) {
                        Text("Cached on VM / Drive:")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.textMuted)
                        Text(cached.prefix(6).joined(separator: ", "))
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
            }
        }
        .studioCard()
    }

    // MARK: - 3. Accelerator & Workload Configuration Deck

    private var configurationDeck: some View {
        @Bindable var store = app.colabStore
        return VStack(alignment: .leading, spacing: Theme.space4) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Hardware & workload")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Text("Choose the Colab accelerator and workload profile, then click Start Colab Runtime")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                if store.isConnected {
                    StudioTag(text: "Stop runtime to change GPU", foreground: Theme.textMuted)
                }
            }

            // Accelerator selector grid
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220, maximum: 320), spacing: Theme.space3)], spacing: Theme.space3) {
                ForEach(ColabAccelerator.allCases) { accel in
                    let selected = store.config.accelerator == accel
                    Button {
                        store.config.accelerator = accel
                        // Auto-pick fitting default models when user switches GPU tier
                        if !ColabModelCatalog.chatPresets.contains(where: { $0.repoID == store.config.chatModelRepoID && $0.fits(accel) }) {
                            store.config.chatModelRepoID = ColabModelCatalog.recommendedDefault(for: .chat, accelerator: accel).repoID
                        }
                        if !ColabModelCatalog.imagePresets.contains(where: { $0.repoID == store.config.imageModelRepoID && $0.fits(accel) }) {
                            store.config.imageModelRepoID = ColabModelCatalog.recommendedDefault(for: .image, accelerator: accel).repoID
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(accel.displayName)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(Theme.textPrimary)
                                Spacer()
                                StudioTag(
                                    text: String(format: "~%.1f CU/hr", accel.estimatedCURatePerHour),
                                    foreground: selected ? Theme.accentInk : Theme.textSecondary,
                                    background: selected ? Theme.accentSubtle : Theme.raisedBackground,
                                    border: selected ? Theme.accent.opacity(0.4) : Theme.hairline,
                                    monospaced: true
                                )
                            }
                            HStack(spacing: Theme.space2) {
                                if accel.vramGB > 0 {
                                    Text("\(accel.vramGB) GB VRAM")
                                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                        .foregroundStyle(Theme.textPrimary)
                                        .lineLimit(1)
                                }
                                Text(accel.systemRAMLabel)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(Theme.textMuted)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                if let usage = store.usage, !clean, usage.currentBalance > 0 {
                                    Text(String(format: "~%.0f hrs", usage.estimatedHours(for: accel)))
                                        .font(.system(size: 11, design: .monospaced))
                                        .monospacedDigit()
                                        .foregroundStyle(Theme.done)
                                        .lineLimit(1)
                                }
                            }
                            Text(accel.summary)
                                .font(.system(size: 11.5))
                                .foregroundStyle(Theme.textSecondary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                        .padding(Theme.space3)
                        .frame(maxWidth: .infinity, minHeight: 108, alignment: .topLeading)
                        .background(selected ? Theme.accentSubtle.opacity(0.55) : Theme.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.chipRadius)
                                .strokeBorder(selected ? Theme.accent : Theme.hairline, lineWidth: selected ? 1.25 : 1)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(store.isConnected || store.isStarting)
                }
            }

            Divider().overlay(Theme.hairline)

            // Workload mode & options
            VStack(alignment: .leading, spacing: Theme.space3) {
                HStack(spacing: Theme.space4) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Workload mode")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.textSecondary)
                        Picker("Workload mode", selection: $store.config.workloadMode) {
                            ForEach(ColabWorkloadMode.allCases) { mode in
                                Text(mode.displayName).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(maxWidth: 540)
                        Text(store.config.workloadMode.subtitle)
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                }

                HStack(spacing: Theme.space4) {
                    if store.config.workloadMode.enablesChat {
                        Picker("LLM engine", selection: $store.config.llmBackend) {
                            ForEach(ColabLLMBackend.allCases) { backend in
                                Text(backend.displayName).tag(backend)
                            }
                        }
                        .frame(width: 330)
                        .id(colorScheme)
                    }

                    Toggle("Auto-fallback GPU if busy", isOn: $store.config.enableGPUFallback)
                        .toggleStyle(.checkbox)

                    if store.config.accelerator.supportsHighMemFlag {
                        Toggle("High-RAM shape", isOn: $store.config.highMemory)
                            .toggleStyle(.checkbox)
                    }
                    Spacer()
                }
            }
            .disabled(store.isConnected || store.isStarting)
        }
        .studioCard()
    }

    // MARK: - 4. Model Selection, Hugging Face Token & Google Drive Cache

    private var modelAndStorageDeck: some View {
        @Bindable var store = app.colabStore
        return VStack(alignment: .leading, spacing: Theme.space4) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Models & weight storage")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Text("Pick curated GPU-matched models or enter any Hugging Face repo ID. Cache on fast VM SSD or persist across sessions in Google Drive.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
            }

            Grid(alignment: .leading, horizontalSpacing: Theme.space4, verticalSpacing: Theme.space3) {
                if store.config.workloadMode.enablesChat {
                    modelPickerRow(
                        title: "Chat & coding model",
                        presets: ColabModelCatalog.chatPresets,
                        selection: $store.config.chatModelRepoID,
                        customDraft: $customChatRepo
                    )
                }
                if store.config.workloadMode.enablesMedia {
                    modelPickerRow(
                        title: "Image model",
                        presets: ColabModelCatalog.imagePresets,
                        selection: $store.config.imageModelRepoID,
                        customDraft: $customImageRepo
                    )
                    modelPickerRow(
                        title: "Video model",
                        presets: ColabModelCatalog.videoPresets,
                        selection: $store.config.videoModelRepoID,
                        customDraft: $customVideoRepo
                    )
                }
            }
            .disabled(store.isConnected || store.isStarting)

            Divider().overlay(Theme.hairline)

            // Storage mode: Fast VM SSD vs Google Drive Cache
            VStack(alignment: .leading, spacing: Theme.space3) {
                Text("Model download & cache storage")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)

                HStack(spacing: Theme.space3) {
                    ForEach(ColabModelStorageMode.allCases) { mode in
                        let selected = store.config.storageMode == mode
                        Button {
                            store.config.storageMode = mode
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Image(systemName: mode == .googleDriveCache ? "externaldrive.badge.icloud" : "bolt.fill")
                                        .font(.system(size: 12))
                                        .foregroundStyle(selected ? Theme.accentInk : Theme.textSecondary)
                                    Text(mode.displayName)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundStyle(Theme.textPrimary)
                                    Spacer()
                                }
                                Text(mode.description)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(Theme.textSecondary)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(Theme.space3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(selected ? Theme.accentSubtle.opacity(0.5) : Theme.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
                            .overlay(
                                RoundedRectangle(cornerRadius: Theme.chipRadius)
                                    .strokeBorder(selected ? Theme.accent : Theme.hairline, lineWidth: selected ? 1.25 : 1)
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(store.isConnected || store.isStarting)
                    }
                }

                if store.config.storageMode == .googleDriveCache {
                    HStack(spacing: Theme.space3) {
                        Text("Google Drive folder")
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.textSecondary)
                        TextField("MaiaChat-Models", text: $store.config.driveFolderName)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 220)
                            .disabled(store.isConnected || store.isStarting)
                        Text("/content/drive/MyDrive/\(ColabValidation.sanitizedDriveFolder(store.config.driveFolderName))")
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(Theme.textMuted)
                    }
                }

                // Optional Keychain Hugging Face token for gated models
                HStack(spacing: Theme.space3) {
                    Text("Hugging Face token (optional)")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.textSecondary)
                    SecureField(
                        store.hasHuggingFaceToken ? "Saved securely in macOS Keychain" : "hf_… (only needed for gated models like FLUX.1-dev or Gemma)",
                        text: $hfTokenDraft
                    )
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 340)
                    .disabled(clean)

                    Button("Save to Keychain") {
                        store.saveHuggingFaceToken(hfTokenDraft)
                        hfTokenDraft = ""
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(hfTokenDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || clean)

                    if store.hasHuggingFaceToken {
                        Button("Forget") {
                            store.forgetHuggingFaceToken()
                        }
                        .buttonStyle(.borderless)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.danger)
                    }
                }
            }
        }
        .studioCard()
    }

    // MARK: - 5. Idle Compute-Unit Protection Watchdog Deck

    private var idleProtectionDeck: some View {
        @Bindable var store = app.colabStore
        return VStack(alignment: .leading, spacing: Theme.space4) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Idle Compute Unit protection")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Text("Colab drains Compute Units continuously while a GPU VM stays allocated. MaiaChat monitors activity in the background and shows an on-screen countdown before stopping the VM automatically.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }

            HStack(spacing: Theme.space6) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Warn after idle for")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                    Picker("Idle timeout", selection: $store.config.idleTimeoutMinutes) {
                        ForEach(ColabRuntimeConfiguration.idleTimeoutChoices, id: \.self) { mins in
                            Text("\(mins) minutes").tag(mins)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 150)
                    .id(colorScheme)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("On-screen countdown before auto-stop")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                    Picker("Countdown", selection: $store.config.warningCountdownSeconds) {
                        ForEach(ColabRuntimeConfiguration.warningWindowChoices, id: \.self) { secs in
                            Text("\(secs / 60) \(secs == 60 ? "minute" : "minutes")").tag(secs)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 150)
                    .id(colorScheme)
                }

                Spacer()
            }

            VStack(alignment: .leading, spacing: Theme.space2) {
                Toggle(isOn: $store.config.useLocalAIIdleAdvisor) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Use small local Apple Silicon model as idle advisor")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(Theme.textPrimary)
                        Text("When a local engine (oMLX, Ollama, LM Studio, llama.cpp) is running, consults it before triggering the warning so active editing or research isn't interrupted.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                .toggleStyle(.checkbox)

                Toggle(isOn: Binding(
                    get: { !store.config.keepRunningOnAppQuit },
                    set: { store.config.keepRunningOnAppQuit = !$0 }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Automatically stop Colab VM when quitting MaiaChat Desktop")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(Theme.textPrimary)
                        Text("Recommended. Releases the remote GPU via `colab stop` on app exit so credits never leak overnight.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                .toggleStyle(.checkbox)
            }
        }
        .studioCard()
    }

    // MARK: - 6. Interactive GPU Python Runner

    private var pythonRunnerDeck: some View {
        VStack(alignment: .leading, spacing: Theme.space3) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Colab GPU Python runner")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Text("Execute Python, PyTorch, or diagnostic snippets directly on the connected Colab GPU")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                Button {
                    store.runPythonSnippet(pythonCode)
                } label: {
                    Label(store.isRunningPython ? "Running…" : "Run on Colab GPU", systemImage: "play.fill")
                }
                .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))
                .disabled(store.isRunningPython || pythonCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            TextEditor(text: $pythonCode)
                .font(.system(size: 12, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(Theme.space3)
                .frame(height: 116)
                .background(Theme.codeBackground, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
                .overlay(RoundedRectangle(cornerRadius: Theme.chipRadius).strokeBorder(Theme.hairline))

            if let result = store.lastPythonResult {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: Theme.space2) {
                        StatusDot(color: result.ok ? Theme.done : Theme.danger, size: 6)
                        Text(result.ok ? "Completed" : "Exited with code \(result.exitCode)")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(result.ok ? Theme.done : Theme.danger)
                        Text("\(result.durationMs) ms")
                            .font(.system(size: 11, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(Theme.textMuted)
                    }
                    let combined = [result.stdout, result.stderr].filter { !$0.isEmpty }.joined(separator: "\n")
                    if !combined.isEmpty {
                        ScrollView {
                            Text(verbatim: combined)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(Theme.textPrimary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 160)
                        .padding(Theme.space3)
                        .background(Theme.codeBackground, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
                    }
                }
            }
        }
        .studioCard()
    }

    // MARK: - 7. Active Remote Sessions List

    private var activeRemoteSessionsCard: some View {
        VStack(alignment: .leading, spacing: Theme.space3) {
            Text("Active Colab sessions on your Google account")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
            ForEach(store.remoteSessions) { sess in
                HStack(spacing: Theme.space3) {
                    StatusDot(color: Theme.done, size: 6)
                    Text(clean ? "Colab session" : sess.name)
                        .font(.system(size: 12.5, design: .monospaced))
                        .foregroundStyle(Theme.textPrimary)
                    if let accel = sess.accelerator {
                        StudioTag(text: accel, monospaced: true)
                    }
                    Text(sess.status)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                    Spacer()
                    Button("Stop Session", role: .destructive) {
                        store.stopRemoteSessionByName(sess.name)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }
        }
        .studioCard()
    }

    // MARK: - 8. Google Colab Compliance & Privacy Disclosure

    private var termsAndComplianceFooter: some View {
        DisclosureGroup("Google Colab compliance & privacy safeguards", isExpanded: $showAdvancedCompliance) {
            VStack(alignment: .leading, spacing: 6) {
                complianceLine("Paid balance required: MaiaChat checks your Compute Unit balance before enabling SSH tunneling so free-tier anti-abuse rules are respected.")
                complianceLine("Loopback-only transport: The remote worker listens strictly on 127.0.0.1 and is reached only over Google's official `colab ssh --proxy-mode` WebSocket bridge with a random 256-bit Bearer token. No ngrok, Cloudflared, or public proxy is ever opened.")
                complianceLine("Personal single-user use: Your Google credentials stay in Google's official Colab CLI & macOS Keychain. Never share or resell Colab runtimes to third parties.")
                complianceLine("Cloud processing notice: Prompts, code, and media sent to a Colab runtime execute on Google Cloud VMs under Google Colab's Terms of Service — use Local Engines on This Mac for strictly offline confidential work.")
            }
            .padding(.top, Theme.space2)
        }
        .font(.system(size: 12.5, weight: .medium))
        .foregroundStyle(Theme.textSecondary)
        .studioCard()
    }

    // MARK: - Helper Subviews

    private func modelPickerRow(
        title: String,
        presets: [ColabModelPreset],
        selection: Binding<String>,
        customDraft: Binding<String>
    ) -> some View {
        GridRow {
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 145, alignment: .leading)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: Theme.space2) {
                    Menu {
                        ForEach(presets) { preset in
                            Button {
                                selection.wrappedValue = preset.repoID
                            } label: {
                                let fitText = preset.fits(store.config.accelerator) ? "Fits \(store.config.accelerator.rawValue)" : "Needs \(preset.minimumVRAMGB) GB"
                                Text("\(preset.displayName) · \(fitText)\(preset.gated ? " · Gated" : "")")
                            }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Text(selection.wrappedValue.isEmpty ? "Choose model…" : selection.wrappedValue)
                                .font(.system(size: 12.5, design: .monospaced))
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 10))
                                .foregroundStyle(Theme.textMuted)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .frame(width: 320)
                        .background(Theme.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
                        .overlay(RoundedRectangle(cornerRadius: Theme.chipRadius).strokeBorder(Theme.hairline))
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)

                    TextField("Or enter custom HF org/model", text: customDraft)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 260)

                    Button("Use") {
                        let trimmed = customDraft.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
                        if ColabValidation.isValidHuggingFaceRepoID(trimmed) {
                            selection.wrappedValue = trimmed
                            customDraft.wrappedValue = ""
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!ColabValidation.isValidHuggingFaceRepoID(customDraft.wrappedValue))
                }

                if let matched = presets.first(where: { $0.repoID == selection.wrappedValue }) {
                    HStack(spacing: Theme.space2) {
                        let fits = matched.fits(store.config.accelerator)
                        StudioTag(
                            text: fits ? "Fits \(store.config.accelerator.rawValue)" : "Tight on \(store.config.accelerator.rawValue) (needs \(matched.minimumVRAMGB) GB)",
                            foreground: fits ? Theme.done : Theme.working,
                            monospaced: true
                        )
                        if matched.gated {
                            StudioTag(
                                text: store.hasHuggingFaceToken ? "HF token ready" : "Requires HF token",
                                foreground: store.hasHuggingFaceToken ? Theme.done : Theme.working,
                                monospaced: true
                            )
                        }
                        Text(matched.summary)
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.textMuted)
                    }
                }
            }
        }
    }

    private func telemetryFigure(label: String, value: String, detail: String, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.textMuted)
            Text(value)
                .font(.system(size: 17, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(accent)
            Text(detail)
                .font(.system(size: 11))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
        }
    }

    private func complianceLine(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            StatusDot(color: Theme.textMuted, size: 5)
                .padding(.top, 5)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var statusColor: Color {
        if store.isShowingIdleWarning { return Theme.working }
        if store.isConnected { return Theme.done }
        if store.isStarting { return Theme.accentInk }
        return Theme.textMuted
    }

    private var statusBadgeText: String {
        if store.isShowingIdleWarning { return "Idle · \(store.formattedCountdown)" }
        if let conn = store.activeConnection { return "Connected · \(conn.accelerator.rawValue)" }
        if store.isStarting { return "Starting…" }
        return "Disconnected"
    }

    private var balanceDetailText: String {
        guard let usage = store.usage else {
            return store.cliStatus.isInstalled ? "Click Sign in with Google" : "Install Colab CLI first"
        }
        return usage.meetsPaidToSRequirement
            ? "Paid balance verified · \(usage.activeAssignments) active VM"
            : "0 CU — paid balance required for SSH"
    }

    private var estimatedHoursLabel: String {
        guard let usage = store.usage, usage.currentBalance > 0 else { return "—" }
        let hrs = usage.estimatedHours(for: store.config.accelerator)
        return hrs >= 10 ? String(format: "~%.0f hrs", hrs) : String(format: "~%.1f hrs", hrs)
    }

    private var liveSessionSummary: String {
        guard let conn = store.activeConnection else { return "" }
        let storageText = store.workerStatus?.driveMounted == true
            ? "Google Drive cache mounted"
            : "Fast VM SSD cache"
        let tunnelText = clean ? "Private loopback tunnel" : "127.0.0.1:\(conn.localPort)"
        return "\(conn.accelerator.displayName) · \(tunnelText) · \(storageText)"
    }
}

import AppKit
import MaiaCore
import SwiftUI

/// Direct Hugging Face downloader for local Apple Silicon Image & Video models.
/// Supports both the Verified Curated catalog (pre-checked single-model pipelines & targeted video bundles)
/// and live Top 50 Hugging Face Hub discovery sorted by Most Downloads or Most Likes.
struct MediaModelDownloaderSheet: View {
    var initialModality: MediaModelDescriptor.Modality = .image
    let store: MediaStudioStore

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    enum BrowseSource: String, CaseIterable, Identifiable {
        case curated = "Verified Curated"
        case popular = "Popular on HF (Top 50)"

        var id: String { rawValue }
    }

    enum ProfileFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case standard = "Standard / Base"
        case uncensored = "Uncensored"

        var id: String { rawValue }
    }

    @ViewState private var browseSource: BrowseSource = .curated
    @ViewState private var modality: MediaModelDescriptor.Modality = .image
    @ViewState private var profileFilter: ProfileFilter = .all
    @ViewState private var hubSort: MediaHubSortOrder = .downloads
    @ViewState private var query = ""
    @ViewState private var hubSearchQuery = ""
    @ViewState private var customRepoID = ""
    @ViewState private var didInit = false
    @ViewState private var pendingTrash: MediaModelDescriptor?

    @ViewState private var hubModels: [MediaHubModelItem] = []
    @ViewState private var isLoadingHub = false
    @ViewState private var hubError: String?
    @ViewState private var hubFetchToken = 0

    private var filteredEntries: [MediaDownloadCatalogEntry] {
        let profile: MediaModelContentProfile? = switch profileFilter {
        case .all: nil
        case .standard: .standard
        case .uncensored: .uncensored
        }
        let base = MediaModelDownloadCatalog.entries(modality: modality, profile: profile)
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return base }
        return base.filter {
            $0.displayName.localizedCaseInsensitiveContains(q)
                || $0.repoID.localizedCaseInsensitiveContains(q)
                || $0.summary.localizedCaseInsensitiveContains(q)
                || $0.engineLabel.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerBar
            Divider().overlay(Theme.hairline)
            filterBar
            Divider().overlay(Theme.hairline)

            if browseSource == .curated {
                curatedList
            } else {
                popularHubList
            }

            if store.activeDownloadRepoID != nil || !store.downloadLines.isEmpty {
                Divider().overlay(Theme.hairline)
                downloadConsole
            }
        }
        .frame(width: 820, height: 680)
        .background(Theme.windowBackground)
        .onAppear {
            if !didInit {
                didInit = true
                modality = initialModality
            }
        }
        .task(id: "\(browseSource.rawValue)|\(modality.rawValue)|\(hubSort.rawValue)|\(hubFetchToken)") {
            guard browseSource == .popular else { return }
            await loadPopularHubModels()
        }
        .confirmationDialog(
            "Move \(pendingTrash?.name ?? "model") to Trash?",
            isPresented: Binding(get: { pendingTrash != nil }, set: { if !$0 { pendingTrash = nil } }),
            titleVisibility: .visible,
            presenting: pendingTrash
        ) { item in
            Button("Move to Trash", role: .destructive) {
                store.trashLocalModel(item)
            }
        } message: { item in
            let folder = store.trashTargetURL(for: item)?.lastPathComponent ?? item.url.lastPathComponent
            Text("Moves \(folder) to macOS Trash so you can reclaim disk space.")
        }
    }

    private func loadPopularHubModels() async {
        isLoadingHub = true
        hubError = nil
        do {
            let results = try await MediaModelDownloadCatalog.fetchPopularHubModels(
                modality: modality,
                sort: hubSort,
                searchQuery: hubSearchQuery,
                limit: 50
            )
            if !Task.isCancelled {
                hubModels = results
                isLoadingHub = false
            }
        } catch {
            if !Task.isCancelled {
                hubError = error.localizedDescription
                isLoadingHub = false
            }
        }
    }

    private var headerBar: some View {
        HStack(spacing: Theme.space3) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Download Local Image & Video Models")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                Text("Saves to ~/AI-Models/media/\(modality == .video ? "video" : "images")/<model> · Mac memory: \(String(format: "%.0f GB UMA", app.engineStore.memory.totalGB))")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(Theme.textMuted)
            }
            Spacer()
            Button(store.isDownloadingModel ? "Run in Background" : "Done") {
                dismiss()
            }
            .buttonStyle(.bordered)
            .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, Theme.space4)
        .padding(.vertical, Theme.space3)
        .background(Theme.cardBackground)
    }

    private var filterBar: some View {
        VStack(alignment: .leading, spacing: Theme.space2) {
            HStack(spacing: Theme.space3) {
                Picker("Modality", selection: $modality) {
                    Text("Images").tag(MediaModelDescriptor.Modality.image)
                    Text("Video").tag(MediaModelDescriptor.Modality.video)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 150)

                Picker("Browse", selection: $browseSource) {
                    ForEach(BrowseSource.allCases) { source in
                        Text(source.rawValue).tag(source)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 295)

                Spacer(minLength: 4)

                if browseSource == .curated {
                    Text("\(filteredEntries.count) verified")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(Theme.textMuted)
                } else {
                    Text(isLoadingHub ? "Loading HF…" : "Top \(hubModels.count) on HF")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(Theme.textMuted)
                }
            }

            HStack(spacing: Theme.space2) {
                if browseSource == .curated {
                    Picker("Profile", selection: $profileFilter) {
                        ForEach(ProfileFilter.allCases) { p in
                            Text(p.rawValue).tag(p)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 270)

                    TextField("Filter verified catalog…", text: $query)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                } else {
                    Picker("Sort", selection: $hubSort) {
                        ForEach(MediaHubSortOrder.allCases) { order in
                            Text(order.rawValue).tag(order)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 250)

                    TextField(
                        modality == .image
                            ? "Search Hugging Face image models (e.g. flux3, krea, ideogram, qwen)…"
                            : "Search Hugging Face video models (e.g. wan2.2, ltx, hunyuan)…",
                        text: $hubSearchQuery
                    )
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .onSubmit {
                        hubFetchToken += 1
                    }

                    Button {
                        hubFetchToken += 1
                    } label: {
                        if isLoadingHub {
                            ProgressView().controlSize(.mini)
                        } else {
                            Label("Search", systemImage: "magnifyingglass")
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isLoadingHub)
                }
            }

            HStack(spacing: Theme.space2) {
                TextField("Or paste any Hugging Face repo ID (preflight-checked before download)", text: $customRepoID)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))
                    .controlSize(.small)
                    .disabled(store.isDownloadingModel || store.isCheckingDownloadRepo)
                    .onChange(of: customRepoID) { _, _ in
                        store.downloadPreflightMessage = nil
                    }

                Button(store.isCheckingDownloadRepo && store.checkingDownloadRepoID == customRepoID.trimmingCharacters(in: .whitespacesAndNewlines) ? "Checking…" : "Download Repo") {
                    store.startModelDownload(repoID: customRepoID, modality: modality)
                }
                .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))
                .disabled(store.isDownloadingModel || store.isCheckingDownloadRepo || !ColabValidation.isValidHuggingFaceRepoID(customRepoID))
            }

            if let preflightMsg = store.downloadPreflightMessage {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.working)
                        .padding(.top, 1)
                    Text(preflightMsg)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button {
                        store.downloadPreflightMessage = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.textMuted)
                    }
                    .buttonStyle(.plain)
                }
                .padding(8)
                .background(Theme.working.opacity(0.11), in: RoundedRectangle(cornerRadius: Theme.chipRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.chipRadius)
                        .strokeBorder(Theme.working.opacity(0.35), lineWidth: 0.75)
                )
            }
        }
        .padding(.horizontal, Theme.space4)
        .padding(.vertical, Theme.space3)
        .background(Theme.sidebarBackground)
    }

    private var curatedList: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(filteredEntries) { entry in
                    entryRow(entry)
                    if entry.id != filteredEntries.last?.id {
                        Divider().overlay(Theme.hairline)
                    }
                }

                if filteredEntries.isEmpty {
                    VStack(spacing: Theme.space2) {
                        Image(systemName: profileFilter == .uncensored && modality == .video ? "checkmark.shield" : "magnifyingglass")
                            .font(.system(size: 20))
                            .foregroundStyle(Theme.textMuted)
                        Text(
                            profileFilter == .uncensored && modality == .video
                                ? "No curated uncensored local video models verified yet"
                                : "No curated models match this filter"
                        )
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                        Text(
                            profileFilter == .uncensored && modality == .video
                                ? "Switch to Popular on HF (Top 50) to browse live Hugging Face video repos, or use Google Colab GPU."
                                : "Try Popular on HF (Top 50) or paste a complete MFLUX Hugging Face repo ID above."
                        )
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textMuted)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 460)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(Theme.space6)
                }
            }
        }
    }

    @ViewBuilder private var popularHubList: some View {
        if isLoadingHub && hubModels.isEmpty {
            VStack(spacing: 12) {
                ProgressView()
                Text("Fetching Top 50 \(modality == .image ? "image" : "video") models from Hugging Face…")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.textSecondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let hubError, hubModels.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "wifi.exclamationmark")
                    .font(.system(size: 22))
                    .foregroundStyle(Theme.working)
                Text("Could not load Hugging Face Top 50")
                    .font(.system(size: 13, weight: .medium))
                Text(hubError)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.textMuted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 440)
                Button("Retry") { hubFetchToken += 1 }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if hubModels.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 20))
                    .foregroundStyle(Theme.textMuted)
                Text("No Hugging Face models matched your search")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                if !hubSearchQuery.isEmpty {
                    Button("Clear Search") {
                        hubSearchQuery = ""
                        hubFetchToken += 1
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(hubModels.enumerated()), id: \.element.id) { index, item in
                        hubRow(item, rank: index + 1)
                        if item.id != hubModels.last?.id {
                            Divider().overlay(Theme.hairline)
                        }
                    }
                }
            }
        }
    }

    private func matchingLocalModel(forRepoID repoID: String, folderKey: String? = nil, modality targetModality: MediaModelDescriptor.Modality) -> MediaModelDescriptor? {
        let repoSlug = HuggingFaceCatalog.sanitizedFolderName(for: repoID)
        return store.models.first { model in
            guard model.modality == targetModality && (model.status == .ready || model.status == .memory) else { return false }
            let path = model.url.path
            if let folderKey, !folderKey.isEmpty,
               (path.localizedCaseInsensitiveContains("/\(folderKey)") || model.name.localizedCaseInsensitiveContains(folderKey)) {
                return true
            }
            return path.localizedCaseInsensitiveContains("/\(repoSlug)")
                || model.name.localizedCaseInsensitiveContains(repoSlug)
        }
    }

    private func entryRow(_ entry: MediaDownloadCatalogEntry) -> some View {
        let totalRAM = Int(app.engineStore.memory.totalGB.rounded())
        let fitsMac = totalRAM == 0 || totalRAM >= entry.recommendedRAMGB
        let localModel = matchingLocalModel(forRepoID: entry.repoID, folderKey: entry.resolvedFolderName, modality: entry.modality)
        let isThisDownloading = store.isDownloadingModel && store.activeDownloadRepoID == entry.repoID

        return HStack(alignment: .top, spacing: Theme.space3) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(entry.displayName)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                    StudioTag(
                        text: entry.contentProfile == .uncensored ? "Uncensored" : "Standard",
                        foreground: entry.contentProfile == .uncensored ? Theme.working : Theme.textSecondary,
                        background: entry.contentProfile == .uncensored ? Theme.working.opacity(0.14) : Theme.raisedBackground,
                        border: entry.contentProfile == .uncensored ? Theme.working.opacity(0.32) : Theme.hairline
                    )
                    StudioTag(text: entry.engineLabel, monospaced: true)
                    if entry.gated {
                        StudioTag(text: "HF Gated", foreground: Theme.working, monospaced: true)
                    }
                }

                Text(entry.summary)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: Theme.space3) {
                    Text(entry.repoID)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Theme.textMuted)
                    Text(String(format: "~%.1f GB", entry.approxSizeGB))
                        .font(.system(size: 11, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(Theme.textSecondary)
                    Text("Needs \(entry.recommendedRAMGB) GB+ RAM")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(fitsMac ? Theme.done : Theme.working)
                    Text(entry.licenseLabel)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textMuted)
                }
            }

            Spacer(minLength: Theme.space2)

            HStack(spacing: 6) {
                Button {
                    NSWorkspace.shared.open(entry.hubURL)
                } label: {
                    Image(systemName: "arrow.up.right.square")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("View \(entry.repoID) on Hugging Face")

                if let localModel {
                    StudioTag(
                        text: "On Disk",
                        foreground: Theme.done,
                        background: Theme.done.opacity(0.14),
                        border: Theme.done.opacity(0.3)
                    )
                    if !app.broadcastCleanMode && store.canTrashLocalModel(localModel) {
                        Button(role: .destructive) {
                            pendingTrash = localModel
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(store.isDownloadingModel || store.scanning)
                        .help("Move \(entry.displayName) to Trash")
                    }
                } else if isThisDownloading {
                    HStack(spacing: 5) {
                        ProgressView().controlSize(.mini)
                        Text("Downloading…")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.accentInk)
                    }
                } else {
                    Button("Download") {
                        store.startModelDownload(entry: entry)
                    }
                    .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))
                    .disabled(store.isDownloadingModel || store.isCheckingDownloadRepo)
                }
            }
        }
        .padding(.horizontal, Theme.space4)
        .padding(.vertical, 12)
    }

    private func hubRow(_ item: MediaHubModelItem, rank: Int) -> some View {
        let curated = item.curatedEntryID.flatMap { id in MediaModelDownloadCatalog.all.first { $0.id == id } }
        let localModel = matchingLocalModel(
            forRepoID: item.repoID,
            folderKey: curated?.resolvedFolderName,
            modality: item.modality
        )
        let isThisDownloading = store.isDownloadingModel && store.activeDownloadRepoID?.caseInsensitiveCompare(item.repoID) == .orderedSame
        let isThisChecking = store.isCheckingDownloadRepo && store.checkingDownloadRepoID?.caseInsensitiveCompare(item.repoID) == .orderedSame

        return HStack(alignment: .center, spacing: Theme.space3) {
            Text("#\(rank)")
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(Theme.textMuted)
                .frame(width: 30, alignment: .trailing)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(curated?.displayName ?? item.modelName)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    if item.isVerifiedCurated {
                        StudioTag(
                            text: "Verified",
                            foreground: Theme.done,
                            background: Theme.done.opacity(0.14),
                            border: Theme.done.opacity(0.3)
                        )
                    }
                    StudioTag(text: item.engineHint, monospaced: true)
                    if item.gated {
                        StudioTag(text: "HF Gated", foreground: Theme.working, monospaced: true)
                    }
                }

                HStack(spacing: Theme.space3) {
                    Text(item.repoID)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Theme.textMuted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Label(MediaHubModelItem.formatMetric(item.downloads), systemImage: "arrow.down.circle")
                        .font(.system(size: 11, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(Theme.textSecondary)
                        .help("30-day Hugging Face downloads")
                    Label(MediaHubModelItem.formatMetric(item.likes), systemImage: "heart")
                        .font(.system(size: 11, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(Theme.textSecondary)
                        .help("Hugging Face likes")
                    if let curated {
                        Text(String(format: "~%.1f GB", curated.approxSizeGB))
                            .font(.system(size: 11, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
            }

            Spacer(minLength: Theme.space2)

            HStack(spacing: 6) {
                Button {
                    NSWorkspace.shared.open(item.hubURL)
                } label: {
                    Image(systemName: "arrow.up.right.square")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("View \(item.repoID) on Hugging Face")

                if let localModel {
                    StudioTag(
                        text: "On Disk",
                        foreground: Theme.done,
                        background: Theme.done.opacity(0.14),
                        border: Theme.done.opacity(0.3)
                    )
                    if !app.broadcastCleanMode && store.canTrashLocalModel(localModel) {
                        Button(role: .destructive) {
                            pendingTrash = localModel
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(store.isDownloadingModel || store.scanning)
                        .help("Move \(item.modelName) to Trash")
                    }
                } else if isThisDownloading {
                    HStack(spacing: 5) {
                        ProgressView().controlSize(.mini)
                        Text("Downloading…")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.accentInk)
                    }
                } else if isThisChecking {
                    HStack(spacing: 5) {
                        ProgressView().controlSize(.mini)
                        Text("Checking…")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.textSecondary)
                    }
                } else {
                    Button("Download") {
                        if let curated {
                            store.startModelDownload(entry: curated)
                        } else {
                            store.startModelDownload(repoID: item.repoID, modality: item.modality)
                        }
                    }
                    .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))
                    .disabled(store.isDownloadingModel || store.isCheckingDownloadRepo)
                    .help(
                        curated != nil
                            ? "Download verified MaiaChat bundle"
                            : "Checks local engine compatibility on Hugging Face before downloading"
                    )
                }
            }
        }
        .padding(.horizontal, Theme.space4)
        .padding(.vertical, 10)
    }

    private var downloadConsole: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if store.isDownloadingModel {
                    ProgressView().controlSize(.mini)
                    Text("Downloading \(store.activeDownloadRepoID ?? "") — safe to close and keep using MaiaChat")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                } else if store.downloadSucceeded == true {
                    StatusDot(color: Theme.done, size: 7)
                    Text("Download complete — rescanned Media Studio")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.done)
                } else {
                    StatusDot(color: Theme.danger, size: 7)
                    Text("Download stopped or failed — check Hugging Face login / gated access")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.danger)
                }
                Spacer()
                if let dest = store.activeDownloadDestination {
                    Text(app.redactedPath(dest))
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(Theme.textMuted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if store.isDownloadingModel {
                    Button("Cancel", role: .destructive) {
                        store.cancelModelDownload()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }

            ScrollView {
                Text(verbatim: store.downloadLines.suffix(40).joined(separator: "\n"))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .frame(height: 110)
            .padding(Theme.space2)
            .background(Theme.codeBackground, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
        }
        .padding(Theme.space3)
        .background(Theme.cardBackground)
    }
}

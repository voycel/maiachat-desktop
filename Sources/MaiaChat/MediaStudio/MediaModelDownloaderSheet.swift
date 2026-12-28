import AppKit
import MaiaCore
import SwiftUI

/// Direct Hugging Face downloader for local Apple Silicon Image & Video models (Standard/Base & Uncensored).
/// Downloads run on `MediaStudioStore` in the background so you can close this sheet at any time and
/// keep using MaiaChat while large weights download into `~/AI-Models/{images,video}/<name>`.
struct MediaModelDownloaderSheet: View {
    var initialModality: MediaModelDescriptor.Modality = .image
    let store: MediaStudioStore

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    enum ProfileFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case standard = "Standard / Base"
        case uncensored = "Uncensored"

        var id: String { rawValue }
    }

    @ViewState private var modality: MediaModelDescriptor.Modality = .image
    @ViewState private var profileFilter: ProfileFilter = .all
    @ViewState private var query = ""
    @ViewState private var customRepoID = ""
    @ViewState private var didInit = false
    @ViewState private var pendingTrash: MediaModelDescriptor?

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
                                    ? "Only single-model packages verified to run locally on mlx-video, ComfyUI, or sd.cpp are listed here. Switch to Standard / Base, or use Google Colab GPU for other video architectures."
                                    : "Paste a complete MFLUX pipeline Hugging Face repo ID above to download directly into ~/AI-Models/media/\(modality == .video ? "video" : "images")/"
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

            if store.activeDownloadRepoID != nil || !store.downloadLines.isEmpty {
                Divider().overlay(Theme.hairline)
                downloadConsole
            }
        }
        .frame(width: 760, height: 640)
        .background(Theme.windowBackground)
        .onAppear {
            if !didInit {
                didInit = true
                modality = initialModality
            }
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
                .frame(width: 170)

                Picker("Profile", selection: $profileFilter) {
                    ForEach(ProfileFilter.allCases) { p in
                        Text(p.rawValue).tag(p)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 280)

                TextField("Filter catalog…", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
            }

            HStack(spacing: Theme.space2) {
                TextField("Or paste a complete MFLUX / MLX Hugging Face repo ID (checked before download)", text: $customRepoID)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))
                    .controlSize(.small)
                    .disabled(store.isDownloadingModel || store.isCheckingDownloadRepo)
                    .onChange(of: customRepoID) { _, _ in
                        store.downloadPreflightMessage = nil
                    }

                Button(store.isCheckingDownloadRepo ? "Checking…" : "Download Repo") {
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

    private func matchingLocalModel(for entry: MediaDownloadCatalogEntry) -> MediaModelDescriptor? {
        let folderKey = entry.resolvedFolderName
        let repoSlug = HuggingFaceCatalog.sanitizedFolderName(for: entry.repoID)
        return store.models.first { model in
            guard model.modality == entry.modality && (model.status == .ready || model.status == .memory) else { return false }
            let path = model.url.path
            return path.localizedCaseInsensitiveContains("/\(folderKey)")
                || model.name.localizedCaseInsensitiveContains(folderKey)
                || path.localizedCaseInsensitiveContains("/\(repoSlug)")
                || model.name.localizedCaseInsensitiveContains(repoSlug)
        }
    }

    private func entryRow(_ entry: MediaDownloadCatalogEntry) -> some View {
        let totalRAM = Int(app.engineStore.memory.totalGB.rounded())
        let fitsMac = totalRAM == 0 || totalRAM >= entry.recommendedRAMGB
        let localModel = matchingLocalModel(for: entry)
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

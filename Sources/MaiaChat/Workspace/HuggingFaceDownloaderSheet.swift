import AppKit
import MaiaCore
import SwiftUI

/// Browse and download Apple Silicon MLX & GGUF models from Hugging Face directly into
/// Unified AI Model Storage (`~/AI-Models/{mlx,gguf}/<name>`) with live log streaming
/// and automatic `LocalEngineStore.rescan()` on completion.
struct HuggingFaceDownloaderSheet: View {
    var initialFormat: HuggingFaceModelFormat = .mlx
    var onDownloaded: ((String, HuggingFaceModelFormat) -> Void)?

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @ViewState private var format: HuggingFaceModelFormat = .mlx
    @ViewState private var sortOrder: HuggingFaceSortOrder = .trending
    @ViewState private var query = ""
    @ViewState private var models: [HuggingFaceModel] = []
    @ViewState private var loading = false
    @ViewState private var fetchError: String?

    @ViewState private var activeRepoID: String?
    @ViewState private var activeTargetPath: String?
    @ViewState private var downloadLines: [String] = []
    @ViewState private var isDownloading = false
    @ViewState private var downloadSucceeded: Bool?
    @ViewState private var downloadTask: Task<Void, Never>?
    @ViewState private var didInitFormat = false

    private let catalog = HuggingFaceCatalog()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerBar
            Divider().overlay(Theme.hairline)
            filterBar
            Divider().overlay(Theme.hairline)

            if loading && models.isEmpty {
                VStack(spacing: Theme.space2) {
                    Spacer()
                    ProgressView()
                    Text("Fetching \(format.rawValue.uppercased()) models from Hugging Face…")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.textSecondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let fetchError, models.isEmpty {
                VStack(spacing: Theme.space3) {
                    Spacer()
                    Image(systemName: "wifi.exclamationmark")
                        .font(.system(size: 24))
                        .foregroundStyle(Theme.danger)
                    Text("Could not load Hugging Face catalog")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                    Text(fetchError)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                    Button("Retry") { Task { await fetch() } }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding()
            } else if models.isEmpty {
                VStack(spacing: Theme.space2) {
                    Spacer()
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 22))
                        .foregroundStyle(Theme.textMuted)
                    Text("No \(format.rawValue.uppercased()) models match this search")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                    if query.contains("/") {
                        let candidate = query.trimmingCharacters(in: .whitespacesAndNewlines)
                        Button("Download \(candidate) directly") {
                            startDownload(repoID: candidate, format: format)
                        }
                        .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))
                        .disabled(isDownloading)
                    }
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(models) { model in
                            modelRow(model)
                            if model.id != models.last?.id {
                                Divider().overlay(Theme.hairline)
                            }
                        }
                    }
                }
            }

            if activeRepoID != nil || !downloadLines.isEmpty {
                Divider().overlay(Theme.hairline)
                downloadConsoleDrawer
            }
        }
        .frame(width: 700, height: 600)
        .background(Theme.windowBackground)
        .onAppear {
            if !didInitFormat {
                didInitFormat = true
                format = initialFormat
            }
        }
        .task(id: "\(format.rawValue):\(sortOrder.rawValue)") {
            await fetch()
        }
        .onDisappear {
            downloadTask?.cancel()
        }
    }

    private var headerBar: some View {
        HStack(spacing: Theme.space3) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Download from Hugging Face")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                Text("Saves strictly to ~/AI-Models/\(format.unifiedStorageSubfolder)/<model> with HF_HOME=~/AI-Models/hf-cache")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(Theme.textMuted)
            }
            Spacer()
            Button("Done") {
                if !isDownloading { dismiss() }
            }
            .keyboardShortcut(.cancelAction)
            .disabled(isDownloading)
        }
        .padding(.horizontal, Theme.space4)
        .padding(.vertical, Theme.space3)
        .background(Theme.cardBackground)
    }

    private var filterBar: some View {
        VStack(spacing: Theme.space2) {
            HStack(spacing: Theme.space2) {
                Picker("Format", selection: $format) {
                    Text("MLX").tag(HuggingFaceModelFormat.mlx)
                    Text("GGUF").tag(HuggingFaceModelFormat.gguf)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 152)

                Picker("Sort", selection: $sortOrder) {
                    Text("Trending").tag(HuggingFaceSortOrder.trending)
                    Text("Newest").tag(HuggingFaceSortOrder.newest)
                    Text("Downloads").tag(HuggingFaceSortOrder.downloads)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 248)

                Spacer()

                Button {
                    Task { await fetch() }
                } label: {
                    if loading {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(loading)
                .help("Refresh Hugging Face catalog")
            }

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textMuted)
                TextField("Search models (e.g. qwen, llama, gemma, deepseek, mlx-community…)", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .onSubmit { Task { await fetch() } }
                if !query.isEmpty {
                    Button {
                        query = ""
                        Task { await fetch() }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textMuted)
                    }
                    .buttonStyle(.plain)
                }
                Button("Search") {
                    Task { await fetch() }
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(loading)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Theme.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
            .overlay(RoundedRectangle(cornerRadius: Theme.chipRadius).strokeBorder(Theme.hairline))
        }
        .padding(.horizontal, Theme.space4)
        .padding(.vertical, Theme.space3)
        .background(Theme.sidebarBackground)
    }

    private func modelRow(_ model: HuggingFaceModel) -> some View {
        let targetPath = HuggingFaceCatalog.targetDirectory(for: model.id, format: model.format)
        let displayTarget = "~/AI-Models/\(model.format.unifiedStorageSubfolder)/\(model.shortName)"
        let alreadyOnDisk = FileManager.default.fileExists(atPath: targetPath.path)
        let isThisDownloading = isDownloading && activeRepoID == model.id
        let memoryAdvice = LocalModelMemoryAdvisor.evaluate(
            repoID: model.id,
            totalMemoryGB: app.engineStore.memory.totalGB
        )

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: Theme.space3) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(model.id)
                            .font(.system(size: 13, weight: .medium, design: .monospaced))
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        StudioTag(
                            text: model.format.rawValue.uppercased(),
                            foreground: model.format == .mlx ? Theme.accentInk : Theme.textSecondary,
                            background: model.format == .mlx ? Theme.accentSubtle : Theme.raisedBackground,
                            monospaced: true
                        )
                        if alreadyOnDisk {
                            StudioTag(
                                text: "Installed",
                                foreground: Theme.done,
                                background: Theme.done.opacity(0.12),
                                border: Theme.done.opacity(0.3)
                            )
                        }
                    }

                    HStack(spacing: Theme.space3) {
                        Text(displayTarget)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Theme.textMuted)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        Spacer(minLength: 4)

                        HStack(spacing: 10) {
                            Label(formatCount(model.downloads), systemImage: "arrow.down.circle")
                                .font(.system(size: 11, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(Theme.textSecondary)
                            Label(formatCount(model.likes), systemImage: "heart")
                                .font(.system(size: 11, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(Theme.textMuted)
                        }
                    }
                }

                HStack(spacing: 6) {
                    Button {
                        NSWorkspace.shared.open(model.hubURL)
                    } label: {
                        Image(systemName: "arrow.up.right.square")
                            .font(.system(size: 11.5))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Open on Hugging Face Hub")

                    Button {
                        startDownload(repoID: model.id, format: model.format)
                    } label: {
                        if isThisDownloading {
                            HStack(spacing: 5) {
                                ProgressView().controlSize(.mini)
                                Text("Downloading…")
                            }
                        } else {
                            Label(alreadyOnDisk ? "Update" : "Download", systemImage: "square.and.arrow.down")
                        }
                    }
                    .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))
                    .fixedSize()
                    .disabled(isDownloading)
                }
            }

            if let advice = memoryAdvice, advice.exceedsLocalMemory {
                HStack(spacing: 8) {
                    Image(systemName: "cloud.bolt")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.accentInk)
                    Text("Too big for local RAM (~\(advice.estimatedRamGB) GB est. vs \(Int(app.engineStore.memory.totalGB.rounded())) GB UMA) → Run on MaiaChat Cloud")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Button("Run on Cloud") {
                        if app.signedIn {
                            app.selectCloudBurstModel(
                                modelID: advice.suggestedCloudModelID,
                                displayName: advice.suggestedCloudModelName
                            )
                            dismiss()
                        } else {
                            NSWorkspace.shared.open(app.cloudTopUpURL(amountUSD: 10))
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help("Switch Code Studio to \(advice.suggestedCloudModelName) on MaiaChat Cloud Credits")
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Theme.accentSubtle.opacity(0.45), in: RoundedRectangle(cornerRadius: Theme.chipRadius))
                .overlay(RoundedRectangle(cornerRadius: Theme.chipRadius).strokeBorder(Theme.hairline))
            }
        }
        .padding(.horizontal, Theme.space4)
        .padding(.vertical, 10)
    }

    private var downloadConsoleDrawer: some View {
        VStack(alignment: .leading, spacing: Theme.space2) {
            HStack(spacing: Theme.space2) {
                if isDownloading {
                    ProgressView().controlSize(.mini)
                } else if downloadSucceeded == true {
                    StatusDot(color: Theme.done, size: 7)
                } else if downloadSucceeded == false {
                    StatusDot(color: Theme.danger, size: 7)
                }

                Text(activeRepoID ?? "Download")
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)

                if let target = activeTargetPath {
                    Text("→ \(app.redactedPath(target))")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Theme.textMuted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer()

                if isDownloading {
                    Button("Cancel", role: .destructive) {
                        downloadTask?.cancel()
                        isDownloading = false
                        downloadSucceeded = false
                        downloadLines.append("[cancelled]")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                } else if downloadSucceeded == true {
                    Text("Downloaded & rescanned")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.done)
                }
            }

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(downloadLines.enumerated()), id: \.offset) { idx, line in
                            Text(app.redactedDiagnostic(line))
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(line.hasPrefix("$ ") ? Theme.accentInk : Theme.textPrimary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(idx)
                        }
                    }
                    .padding(8)
                }
                .frame(height: 124)
                .background(Theme.codeBackground, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
                .overlay(RoundedRectangle(cornerRadius: Theme.chipRadius).strokeBorder(Theme.hairline))
                .onChange(of: downloadLines.count) { _, count in
                    if count > 0 { proxy.scrollTo(count - 1, anchor: .bottom) }
                }
            }
        }
        .padding(.horizontal, Theme.space4)
        .padding(.vertical, Theme.space3)
        .background(Theme.cardBackground)
    }

    private func fetch() async {
        loading = true
        fetchError = nil
        do {
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            models = try await catalog.fetchModels(
                format: format,
                sort: sortOrder,
                query: trimmed.isEmpty ? nil : trimmed,
                limit: 30
            )
        } catch {
            fetchError = error.localizedDescription
        }
        loading = false
    }

    private func startDownload(repoID: String, format: HuggingFaceModelFormat) {
        downloadTask?.cancel()
        let target = HuggingFaceCatalog.targetDirectory(for: repoID, format: format)
        activeRepoID = repoID
        activeTargetPath = target.path
        downloadLines = []
        isDownloading = true
        downloadSucceeded = nil

        downloadTask = Task {
            let stream = await catalog.downloadModel(repoID: repoID, format: format)
            var ok = true
            for await line in stream {
                if Task.isCancelled { break }
                downloadLines.append(line)
                if downloadLines.count > 400 {
                    downloadLines.removeFirst(downloadLines.count - 400)
                }
                if line.contains("exited with status") || line.contains("launch error") {
                    ok = false
                }
            }
            if !Task.isCancelled {
                isDownloading = false
                downloadSucceeded = ok
                if ok {
                    await app.engineStore.rescan()
                    onDownloaded?(repoID, format)
                }
            }
        }
    }

    private func formatCount(_ count: Int) -> String {
        if count >= 1_000_000 {
            return String(format: "%.1fM", Double(count) / 1_000_000.0)
        }
        if count >= 1_000 {
            return String(format: "%.1fk", Double(count) / 1_000.0)
        }
        return "\(count)"
    }
}

import AppKit
import MaiaCore
import SwiftUI

struct DriveModelButton: View {
    @Environment(AppModel.self) private var app
    let store: MediaStudioStore

    var body: some View {
        Button(action: store.pickModel) {
            Label("Select Model from Drive...", systemImage: "externaldrive.badge.plus")
        }
        .controlSize(.regular)
        .disabled(app.broadcastCleanMode || store.scanning)
        .help(app.broadcastCleanMode ? "Exit Recording or Broadcast Clean Mode before browsing files." :
              "Select a model folder or one weight file. Nothing is copied.")
    }
}

struct ModelFitView: View {
    @Environment(AppModel.self) private var app
    let model: MediaModelDescriptor
    var video: VideoSettings?
    private var fit: HardwareFit { HardwareFit(bytes: video?.memory(model) ?? model.estimatedBytes) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if model.status == .ready || model.status == .memory {
                let enough = fit.bytes <= UnifiedMemoryCoordinator.budget(MacMemoryTelemetry.sample())
                Label("\(enough ? "Fits this Mac" : "Free more memory") · ~\(MacMemoryTelemetry.formatBytesGB(fit.bytes))",
                      systemImage: "memorychip")
                    .font(app.studioStore.uiFont(13, weight: .medium))
                    .foregroundStyle(enough ? Theme.done : Theme.working)
                if !enough {
                    Text(video == nil ? "Try a smaller model or a remote GPU." : "Shorten the clip, lower the resolution or use a remote GPU.")
                        .foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
                }
                VStack(spacing: 3) {
                    tier("PC VRAM · 8 / 12 / 16 / 24 GB", HardwareFit.pc, unified: false)
                    tier("Mac · 16–36 GB", HardwareFit.mac, unified: true)
                    tier("Mac · 64–256+ GB", HardwareFit.studio, unified: true)
                }
                .font(app.studioStore.uiFont(12)).foregroundStyle(Theme.textSecondary)
                .help("Estimated fit with weights in memory. Macs reserve at least 2 GB or 10% for the system. Other apps, engine offloading and presets affect actual usage.")
            }
            if model.externalColdLoad == true {
                Label("External drive · The first load may be slower. Use an internal SSD if space allows.", systemImage: "externaldrive")
                    .font(app.studioStore.uiFont(12)).foregroundStyle(Theme.working)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }.monospacedDigit()
    }

    private func tier(_ label: String, _ tiers: [Int], unified: Bool) -> some View {
        let value = fit.tier(tiers, unified: unified)
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Text(value == "None" ? "Too large" : value == "All" ? "All fit" : value)
                .fixedSize().foregroundStyle(Theme.textPrimary)
        }
    }
}

extension MediaModelDescriptor {
    func displayName(privateMode: Bool) -> String {
        guard privateMode else { return name }
        if remoteID != nil { return "Remote GPU · \(modality.rawValue)" }
        if videoWeights != nil && status != .unsupported && format != "gguf" { return name }
        return family == .unknown ? "Private model" : family.rawValue
    }
}

struct ModelSelector: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var scheme
    @Bindable var store: MediaStudioStore
    let video: Bool
    @ViewState private var showUnavailable = false
    @ViewState private var pendingTrash: MediaModelDescriptor?

    private var clean: Bool { app.broadcastCleanMode }
    private var choices: [MediaModelDescriptor] { video ? store.videos : store.images }
    private var runnableChoices: [MediaModelDescriptor] {
        choices.filter { $0.status == .ready || $0.status == .memory }
    }
    private var unavailableChoices: [MediaModelDescriptor] {
        choices.filter { $0.status == .missing || $0.status == .unsupported }
    }
    private var pickerChoices: [MediaModelDescriptor] {
        if runnableChoices.isEmpty { return choices }
        if let selected, !runnableChoices.contains(where: { $0.id == selected.id }) {
            return runnableChoices + [selected]
        }
        return runnableChoices
    }
    private var selected: MediaModelDescriptor? { video ? store.selectedVideo : store.selected }
    private var selection: Binding<String> {
        Binding(get: { selected?.id ?? "" }, set: { video ? store.selectVideo($0) : store.select($0) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack { heading; Spacer(); DriveModelButton(store: store) }
                VStack(alignment: .leading, spacing: 8) { heading; DriveModelButton(store: store) }
            }
            if !choices.isEmpty {
                Picker("Model", selection: selection) {
                    if selected == nil { Text("Choose a model").tag("") }
                    ForEach(Array(pickerChoices.enumerated()), id: \.element.id) { index, item in
                        let label = item.displayName(privateMode: clean)
                        Text("\(clean ? "\(index + 1). " : "")\(label) · \(item.status.rawValue)").tag(item.id)
                    }
                }.labelsHidden().lineLimit(1).id("\(scheme)-\(clean)-\(pickerChoices.count)")
                if let model = selected {
                    if model.remoteID != nil {
                        Label(model.detail, systemImage: "network").foregroundStyle(Theme.working)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        HStack(spacing: 8) {
                            MediaStatus(model: model)
                            if let engine = model.compatibleEngines.first {
                                Text(engine.rawValue).foregroundStyle(Theme.textSecondary)
                            }
                            Spacer(minLength: 4)
                            if !clean && store.canTrashLocalModel(model) {
                                Button(role: .destructive) {
                                    pendingTrash = model
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                        .font(.system(size: 11.5))
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(store.scanning)
                                .help("Move \(model.name) to macOS Trash to reclaim disk space")
                            }
                        }
                        if model.status != .ready {
                            Text(model.detail).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
                            if !clean {
                                HStack(spacing: 8) {
                                    Button("Reveal in Finder") {
                                        NSWorkspace.shared.activateFileViewerSelecting([model.url])
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                        } else if model.format == "gguf" {
                            Text("Experimental GGUF support. Check a short draft first.").foregroundStyle(Theme.textSecondary)
                        }
                        ModelFitView(model: model, video: video ? store.clip : nil)
                        if model.wanFP16 && !store.imageToVideo {
                            Text("Draft can cause colour breakup. Use Fast 480p or higher, a first frame or MLX Q8.")
                                .foregroundStyle(Theme.working).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

                if !runnableChoices.isEmpty && !unavailableChoices.isEmpty {
                    DisclosureGroup(
                        "Unavailable on disk (\(unavailableChoices.count))",
                        isExpanded: $showUnavailable
                    ) {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(unavailableChoices) { item in
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Text(item.displayName(privateMode: clean))
                                            .font(app.studioStore.uiFont(12, weight: .medium))
                                            .foregroundStyle(Theme.textPrimary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                        Spacer(minLength: 4)
                                        Text(item.status.rawValue)
                                            .font(.system(size: 10.5, weight: .medium))
                                            .foregroundStyle(Theme.working)
                                    }
                                    Text(item.detail)
                                        .font(.system(size: 11))
                                        .foregroundStyle(Theme.textSecondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                    if !clean {
                                        HStack(spacing: 8) {
                                            Button("Reveal") {
                                                NSWorkspace.shared.activateFileViewerSelecting([item.url])
                                            }
                                            .buttonStyle(.bordered)
                                            .controlSize(.mini)

                                            if store.canTrashLocalModel(item) {
                                                Button("Move to Trash…", role: .destructive) {
                                                    pendingTrash = item
                                                }
                                                .buttonStyle(.bordered)
                                                .controlSize(.mini)
                                            }
                                        }
                                    }
                                }
                                .padding(8)
                                .background(Theme.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
                            }
                        }
                        .padding(.top, 4)
                    }
                    .font(app.studioStore.uiFont(12))
                    .foregroundStyle(Theme.textSecondary)
                }
            } else {
                let otherChoices = video ? store.images : store.videos
                let otherReadyCount = otherChoices.count { $0.status == .ready }
                Text(
                    store.scanning
                        ? "Checking model files…"
                        : (otherReadyCount > 0
                            ? "No local \(video ? "video" : "image") models found. \(otherReadyCount) \(video ? "image" : "video") \(otherReadyCount == 1 ? "model is" : "models are") ready."
                            : "No \(video ? "video" : "image") models found")
                )
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button {
                        store.downloaderModality = video ? .video : .image
                        store.showModelDownloader = true
                    } label: {
                        Label("Download \(video ? "Video" : "Image") Models…", systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(StudioPrimaryButtonStyle(controlSize: .regular))

                    if otherReadyCount > 0 {
                        Button(video ? "Switch to Images" : "Switch to Video") {
                            store.tab = video ? .images : .video
                        }
                        .buttonStyle(.bordered)
                    }
                    Button("Manage engines and folders") { store.showEngines = true }
                }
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
            let targetName = store.trashTargetURL(for: item)?.lastPathComponent ?? item.url.lastPathComponent
            Text("Moves \(targetName) to macOS Trash so you can reclaim disk space.")
        }
    }

    private var heading: some View {
        Text(video ? "Video model" : "Image model").font(app.studioStore.uiFont(14, weight: .semibold)).fixedSize()
    }
}

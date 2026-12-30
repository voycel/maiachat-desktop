import AVKit
import MaiaCore
import SwiftUI

struct MoviePlayer: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.showsFullScreenToggleButton = true
        view.setAccessibilityLabel("Video preview")
        view.player = AVPlayer(url: url)
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if (view.player?.currentItem?.asset as? AVURLAsset)?.url != url {
            view.player?.replaceCurrentItem(with: AVPlayerItem(url: url))
        }
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) {
        view.player?.pause()
        view.player = nil
    }
}

struct RenderProgress: View {
    let job: MediaJob
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ProgressView(value: job.progress).progressViewStyle(.linear)
            TimelineView(.periodic(from: .now, by: 1)) { time in
                let percent = Int(job.progress * 100)
                let stage = percent < 9 ? "Preparing model" : percent >= 90 ? "Finishing" : "Rendering"
                let estimate = job.estimatedSecondsLeft(at: time.date).map { "About \($0) s left" }
                Text("\(percent)% · \(estimate ?? stage)").monospacedDigit().foregroundStyle(Theme.textSecondary)
            }
        }
    }
}

struct VideoEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var scheme
    @Bindable var store: MediaStudioStore
    @FocusState private var focused: Bool
    @ViewState private var advanced = false
    private var clean: Bool { app.broadcastCleanMode }
    private var model: MediaModelDescriptor? { store.selectedVideo }
    private var options: MediaSettings { store.videoSettings }
    private var video: VideoSettings { store.clip }
    private var currentJob: MediaJob? {
        store.queue.jobs.first { $0.request.settings.video != nil && ($0.state == .running || $0.state == .queued) }
            ?? store.queue.jobs.last { $0.request.settings.video != nil }
    }
    private var canGenerate: Bool {
        model?.status == .ready && !options.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            (!store.imageToVideo || options.reference != nil) && !store.scanning && store.installing == nil &&
            !masked(options.prompt) && !masked(options.negative) && store.queue.persistenceError == nil
    }
    private func masked(_ text: String) -> Bool {
        store.privatePrompt(text, privacy: app.studioStore.presentation.privacy)
    }

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            Picker("Mode", selection: $store.imageToVideo) {
                                Text("Text to video").tag(false)
                                Text("Image to video").tag(true)
                            }.labelsHidden().pickerStyle(.segmented).disabled(model?.remoteID != nil)
                                .onChange(of: store.imageToVideo) { store.protectWanDraft() }
                            if store.imageToVideo { firstFrame }
                            VStack(alignment: .leading, spacing: 8) {
                                title("Prompt")
                                prompt("Describe the scene and motion", value: $store.videoSettings.prompt)
                                    .focused($focused)
                                    .frame(maxWidth: .infinity, minHeight: 72, alignment: .topLeading)
                                    .contentShape(Rectangle()).onTapGesture { focused = true }
                                    .padding(12).background(Theme.codeBackground, in: RoundedRectangle(cornerRadius: 8))
                                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(focused ? Theme.accentInk : Theme.hairlineStrong))
                            }
                            ModelSelector(store: store, video: true)
                            format
                            if model?.remoteID == nil {
                                Divider()
                                DisclosureGroup("Advanced", isExpanded: $advanced) { controls.padding(.top, 12) }
                                    .font(app.studioStore.uiFont(14, weight: .medium))
                            }
                        }.controlSize(.large).padding(24).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Divider()
                    Button { store.generateVideo() } label: {
                        Text(store.busy ? "Add to queue" : "Generate video").font(app.studioStore.uiFont(14, weight: .medium))
                            .frame(maxWidth: .infinity)
                    }.keyboardShortcut(.return, modifiers: .command)
                        .buttonStyle(StudioPrimaryButtonStyle(controlSize: .large))
                        .disabled(!canGenerate).opacity(canGenerate ? 1 : 0.5).padding(20)
                }.frame(width: min(448, max(332, geo.size.width * 0.39))).background(Theme.cardBackground)
                Divider()
                preview
            }
        }
    }

    private func title(_ label: String) -> some View { Text(label).font(app.studioStore.uiFont(14, weight: .semibold)) }
    @ViewBuilder private func prompt(_ placeholder: String, value: Binding<String>) -> some View {
        if masked(value.wrappedValue) {
            Label("Private prompt hidden", systemImage: "eye.slash").foregroundStyle(Theme.textSecondary)
        } else {
            TextField(placeholder, text: value, prompt: Text(placeholder).foregroundColor(Theme.textMuted), axis: .vertical)
                .textFieldStyle(.plain).lineLimit(1...6).font(app.studioStore.uiFont(15))
        }
    }

    private var firstFrame: some View {
        HStack {
            if let url = options.reference {
                if clean { Label("First frame attached", systemImage: "photo") }
                else {
                    MediaPreview(url: url, thumbnail: true).frame(width: 48, height: 48)
                    Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                Button("Remove") { store.videoSettings.reference = nil }
            } else {
                Button {
                    PanelPresenter.open(
                        prompt: "Use first frame",
                        canChooseFiles: true,
                        canChooseDirectories: false,
                        canCreateDirectories: false,
                        allowedContentTypes: [.png, .jpeg]
                    ) { url in
                        store.videoSettings.reference = url
                    }
                } label: { Label("Choose first frame…", systemImage: "photo.badge.plus") }.disabled(clean)
            }
        }
    }

    private func speed(_ model: MediaModelDescriptor, factor: Double) -> String {
        let engine = options.engine ?? model.compatibleEngines.first
        let history = store.queue.assets.first { $0.modelID == model.id && $0.settings.engine == engine }
        if let history, let previous = history.settings.video {
            let (w, h) = previous.preset.dimensions()
            let previousWork = Double(w * h * previous.frames) / Double(640 * 352 * 16)
            let estimate = history.duration * factor / previousWork * Double(options.steps) / Double(max(1, history.settings.steps))
            return "About \(max(1, Int(estimate.rounded()))) s based on the last render"
        }
        return String(format: "%.1f× the work of a 1 s draft at 16 fps", factor)
    }

    private var format: some View {
        VStack(alignment: .leading, spacing: 8) {
            title("Resolution")
            Picker("Resolution", selection: $store.clip.preset) {
                ForEach(VideoPreset.supported(by: options.engine ?? model?.compatibleEngines.first).filter { $0 != .draft || model?.wanFP16 != true || store.imageToVideo }, id: \.self) { Text($0.label).tag($0) }
            }.labelsHidden().id(scheme)
            HStack(spacing: 12) {
                Picker("Duration", selection: $store.clip.seconds) {
                    ForEach(1...5, id: \.self) { Text("\($0) s").tag($0) }
                }
                Picker("FPS", selection: $store.clip.fps) {
                    ForEach(model?.family == .h3 ? [24] : VideoSettings.frameRates, id: \.self) { Text("\($0)").tag($0) }
                }
            }.id(scheme)
            if let model, model.status == .ready, model.remoteID == nil {
                let (w, h) = video.preset.dimensions()
                let work = Double(w * h * video.frames) / Double(640 * 352 * 16)
                Text("\(video.frames) frames · \(speed(model, factor: work))")
                    .font(app.studioStore.uiFont(12)).monospacedDigit().foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 12) {
            Stepper("Steps    \(options.steps)", value: $store.videoSettings.steps, in: 1...100)
            Stepper("Guidance / CFG    \(options.guidance, specifier: "%.1f")", value: $store.videoSettings.guidance, in: 0...30, step: 0.5)
            LabeledContent("Seed") {
                TextField("Random", text: Binding(get: { options.seed.map(String.init) ?? "" }, set: {
                    if $0.isEmpty { store.videoSettings.seed = nil }
                    else if let seed = UInt32($0) { store.videoSettings.seed = seed }
                })).frame(maxWidth: 144)
            }
            prompt("Negative prompt", value: $store.videoSettings.negative).padding(8).background(Theme.codeBackground, in: RoundedRectangle(cornerRadius: 8))
            Toggle("Tiled VAE decoding", isOn: $store.clip.tiled)
            Picker("Engine", selection: $store.videoSettings.engine) {
                Text("Automatic").tag(MediaEngine?.none)
                ForEach(model?.compatibleEngines ?? [], id: \.self) { Text($0.rawValue).tag(Optional($0)) }
            }.id(scheme)
        }.font(app.studioStore.uiFont(13)).controlSize(.regular)
    }

    private var preview: some View {
        VStack(spacing: 16) {
            if store.imageToVideo, !clean, let url = options.reference {
                MediaPreview(url: url)
                Text("First frame").foregroundStyle(Theme.textSecondary)
            } else if let asset = store.queue.assets.first(where: { $0.settings.video != nil }) {
                MoviePlayer(url: store.queue.library.movie(asset.id)).id(asset.id).aspectRatio(16/9, contentMode: .fit)
                Button("View in Library") { store.selectedAsset = asset.id; store.tab = .library }
            } else {
                let (w, h) = video.preset.dimensions()
                RoundedRectangle(cornerRadius: 8).fill(Theme.codeBackground)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.hairlineStrong))
                    .aspectRatio(CGFloat(w) / CGFloat(h), contentMode: .fit)
                    .overlay {
                        VStack(spacing: 12) {
                            Image(systemName: "film").font(.system(size: 32))
                            Text("\(w) × \(h) · \(video.seconds) s · \(video.fps) fps").monospacedDigit()
                        }.foregroundStyle(Theme.textSecondary)
                    }
            }
            if let job = currentJob, job.state == .running || job.state == .queued || job.state == .failed {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("\(job.request.model.displayName(privateMode: clean)) · \(job.state.rawValue.capitalized)").lineLimit(2)
                        Spacer()
                        Button("View queue") { store.tab = .queue }
                    }
                    if job.state == .running { RenderProgress(job: job) }
                    if !job.message.isEmpty { Text(app.redactedDiagnostic(job.message)).foregroundStyle(Theme.textSecondary) }
                }
            } else if let error = store.queue.persistenceError {
                Text(error).foregroundStyle(Theme.danger)
            } else {
                let last = store.queue.assets.first { $0.settings.video != nil }
                let remote = last.map { $0.settings.engine == .remote } ?? (model?.remoteID != nil)
                Label(remote ? "Rendered on the remote GPU" : "Rendered locally on this Mac",
                      systemImage: remote ? "network" : "desktopcomputer").foregroundStyle(Theme.textSecondary)
            }
        }.padding(28).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

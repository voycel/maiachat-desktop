import AppKit
import AVKit
import MaiaCore
import SwiftUI

struct MediaStudioView: View {
    @Environment(AppModel.self) private var app
    // NSPopUpButton can retain a cached light bezel across a live appearance
    // change. Recreate only the native pickers, keeping draft and focus intact.
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: MediaStudioStore
    @ViewState private var deleting: MediaAsset?
    @ViewState private var confirmClearAllQueue = false
    @ViewState private var librarySelectionMode = false
    @ViewState private var selectedLibraryIDs: Set<UUID> = []
    @ViewState private var lastClickedLibraryID: UUID?
    @ViewState private var confirmBulkDelete = false
    @FocusState private var promptFocused: Bool
    private var queue: MediaJobQueue { store.queue }
    private var clean: Bool { app.broadcastCleanMode }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                if store.showEngines {
                    Button { store.showEngines = false } label: { Label("Back", systemImage: "chevron.left") }
                    Text("Media Engines").font(app.studioStore.uiFont(16, weight: .semibold))
                    if app.recordingMode {
                        Label("Recording Mode · Paths hidden", systemImage: "eye.slash").foregroundStyle(Theme.working)
                    }
                    Spacer()
                } else {
                    Picker("Media", selection: $store.tab) {
                        ForEach(MediaStudioStore.Tab.allCases, id: \.self) { tab in
                            if tab == .queue && store.activeJobCount > 0 {
                                Text("\(tab.rawValue) (\(store.activeJobCount))").tag(tab)
                            } else {
                                Text(tab.rawValue).tag(tab)
                            }
                        }
                    }
                    .labelsHidden().pickerStyle(.segmented).frame(maxWidth: 420).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    if store.isDownloadingModel, let repo = store.activeDownloadRepoID {
                        Button {
                            store.showModelDownloader = true
                        } label: {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("Downloading \(repo.split(separator: "/").last.map(String.init) ?? repo)…")
                                    .lineLimit(1)
                            }
                        }
                        .help("Model is downloading in the background — click to view progress or cancel")
                    } else {
                        Button {
                            store.downloaderModality = store.tab == .video ? .video : .image
                            store.showModelDownloader = true
                        } label: {
                            Label("Download Models…", systemImage: "square.and.arrow.down")
                        }
                    }
                    Button { store.showEngines = true } label: { Label("Media Engines", systemImage: "slider.horizontal.3") }
                }
                if store.scanning {
                    ProgressView().controlSize(.small).frame(width: 28)
                } else {
                    Button { syncLibraryFromDisk(); store.scan() } label: { Image(systemName: "arrow.clockwise") }
                        .help("Rescan local models, engines, and Library files").accessibilityLabel("Rescan local models, engines, and Library files")
                }
            }
            .controlSize(.large).padding(.horizontal, 24).padding(.vertical, 16)
            Divider()
            if store.showEngines {
                MediaEnginesView(store: store)
            } else {
                switch store.tab {
                case .images: images
                case .video: VideoEditor(store: store)
                case .library: library
                case .queue: jobs
                }
            }
        }
        .background(Theme.windowBackground)
        .navigationTitle("Media Studio")
        .onAppear { syncLibraryFromDisk(); store.scan() }
        .onChange(of: store.tab) { _, _ in syncLibraryFromDisk() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            syncLibraryFromDisk()
        }
        .sheet(isPresented: $store.showModelDownloader) {
            MediaModelDownloaderSheet(initialModality: store.downloaderModality, store: store)
                .environment(app)
        }
        .alert("Media Studio", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            Button("OK") { store.error = nil }
        } message: { Text(app.redactedDiagnostic(store.error ?? "")) }
        .confirmationDialog("Delete this item and its settings?", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible, presenting: deleting) { asset in
            Button("Delete", role: .destructive) {
                do {
                    try queue.delete(asset.id)
                    selectedLibraryIDs.remove(asset.id)
                    if store.selectedAsset == asset.id { store.selectedAsset = queue.assets.first?.id }
                } catch { store.error = "Unable to remove the item. Check the library folder." }
            }
        }
        .confirmationDialog(
            "Delete \(selectedLibraryIDs.count) \(selectedLibraryIDs.count == 1 ? "item" : "items") from Library?",
            isPresented: $confirmBulkDelete,
            titleVisibility: .visible
        ) {
            Button("Delete \(selectedLibraryIDs.count) \(selectedLibraryIDs.count == 1 ? "Item" : "Items")", role: .destructive) {
                let idsToDelete = selectedLibraryIDs
                do {
                    try queue.deleteMany(idsToDelete)
                    selectedLibraryIDs.subtract(idsToDelete)
                    if queue.assets.isEmpty || selectedLibraryIDs.isEmpty {
                        librarySelectionMode = false
                    }
                    if let current = store.selectedAsset, !queue.assets.contains(where: { $0.id == current }) {
                        store.selectedAsset = queue.assets.first?.id
                    }
                } catch {
                    store.error = "Unable to remove selected items. Check the library folder."
                }
            }
        } message: {
            Text("Permanently deletes the selected image/video files and their saved metadata from disk.")
        }
        .confirmationDialog(
            "Cancel active renders and clear the queue?",
            isPresented: $confirmClearAllQueue,
            titleVisibility: .visible
        ) {
            Button("Cancel & Clear Queue", role: .destructive) {
                queue.clearAllJobs()
            }
        } message: {
            Text("Stops any running or queued renders and clears the queue list. Completed images and videos stay in your Library.")
        }
    }

    private var canGenerate: Bool {
        store.selected?.status == .ready && !store.settings.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            store.installing == nil && !store.scanning && !masked(store.settings.prompt) && !masked(store.settings.negative)
    }

    private var images: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            VStack(alignment: .leading, spacing: 8) {
                                heading("Prompt")
                                promptField("Describe the image you want to create", value: $store.settings.prompt)
                                    .focused($promptFocused)
                                    .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
                                    .contentShape(Rectangle())
                                    .onTapGesture { promptFocused = true }
                                    .padding(12).background(Theme.codeBackground, in: RoundedRectangle(cornerRadius: 8))
                                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(promptFocused ? Theme.accentInk : Theme.hairlineStrong))
                            }
                            ModelSelector(store: store, video: false)
                            VStack(alignment: .leading, spacing: 8) {
                                heading("Size")
                                Picker("Size", selection: $store.settings.size) {
                                    ForEach(MediaSettings.Size.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                                }.labelsHidden().id(colorScheme)
                            }
                            if store.selected?.remoteID == nil {
                                if store.selected?.supportsReferenceImage != false {
                                    reference
                                }
                                Divider()
                                DisclosureGroup("Advanced", isExpanded: $store.advanced) {
                                    advanced.padding(.top, 12)
                                }.font(app.studioStore.uiFont(14, weight: .medium))
                            }
                        }
                        .controlSize(.large).padding(24).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Divider()
                    VStack(alignment: .leading, spacing: 12) {
                        if let activeJob = store.activeImageJob {
                            inlineImageJobStatus(activeJob)
                        } else if let failedJob = store.latestFailedImageJob {
                            inlineImageJobFailure(failedJob)
                        }
                        Button { store.generate() } label: {
                            Text(store.busy ? "Queue another" : "Generate")
                                .font(app.studioStore.uiFont(14, weight: .medium))
                                .frame(maxWidth: .infinity)
                        }
                        .keyboardShortcut(.return, modifiers: .command)
                        .buttonStyle(StudioPrimaryButtonStyle(controlSize: .large))
                        .disabled(!canGenerate).opacity(canGenerate ? 1 : 0.5)
                    }
                    .padding(20)
                }
                .frame(width: min(448, max(336, geo.size.width * 0.39))).background(Theme.cardBackground)
                Divider()
                canvas
            }
        }
    }

    private func inlineImageJobStatus(_ job: MediaJob) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.mini)
                VStack(alignment: .leading, spacing: 2) {
                    Text(job.state == .running ? "Generating image…" : "Queued for generation")
                        .font(app.studioStore.uiFont(12.5, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    HStack(spacing: 6) {
                        Text(job.request.model.displayName(privateMode: clean))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if store.queuedImageCount > (job.state == .queued ? 1 : 0) {
                            let extra = store.queuedImageCount - (job.state == .queued ? 1 : 0)
                            Text("· +\(extra) queued")
                        }
                    }
                    .font(app.studioStore.uiFont(11.5))
                    .foregroundStyle(Theme.textSecondary)
                }
                Spacer(minLength: 4)
                TimelineView(.periodic(from: .now, by: 1)) { time in
                    if job.started != nil {
                        Text("\(job.elapsed(at: time.date), specifier: "%.1f") s")
                            .font(.system(size: 11.5, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                Button("Cancel", role: .destructive) {
                    queue.cancel(job.id)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            if job.state == .running {
                RenderProgress(job: job)
                    .font(app.studioStore.uiFont(11.5))
            } else if !job.message.isEmpty {
                Text(app.redactedDiagnostic(job.message))
                    .font(app.studioStore.uiFont(11.5))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .background(Theme.codeBackground, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.hairlineStrong))
    }

    private func inlineImageJobFailure(_ job: MediaJob) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.danger)
                    .font(.system(size: 12))
                    .padding(.top, 2)
                Text(app.redactedDiagnostic(job.message.isEmpty ? "Image generation failed." : job.message))
                    .font(app.studioStore.uiFont(12))
                    .foregroundStyle(Theme.danger)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
            }
            HStack(spacing: 8) {
                Button("Retry") { store.generate(job) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Button("Dismiss") { queue.removeJob(job.id) }
                    .buttonStyle(.plain)
                    .font(app.studioStore.uiFont(12))
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(10)
        .background(Theme.danger.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.danger.opacity(0.3)))
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(app.studioStore.uiFont(14, weight: .semibold))
    }

    private func masked(_ text: String) -> Bool {
        store.privatePrompt(text, privacy: app.studioStore.presentation.privacy)
    }

    @ViewBuilder private func promptField(_ title: String, value: Binding<String>) -> some View {
        if masked(value.wrappedValue) {
            Label("Private prompt hidden", systemImage: "eye.slash").foregroundStyle(Theme.textSecondary)
        } else {
            TextField(title, text: value, prompt: Text(title).foregroundColor(Theme.textMuted), axis: .vertical)
                .textFieldStyle(.plain).lineLimit(1...8).font(app.studioStore.uiFont(15))
        }
    }

    private var reference: some View {
        HStack {
            if let url = store.settings.reference {
                if clean { Label("Reference attached", systemImage: "photo") }
                else {
                    MediaPreview(url: url, thumbnail: true).frame(width: 44, height: 44)
                    Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                Button("Remove") { store.settings.reference = nil }
            } else {
                Button {
                    PanelPresenter.open(
                        canChooseFiles: true,
                        canChooseDirectories: false,
                        canCreateDirectories: false,
                        allowedContentTypes: [.png, .jpeg, .heic, .webP]
                    ) { url in
                        store.settings.reference = url
                    }
                } label: { Label("Add reference image", systemImage: "photo.badge.plus") }
                .disabled(clean)
                .help(clean ? "File selection is hidden while sharing" : "Use a local image as a starting point")
            }
        }
    }

    private var advanced: some View {
        VStack(alignment: .leading, spacing: 12) {
            Stepper("Steps    \(store.settings.steps)", value: $store.settings.steps, in: 1...100)
            if let fixed = store.selected?.fixedGuidance {
                Text("Guidance fixed at \(Int(fixed)). Negative prompts are unavailable.").foregroundStyle(Theme.textSecondary)
            } else {
                Stepper("Guidance / CFG    \(store.settings.guidance, specifier: "%.1f")", value: $store.settings.guidance, in: 0...30, step: 0.5)
                promptField("Negative prompt", value: $store.settings.negative)
                    .padding(8).background(Theme.codeBackground, in: RoundedRectangle(cornerRadius: 6))
            }
            LabeledContent("Seed") {
                TextField("Random", text: Binding(get: { store.settings.seed.map(String.init) ?? "" }, set: {
                    if $0.isEmpty { store.settings.seed = nil }
                    else if let seed = UInt32($0) { store.settings.seed = seed }
                })).frame(maxWidth: 144)
            }
            Picker("Sampler", selection: $store.settings.sampler) {
                Text("Automatic").tag(MediaSettings.Sampler.automatic)
                if store.selected?.commandName != nil {
                    Text("Linear").tag(MediaSettings.Sampler.linear)
                } else {
                    Text("Euler").tag(MediaSettings.Sampler.euler)
                    Text("Heun").tag(MediaSettings.Sampler.heun)
                }
            }.id(colorScheme)
            Picker("Engine", selection: $store.settings.engine) {
                Text("Automatic").tag(MediaEngine?.none)
                ForEach(store.selected?.compatibleEngines ?? [], id: \.self) { Text($0.rawValue).tag(Optional($0)) }
            }.id(colorScheme)
        }
        .font(app.studioStore.uiFont(13)).controlSize(.regular)
    }

    private var canvas: some View {
        VStack(spacing: 16) {
            if let asset = store.displayedImageAsset {
                ZStack {
                    MediaPreview(url: queue.library.image(asset.id))
                        .id(asset.id)
                        .opacity(store.activeImageJob != nil ? 0.42 : 1.0)
                    if let activeJob = store.activeImageJob {
                        canvasProgressCard(activeJob, compactOverlay: true)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if store.activeImageJob == nil {
                    VStack(spacing: 8) {
                        Text("\(clean ? "Private model" : asset.modelName) · \(asset.settings.outputLabel) · \(asset.settings.steps) steps · \(asset.duration, specifier: "%.1f") s")
                            .font(app.studioStore.uiFont(12))
                            .monospacedDigit()
                            .foregroundStyle(Theme.textSecondary)
                        HStack(spacing: 10) {
                            Button {
                                if let image = NSImage(contentsOf: queue.library.image(asset.id)) {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.writeObjects([image])
                                }
                            } label: {
                                Label("Copy image", systemImage: "doc.on.doc")
                            }
                            if !clean {
                                Button {
                                    NSWorkspace.shared.activateFileViewerSelecting([queue.library.image(asset.id)])
                                } label: {
                                    Label("Reveal in Finder", systemImage: "folder")
                                }
                            }
                            Button("View in Library") {
                                store.selectedAsset = asset.id
                                store.tab = .library
                            }
                        }
                        .controlSize(.regular)
                    }
                }
            } else {
                let targetSize = store.activeImageJob?.request.settings.size.dimensions ?? store.settings.size.dimensions
                RoundedRectangle(cornerRadius: 8)
                    .fill(Theme.codeBackground)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.hairlineStrong, style: StrokeStyle(lineWidth: 1, dash: [6, 5])))
                    .aspectRatio(CGFloat(targetSize.0) / CGFloat(targetSize.1), contentMode: .fit)
                    .overlay {
                        if let activeJob = store.activeImageJob {
                            canvasProgressCard(activeJob, compactOverlay: false)
                        } else {
                            VStack(spacing: 12) {
                                Image(systemName: "viewfinder").font(.system(size: 32))
                                Text("\(targetSize.0) × \(targetSize.1)").monospacedDigit()
                            }.foregroundStyle(Theme.textSecondary)
                        }
                    }
                Label(store.selected?.remoteID == nil ? "Rendered locally on this Mac" : "Rendered on the remote GPU", systemImage: store.selected?.remoteID == nil ? "desktopcomputer" : "network").foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(32).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func canvasProgressCard(_ job: MediaJob, compactOverlay: Bool) -> some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(job.state == .running ? "Generating image…" : "Waiting in queue…")
                    .font(app.studioStore.uiFont(14, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
            }
            Text(masked(job.request.settings.prompt) ? "Private prompt" : job.request.settings.prompt)
                .font(app.studioStore.uiFont(12.5))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(2)
                .multilineTextAlignment(.center)
            Text("\(job.request.model.displayName(privateMode: clean)) · \(job.request.settings.outputLabel)")
                .font(app.studioStore.uiFont(11.5))
                .foregroundStyle(Theme.textMuted)
            if job.state == .running {
                RenderProgress(job: job)
                    .frame(maxWidth: 320)
            } else if !job.message.isEmpty {
                Text(app.redactedDiagnostic(job.message))
                    .font(app.studioStore.uiFont(12))
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
            }
            HStack(spacing: 12) {
                TimelineView(.periodic(from: .now, by: 1)) { time in
                    if job.started != nil {
                        Text("Elapsed \(job.elapsed(at: time.date), specifier: "%.1f") s")
                            .font(.system(size: 11.5, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                Button("Cancel", role: .destructive) {
                    queue.cancel(job.id)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(20)
        .frame(maxWidth: 380)
        .background(
            compactOverlay ? Theme.cardBackground.opacity(0.95) : Color.clear,
            in: RoundedRectangle(cornerRadius: 12)
        )
        .overlay {
            if compactOverlay {
                RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.hairlineStrong)
            }
        }
        .shadow(color: compactOverlay ? .black.opacity(0.18) : .clear, radius: 14, y: 4)
    }

    private func syncLibraryFromDisk() {
        queue.reload()
        let liveIDs = Set(queue.assets.map(\.id))
        selectedLibraryIDs.formIntersection(liveIDs)
        if let current = store.selectedAsset, !liveIDs.contains(current) {
            store.selectedAsset = queue.assets.first?.id
        }
        if queue.assets.isEmpty {
            librarySelectionMode = false
            selectedLibraryIDs.removeAll()
            lastClickedLibraryID = nil
        }
    }

    private func handleLibraryThumbnailTap(_ item: MediaAsset) {
        let modifiers = NSApp.currentEvent?.modifierFlags ?? []
        let isCommandClick = modifiers.contains(.command)
        let isShiftClick = modifiers.contains(.shift)

        if librarySelectionMode || isCommandClick || (isShiftClick && !selectedLibraryIDs.isEmpty) {
            if !librarySelectionMode { librarySelectionMode = true }
            if isShiftClick,
               let anchor = lastClickedLibraryID,
               let startIdx = queue.assets.firstIndex(where: { $0.id == anchor }),
               let endIdx = queue.assets.firstIndex(where: { $0.id == item.id }) {
                let lo = min(startIdx, endIdx)
                let hi = max(startIdx, endIdx)
                for idx in lo...hi {
                    selectedLibraryIDs.insert(queue.assets[idx].id)
                }
            } else if selectedLibraryIDs.contains(item.id) {
                selectedLibraryIDs.remove(item.id)
            } else {
                selectedLibraryIDs.insert(item.id)
            }
            lastClickedLibraryID = item.id
            store.selectedAsset = item.id
        } else {
            lastClickedLibraryID = item.id
            store.selectedAsset = item.id
        }
    }

    @ViewBuilder private var library: some View {
        if let asset = store.asset {
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Text("Library (\(queue.assets.count))")
                                .font(app.studioStore.uiFont(12.5, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(Theme.textPrimary)
                            Spacer(minLength: 2)
                            Button {
                                syncLibraryFromDisk()
                            } label: {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 11))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .help("Reload Library from disk (clears items deleted in Finder)")
                            .accessibilityLabel("Reload Library from disk")

                            Button(librarySelectionMode ? "Done" : "Select") {
                                librarySelectionMode.toggle()
                                if !librarySelectionMode {
                                    selectedLibraryIDs.removeAll()
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .help(librarySelectionMode ? "Exit multi-select mode" : "Select multiple items to delete at once")
                        }

                        if librarySelectionMode {
                            HStack(spacing: 6) {
                                Button("All") {
                                    selectedLibraryIDs = Set(queue.assets.map(\.id))
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                .disabled(selectedLibraryIDs.count == queue.assets.count)

                                Button("None") {
                                    selectedLibraryIDs.removeAll()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                .disabled(selectedLibraryIDs.isEmpty)

                                Spacer(minLength: 2)

                                Button(role: .destructive) {
                                    confirmBulkDelete = true
                                } label: {
                                    Label(
                                        selectedLibraryIDs.isEmpty ? "Delete" : "Delete (\(selectedLibraryIDs.count))",
                                        systemImage: "trash"
                                    )
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                .disabled(selectedLibraryIDs.isEmpty)
                                .help("Delete all ticked items from disk")
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(Theme.sidebarBackground)
                    Divider()

                    ScrollView {
                        LazyVStack(spacing: 12) {
                            ForEach(queue.assets) { item in
                                let isTicked = selectedLibraryIDs.contains(item.id)
                                Button { handleLibraryThumbnailTap(item) } label: {
                                    MediaPreview(url: queue.library.image(item.id), thumbnail: true)
                                        .frame(width: 128, height: 128)
                                        .overlay {
                                            if item.settings.video != nil {
                                                Image(systemName: "play.circle.fill")
                                                    .font(.title2)
                                                    .foregroundStyle(.white, .black.opacity(0.65))
                                            }
                                        }
                                        .overlay(alignment: .topLeading) {
                                            if librarySelectionMode || isTicked {
                                                Image(systemName: isTicked ? "checkmark.circle.fill" : "circle")
                                                    .font(.system(size: 18, weight: .semibold))
                                                    .foregroundStyle(isTicked ? .white : .white.opacity(0.92), isTicked ? Theme.accentInk : .black.opacity(0.45))
                                                    .background(
                                                        Circle()
                                                            .fill(isTicked ? Theme.accentInk : Color.black.opacity(0.45))
                                                            .padding(2)
                                                    )
                                                    .padding(6)
                                            }
                                        }
                                        .padding(4)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 8)
                                                .stroke(
                                                    isTicked ? Theme.accentInk : (asset.id == item.id ? Theme.accentInk.opacity(0.8) : Theme.hairline),
                                                    lineWidth: isTicked || asset.id == item.id ? 2 : 1
                                                )
                                        )
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel((clean ? "Media" : item.modelName) + " " + item.date.formatted())
                            }
                        }
                        .padding(14)
                    }
                }
                .frame(width: 196)
                .background(Theme.cardBackground)
                Divider()
                VStack(alignment: .leading, spacing: 12) {
                    Group {
                        if asset.settings.video != nil {
                            MoviePlayer(url: queue.library.movie(asset.id)).id(asset.id)
                        } else {
                            MediaPreview(url: queue.library.image(asset.id))
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    Text(masked(asset.settings.prompt) ? "Private prompt" : asset.settings.prompt)
                        .font(app.studioStore.uiFont(16, weight: .medium)).lineLimit(3).textSelection(.enabled)
                    Text("\(clean ? "Private model" : asset.modelName)   ·   \(asset.settings.engine?.rawValue ?? "")   ·   \(asset.settings.outputLabel)")
                    if asset.settings.engine == .remote {
                        Text("Remote render · \(asset.duration, specifier: "%.1f") s · \(asset.date.formatted())").foregroundStyle(Theme.textSecondary)
                    } else {
                        Text("Seed \(String(asset.settings.seed ?? 0))   ·   \(asset.settings.steps) steps   ·   Rendered in \(asset.duration, specifier: "%.1f") s   ·   \(asset.date.formatted())")
                            .foregroundStyle(Theme.textSecondary).monospacedDigit()
                    }
                    WrappingTagLayout(spacing: 8) {
                        Button("Reuse settings") { store.reuse(asset) }.buttonStyle(StudioPrimaryButtonStyle())
                        if asset.settings.video == nil {
                            Button("Copy image") {
                                if let image = NSImage(contentsOf: queue.library.image(asset.id)) {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.writeObjects([image])
                                }
                            }
                        }
                        Button("Copy prompt") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(asset.settings.prompt, forType: .string)
                        }
                        Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([queue.library.file(asset)]) }
                            .disabled(clean)
                        if librarySelectionMode && !selectedLibraryIDs.isEmpty {
                            Button(role: .destructive) {
                                confirmBulkDelete = true
                            } label: {
                                Label("Delete Selected (\(selectedLibraryIDs.count))", systemImage: "trash")
                            }
                        } else {
                            Button(role: .destructive) { deleting = asset } label: { Label("Delete", systemImage: "trash") }
                        }
                    }.fixedSize(horizontal: false, vertical: true)
                }.padding(24)
            }
        } else {
            VStack(spacing: 12) {
                ContentUnavailableView("No media yet", systemImage: "photo.stack", description: Text("Images and videos you generate on this Mac appear here."))
                Button {
                    syncLibraryFromDisk()
                } label: {
                    Label("Refresh Library", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder private var jobs: some View {
        if let failure = queue.persistenceError { Text(failure).foregroundStyle(Theme.danger).padding(16) }
        if queue.jobs.isEmpty {
            ContentUnavailableView("Queue is empty", systemImage: "list.bullet.rectangle", description: Text("Start a generation in Images or Video to track it here."))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let activeCount = queue.jobs.count { [.queued, .running].contains($0.state) }
            let finishedCount = queue.jobs.count - activeCount
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Text(
                        activeCount > 0
                            ? "\(activeCount) active · \(finishedCount) finished"
                            : "\(queue.jobs.count) \(queue.jobs.count == 1 ? "request" : "requests") in queue history"
                    )
                    .font(app.studioStore.uiFont(12.5, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                    Spacer()
                    if finishedCount > 0 {
                        Button("Clear Finished") {
                            queue.clearFinishedJobs()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Remove completed, failed, and cancelled requests from the queue (keeps saved files in Library)")
                    }
                    Button("Clear All", role: .destructive) {
                        if activeCount > 0 {
                            confirmClearAllQueue = true
                        } else {
                            queue.clearAllJobs()
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Remove all queue entries (keeps saved files in Library)")
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
                .background(Theme.cardBackground)
                Divider()

                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(queue.jobs.reversed()) { job in
                            HStack(spacing: 14) {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(masked(job.request.settings.prompt) ? "Private prompt" : job.request.settings.prompt)
                                        .lineLimit(2).font(app.studioStore.uiFont(15, weight: .medium))
                                    Text("\(job.request.model.displayName(privateMode: clean))   ·   \(job.request.engine.rawValue)   ·   \(job.request.settings.outputLabel)")
                                        .foregroundStyle(Theme.textSecondary)
                                    if job.state == .running {
                                        RenderProgress(job: job)
                                    }
                                    if !job.message.isEmpty { Text(app.redactedDiagnostic(job.message)).foregroundStyle(job.state == .failed ? Theme.danger : Theme.textSecondary) }
                                }
                                Spacer()
                                TimelineView(.periodic(from: .now, by: 1)) { time in
                                    VStack(alignment: .trailing, spacing: 4) {
                                        Text(job.state.rawValue.capitalized)
                                        if job.started != nil {
                                            Text("\(job.elapsed(at: time.date), specifier: "%.1f") s").monospacedDigit().foregroundStyle(Theme.textSecondary)
                                        }
                                    }
                                }
                                switch job.state {
                                case .queued, .running:
                                    Button("Cancel") { queue.cancel(job.id) }
                                case .failed, .cancelled:
                                    Button("Retry") { store.generate(job) }
                                case .completed:
                                    if queue.assets.contains(where: { $0.id == job.id }) {
                                        Button(job.request.settings.video == nil ? "View image" : "View video") { store.selectedAsset = job.id; store.tab = .library }
                                    }
                                }
                                if job.state != .running && job.state != .queued {
                                    Button(role: .destructive) {
                                        queue.removeJob(job.id)
                                    } label: {
                                        Image(systemName: "trash")
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .accessibilityLabel("Delete queue request")
                                    .help("Remove this request from the queue (keeps any saved image/video in Library)")
                                }
                            }.padding(24)
                            Divider()
                        }
                    }
                }
            }
        }
    }
}

struct MediaStatus: View {
    let model: MediaModelDescriptor
    var body: some View {
        Label(model.status.rawValue, systemImage: model.status == .ready ? "checkmark.circle" : "exclamationmark.circle")
            .foregroundStyle(model.status == .ready ? Theme.done : Theme.working)
            .fixedSize()
    }
}

struct MediaModelRow: View {
    @Environment(AppModel.self) private var app
    let model: MediaModelDescriptor
    var store: MediaStudioStore? = nil
    @ViewState private var confirmTrash = false

    private var clean: Bool { app.broadcastCleanMode }
    private var isCopyingThis: Bool { store?.copyingModelID == model.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                Text(model.displayName(privateMode: clean))
                    .font(app.studioStore.uiFont(14, weight: .medium))
                    .lineLimit(2)
                StudioTag(
                    text: model.modality == .video ? "Video" : "Image",
                    foreground: Theme.accentInk,
                    background: Theme.accentSubtle
                )
                if let engine = model.compatibleEngines.first {
                    StudioTag(
                        text: engine.rawValue,
                        foreground: Theme.textSecondary,
                        background: Theme.raisedBackground
                    )
                }
                Spacer()
                MediaStatus(model: model)
            }
            if !clean && model.remoteID == nil {
                Text(model.url.path)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.textMuted)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
            if model.status != .ready { Text(model.detail).foregroundStyle(Theme.textSecondary) }
            ModelFitView(model: model)
            if let store, model.remoteID == nil {
                HStack(spacing: 8) {
                    if model.status == .ready {
                        Button {
                            store.useModel(model)
                        } label: {
                            Label(
                                model.modality == .video ? "Use in Video" : "Use in Images",
                                systemImage: model.modality == .video ? "film" : "photo"
                            )
                        }
                        .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))
                    }
                    if !clean {
                        Button("Reveal in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([model.url])
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        if store.canTrashLocalModel(model) {
                            Button("Move to Trash…", role: .destructive) {
                                confirmTrash = true
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                    if model.externalColdLoad == true && !clean {
                        if isCopyingThis {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("Copying to Internal SSD…")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(Theme.textSecondary)
                            }
                        } else {
                            Button {
                                store.copyModelToInternalSSD(model)
                            } label: {
                                Label("Copy to Internal SSD", systemImage: "internaldrive")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(store.copyingModelID != nil || store.scanning)
                            .help("Copy model weights into ~/AI-Models/media/\(model.modality == .video ? "video" : "images") for faster cold loads.")
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.top, 4)
            }
        }
        .confirmationDialog(
            "Move \(model.name) to Trash?",
            isPresented: $confirmTrash,
            titleVisibility: .visible
        ) {
            Button("Move to Trash", role: .destructive) {
                store?.trashLocalModel(model)
            }
        } message: {
            let folder = store?.trashTargetURL(for: model)?.lastPathComponent ?? model.url.lastPathComponent
            Text("Moves \(folder) to macOS Trash so you can reclaim disk space.")
        }
    }
}

struct MediaPreview: View {
    let url: URL
    var thumbnail = false
    @ViewState private var image: NSImage?
    var body: some View {
        Group {
            if let image { Image(nsImage: image).resizable().interpolation(.high).scaledToFit() }
            else { Image(systemName: "photo").foregroundStyle(Theme.textMuted) }
        }.task(id: url) {
            image = nil
            let url = url, limit = thumbnail ? 256 : 4096
            let bitmap = await Task.detached(priority: .userInitiated) {
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil as CGImage? }
                return CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: limit
                ] as CFDictionary)
            }.value
            if !Task.isCancelled, let bitmap { image = NSImage(cgImage: bitmap, size: .zero) }
        }
    }
}

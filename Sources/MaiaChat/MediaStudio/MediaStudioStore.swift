import AppKit
import MaiaCore
import Observation
import UniformTypeIdentifiers

@MainActor @Observable final class MediaStudioStore {
    enum Tab: String, CaseIterable { case images = "Images", video = "Video", library = "Library", queue = "Queue" }
    var tab = Tab.images
    var showEngines = false
    var showModelDownloader = false
    var downloaderModality: MediaModelDescriptor.Modality = .image
    var activeDownloadRepoID: String?
    var activeDownloadDestination: String?
    var downloadLines: [String] = []
    var isDownloadingModel = false
    var isCheckingDownloadRepo = false
    var checkingDownloadRepoID: String?
    var downloadPreflightMessage: String?
    var downloadSucceeded: Bool?
    var latestImageJobID: UUID?
    var advanced = false
    @ObservationIgnored private var modelDownloadTask: Task<Void, Never>?
    var settings = MediaSettings()
    var selectedID = ""
    var selectedVideoID = ""
    var videoSettings = MediaSettings.videoDefaults(.ltx)
    var imageToVideo = false
    var clip: VideoSettings {
        get { videoSettings.video ?? VideoSettings() }
        set { videoSettings.video = newValue }
    }
    var colabMedia = [MediaModelDescriptor]()
    var allAvailableModels: [MediaModelDescriptor] { models + remote.media + colabMedia }
    var videos: [MediaModelDescriptor] { allAvailableModels.filter { $0.modality == .video } }
    var selectedVideo: MediaModelDescriptor? { videos.first { $0.id == selectedVideoID } }

    func selectVideo(_ id: String) {
        selectedVideoID = id
        let defaults = MediaSettings.videoDefaults(selectedVideo?.family ?? .wan)
        videoSettings.steps = defaults.steps
        videoSettings.guidance = defaults.guidance
        videoSettings.engine = nil
        if !VideoPreset.supported(by: selectedVideo?.compatibleEngines.first).contains(clip.preset) { clip.preset = .standard }
        if selectedVideo?.family == .h3 { clip.fps = 24 }
        if selectedVideo?.remoteID != nil { imageToVideo = false; videoSettings.reference = nil }
        protectWanDraft()
    }

    func protectWanDraft() {
        if selectedVideo?.wanFP16 == true && !imageToVideo && clip.preset == .draft {
            clip.preset = .fast
            videoSettings.steps = 32
            videoSettings.guidance = 5
        }
    }

    func generateVideo() {
        guard let selectedVideo, !imageToVideo || videoSettings.reference != nil else { return }
        do {
            var options = videoSettings
            if !imageToVideo { options.reference = nil }
            let request = try MediaRequest(model: selectedVideo, settings: options, commands: commands)
            selectedAsset = queue.enqueue(request)
            error = queue.persistenceError
        } catch { self.error = error.localizedDescription }
    }

    var selectedAsset: UUID?
    var error: String?
    var status: String?
    var copyingModelID: String?
    var scanning = false
    private(set) var hasCompletedInitialScan = false
    var checking = false
    var installing: MediaEngine?
    var upstream = [MediaEngine: String]()
    var models = [MediaModelDescriptor]()
    var installations = [MediaInstallation]()
    var drives = [URL]()
    var extra: [String] = UserDefaults.standard.stringArray(forKey: "mediaFolders") ?? []
    var enabled: [String] = UserDefaults.standard.stringArray(forKey: "mediaVolumes") ?? []
    private let registry = DriveModelRegistry()
    private(set) var registrations = [DriveModel]()
    let remote: RemoteGPUStore
    let queue: MediaJobQueue
    let engines: LocalEngineStore
    let standard = MediaModelScanner.standardRoots()
    let managed: URL
    let catalog: MediaEngineCatalog?
    @ObservationIgnored private var scanTask: Task<Void, Never>?

    init(engines: LocalEngineStore, studio: WorkspaceStudioStore) {
        self.engines = engines
        let support = URL.applicationSupportDirectory.appending(path: "MaiaChat/Media")
        managed = support.appending(path: "Engines")
        queue = MediaJobQueue(library: MediaLibrary(root: support.appending(path: "Library"))) { [weak studio, weak engines] in
            // When Code Studio is explicitly paused inside a `generate_image` / `generate_video` tool call,
            // its LLM stream is idle waiting for Media Studio to finish — admit the render without self-deadlocking
            // while still respecting `UnifiedMemoryCoordinator` memory budgets, API chats, compactions, and engine loads.
            let studioYieldingForMediaTool = (studio?.activeMediaToolCount ?? 0) > 0
            let studioActiveLLM = !studioYieldingForMediaTool && (
                studio?.isRunning == true || (studio?.scheduledLocalRuns ?? 0) > 0
            )
            return studioActiveLLM || studio?.isCompacting == true || studio?.isWarmingRoster == true ||
                engines?.busyEngineIDs.isEmpty == false
        }
        remote = RemoteGPUStore(queue: queue)
        registrations = registry.entries
        catalog = Bundle.module.url(forResource: "MediaCatalog", withExtension: nil)
            .flatMap { try? MediaEngineCatalog(directory: $0) }
    }

    var images: [MediaModelDescriptor] { allAvailableModels.filter { $0.modality == .image } }
    var selected: MediaModelDescriptor? { images.first { $0.id == selectedID } }
    var asset: MediaAsset? { queue.assets.first { $0.id == selectedAsset } ?? queue.assets.first }
    var commands: [String: URL] { installations.reduce(into: [:]) { $0.merge($1.commands) { old, _ in old } } }
    var busy: Bool { queue.jobs.contains { [.queued, .running].contains($0.state) } }
    var activeJobCount: Int { queue.jobs.count { [.queued, .running].contains($0.state) } }
    var activeImageJob: MediaJob? {
        queue.jobs.first { $0.request.settings.video == nil && $0.state == .running }
            ?? queue.jobs.first { $0.request.settings.video == nil && $0.state == .queued }
    }
    var queuedImageCount: Int {
        queue.jobs.count { $0.request.settings.video == nil && $0.state == .queued }
    }
    var latestFailedImageJob: MediaJob? {
        guard activeImageJob == nil, let latestImageJobID else { return nil }
        guard let job = queue.jobs.first(where: { $0.id == latestImageJobID && $0.request.settings.video == nil }) else {
            return nil
        }
        return job.state == .failed ? job : nil
    }
    var displayedImageAsset: MediaAsset? {
        if let latestImageJobID,
           let matched = queue.assets.first(where: { $0.id == latestImageJobID && $0.settings.video == nil }) {
            return matched
        }
        return queue.assets.first(where: { $0.settings.video == nil })
    }

    func privatePrompt(_ text: String, privacy: PresentationPrivacy) -> Bool {
        privacy.masksPersonalInfo && (privacy.diagnostic(text) != text || remote.client?.containsCredential(text) == true)
    }

    func useModel(_ model: MediaModelDescriptor) {
        if model.modality == .image {
            select(model.id)
            UserDefaults.standard.set(model.id, forKey: "mediaPickedImage")
            tab = .images
        } else {
            selectVideo(model.id)
            UserDefaults.standard.set(model.id, forKey: "mediaPickedVideo")
            tab = .video
        }
        showEngines = false
    }

    func startModelDownload(entry: MediaDownloadCatalogEntry) {
        guard !isDownloadingModel && !isCheckingDownloadRepo else { return }
        downloadPreflightMessage = nil
        let plan: MediaModelDownloadPlan
        do {
            plan = try MediaModelDownloadCatalog.makeDownloadPlan(entry: entry)
        } catch {
            downloadLines = [error.localizedDescription]
            downloadSucceeded = false
            return
        }
        runModelDownload(plan: plan, displayTitle: entry.displayName)
    }

    func startModelDownload(repoID rawRepoID: String, modality targetModality: MediaModelDescriptor.Modality) {
        let trimmed = rawRepoID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isDownloadingModel && !isCheckingDownloadRepo else { return }
        downloadPreflightMessage = nil

        if let curated = MediaModelDownloadCatalog.all.first(where: {
            $0.repoID.caseInsensitiveCompare(trimmed) == .orderedSame && $0.modality == targetModality
        }) {
            startModelDownload(entry: curated)
            return
        }

        isCheckingDownloadRepo = true
        checkingDownloadRepoID = trimmed
        Task { [weak self] in
            guard let self else { return }
            let preflight = await MediaModelDownloadCatalog.inspectRemoteRepo(repoID: trimmed, modality: targetModality)
            self.isCheckingDownloadRepo = false
            self.checkingDownloadRepoID = nil
            switch preflight.verdict {
            case .compatible:
                do {
                    let plan = try MediaModelDownloadCatalog.makeDownloadPlan(repoID: trimmed, modality: targetModality)
                    self.runModelDownload(plan: plan, displayTitle: trimmed)
                } catch {
                    self.downloadPreflightMessage = error.localizedDescription
                }
            case .incompatible(let reason), .gatedAccessRequired(let reason), .lookupFailed(let reason):
                self.downloadPreflightMessage = reason
            }
        }
    }

    private func runModelDownload(plan: MediaModelDownloadPlan, displayTitle: String) {
        activeDownloadRepoID = plan.repoID
        activeDownloadDestination = plan.destinationDirectory.path
        downloadLines = ["Downloading \(displayTitle) (\(plan.repoID)) → \(plan.destinationDirectory.path)"]
        downloadSucceeded = nil
        isDownloadingModel = true
        status = "Downloading \(displayTitle) in background…"

        modelDownloadTask?.cancel()
        modelDownloadTask = Task { [weak self] in
            guard let self else { return }
            let stream = MediaModelDownloadCatalog.streamDownload(plan: plan)
            var succeeded = false
            for await line in stream {
                if Task.isCancelled { break }
                self.downloadLines.append(line)
                if self.downloadLines.count > 200 {
                    self.downloadLines.removeFirst(self.downloadLines.count - 200)
                }
                if line.contains("succeeded (exit 0)") {
                    succeeded = true
                }
            }
            self.isDownloadingModel = false
            self.modelDownloadTask = nil
            if !Task.isCancelled {
                self.downloadSucceeded = succeeded
                if succeeded {
                    self.status = "Downloaded \(displayTitle) — scanning Media Studio…"
                    self.scan()
                    await self.waitForScan()
                    let destPath = plan.destinationDirectory.resolvingSymlinksInPath().standardizedFileURL.path
                    if let installed = self.models.first(where: {
                        let mPath = $0.url.resolvingSymlinksInPath().standardizedFileURL.path
                        return (mPath == destPath || mPath.hasPrefix(destPath + "/")) && $0.status == .ready
                    }) {
                        if installed.modality == .video {
                            self.selectVideo(installed.id)
                            UserDefaults.standard.set(installed.id, forKey: "mediaPickedVideo")
                        } else {
                            self.select(installed.id)
                            UserDefaults.standard.set(installed.id, forKey: "mediaPickedImage")
                        }
                        self.status = "Ready to generate with \(installed.name)"
                    } else {
                        self.status = "Downloaded \(displayTitle) — rescanned Media Studio"
                    }
                } else {
                    self.status = nil
                }
            }
        }
    }

    /// Resolves the safe local Trash target URL for a discovered Media Studio model (or nil if on an external drive / remote / active in queue).
    func trashTargetURL(for model: MediaModelDescriptor) -> URL? {
        MediaModelScanner.trashTargetURL(for: model)
    }

    func canTrashLocalModel(_ model: MediaModelDescriptor) -> Bool {
        guard trashTargetURL(for: model) != nil else { return false }
        let inUse = queue.jobs.contains { job in
            (job.state == .running || job.state == .queued) && job.request.model.id == model.id
        }
        return !inUse
    }

    func trashLocalModel(_ model: MediaModelDescriptor) {
        guard canTrashLocalModel(model), let target = trashTargetURL(for: model) else { return }
        do {
            var trashedURL: NSURL?
            try FileManager.default.trashItem(at: target, resultingItemURL: &trashedURL)
            if selectedID == model.id {
                selectedID = ""
                UserDefaults.standard.removeObject(forKey: "mediaPickedImage")
            }
            if selectedVideoID == model.id {
                selectedVideoID = ""
                UserDefaults.standard.removeObject(forKey: "mediaPickedVideo")
            }
            status = "Moved \(model.name) to Trash"
            scan()
        } catch {
            self.error = "Could not move \(model.name) to Trash: \(error.localizedDescription)"
        }
    }

    func cancelModelDownload() {
        modelDownloadTask?.cancel()
        modelDownloadTask = nil
        isDownloadingModel = false
        status = nil
        downloadLines.append("Download cancelled.")
    }

    func copyModelToInternalSSD(_ model: MediaModelDescriptor) {
        guard copyingModelID == nil, model.remoteID == nil else { return }
        let destRoot = model.modality == .video ? standard[1] : standard[0]
        let sourceURL = model.url
        let destURL = destRoot.appending(path: sourceURL.lastPathComponent)
        let neededBytes = max(model.estimatedBytes, 1_000_000_000)

        copyingModelID = model.id
        status = "Copying \(model.name) to internal SSD…"
        error = nil

        Task { [weak self] in
            guard let self else { return }
            let outcome: Result<URL, Error> = await Task.detached(priority: .utility) {
                do {
                    let fm = FileManager.default
                    try fm.createDirectory(at: destRoot, withIntermediateDirectories: true)
                    if fm.fileExists(atPath: destURL.path) {
                        return .success(destURL)
                    }
                    let values = try destRoot.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
                    let freeBytes = UInt64(max(0, values.volumeAvailableCapacityForImportantUsage ?? 0))
                    let headroom: UInt64 = 10 * 1024 * 1024 * 1024
                    if freeBytes > 0 && freeBytes < neededBytes + headroom {
                        throw NSError(
                            domain: "MaiaChatMediaCopy",
                            code: 1,
                            userInfo: [
                                NSLocalizedDescriptionKey:
                                    "Not enough free space on internal SSD (need ~\(MacMemoryTelemetry.formatBytesGB(neededBytes + headroom)) with 10 GB headroom)."
                            ]
                        )
                    }
                    try fm.copyItem(at: sourceURL, to: destURL)
                    return .success(destURL)
                } catch {
                    return .failure(error)
                }
            }.value

            self.copyingModelID = nil
            switch outcome {
            case .success(let copiedURL):
                self.status = "Ready on internal SSD: \(copiedURL.lastPathComponent)"
                self.scan()
                await self.waitForScan()
                if let internalMatch = self.models.first(where: { $0.url.standardizedFileURL == copiedURL.standardizedFileURL }) {
                    if internalMatch.modality == .video {
                        self.selectVideo(internalMatch.id)
                        UserDefaults.standard.set(internalMatch.id, forKey: "mediaPickedVideo")
                    } else {
                        self.select(internalMatch.id)
                        UserDefaults.standard.set(internalMatch.id, forKey: "mediaPickedImage")
                    }
                }
            case .failure(let err):
                self.status = nil
                self.error = "Could not copy \(model.name) to internal SSD: \(err.localizedDescription)"
            }
        }
    }

    func pickModel() {
        let allowed: [UTType] = [.folder] + MediaModelScanner.driveExtensions.compactMap { UTType(filenameExtension: $0) }
        PanelPresenter.open(
            message: "Choose a model folder or weight file. MaiaChat reads it in place.",
            prompt: "Select Model",
            canChooseFiles: true,
            canChooseDirectories: true,
            allowsMultipleSelection: false,
            canCreateDirectories: false,
            allowedContentTypes: allowed
        ) { [weak self] url in
            guard let self else { return }
            let entry = self.registry.register(url, hint: self.tab == .video ? .video : .image)
            self.registrations = self.registry.entries
            self.scan(selecting: entry)
        }
    }

    func forget(_ entry: DriveModel) {
        registry.forget(entry)
        registrations = registry.entries
        for key in ["mediaPickedImage", "mediaPickedVideo"] {
            if let path = UserDefaults.standard.string(forKey: key), path == entry.path || path.hasPrefix(entry.path + "/") {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        scan()
    }

    func scan(selecting picked: DriveModel? = nil) {
        scanTask?.cancel()
        scanning = true
        let home = FileManager.default.homeDirectoryForCurrentUser
        let managed = managed
        let standard = standard
        let extra = extra.map { URL(filePath: $0) }
        let enabled = enabled
        let registrations = registrations
        scanTask = Task {
            let engines = await engines.scanner.scanMediaEngines(home: home, managedRoot: managed)
            guard !Task.isCancelled else { return }
            let commands = Set(engines.flatMap { $0.commands.keys })
            let worker = Task.detached(priority: .utility) {
                let fm = FileManager.default
                let volumes = (fm.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: .skipHiddenVolumes) ?? [])
                    .filter { $0.path.hasPrefix("/Volumes/") && $0.resolvingSymlinksInPath().path != "/" }
                    .sorted { $0.path < $1.path }
                let aiModelsBase = LocalEngineScanner.defaultAIModelsDirectory(homeDirectory: home)
                let rawStandardAndLegacy = MediaModelScanner.filterUnenabledExternalSymlinkRoots(
                    standard + [
                        aiModelsBase.appending(path: "images"),
                        aiModelsBase.appending(path: "video"),
                    ],
                    enabledVolumes: enabled,
                    fileManager: fm
                )
                let safeStandardRoots = rawStandardAndLegacy.filter { fm.fileExists(atPath: $0.path) }
                let roots = safeStandardRoots + extra + volumes.filter { enabled.contains($0.path) }
                let scanner = MediaModelScanner(roots: roots, commands: commands,
                                                available: UnifiedMemoryCoordinator.budget(MacMemoryTelemetry.sample()))
                var found = picked == nil ? scanner.scan() : []
                var ids = Set(found.map(\.id))
                var pickedModels = [MediaModelDescriptor]()
                for entry in registrations where picked == nil || picked?.id == entry.id {
                    let entries = scanner.selected(entry)
                    if picked?.id == entry.id { pickedModels = entries }
                    for model in entries where ids.insert(model.id).inserted { found.append(model) }
                }
                return (volumes, found, pickedModels)
            }
            let result = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled else { return }
            installations = engines
            drives = result.0
            if let picked {
                let ids = Set(result.1.map(\.id))
                models = models.filter { !ids.contains($0.id) } + result.1
                let options = result.2.filter { $0.modality == picked.hint }
                if let model = options.first ?? result.2.first {
                    if model.modality == .image {
                        select(model.id)
                        UserDefaults.standard.set(model.id, forKey: "mediaPickedImage")
                        tab = .images
                    } else {
                        selectVideo(model.id)
                        UserDefaults.standard.set(model.id, forKey: "mediaPickedVideo")
                        tab = .video
                    }
                    showEngines = false
                }
            } else {
                models = result.1
            }
            if selected == nil || (selected?.status != .ready && images.contains(where: { $0.status == .ready })) {
                let last = UserDefaults.standard.string(forKey: "mediaPickedImage")
                let preferred = images.first { $0.id == last && ($0.status == .ready || $0.status == .memory) }
                    ?? images.first { $0.status == .ready }
                    ?? images.first { $0.id == last }
                    ?? models.first { $0.modality == .image }
                select(preferred?.id ?? "")
            }
            if selectedVideo == nil || (selectedVideo?.status != .ready && videos.contains(where: { $0.status == .ready })) {
                let last = UserDefaults.standard.string(forKey: "mediaPickedVideo")
                let preferred = videos.first { $0.id == last && ($0.status == .ready || $0.status == .memory) }
                    ?? videos.first { $0.status == .ready }
                    ?? videos.first { $0.id == last }
                    ?? models.first { $0.modality == .video }
                selectVideo(preferred?.id ?? "")
            }
            if !hasCompletedInitialScan && images.isEmpty && !videos.isEmpty && settings.prompt.isEmpty && !showEngines {
                tab = .video
            }
            queue.resume(models: models, commands: self.commands)
            hasCompletedInitialScan = true
            scanning = false
        }
    }

    func waitForScan() async { await scanTask?.value }

    /// Ensures Media Studio has discovered installed engines and local models at least once
    /// before Code Studio injects Media Studio capabilities or executes a media tool call.
    func ensureScannedForTools() async {
        if !hasCompletedInitialScan && !scanning {
            scan()
        }
        await waitForScan()
    }

    /// Snapshot of currently ready local & remote image/video models for Code Studio system prompts.
    func capabilitySummary(localAPIBaseURL: String? = nil) -> MediaStudioCapabilitySummary {
        MediaStudioCapabilitySummary.from(
            models: allAvailableModels,
            selectedImageID: selectedID.isEmpty ? nil : selectedID,
            selectedVideoID: selectedVideoID.isEmpty ? nil : selectedVideoID,
            hasScanned: hasCompletedInitialScan,
            localAPIBaseURL: localAPIBaseURL
        )
    }

    /// Builds a `MediaStudioToolHandler` bridge so any Code Studio model (including text-only local LLMs,
    /// OpenRouter models, Swarm workers, and Archon sessions) can inspect models and generate real local/remote
    /// PNG/JPG images and MP4 videos directly into project workspace files.
    func makeStudioToolHandler(
        studio: WorkspaceStudioStore,
        localAPIBaseURL: @escaping @MainActor () -> String? = { nil }
    ) -> MediaStudioToolHandler {
        MediaStudioToolHandler(
            listModels: { [weak self] _ in
                await { @MainActor [weak self] () async -> MediaStudioCapabilitySummary in
                    guard let self else { return MediaStudioCapabilitySummary() }
                    await self.ensureScannedForTools()
                    return self.capabilitySummary(localAPIBaseURL: localAPIBaseURL())
                }()
            },
            generateImage: { [weak self, weak studio] request in
                await { @MainActor [weak self, weak studio] () async -> MediaStudioToolResult in
                    guard let self, let studio else {
                        return MediaStudioToolResult(ok: false, message: "ERROR: Media Studio is unavailable.")
                    }
                    return await self.executeStudioImageTool(request, studio: studio)
                }()
            },
            generateVideo: { [weak self, weak studio] request in
                await { @MainActor [weak self, weak studio] () async -> MediaStudioToolResult in
                    guard let self, let studio else {
                        return MediaStudioToolResult(ok: false, message: "ERROR: Media Studio is unavailable.")
                    }
                    return await self.executeStudioVideoTool(request, studio: studio)
                }()
            }
        )
    }

    private func executeStudioImageTool(
        _ request: MediaStudioImageToolRequest,
        studio: WorkspaceStudioStore
    ) async -> MediaStudioToolResult {
        await ensureScannedForTools()
        let allModels = allAvailableModels
        let resolved = MediaStudioToolBridge.resolveModel(
            query: request.modelQuery,
            among: allModels,
            preferredID: selectedID.isEmpty ? nil : selectedID,
            modality: .image
        )
        let model: MediaModelDescriptor
        switch resolved {
        case .success(let m):
            model = m
        case .failure(let err):
            return MediaStudioToolResult(ok: false, message: "ERROR: \(err.localizedDescription)")
        }

        var options = MediaSettings()
        options.prompt = request.prompt
        options.negative = request.negativePrompt ?? ""
        options.size = request.size
        options.seed = request.seed
        let defaultSteps = model.recommendedSteps
        options.steps = max(1, min(100, request.steps ?? defaultSteps))
        if let guidance = request.guidance {
            options.guidance = max(0, min(30, guidance))
        } else {
            options.guidance = model.recommendedGuidance
        }
        if model.supportsReferenceImage, let refURL = request.referenceImageURL {
            options.reference = refURL
        }

        let mediaRequest: MediaRequest
        do {
            mediaRequest = try MediaRequest(model: model, settings: options, commands: commands)
        } catch {
            return MediaStudioToolResult(ok: false, message: "ERROR: \(error.localizedDescription)")
        }

        studio.beginMediaToolExecution()
        defer { studio.endMediaToolExecution() }

        do {
            let (asset, libraryFileURL) = try await queue.renderForTool(mediaRequest)
            selectedAsset = asset.id
            let written = try await Task.detached(priority: .userInitiated) {
                try MediaStudioToolBridge.writeRenderedImage(from: libraryFileURL, to: request.outputURL)
            }.value
            let (w, h) = mediaRequest.settings.size.dimensions
            let workspaceRoot = request.outputURL.deletingLastPathComponent()
            let savedPath: String
            if written.finalURL.path == request.outputURL.path {
                savedPath = request.relativeOutputPath
            } else {
                // Extension was normalized (e.g. missing extension or unsupported format -> .png)
                let baseDir = (request.relativeOutputPath as NSString).deletingLastPathComponent
                savedPath = baseDir.isEmpty || baseDir == "."
                    ? written.finalURL.lastPathComponent
                    : "\(baseDir)/\(written.finalURL.lastPathComponent)"
            }
            _ = workspaceRoot
            let sizeKB = max(1, (written.byteCount + 512) / 1024)
            let dur = String(format: "%.1fs", asset.duration)
            let note = savedPath != request.relativeOutputPath
                ? " (saved as \(written.formatLabel) at \(savedPath))"
                : ""
            let msg = "Generated \(written.formatLabel) image at \(savedPath)\(note) (\(w)x\(h), \(sizeKB) KB, model: \(asset.modelName), time: \(dur), library_asset_id: \(asset.id.uuidString)). Reference '\(savedPath)' directly in your project code."
            return MediaStudioToolResult(
                ok: true,
                message: msg,
                savedRelativePath: savedPath,
                assetID: asset.id,
                modelName: asset.modelName,
                dimensions: "\(w)x\(h)",
                durationSeconds: asset.duration,
                byteCount: written.byteCount
            )
        } catch {
            return MediaStudioToolResult(ok: false, message: "ERROR: \(error.localizedDescription)")
        }
    }

    private func executeStudioVideoTool(
        _ request: MediaStudioVideoToolRequest,
        studio: WorkspaceStudioStore
    ) async -> MediaStudioToolResult {
        await ensureScannedForTools()
        let allModels = allAvailableModels
        let resolved = MediaStudioToolBridge.resolveModel(
            query: request.modelQuery,
            among: allModels,
            preferredID: selectedVideoID.isEmpty ? nil : selectedVideoID,
            modality: .video
        )
        let model: MediaModelDescriptor
        switch resolved {
        case .success(let m):
            model = m
        case .failure(let err):
            return MediaStudioToolResult(ok: false, message: "ERROR: \(err.localizedDescription)")
        }

        var options = MediaSettings.videoDefaults(model.family)
        options.prompt = request.prompt
        options.seed = request.seed
        if let steps = request.steps {
            options.steps = max(1, min(100, steps))
        }
        if let guidance = request.guidance {
            options.guidance = max(0, min(30, guidance))
        }
        var clipSettings = options.video ?? VideoSettings()
        let supportedPresets = VideoPreset.supported(by: model.compatibleEngines.first)
        clipSettings.preset = supportedPresets.contains(request.preset)
            ? request.preset
            : (supportedPresets.last ?? .fast)
        clipSettings.seconds = max(1, min(5, request.seconds))
        if model.family == .h3 {
            clipSettings.fps = 24
        } else if let fps = request.fps, VideoSettings.frameRates.contains(fps) {
            clipSettings.fps = fps
        }
        if model.wanFP16 && request.referenceImageURL == nil && clipSettings.preset == .draft {
            clipSettings.preset = .fast
            options.steps = max(32, options.steps)
            options.guidance = 5
        }
        options.video = clipSettings
        if model.remoteID == nil, let refURL = request.referenceImageURL {
            options.reference = refURL
        }

        let mediaRequest: MediaRequest
        do {
            mediaRequest = try MediaRequest(model: model, settings: options, commands: commands)
        } catch {
            return MediaStudioToolResult(ok: false, message: "ERROR: \(error.localizedDescription)")
        }

        studio.beginMediaToolExecution()
        defer { studio.endMediaToolExecution() }

        do {
            let (asset, libraryFileURL) = try await queue.renderForTool(mediaRequest)
            selectedAsset = asset.id
            let written = try await Task.detached(priority: .userInitiated) {
                try MediaStudioToolBridge.writeRenderedVideo(from: libraryFileURL, to: request.outputURL)
            }.value
            let (w, h) = (mediaRequest.settings.video?.preset ?? clipSettings.preset).dimensions()
            let savedPath: String
            if written.finalURL.path == request.outputURL.path {
                savedPath = request.relativeOutputPath
            } else {
                let baseDir = (request.relativeOutputPath as NSString).deletingLastPathComponent
                savedPath = baseDir.isEmpty || baseDir == "."
                    ? written.finalURL.lastPathComponent
                    : "\(baseDir)/\(written.finalURL.lastPathComponent)"
            }
            let sizeMB = String(format: "%.2f MB", Double(written.byteCount) / 1_048_576.0)
            let dur = String(format: "%.1fs", asset.duration)
            let clipSecs = mediaRequest.settings.video?.seconds ?? clipSettings.seconds
            let clipFPS = mediaRequest.settings.video?.fps ?? clipSettings.fps
            let msg = "Generated MP4 video at \(savedPath) (\(w)x\(h), \(clipSecs)s @ \(clipFPS) fps, \(sizeMB), model: \(asset.modelName), render_time: \(dur), library_asset_id: \(asset.id.uuidString)). Reference '\(savedPath)' directly in your project code."
            return MediaStudioToolResult(
                ok: true,
                message: msg,
                savedRelativePath: savedPath,
                assetID: asset.id,
                modelName: asset.modelName,
                dimensions: "\(w)x\(h)",
                durationSeconds: asset.duration,
                byteCount: written.byteCount
            )
        } catch {
            return MediaStudioToolResult(ok: false, message: "ERROR: \(error.localizedDescription)")
        }
    }

    func select(_ id: String) {
        selectedID = id
        settings.engine = nil
        settings.sampler = .automatic
        if selected?.supportsReferenceImage != true { settings.reference = nil }
        settings.steps = selected?.recommendedSteps ?? 20
        settings.guidance = selected?.recommendedGuidance ?? 3.5
    }

    func generate(_ retry: MediaJob? = nil) {
        do {
            let id = retry?.request.model.id ?? selectedID
            guard let model = allAvailableModels.first(where: { $0.id == id }) else {
                throw MediaFailure(id.hasPrefix("maia-remote:") ? "Reconnect Google Colab or the GPU server and retry." : "Reconnect the model folder and rescan.")
            }
            let request = try MediaRequest(model: model, settings: retry?.request.settings ?? settings, commands: commands)
            let jobID = queue.enqueue(request, owner: retry?.owner)
            selectedAsset = jobID
            if request.settings.video == nil {
                latestImageJobID = jobID
            }
            error = queue.persistenceError
        } catch { self.error = error.localizedDescription }
    }

    func reuse(_ asset: MediaAsset) {
        if asset.settings.engine == .remote && !(remote.media + colabMedia).contains(where: { $0.id == asset.modelID }) {
            error = "Reconnect Google Colab or the original GPU server to reuse these settings."
            return
        }
        if asset.settings.video != nil, let model = videos.first(where: { $0.id == asset.modelID }) {
            selectedVideoID = asset.modelID
            videoSettings = asset.settings
            if let engine = videoSettings.engine, !model.compatibleEngines.contains(engine) { videoSettings.engine = nil }
            imageToVideo = asset.settings.reference != nil
            protectWanDraft()
            tab = .video
            return
        }
        guard images.contains(where: { $0.id == asset.modelID }) else {
            error = "Reconnect this model folder and rescan to reuse its settings."
            return
        }
        selectedID = asset.modelID
        settings = asset.settings
        tab = .images
    }

    func saveFolders() {
        UserDefaults.standard.set(extra, forKey: "mediaFolders")
        UserDefaults.standard.set(enabled, forKey: "mediaVolumes")
        scan()
    }

    func addFolder() {
        PanelPresenter.open(
            prompt: "Add folder",
            canChooseFiles: false,
            canChooseDirectories: true,
            allowsMultipleSelection: false,
            canCreateDirectories: true
        ) { [weak self] url in
            guard let self, !self.extra.contains(url.path) else { return }
            self.extra.append(url.path)
            self.saveFolders()
        }
    }

    func checkUpdates() {
        checking = true
        Task {
            defer { checking = false }
            for engine in MediaEngine.localEngines {
                upstream[engine] = (try? await engines.updateChecker.latestMediaVersion(engine)) ?? "Unavailable"
            }
        }
    }

    func install(_ pin: MediaEngineCatalog.Release) {
        guard let catalog, installing == nil, !busy else { return }
        installing = pin.engine
        status = nil
        Task {
            defer { installing = nil }
            do {
                try await engines.controller.installMediaEngine(pin.engine, version: pin.version, catalog: catalog, root: managed)
                status = "\(pin.engine.rawValue) \(pin.version) is active."
                scan()
            } catch {
                self.error = (error as? MediaFailure)?.errorDescription ?? "Could not install the verified release. The active version is unchanged."
            }
        }
    }
}

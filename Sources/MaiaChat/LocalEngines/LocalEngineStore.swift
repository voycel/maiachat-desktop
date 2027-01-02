import AppKit
import Foundation
import MaiaCore
import Observation

/// Live streaming output session for 1-click engine updates or installs.
struct EngineActionLog: Identifiable {
    enum Kind: String {
        case update = "Update"
        case install = "Install"
    }

    let id = UUID()
    let kind: Kind
    let descriptor: EngineDescriptor
    let command: String
    let releaseURL: URL?
    var lines: [String]
    var isRunning: Bool
    var finishedSuccessfully: Bool?
}

/// A single loaded or loading local model across any running engine, with live RAM footprint & origin.
struct LoadedLocalModelItem: Identifiable, Hashable {
    var id: String { "\(engine.id.rawValue)::\(modelID)" }
    let engine: EngineStatus
    let modelID: String
    let memoryBytes: Int64?
    let isLoading: Bool

    var formattedMemory: String? {
        guard let memoryBytes, memoryBytes > 0 else { return nil }
        return MacMemoryTelemetry.formatBytesGB(UInt64(memoryBytes))
    }

    var originLabel: String {
        engine.isManagedProcess ? "Started by MaiaChat" : "Running on Mac"
    }
}

/// Main-actor observable store wrapping `LocalEngineScanner`, `EngineUpdateChecker`,
/// `LocalEngineController`, and `MacMemoryTelemetry` for all 13 Apple Silicon engines.
@Observable @MainActor
final class LocalEngineStore {
    private(set) var engines: [EngineStatus] = EngineDescriptor.all.map {
        EngineStatus(descriptor: $0, isInstalled: false, state: .idle)
    }
    private(set) var models: [LocalModelEntry] = []
    private(set) var memory: MacMemorySnapshot = MacMemoryTelemetry.sample()
    private(set) var updates: [EngineID: EngineUpdateStatus] = [:]
    private(set) var engineLogs: [EngineID: [EngineLogEntry]] = [:]
    private(set) var busyEngineIDs: Set<EngineID> = []
    private(set) var unloadingModelKeys: Set<String> = []
    private(set) var loadingModelKeys: Set<String> = []
    private(set) var isScanning = false
    private(set) var isRefreshingLiveEngines = false
    private(set) var isScanningExternalVolume = false
    private(set) var didScanExternalVolume = false
    private(set) var isCheckingUpdates = false
    private(set) var lastScanDate: Date?
    var actionLog: EngineActionLog?
    var notice: String?
    var error: String?

    @ObservationIgnored let scanner = LocalEngineScanner()
    @ObservationIgnored let updateChecker = EngineUpdateChecker()
    @ObservationIgnored let controller: LocalEngineController
    @ObservationIgnored private var monitorTask: Task<Void, Never>?
    @ObservationIgnored private var actionTask: Task<Void, Never>?
    @ObservationIgnored private var logStreams: [EngineID: Task<Void, Never>] = [:]
    @ObservationIgnored private var hasStarted = false

    init() {
        self.controller = LocalEngineController(scanner: scanner)
    }

    // MARK: - Derived Telemetry

    var liveEngines: [EngineStatus] {
        engines.filter(\.isLive)
    }

    var liveCount: Int {
        engines.count { $0.isLive }
    }

    var installedCount: Int {
        engines.count { $0.isInstalled }
    }

    var availableUpdateCount: Int {
        updates.values.count { $0.hasUpdate }
    }

    var draftModels: [LocalModelEntry] {
        models.filter(\.isDraftModel)
    }

    var totalLoadedLocalModelCount: Int {
        liveEngines.reduce(0) { $0 + $1.loadedModelIDs.count }
    }

    var loadedLocalModels: [LoadedLocalModelItem] {
        var items: [LoadedLocalModelItem] = []
        var seen = Set<String>()
        for engine in liveEngines {
            let diskSizeLookup: (String) -> Int64? = { modelID in
                let matched = self.models.first(where: {
                    $0.id.caseInsensitiveCompare(modelID) == .orderedSame
                        || $0.name.caseInsensitiveCompare(modelID) == .orderedSame
                })
                guard let size = matched?.sizeBytes, size > 0 else { return nil }
                return size
            }
            for modelID in engine.loadedModelIDs {
                let key = "\(engine.id.rawValue)::\(modelID.lowercased())"
                guard seen.insert(key).inserted else { continue }
                let bytes = engine.loadedMemoryBytes(for: modelID) ?? diskSizeLookup(modelID)
                items.append(LoadedLocalModelItem(
                    engine: engine,
                    modelID: modelID,
                    memoryBytes: bytes,
                    isLoading: false
                ))
            }
            for modelID in engine.loadingModelIDs {
                let key = "\(engine.id.rawValue)::\(modelID.lowercased())"
                guard seen.insert(key).inserted else { continue }
                let bytes = engine.loadedMemoryBytes(for: modelID) ?? diskSizeLookup(modelID)
                items.append(LoadedLocalModelItem(
                    engine: engine,
                    modelID: modelID,
                    memoryBytes: bytes,
                    isLoading: true
                ))
            }
        }
        return items.sorted { lhs, rhs in
            let lBytes = lhs.memoryBytes ?? 0
            let rBytes = rhs.memoryBytes ?? 0
            if lBytes != rBytes { return lBytes > rBytes }
            return lhs.modelID.localizedCaseInsensitiveCompare(rhs.modelID) == .orderedAscending
        }
    }

    /// Total resident model memory explicitly reported by live local engines (e.g. oMLX pool + Ollama VRAM).
    var reportedEngineModelMemoryBytes: Int64 {
        liveEngines.reduce(Int64(0)) { sum, engine in
            if let poolUsed = engine.metrics?.memoryUsedBytes, poolUsed > 0 {
                return sum + poolUsed
            }
            let perModel = engine.loadedModelMemoryBytes.values.reduce(Int64(0), +)
            return sum + perModel
        }
    }

    private static func modelActionKey(_ modelID: String, on engineID: EngineID) -> String {
        "\(engineID.rawValue)::\(modelID)"
    }

    func isUnloadingModel(_ modelID: String, on engineID: EngineID) -> Bool {
        unloadingModelKeys.contains(Self.modelActionKey(modelID, on: engineID))
    }

    func isLoadingModel(_ modelID: String, on engineID: EngineID) -> Bool {
        loadingModelKeys.contains(Self.modelActionKey(modelID, on: engineID))
    }

    /// Engines that natively keep multiple models co-resident in unified memory simultaneously.
    static func supportsMultiModelCoResidency(_ engineID: EngineID) -> Bool {
        switch engineID {
        case .omlx, .ollama, .lmstudio: true
        default: false
        }
    }

    func status(for id: EngineID) -> EngineStatus? {
        engines.first { $0.id == id }
    }

    func updateStatus(for id: EngineID) -> EngineUpdateStatus? {
        updates[id]
    }

    /// Returns false for embedding, reranker, audio, image, or draft utility models so Code Studio
    /// never auto-selects an embedding model as the default chat/coding route.
    static func isChatCapableModelID(_ modelID: String) -> Bool {
        LocalModelEntry.isChatCapableModelID(modelID)
    }

    static func isBrowserDownloadInstall(_ descriptor: EngineDescriptor) -> Bool {
        guard let cmd = descriptor.installCommand?.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return true
        }
        return cmd.hasPrefix("open ")
    }

    static func browserDownloadURL(for descriptor: EngineDescriptor) -> URL {
        if let cmd = descriptor.installCommand?.trimmingCharacters(in: .whitespacesAndNewlines),
           cmd.hasPrefix("open "),
           let url = URL(string: String(cmd.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)) {
            return url
        }
        return descriptor.repoURL ?? descriptor.websiteURL
    }

    /// Strictly returns an already-loaded chat-capable model ID for `engine` (never an unloaded on-disk model).
    func loadedChatModelID(for engine: EngineStatus) -> String? {
        LocalEngineController.loadedChatModelID(for: engine)
    }

    /// Live local engines that currently have a chat-capable model resident in RAM, lightest footprint first.
    /// Background automation (Archon triage, compaction, watchdogs) must use this so idle multi-model daemons
    /// like oMLX never cold-load a huge unloaded model unexpectedly.
    var liveEnginesWithLoadedChatModels: [(engine: EngineStatus, modelID: String)] {
        LocalEngineController.preferredLoadedLocalRoutes(from: liveEngines)
    }

    /// Engines whose HTTP API strictly serves models registered in their own server catalog
    /// (e.g. Ollama `/api/tags`, oMLX `/v1/models`, LM Studio `/v1/models`) rather than raw file paths.
    static func usesServerCatalogOnly(_ engineID: EngineID) -> Bool {
        switch engineID {
        case .ollama, .omlx, .lmstudio: true
        default: false
        }
    }

    /// Returns a chat-capable model ID actually servable by `engine`, or `nil` if a catalog-backed
    /// daemon (such as Ollama with 0 pulled models) has no models installed.
    func resolvedDefaultModelID(for engine: EngineStatus) -> String? {
        if let preferred = LocalEngineController.preferredChatModelID(for: engine) {
            return preferred
        }
        if let loadedChat = engine.loadedModelIDs.first(where: Self.isChatCapableModelID) {
            return loadedChat
        }
        if let availChat = engine.availableModelIDs.first(where: Self.isChatCapableModelID) {
            return availChat
        }
        if !Self.usesServerCatalogOnly(engine.id),
           let diskChat = models.first(where: {
               $0.compatibleEngines.contains(engine.id) && !$0.isDraftModel && Self.isChatCapableModelID($0.name)
           }) {
            return diskChat.id
        }
        return nil
    }

    func defaultModelID(for engine: EngineStatus) -> String {
        resolvedDefaultModelID(for: engine) ?? "default"
    }

    // MARK: - Monitoring & Scanning

    func startBackgroundMonitoring() {
        guard !hasStarted else { return }
        hasStarted = true
        Task {
            await rescan()
            await checkUpdates(forceRefresh: false)
        }
        monitorTask?.cancel()
        monitorTask = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled, let self else { return }
                self.memory = MacMemoryTelemetry.sample()
                tick += 1
                // Every ~12s refresh live engine loaded-model state via fast loopback HTTP
                // (zero disk scan, zero /Volumes access) so on-demand or external loads stay synced.
                if tick % 4 == 0 && !self.isScanning && self.busyEngineIDs.isEmpty {
                    await self.refreshLiveEngines()
                }
            }
        }
    }

    /// Fast loopback-only refresh of running engines, loaded models, and per-model memory bytes
    /// (no disk scan, no `--version` CLI spawns, never touches external drives).
    func refreshLiveEngines() async {
        guard !isScanning && !isRefreshingLiveEngines else { return }
        isRefreshingLiveEngines = true
        defer { isRefreshingLiveEngines = false }
        let managed = await controller.managedEngineIDs()
        let refreshed = await scanner.refreshLiveEngines(existing: engines, managedEngineIDs: managed)
        engines = refreshed
        models = LocalEngineScanner.mergeModels(diskModels: models, liveEngines: refreshed)
        memory = MacMemoryTelemetry.sample()
    }

    /// Progressive two-stage scan:
    /// 1) Probes all 13 local engines + live HTTP APIs (~0.4s) and publishes engines + live API models immediately.
    /// 2) Indexes Internal SSD `~/AI-Models/` (and optionally external volumes only when explicitly requested).
    func rescan(includeExternalVolumes: Bool = false) async {
        guard !isScanning else { return }
        isScanning = true
        if includeExternalVolumes { isScanningExternalVolume = true }
        defer {
            isScanning = false
            isScanningExternalVolume = false
        }

        let managed = await controller.managedEngineIDs()
        let scannedEngines = await scanner.scanEngines(managedEngineIDs: managed)
        engines = scannedEngines
        memory = MacMemoryTelemetry.sample()
        if models.isEmpty {
            let liveOnly = Self.quickLiveAPIModels(from: scannedEngines)
            if !liveOnly.isEmpty { models = liveOnly }
        }

        let scannedModels = await scanner.scanModels(
            liveEngines: scannedEngines,
            includeExternalVolumes: includeExternalVolumes
        )
        models = scannedModels
        memory = MacMemoryTelemetry.sample()
        lastScanDate = Date()
        if includeExternalVolumes {
            didScanExternalVolume = true
            notice = "Indexed \(scannedModels.count) models across Internal SSD and External Drives"
        }
    }

    func scanExternalM2HDD() async {
        await rescan(includeExternalVolumes: true)
    }

    private static func quickLiveAPIModels(from engines: [EngineStatus]) -> [LocalModelEntry] {
        var out: [LocalModelEntry] = []
        var seen = Set<String>()
        for engine in engines where engine.isLive {
            for modelID in engine.loadedModelIDs + engine.availableModelIDs {
                guard seen.insert("\(engine.id.rawValue)::\(modelID)").inserted else { continue }
                let loaded = engine.loadedModelIDs.contains(modelID)
                let format: LocalModelFormat = engine.id == .ollama ? .ollama : (engine.id == .llamaCpp ? .gguf : .mlx)
                out.append(LocalModelEntry(
                    id: modelID,
                    name: modelID,
                    path: modelID,
                    sizeBytes: 0,
                    format: format,
                    storageLocation: .engineManaged,
                    quantization: LocalEngineScanner.detectQuantization(from: modelID),
                    compatibleEngines: [engine.id],
                    isLoaded: loaded,
                    activeEngineID: loaded ? engine.id : nil,
                    isDraftModel: !isChatCapableModelID(modelID) && modelID.lowercased().contains("dflash")
                ))
            }
        }
        return out
    }

    func checkUpdates(forceRefresh: Bool = true) async {
        guard !isCheckingUpdates else { return }
        isCheckingUpdates = true
        defer { isCheckingUpdates = false }
        let installed = engines.filter(\.isInstalled)
        guard !installed.isEmpty else { return }
        let checked = await updateChecker.checkAll(statuses: installed, forceRefresh: forceRefresh)
        for (id, status) in checked {
            updates[id] = status
        }
        if forceRefresh {
            let count = availableUpdateCount
            notice = count == 0
                ? "All \(installed.count) installed engines are up to date"
                : "\(count) engine \(count == 1 ? "update" : "updates") available"
        }
    }

    // MARK: - Engine Lifecycle

    @discardableResult
    func startEngine(
        _ descriptor: EngineDescriptor,
        model: LocalModelEntry? = nil,
        options: AccelerationOptions = .balanced
    ) async -> EngineStatus? {
        guard !UnifiedMemoryCoordinator.shared.rendering else {
            error = UnifiedMemoryCoordinator.busyMessage
            return nil
        }
        busyEngineIDs.insert(descriptor.id)
        error = nil
        defer { busyEngineIDs.remove(descriptor.id) }
        subscribeToLogs(for: descriptor.id)
        do {
            let status = try await controller.startEngine(descriptor, model: model, options: options)
            await rescan()
            await refreshLogs(for: descriptor.id)
            if status.isLive {
                notice = "\(descriptor.displayName) running on :\(status.effectivePort)"
            } else {
                notice = "Started \(descriptor.displayName)"
            }
            return status
        } catch {
            self.error = error.localizedDescription
            await refreshLogs(for: descriptor.id)
            return nil
        }
    }

    func stopEngine(_ engineID: EngineID) async {
        busyEngineIDs.insert(engineID)
        error = nil
        defer { busyEngineIDs.remove(engineID) }
        do {
            try await controller.stopEngine(engineID)
            await rescan()
            await refreshLogs(for: engineID)
            notice = "Stopped \(EngineDescriptor.descriptor(for: engineID).displayName)"
        } catch {
            self.error = error.localizedDescription
        }
    }

    @discardableResult
    func loadModel(
        _ model: LocalModelEntry,
        on engineID: EngineID,
        options: AccelerationOptions = .balanced
    ) async -> Bool {
        guard !UnifiedMemoryCoordinator.shared.rendering else {
            error = UnifiedMemoryCoordinator.busyMessage
            return false
        }
        let key = Self.modelActionKey(model.id, on: engineID)
        busyEngineIDs.insert(engineID)
        loadingModelKeys.insert(key)
        error = nil
        defer {
            busyEngineIDs.remove(engineID)
            loadingModelKeys.remove(key)
        }
        subscribeToLogs(for: engineID)
        do {
            try await controller.loadModel(model, on: engineID, options: options)
            memory = MacMemoryTelemetry.sample()
            await rescan()
            await refreshLogs(for: engineID)
            notice = "Loaded \(model.name) on \(EngineDescriptor.descriptor(for: engineID).displayName)"
            return true
        } catch {
            self.error = error.localizedDescription
            await refreshLogs(for: engineID)
            return false
        }
    }

    /// Loads a model by ID directly (e.g. from the Models popover) without evicting other co-resident
    /// models when `exclusiveGPUSlot` is false, enabling multiple small models to stay loaded together.
    @discardableResult
    func loadModelByID(
        _ modelID: String,
        on engineID: EngineID,
        exclusiveGPUSlot: Bool = false
    ) async -> Bool {
        let entry: LocalModelEntry = models.first(where: {
            ($0.id == modelID || $0.name == modelID) && $0.compatibleEngines.contains(engineID)
        }) ?? models.first(where: { $0.id == modelID || $0.name == modelID }) ?? LocalModelEntry(
            id: modelID,
            name: modelID,
            path: modelID,
            sizeBytes: 0,
            format: engineID == .ollama ? .ollama : (engineID == .llamaCpp ? .gguf : .mlx),
            storageLocation: .engineManaged,
            quantization: LocalEngineScanner.detectQuantization(from: modelID),
            compatibleEngines: [engineID],
            isLoaded: false,
            activeEngineID: nil
        )
        var opts = AccelerationOptions.balanced
        opts.exclusiveGPUSlot = exclusiveGPUSlot
        return await loadModel(entry, on: engineID, options: opts)
    }

    func unloadModel(_ modelID: String, on engineID: EngineID) async {
        let key = Self.modelActionKey(modelID, on: engineID)
        busyEngineIDs.insert(engineID)
        unloadingModelKeys.insert(key)
        error = nil
        defer {
            busyEngineIDs.remove(engineID)
            unloadingModelKeys.remove(key)
        }
        do {
            try await controller.unloadModel(modelID, on: engineID)
            memory = MacMemoryTelemetry.sample()
            await rescan()
            await refreshLogs(for: engineID)
            notice = "Ejected \(modelID)"
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Ejects every loaded or mid-load model across all live local engines to immediately reclaim unified memory.
    func unloadAllModels() async {
        var seen = Set<String>()
        var pairs: [(engineID: EngineID, modelID: String)] = []
        for engine in liveEngines {
            for modelID in engine.loadedModelIDs + engine.loadingModelIDs {
                let key = Self.modelActionKey(modelID, on: engine.id)
                if seen.insert(key).inserted {
                    pairs.append((engine.id, modelID))
                }
            }
        }
        guard !pairs.isEmpty else { return }
        error = nil
        for pair in pairs {
            let key = Self.modelActionKey(pair.modelID, on: pair.engineID)
            busyEngineIDs.insert(pair.engineID)
            unloadingModelKeys.insert(key)
        }
        defer {
            for pair in pairs {
                let key = Self.modelActionKey(pair.modelID, on: pair.engineID)
                busyEngineIDs.remove(pair.engineID)
                unloadingModelKeys.remove(key)
            }
        }
        var ejectedCount = 0
        for pair in pairs {
            do {
                try await controller.unloadModel(pair.modelID, on: pair.engineID)
                ejectedCount += 1
            } catch {
                self.error = error.localizedDescription
            }
        }
        memory = MacMemoryTelemetry.sample()
        await rescan()
        if ejectedCount > 0 {
            notice = "Ejected \(ejectedCount) loaded \(ejectedCount == 1 ? "model" : "models")"
        }
    }

    /// Returns true if `model` is an unloaded local file/folder inside `~/AI-Models/` that can safely be moved to Trash.
    func canTrashModel(_ model: LocalModelEntry) -> Bool {
        guard !model.isLoaded, model.storageLocation == .internalSSD else { return false }
        return trashTargetURLs(for: model).isEmpty == false
    }

    /// Resolves the exact file(s) or model folder inside `~/AI-Models/` to move to Trash (including sibling split GGUF shards).
    func trashTargetURLs(for model: LocalModelEntry) -> [URL] {
        let fm = FileManager.default
        let base = LocalEngineScanner.defaultAIModelsDirectory().resolvingSymlinksInPath().standardizedFileURL
        let rawURL = URL(fileURLWithPath: model.path).resolvingSymlinksInPath().standardizedFileURL
        guard fm.fileExists(atPath: rawURL.path) else { return [] }

        let allowedSubroots = ["mlx", "gguf", "stq", "hf", "models"].map {
            base.appending(path: $0).resolvingSymlinksInPath().standardizedFileURL
        }
        let hubRoot = base.appending(path: "hf-cache/hub").resolvingSymlinksInPath().standardizedFileURL

        if rawURL.path.hasPrefix(hubRoot.path + "/") {
            let rem = String(rawURL.path.dropFirst(hubRoot.path.count + 1))
            guard let top = rem.split(separator: "/").first.map(String.init), top.hasPrefix("models--") else { return [] }
            return [hubRoot.appending(path: top)]
        }

        for root in allowedSubroots {
            let prefix = root.path + "/"
            guard rawURL.path.hasPrefix(prefix) else { continue }
            let rem = String(rawURL.path.dropFirst(prefix.count))
            let parts = rem.split(separator: "/").map(String.init)
            guard let top = parts.first, !top.isEmpty, !top.hasPrefix(".") else { return [] }
            let topURL = root.appending(path: top)
            // If nested inside a dedicated model folder (e.g. ~/AI-Models/mlx/Qwen-32B/...), trash that folder.
            if parts.count > 1 {
                return [topURL]
            }
            // If a direct split-shard GGUF file (e.g. foo-00001-of-00002.gguf), trash all sibling shards too.
            let name = topURL.lastPathComponent
            if name.lowercased().hasSuffix(".gguf"),
               let regex = try? NSRegularExpression(pattern: #"^(.*)-\d{5}-of-(\d{5})\.gguf$"#, options: [.caseInsensitive]),
               let match = regex.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)),
               match.numberOfRanges >= 3,
               let stemRange = Range(match.range(at: 1), in: name),
               let totalRange = Range(match.range(at: 2), in: name) {
                let stem = String(name[stemRange])
                let total = String(name[totalRange])
                let siblings = ((try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []).filter { item in
                    let n = item.lastPathComponent
                    return n.hasPrefix(stem + "-") && n.lowercased().hasSuffix("-of-\(total).gguf")
                }
                if !siblings.isEmpty { return siblings.sorted { $0.path < $1.path } }
            }
            return [topURL]
        }
        return []
    }

    func trashModel(_ model: LocalModelEntry) async {
        guard canTrashModel(model) else { return }
        let targets = trashTargetURLs(for: model)
        guard !targets.isEmpty else { return }
        error = nil
        do {
            for target in targets {
                var trashed: NSURL?
                try FileManager.default.trashItem(at: target, resultingItemURL: &trashed)
            }
            notice = "Moved \(model.name) to Trash"
            await rescan()
        } catch {
            self.error = "Could not move \(model.name) to Trash: \(error.localizedDescription)"
        }
    }

    // MARK: - Updates & CLI Bridging

    func updateEngine(_ engineID: EngineID) {
        runUpdate(for: EngineDescriptor.descriptor(for: engineID))
    }

    func runUpdate(for descriptor: EngineDescriptor) {
        actionTask?.cancel()
        let releaseURL = updates[descriptor.id]?.releaseURL ?? descriptor.repoURL ?? descriptor.websiteURL
        actionLog = EngineActionLog(
            kind: .update,
            descriptor: descriptor,
            command: descriptor.updateCommand,
            releaseURL: releaseURL,
            lines: [],
            isRunning: true,
            finishedSuccessfully: nil
        )
        busyEngineIDs.insert(descriptor.id)
        actionTask = Task { [weak self] in
            guard let self else { return }
            let stream = await self.controller.runUpdate(for: descriptor)
            var succeeded = true
            for await line in stream {
                if Task.isCancelled { break }
                self.actionLog?.lines.append(line)
                if line.contains("exited with status")
                    || line.contains("launch error")
                    || line.hasPrefix("Update failed:") {
                    succeeded = false
                }
            }
            self.actionLog?.isRunning = false
            self.actionLog?.finishedSuccessfully = succeeded
            self.busyEngineIDs.remove(descriptor.id)
            await self.updateChecker.clearCache()
            await self.rescan()
            await self.checkUpdates(forceRefresh: true)
            if succeeded, let updated = self.engines.first(where: { $0.id == descriptor.id })?.installedVersion {
                self.notice = "\(descriptor.displayName) updated to v\(updated)"
            }
        }
    }

    func runInstall(for descriptor: EngineDescriptor) {
        if Self.isBrowserDownloadInstall(descriptor) {
            let url = Self.browserDownloadURL(for: descriptor)
            NSWorkspace.shared.open(url)
            notice = "Opened \(descriptor.displayName) download page"
            return
        }
        actionTask?.cancel()
        let cmd = descriptor.installCommand ?? "open \(descriptor.websiteURL.absoluteString)"
        let releaseURL = descriptor.repoURL ?? descriptor.websiteURL
        actionLog = EngineActionLog(
            kind: .install,
            descriptor: descriptor,
            command: cmd,
            releaseURL: releaseURL,
            lines: [],
            isRunning: true,
            finishedSuccessfully: nil
        )
        busyEngineIDs.insert(descriptor.id)
        actionTask = Task { [weak self] in
            guard let self else { return }
            let stream = await self.controller.runInstall(for: descriptor)
            var succeeded = true
            for await line in stream {
                if Task.isCancelled { break }
                self.actionLog?.lines.append(line)
                if line.contains("exited with status") || line.contains("launch error") {
                    succeeded = false
                }
            }
            self.actionLog?.isRunning = false
            self.actionLog?.finishedSuccessfully = succeeded
            self.busyEngineIDs.remove(descriptor.id)
            await self.rescan()
            await self.checkUpdates(forceRefresh: false)
        }
    }

    func cancelActiveAction() {
        actionTask?.cancel()
        actionTask = nil
        if let id = actionLog?.descriptor.id {
            busyEngineIDs.remove(id)
        }
        actionLog?.isRunning = false
    }

    func launchExternalCLI(
        _ cli: ExternalCodingCLI,
        workspace: URL,
        engine: EngineStatus,
        modelID: String
    ) async {
        error = nil
        do {
            _ = try await controller.launchExternalCLI(
                cli,
                workspace: workspace,
                engine: engine,
                modelID: modelID,
                openInTerminal: true
            )
            notice = "Launched \(cli.displayName) on \(engine.descriptor.displayName) (:\(engine.effectivePort))"
        } catch {
            self.error = error.localizedDescription
        }
    }

    // MARK: - Logs

    func subscribeToLogs(for engineID: EngineID) {
        guard logStreams[engineID] == nil else { return }
        logStreams[engineID] = Task { [weak self] in
            guard let self else { return }
            let stream = await self.controller.logStream(for: engineID)
            for await entry in stream {
                if Task.isCancelled { break }
                var list = self.engineLogs[engineID] ?? []
                if !list.contains(where: { $0.id == entry.id }) {
                    list.append(entry)
                    if list.count > 400 { list.removeFirst(list.count - 400) }
                    self.engineLogs[engineID] = list
                }
            }
        }
    }

    func refreshLogs(for engineID: EngineID) async {
        engineLogs[engineID] = await controller.logs(for: engineID)
    }

    func clearLogs(for engineID: EngineID) async {
        await controller.clearLogs(for: engineID)
        engineLogs[engineID] = []
    }

    func stopAllManaged() async {
        await controller.stopAllManagedEngines()
    }
}

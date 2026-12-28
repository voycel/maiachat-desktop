import AVFoundation
import Foundation
import ImageIO
import Observation

/// Admissions happen on the same actor as Code Studio sends, model loads and roster warmups.
/// Active inference is never evicted. Resident but idle models are already charged in telemetry.
@MainActor public final class UnifiedMemoryCoordinator {
    public static let shared = UnifiedMemoryCoordinator()
    public static let busyMessage = "Media Studio is rendering. Wait for it to finish or cancel the job in Queue."
    public private(set) var rendering = false
    private var apiChats = 0
    public init() {}

    func beginAPIChat() throws {
        guard !rendering else { throw LocalAPIError(503, "media_busy", Self.busyMessage) }
        apiChats += 1
    }

    func endAPIChat() { apiChats -= 1 }

    nonisolated public static func budget(_ sample: MacMemorySnapshot) -> UInt64 {
        let headroom = max(2 * 1_073_741_824, sample.totalMemoryBytes / 10)
        let available = min(sample.availableMemoryBytes, sample.totalMemoryBytes - sample.usedMemoryBytes)
        let free = available > headroom ? available - headroom : 0
        let limit = sample.gpuRecommendedMaxBytes
        return limit == 0 ? free : min(free, limit - min(limit, sample.gpuAllocatedBytes))
    }

    public func reserve(bytes: UInt64, available: UInt64, activeLLM: Bool) -> String? {
        if apiChats > 0 { return "Waiting for Local API chat to finish" }
        if activeLLM { return "Waiting for Code Studio or a local model load to finish" }
        if rendering { return "Waiting for the current render" }
        if bytes > available { return "Waiting for memory · needs " + MacMemoryTelemetry.formatBytesGB(bytes) }
        rendering = true
        return nil
    }

    public func release() { rendering = false }
}

public struct MediaSettings: Codable, Equatable, Sendable {
    public enum Size: String, CaseIterable, Codable, Sendable {
        case draft = "Square · 512 × 512", square = "Square · 1024 × 1024"
        case landscape = "Landscape · 1152 × 768", portrait = "Portrait · 768 × 1152"
        case wide = "Wide · 1280 × 720"
        public var dimensions: (Int, Int) {
            switch self {
            case .draft: (512, 512)
            case .square: (1024, 1024)
            case .landscape: (1152, 768)
            case .portrait: (768, 1152)
            case .wide: (1280, 720)
            }
        }
    }
    public enum Sampler: String, CaseIterable, Codable, Sendable { case automatic, linear, euler, heun }
    public var video: VideoSettings?
    public var prompt = ""
    public var negative = ""
    public var size: Size = .draft
    public var steps = 4
    public var guidance = 3.5
    public var seed: UInt32?
    public var reference: URL?
    public var sampler: Sampler = .automatic
    public var engine: MediaEngine?
    public init() {}
}

public struct MediaRequest: Codable, Sendable {
    public let model: MediaModelDescriptor
    public let settings: MediaSettings
    public let engine: MediaEngine
    public let executable: URL
    let ffmpeg: URL?

    public init(model: MediaModelDescriptor, settings: MediaSettings, commands: [String: URL]) throws {
        guard (model.modality == .video) == (settings.video != nil), model.status == .ready,
              let engine = settings.engine ?? model.compatibleEngines.first,
              model.compatibleEngines.contains(engine),
              !settings.prompt.contains("\0"), !settings.negative.contains("\0"),
              !settings.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              (1...100).contains(settings.steps), (0...30).contains(settings.guidance) else {
            throw MediaFailure("Choose a ready model and enter a prompt.")
        }
        if engine == .remote {
            guard model.remoteID != nil, model.url.scheme == "maia-remote", settings.reference == nil,
                  settings.video?.valid != false else { throw MediaFailure("Remote generation supports text prompts only.") }
            var remote = settings
            remote.engine = .remote
            remote.seed = nil
            remote.negative = ""
            self.model = model
            self.settings = remote
            self.engine = engine
            // A non-file URL cannot launch a local process.
            executable = model.url
            ffmpeg = nil
            return
        }
        let tool: URL?
        if let video = settings.video {
            guard video.valid, VideoPreset.supported(by: engine).contains(video.preset), model.videoWeights != nil, model.family != .h3 || video.fps == 24 else {
                throw MediaFailure("Check the duration, frame rate and model components.")
            }
            switch engine {
            case .comfy: tool = commands["comfy-managed"]
            case .mlxVideo: tool = commands["mlx_video.wan_2.generate"]
            case .sd: tool = commands["sd-cli"]
            default: tool = nil
            }
            ffmpeg = commands["ffmpeg"]
            if engine != .comfy && ffmpeg == nil { throw MediaFailure("Install ffmpeg to encode MP4 video.") }
        } else {
            tool = engine == .mflux ? commands[model.commandName ?? ""] : commands["sd-cli"] ?? commands["sd"]
            ffmpeg = nil
        }
        guard let tool, tool.lastPathComponent != "sd-server" else { throw MediaFailure("Command unavailable. Rescan Media Engines.") }
        var saved = settings
        if model.wanFP16 && settings.reference == nil && settings.video?.preset == .draft {
            saved.video?.preset = .fast
            saved.steps = max(32, saved.steps)
            saved.guidance = 5
        }
        saved.engine = engine
        saved.seed = settings.seed ?? UInt32.random(in: 0...UInt32.max)
        if let fixed = model.fixedGuidance { saved.guidance = fixed; saved.negative = "" }
        guard settings.sampler == .automatic || (engine == .mflux ? settings.sampler == .linear : [.euler, .heun].contains(settings.sampler)) else {
            throw MediaFailure("Choose a sampler supported by this engine.")
        }
        self.settings = saved
        self.model = model
        self.engine = engine
        self.executable = tool
    }

    public func command(output: URL) -> EngineLaunchCommand {
        if let video = settings.video, let weights = model.videoWeights {
            return videoCommand(output: output, video: video, weights: weights)
        }
        let (width, height) = settings.size.dimensions
        var args = ["--width", String(width), "--height", String(height), "--steps", String(settings.steps),
                    "--seed", String(settings.seed ?? 0)]
        if engine == .mflux {
            args += ["--model", model.url.path, "--base-model", model.mfluxBase ?? "",
                     "--prompt=" + settings.prompt, "--output", output.path, "--no-exif"]
            if !model.omitsMFLUXGuidanceFlag {
                args += ["--guidance", String(settings.guidance)]
            }
            if settings.sampler == .linear { args += ["--scheduler", "linear"] }
            if model.supportsReferenceImage, let reference = settings.reference {
                args += ["--image-path", reference.path, "--image-strength", "0.5"]
            }
            if !settings.negative.isEmpty { args.append("--negative-prompt=" + settings.negative) }
        } else {
            args += ["-m", model.url.path, "-p", settings.prompt, "-o", output.path, "--cfg-scale", String(settings.guidance),
                     "--disable-image-metadata"]
            if settings.sampler != .automatic { args += ["--sampling-method", settings.sampler.rawValue] }
            if let reference = settings.reference { args += ["--init-img", reference.path, "--strength", "0.5"] }
            if !settings.negative.isEmpty { args += ["--negative-prompt", settings.negative] }
        }
        return EngineLaunchCommand(executable: executable.path, arguments: args, environment: [
            "HF_HUB_OFFLINE": "1", "TRANSFORMERS_OFFLINE": "1", "HF_HUB_DISABLE_TELEMETRY": "1",
            "PYTHONDONTWRITEBYTECODE": "1", "PYTHONUNBUFFERED": "1",
            "HF_HOME": LocalEngineScanner.defaultAIModelsDirectory().appending(path: "hf-cache").path
        ], port: 0)
    }
}

extension MediaModelDescriptor {
    public var fixedGuidance: Double? {
        switch mfluxBase {
        case "z-image-turbo", "schnell", "flux3-image-klein", "iris-3b", "boogu-image-turbo", "lens-turbo": 0
        case "qwen-image-2.1-turbo", "ernie-image-turbo", "flux2-klein-4b", "flux2-klein-9b", "flux2-klein-9b-kv",
             "ideogram-4-fp8", "fibo-lite": 1
        default: nil
        }
    }

    public var omitsMFLUXGuidanceFlag: Bool {
        switch mfluxBase {
        case "z-image-turbo", "ernie-image-turbo", "schnell", "flux3-image-klein", "flux2-klein-4b",
             "flux2-klein-9b", "flux2-klein-9b-kv", "ideogram-4-fp8", "iris-3b", "boogu-image-turbo", "lens-turbo":
            true
        default:
            false
        }
    }

    public var supportsReferenceImage: Bool {
        guard remoteID == nil else { return false }
        guard compatibleEngines.contains(.mflux), let base = mfluxBase else { return true }
        if base.hasPrefix("flux3") || base.hasPrefix("ideogram") || base.hasPrefix("moss-image")
            || base.hasPrefix("fibo2") || base.hasPrefix("anima") || base.hasPrefix("iris")
            || base.hasPrefix("ming") || base.hasPrefix("boogu") || base.hasPrefix("lens") {
            return false
        }
        return true
    }

    public var recommendedSteps: Int {
        switch mfluxBase {
        case "schnell", "flux2-klein-4b", "flux2-klein-9b", "flux2-klein-9b-kv", "iris-3b", "boogu-image-turbo", "lens-turbo":
            4
        case "qwen-image-2.1-turbo", "krea-2", "ernie-image-turbo", "fibo-lite":
            8
        case "z-image-turbo":
            9
        case "anima-turbo":
            10
        case "ming-image-design":
            12
        case "flux3-image-klein":
            16
        case "ideogram-4-fp8", "qwen-image":
            20
        case "dev", "krea-dev", "krea-2-raw":
            25
        case "qwen-image-2.1", "anima-aesthetic", "anima-base", "moss-image-sft", "moss-image-base",
             "fibo", "fibo2", "z-image", "ernie-image", "flux3-image-klein-base",
             "flux2-klein-base-4b", "flux2-klein-base-9b", "iris-3b-base":
            30
        default:
            20
        }
    }

    public var recommendedGuidance: Double {
        if let fixed = fixedGuidance { return fixed }
        return switch mfluxBase {
        case "krea-2", "anima-turbo": 1.0
        case "moss-image-sft", "moss-image-base", "iris-3b-base": 3.0
        case "fibo", "fibo2": 5.0
        default: 3.5
        }
    }
}

public struct MediaAsset: Identifiable, Codable, Sendable {
    public let id: UUID
    public let date: Date
    public let modelName: String
    public let modelID: String
    public let settings: MediaSettings
    public let duration: Double
}

public struct MediaLibrary: Sendable {
    public let root: URL
    public init(root: URL) { self.root = root }

    public func image(_ id: UUID) -> URL { root.appending(path: id.uuidString + ".png") }
    public func movie(_ id: UUID) -> URL { root.appending(path: id.uuidString + ".mp4") }
    public func file(_ asset: MediaAsset) -> URL { asset.settings.video == nil ? image(asset.id) : movie(asset.id) }
    private func metadata(_ id: UUID) -> URL { root.appending(path: id.uuidString + ".json") }
    public func read(pruneOrphans: Bool = true) -> [MediaAsset] {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { file -> MediaAsset? in
            guard file.pathExtension == "json", let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent),
                  let data = try? Data(contentsOf: file), let asset = try? JSONDecoder().decode(MediaAsset.self, from: data),
                  asset.id == id else { return nil }
            guard fm.isReadableFile(atPath: self.file(asset).path) else {
                if pruneOrphans {
                    try? fm.removeItem(at: file)
                    if asset.settings.video != nil, fm.fileExists(atPath: self.image(id).path) {
                        try? fm.removeItem(at: self.image(id))
                    }
                }
                return nil
            }
            return asset
        }.sorted { $0.date > $1.date }
    }

    func save(_ asset: MediaAsset) async throws {
        if let video = asset.settings.video {
            let url = movie(asset.id)
            let source = AVURLAsset(url: url)
            let (width, height) = video.preset.dimensions()
            guard let track = try await source.loadTracks(withMediaType: .video).first,
                  try await track.load(.naturalSize) == CGSize(width: width, height: height),
                  abs(try await track.load(.nominalFrameRate) - Float(video.fps)) < 0.05,
                  abs(try await source.load(.duration).seconds - Double(video.seconds)) < 0.5 / Double(video.fps) else {
                throw MediaFailure("The video has an unexpected size, frame rate or duration.")
            }
            let generator = AVAssetImageGenerator(asset: source)
            generator.maximumSize = CGSize(width: 480, height: 480)
            let (frame, _) = try await generator.image(at: .zero)
            try Task.checkCancellation()
            guard let writer = CGImageDestinationCreateWithURL(image(asset.id) as CFURL, "public.png" as CFString, 1, nil) else {
                throw MediaFailure("Could not create the video poster.")
            }
            CGImageDestinationAddImage(writer, frame, nil)
            guard CGImageDestinationFinalize(writer) else { throw MediaFailure("Could not save the video poster.") }
            try JSONEncoder().encode(asset).write(to: metadata(asset.id), options: .atomic)
            return
        }
        let (w, h) = asset.settings.size.dimensions
        guard let source = CGImageSourceCreateWithURL(image(asset.id) as CFURL, nil),
              let bitmap = CGImageSourceCreateImageAtIndex(source, 0, nil),
              bitmap.width == w, bitmap.height == h, CGImageSourceGetStatus(source) == .statusComplete else {
            throw MediaFailure("The engine did not produce a complete image at the requested size.")
        }
        try JSONEncoder().encode(asset).write(to: metadata(asset.id), options: .atomic)
    }

    func delete(_ id: UUID) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: movie(id).path) { try fm.removeItem(at: movie(id)) }
        if fm.fileExists(atPath: image(id).path) { try fm.removeItem(at: image(id)) }
        if fm.fileExists(atPath: metadata(id).path) { try fm.removeItem(at: metadata(id)) }
    }
}

public struct MediaJob: Identifiable, Codable, Sendable {
    public enum State: String, Codable, Sendable { case queued, running, completed, cancelled, failed }
    init(owner: UUID?, request: MediaRequest) {
        self.owner = owner
        self.request = request
    }
    public var id = UUID()
    public var created = Date()
    public let owner: UUID?
    public internal(set) var request: MediaRequest
    public var state: State = .queued
    public var progress: Double = 0
    // Cold disk reads can take longer than all diffusion steps combined. Estimate
    // from observed step progress only, starting at the first completed sample.
    private var firstSample: Date?
    private var firstFraction: Double?
    mutating func advance(to value: Double, at date: Date = Date()) {
        guard state == .running, value.isFinite, value > progress else { return }
        progress = min(0.99, value)
        if firstSample == nil, progress > 0.08 {
            firstSample = date
            firstFraction = progress
        }
    }

    public func estimatedSecondsLeft(at date: Date) -> Int? {
        guard state == .running, let firstSample, let firstFraction, progress > firstFraction, progress < 0.9 else { return nil }
        let seconds = date.timeIntervalSince(firstSample) * (1 - progress) / (progress - firstFraction)
        return max(1, Int(min(86400, seconds).rounded(.up)))
    }

    public var message = ""
    public var started: Date?
    public var finished: Date?
    public func elapsed(at now: Date) -> Double { started.map { (finished ?? now).timeIntervalSince($0) } ?? 0 }
}

@Observable @MainActor public final class MediaJobQueue {
    typealias Render = @Sendable (MediaRequest, URL, @escaping @Sendable (Double) -> Void) async throws -> Void
    public private(set) var jobs = [MediaJob]()
    public private(set) var assets = [MediaAsset]()
    public let library: MediaLibrary
    private let coordinator: UnifiedMemoryCoordinator
    private let activeLLM: @MainActor () -> Bool
    private let available: @MainActor () -> UInt64
    private let render: Render
    public var remoteClient: RemoteGPUClient? {
        willSet {
            if remoteClient !== newValue, let oldID = remoteClient?.configuration.credentialID {
                for job in jobs where job.request.engine == .remote && job.request.model.url.host == oldID {
                    cancel(job.id)
                }
            }
        }
    }
    public var colabClient: RemoteGPUClient? {
        willSet {
            if colabClient !== newValue, let oldID = colabClient?.configuration.credentialID {
                for job in jobs where job.request.engine == .remote && job.request.model.url.host == oldID {
                    cancel(job.id)
                }
            }
        }
    }
    /// Optional hook fired on Colab media activity so the idle-credit watchdog resets during renders.
    @ObservationIgnored public var onColabActivity: (@MainActor (String) -> Void)?
    private var journal: URL { library.root.appending(path: ".jobs.json") }
    public private(set) var persistenceError: String?
    private var recoveryPending = false
    private var stopping = false
    @ObservationIgnored private var worker: Task<Void, Never>?

    public convenience init(library: MediaLibrary, activeLLM: @escaping @MainActor () -> Bool) {
        self.init(library: library, coordinator: .shared, activeLLM: activeLLM,
                  available: { UnifiedMemoryCoordinator.budget(MacMemoryTelemetry.sample()) },
                  render: LocalEngineController.renderMedia)
    }

    init(library: MediaLibrary, coordinator: UnifiedMemoryCoordinator, activeLLM: @escaping @MainActor () -> Bool,
         available: @escaping @MainActor () -> UInt64, render: @escaping Render) {
        self.library = library
        self.coordinator = coordinator
        self.activeLLM = activeLLM
        self.available = available
        self.render = render
        assets = library.read()
        if FileManager.default.fileExists(atPath: journal.path) {
            do {
                jobs = try JSONDecoder().decode([MediaJob].self, from: Data(contentsOf: journal))
                for i in jobs.indices where jobs[i].state == .running {
                    if assets.contains(where: { $0.id == jobs[i].id }) {
                        jobs[i].state = .completed
                        jobs[i].progress = 1
                    } else {
                        jobs[i].state = .failed
                        jobs[i].message = "Interrupted while rendering. Retry when ready."
                    }
                    jobs[i].finished = jobs[i].finished ?? Date()
                }
                recoveryPending = jobs.contains { $0.state == .queued }
                persist()
            } catch {
                persistenceError = "Cannot read the saved queue. The original job file has been preserved."
            }
        }
    }

    // Never execute a path from a saved job. Resolve queued requests against a fresh local scan.
    public func resume(models: [MediaModelDescriptor], commands: [String: URL]) {
        guard recoveryPending else { return }
        for i in jobs.indices where jobs[i].state == .queued {
            let old = jobs[i].request
            if old.engine == .remote {
                jobs[i].state = .failed
                jobs[i].message = "Reconnect the GPU server and retry. Remote prompts are never resent automatically."
                jobs[i].finished = Date()
            } else if let model = models.first(where: { $0.id == old.model.id }),
               let current = try? MediaRequest(model: model, settings: old.settings, commands: commands) {
                jobs[i].request = current
            } else {
                jobs[i].state = .failed
                jobs[i].message = "Reconnect the model folder, rescan and retry."
                jobs[i].finished = Date()
            }
        }
        recoveryPending = false
        persist()
        startNext()
    }

    @discardableResult private func persist() -> Bool {
        guard persistenceError == nil else { return false }
        do {
            try FileManager.default.createDirectory(at: library.root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(jobs).write(to: journal, options: .atomic)
            return true
        } catch {
            persistenceError = "Cannot save the queue. Check free space and Library permissions, then reopen MaiaChat."
            return false
        }
    }

    public func reload() {
        let fm = FileManager.default
        assets = library.read(pruneOrphans: true)
        // If the Library folder (or its .jobs.json journal) was deleted externally in Finder,
        // clear finished queue history too while preserving any actively running/queued job.
        if !jobs.isEmpty && (!fm.fileExists(atPath: library.root.path) || !fm.fileExists(atPath: journal.path)) {
            jobs.removeAll { ![.queued, .running].contains($0.state) }
        }
    }

    public func delete(_ id: UUID) throws {
        try deleteMany([id])
    }

    /// Batch-deletes multiple Library assets (and their metadata / unreferenced private API copies) from disk.
    public func deleteMany(_ ids: Set<UUID>) throws {
        guard !ids.isEmpty else { return }
        let matched = assets.filter { ids.contains($0.id) }
        guard !matched.isEmpty else { return }
        let refs = matched.compactMap(\.settings.reference)
        for asset in matched {
            try library.delete(asset.id)
        }
        assets.removeAll { ids.contains($0.id) }
        jobs.removeAll { ids.contains($0.id) }
        persist()
        // Only the private, re-encoded API copy belongs to the Library. A picked
        // image remains the user's file, and reused settings can share a copy.
        let privateRefDir = library.root.appending(path: ".references").standardizedFileURL.path
        for ref in Set(refs) {
            if ref.deletingLastPathComponent().standardizedFileURL.path == privateRefDir,
               ref.pathExtension == "png", UUID(uuidString: ref.deletingPathExtension().lastPathComponent) != nil,
               !jobs.contains(where: { $0.request.settings.reference == ref }),
               !assets.contains(where: { $0.settings.reference == ref }) {
                try? FileManager.default.removeItem(at: ref)
            }
        }
    }

    @discardableResult public func enqueue(_ request: MediaRequest, owner: UUID? = nil) -> UUID {
        let job = MediaJob(owner: owner, request: request)
        jobs.append(job)
        guard persist() else {
            jobs[jobs.count - 1].state = .failed
            jobs[jobs.count - 1].message = persistenceError ?? "Queue unavailable"
            return job.id
        }
        startNext()
        return job.id
    }

    /// API jobs use the same admission, cancellation, validation and Library as Studio.
    public func renderForAPI(_ request: MediaRequest) async throws -> Data {
        let id = enqueue(request)
        let url = library.image(id)
        defer { cancel(id) }
        while let job = jobs.first(where: { $0.id == id }) {
            try Task.checkCancellation()
            switch job.state {
            case .queued, .running: try await Task.sleep(for: .milliseconds(100))
            case .cancelled, .failed: throw LocalAPIError.unavailable
            case .completed: return try await Task.detached { try Data(contentsOf: url) }.value
            }
        }
        throw LocalAPIError.unavailable
    }

    /// Code Studio agent-tool jobs use the exact same queue, memory admission, validation,
    /// cancellation, and Library persistence as Media Studio, returning the saved asset + file URL
    /// for both images (.png) and videos (.mp4).
    public func renderForTool(_ request: MediaRequest) async throws -> (asset: MediaAsset, fileURL: URL) {
        let id = enqueue(request)
        let isVideo = request.settings.video != nil
        let url = isVideo ? library.movie(id) : library.image(id)
        defer { cancel(id) }
        while let job = jobs.first(where: { $0.id == id }) {
            try Task.checkCancellation()
            switch job.state {
            case .queued, .running:
                try await Task.sleep(for: .milliseconds(100))
            case .cancelled:
                throw MediaFailure("Media generation was cancelled.")
            case .failed:
                let detail = job.message.trimmingCharacters(in: .whitespacesAndNewlines)
                throw MediaFailure(detail.isEmpty ? "Media generation failed." : detail)
            case .completed:
                let asset = assets.first(where: { $0.id == id })
                    ?? MediaAsset(
                        id: id,
                        date: job.finished ?? Date(),
                        modelName: job.request.model.name,
                        modelID: job.request.model.id,
                        settings: job.request.settings,
                        duration: job.elapsed(at: job.finished ?? Date())
                    )
                guard FileManager.default.isReadableFile(atPath: url.path) else {
                    throw MediaFailure("Rendered media file could not be read from the Media Studio Library.")
                }
                return (asset, url)
            }
        }
        throw MediaFailure("Media generation job was removed from the queue before finishing.")
    }

    public func cancel(_ id: UUID) {
        guard let i = jobs.firstIndex(where: { $0.id == id }), [.queued, .running].contains(jobs[i].state) else { return }
        let current = jobs.first(where: { [.queued, .running].contains($0.state) })?.id == id
        jobs[i].state = .cancelled
        jobs[i].finished = Date()
        jobs[i].message = ""
        persist()
        if current { worker?.cancel() }
    }

    /// Removes a single job from the queue without deleting any completed asset saved in the Library.
    /// If the job is currently queued or running, it is cancelled cleanly first.
    public func removeJob(_ id: UUID) {
        guard let i = jobs.firstIndex(where: { $0.id == id }) else { return }
        if [.queued, .running].contains(jobs[i].state) {
            cancel(id)
        }
        jobs.removeAll { $0.id == id }
        persist()
    }

    /// Clears all non-active jobs (completed, failed, cancelled) from the queue while keeping saved Library assets intact.
    public func clearFinishedJobs() {
        let before = jobs.count
        jobs.removeAll { ![.queued, .running].contains($0.state) }
        if jobs.count != before {
            persist()
        }
    }

    /// Cancels any active/queued renders and empties the queue list without deleting saved Library assets.
    public func clearAllJobs() {
        let activeIDs = jobs.filter { [.queued, .running].contains($0.state) }.map(\.id)
        for id in activeIDs {
            cancel(id)
        }
        guard !jobs.isEmpty else { return }
        jobs.removeAll()
        persist()
    }

    public func stop() {
        guard !stopping else { return }
        stopping = true
        worker?.cancel()
        if let i = jobs.firstIndex(where: { $0.state == .running }) { jobs[i].finished = Date() }
        persist()
    }

    /// Give cancellation handlers time to reap the engine and release the private
    /// workspace before AppKit exits. Keep quit bounded if an engine stops responding.
    public func finishStopping() async {
        for _ in 0..<100 where worker != nil { try? await Task.sleep(for: .milliseconds(50)) }
    }

    // Library deletion can move a different job while this render is suspended.
    private func update(_ id: UUID, _ body: (inout MediaJob) -> Void) {
        if let i = jobs.firstIndex(where: { $0.id == id }) { body(&jobs[i]) }
    }

    private func startNext() {
        guard !stopping, !recoveryPending, persistenceError == nil, worker == nil,
              let job = jobs.first(where: { $0.state == .queued }) else { return }
        worker = Task {
            let url = job.request.settings.video == nil ? library.image(job.id) : library.movie(job.id)
            var reserved = false
            defer {
                if reserved { coordinator.release() }
                worker = nil
                startNext()
            }
            do {
                try Task.checkCancellation()
                let estimate = job.request.settings.video?.memory(job.request.model) ?? job.request.model.estimatedBytes
                while job.request.engine != .remote, let reason = coordinator.reserve(bytes: estimate, available: available(), activeLLM: activeLLM()) {
                    update(job.id) { $0.message = reason }
                    try await Task.sleep(for: .seconds(1))
                }
                reserved = job.request.engine != .remote
                let start = Date()
                update(job.id) {
                    $0.started = start
                    $0.message = ""
                    $0.state = .running
                }
                guard persist() else { throw MediaFailure(persistenceError ?? "Cannot save job.") }
                try FileManager.default.createDirectory(at: library.root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                let progress: @Sendable (Double) -> Void = { fraction in
                    Task { @MainActor in self.update(job.id) { $0.advance(to: fraction) } }
                }
                if job.request.engine == .remote {
                    let targetHost = job.request.model.url.host
                    let isColab = colabClient?.configuration.credentialID == targetHost
                    let chosenClient: RemoteGPUClient? = [remoteClient, colabClient]
                        .compactMap { $0 }
                        .first { $0.configuration.credentialID == targetHost }
                    guard let chosenClient else {
                        throw MediaFailure(isColab ? "Reconnect Google Colab." : "Reconnect the GPU server.")
                    }
                    if isColab { onColabActivity?("Rendering \(job.request.model.name)") }
                    let trackedProgress: @Sendable (Double) -> Void = { fraction in
                        progress(fraction)
                        if isColab {
                            Task { @MainActor in self.onColabActivity?("Rendering on Colab GPU") }
                        }
                    }
                    try await chosenClient.render(job.request, to: url, progress: trackedProgress)
                    if isColab { onColabActivity?("Finished Colab render") }
                } else {
                    try await render(job.request, url, progress)
                }
                try Task.checkCancellation()
                let asset = MediaAsset(id: job.id, date: Date(), modelName: job.request.model.name, modelID: job.request.model.id,
                                       settings: job.request.settings, duration: Date().timeIntervalSince(start))
                try await library.save(asset)
                if Task.isCancelled {
                    try library.delete(job.id)
                    throw CancellationError()
                }
                assets.insert(asset, at: 0)
                update(job.id) {
                    $0.state = .completed
                    $0.progress = 1
                }
            } catch {
                try? FileManager.default.removeItem(at: url)
                if job.request.settings.video != nil { try? FileManager.default.removeItem(at: library.image(job.id)) }
                if !Task.isCancelled {
                    update(job.id) {
                        $0.state = .failed
                        $0.message = (error as? MediaFailure)?.errorDescription ?? "Could not validate or save the output. Check the engine and free disk space."
                    }
                }
            }
            update(job.id) { $0.finished = Date() }
            persist()
        }
    }
}

extension LocalEngineController {
    static func renderImage(_ request: MediaRequest, output: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        try await runMediaCommand(request.command(output: output), request: request, output: output, progress: progress)
    }

    /// Extracts a concise, path-redacted error headline from engine stderr/stdout so users see the
    /// real cause (e.g. `ValueError: text_encoder checkpoint mismatch`) without leaking local paths or prompts.
    static func extractSanitizedEngineError(from output: String) -> String? {
        let prefixes = ["ValueError:", "RuntimeError:", "FileNotFoundError:", "KeyError:", "OSError:", "AssertionError:", "InvalidBaseModel", "Error:"]
        let lines = output
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard let matched = lines.last(where: { line in
            prefixes.contains(where: { line.contains($0) })
        }) else { return nil }
        // Redact any absolute filesystem paths before returning.
        let redacted = matched.replacingOccurrences(
            of: #"(?:/[A-Za-z0-9._-]+){2,}"#,
            with: "<path>",
            options: .regularExpression
        )
        let clipped = redacted.count > 160 ? String(redacted.prefix(157)) + "…" : redacted
        return clipped.isEmpty ? nil : clipped
    }

    static func runMediaCommand(_ cmd: EngineLaunchCommand, request: MediaRequest, output: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let process = Process()
        process.executableURL = URL(filePath: cmd.executable)
        process.arguments = cmd.arguments
        process.currentDirectoryURL = output.deletingLastPathComponent()
        let base = ProcessInfo.processInfo.environment.filter { ["HOME", "TMPDIR", "LANG", "PATH", "USER"].contains($0.key) }
        process.environment = base.merging(cmd.environment) { _, new in new }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try Task.checkCancellation()
        guard FileManager.default.fileExists(atPath: request.model.url.path),
              request.settings.reference.map({ FileManager.default.isReadableFile(atPath: $0.path) }) ?? true else {
            throw MediaFailure("Reconnect the model folder or choose another reference image.")
        }
        do { try process.run() } catch { throw MediaFailure("Could not start the engine. Rescan Media Engines.") }
        try await withTaskCancellationHandler {
            // Drain stdout and stderr together, including tqdm's carriage-return-only updates.
            let (code, stage, reason, errorDetail) = await Task.detached(priority: .utility) {
                let stream = pipe.fileHandleForReading
                var tail = ""
                var recentDiagnostic = ""
                var stage = ""
                var reason: MLXStartupFailure.Reason?
                // Never copy arbitrary engine output into the journal or API. Only extract a
                // sanitized exception headline when the process exits non-zero.
                let stages = ["Loading T5 encoder", "Encoding text", "Encoding input image",
                              "Loading transformer model", "Denoising", "Decoding with VAE"]
                while true {
                    let data = stream.availableData
                    if data.isEmpty { break }
                    let chunk = String(decoding: data, as: UTF8.self)
                    tail += chunk
                    recentDiagnostic += chunk
                    if recentDiagnostic.count > 4096 {
                        recentDiagnostic = String(recentDiagnostic.suffix(2048))
                    }
                    if request.engine == .mlxVideo { reason = MLXStartupFailure.Reason.parse(tail) ?? reason }
                    if request.engine == .mlxVideo, let current = stages.last(where: { tail.contains($0) }) {
                        stage = current
                    }
                    for match in tail.matches(of: /(\d+)\s*\/\s*(\d+)/) {
                        if let step = Double(match.1), let total = Double(match.2), total > 0, step <= total {
                            // sd-cli also prints ratios for weight shards during model load.
                            if request.settings.video != nil && total != Double(request.settings.steps) { continue }
                            progress(step / total)
                        }
                    }
                    tail = String(tail.suffix(32))
                }
                process.waitUntilExit()
                let diag = process.terminationStatus == 0 ? nil : Self.extractSanitizedEngineError(from: recentDiagnostic)
                return (process.terminationStatus, stage, reason, diag)
            }.value
            try Task.checkCancellation()
            guard code == 0 else {
                if cmd.executable == request.ffmpeg?.path {
                    throw MediaFailure("FFmpeg could not encode the MP4. Check the video encoder and free disk space.")
                }
                if request.engine == .mlxVideo { throw MLXStartupFailure(code: code, stage: stage, reason: reason) }
                let context = [stage.isEmpty ? nil : stage, errorDetail].compactMap { $0 }.joined(separator: " · ")
                let suffix = context.isEmpty ? "" : " (\(context))"
                throw MediaFailure("\(request.engine.rawValue) exited with code \(code)\(suffix). Check the local weights and settings, then retry.")
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }
}

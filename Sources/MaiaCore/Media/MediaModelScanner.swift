import Foundation

public enum MediaEngine: String, CaseIterable, Codable, Sendable {
    case remote = "Remote GPU"
    public static var localEngines: [Self] { allCases.filter { $0 != .remote } }
    case mflux = "MFLUX", sd = "stable-diffusion.cpp", comfy = "ComfyUI", mlxVideo = "mlx-video", diffusers = "Diffusers"
}

public enum MediaFamily: String, Codable, Sendable, CaseIterable {
    case zImage = "Z-Image", qwen = "Qwen-Image", flux = "FLUX", sdxl = "SDXL", sd3 = "SD3"
    case stable = "Stable Diffusion", wan = "Wan", ltx = "LTX", hunyuan = "HunyuanVideo"
    case h3 = "MiniMax H3", unknown = "Unknown"

    public var video: Bool { [.wan, .ltx, .hunyuan, .h3].contains(self) }

    public static func identify(_ name: String) -> Self {
        let lower = name.lowercased()
        let key = lower.filter { $0.isLetter || $0.isNumber }
        if key.contains("qwenimage") { return .qwen }
        if key.contains("zimage") { return .zImage }
        if key.contains("hunyuanvideo") { return .hunyuan }
        if key.contains("minimaxh3") { return .h3 }
        if lower.range(of: #"\bwan(?:[.\d_-]|video|pipeline|transformer|\b)"#, options: .regularExpression) != nil { return .wan }
        if lower.range(of: #"\bltx(?:[.\d_-]|video|pipeline|v[.\d_-]|\b)"#, options: .regularExpression) != nil { return .ltx }
        if lower.range(of: #"\bflux(?:[.\d_-]|pipeline|transformer|\b)"#, options: .regularExpression) != nil { return .flux }
        if key.contains("sdxl") || key.contains("stablediffusionxl") { return .sdxl }
        if key.contains("stablediffusion3") || lower.range(of: #"\bsd3(?:[.\d_-]|\b)"#, options: .regularExpression) != nil { return .sd3 }
        if key.contains("stablediffusion") { return .stable }
        return .unknown
    }
}

public struct MediaModelDescriptor: Identifiable, Sendable, Hashable, Codable {
    public enum Modality: String, Codable, Sendable { case image, video }
    public enum Status: String, Codable, Sendable {
        case ready = "Ready", missing = "Missing components", unsupported = "Unsupported"
        case memory = "Insufficient memory"
    }
    public var id: String { remoteID == nil ? url.path : url.absoluteString }
    public let url: URL
    public let name: String
    public let modality: Modality
    public let family: MediaFamily
    public let format: String
    public let requiredComponents: [String]
    public let estimatedBytes: UInt64
    public let compatibleEngines: [MediaEngine]
    public let status: Status
    public let detail: String
    public let mfluxBase: String?
    public internal(set) var videoWeights: VideoWeights? = nil

    public internal(set) var externalColdLoad: Bool? = nil

    mutating func recordWeights(_ total: UInt64, files: [URL]) {
        externalColdLoad = files.contains { HardwareFit.coldLoad(url: $0, weightBytes: total) }
    }

    public internal(set) var remoteID: String? = nil

    public var commandName: String? { Self.command(for: mfluxBase) }

    static func command(for base: String?) -> String? {
        guard let base else { return nil }
        if base.hasPrefix("qwen-image-2.1") { return "mflux-generate-qwen-2.1" }
        if base == "qwen-image" { return "mflux-generate-qwen" }
        if base.hasPrefix("z-image") { return "mflux-generate-" + base }
        return "mflux-generate"
    }
}

public struct MediaModelScanner: Sendable {
    public let roots: [URL]
    public let commands: Set<String>
    public let available: UInt64

    public init(roots: [URL], commands: Set<String>, available: UInt64) {
        self.roots = roots
        self.commands = commands
        self.available = available
    }

    public static func standardRoots(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        let base = LocalEngineScanner.defaultAIModelsDirectory(homeDirectory: home)
        return [base.appending(path: "media/images"), base.appending(path: "media/video"),
                base.appending(path: "hf-cache/hub"), home.appending(path: ".cache/huggingface/hub")]
    }

    private var fm: FileManager { .default }
    public static let driveExtensions = ["gguf", "safetensors", "ckpt", "bin", "mlx"]
    private var extensions: [String] { Self.driveExtensions }
    private func files(_ url: URL) -> [URL] {
        (try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                                     options: .skipsHiddenFiles)) ?? []
    }

    private func json(_ url: URL) -> [String: Any] {
        guard let size = try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size < 8_000_000, let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    /// Inspect each revision independently. Prefer the current branch when complete,
    /// but never mix the encoder from one revision with the transformer from another.
    public func scan() -> [MediaModelDescriptor] {
        var seen = Set<String>()
        var models: [String: MediaModelDescriptor] = [:]
        func add(_ model: MediaModelDescriptor?) {
            if let model { models[model.id] = model }
        }
        func visit(_ dir: URL, hint: MediaModelDescriptor.Modality?, depth: Int) {
            guard depth < 12, !Task.isCancelled, seen.insert(dir.path).inserted else { return }
            let items = files(dir)
            let names = Set(items.map(\.lastPathComponent))
            if names.contains("snapshots") {
                let name = dir.lastPathComponent.components(separatedBy: "--").last ?? dir.lastPathComponent
                let ref = (try? String(contentsOf: dir.appending(path: "refs/main"), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
                let snapshots = files(dir.appending(path: "snapshots")).sorted {
                    ($0.lastPathComponent == ref ? "1" : "0", $0.path) > ($1.lastPathComponent == ref ? "1" : "0", $1.path)
                }
                var fallback: MediaModelDescriptor?
                for snapshot in snapshots {
                    let grouped = VideoWeights.inspect(snapshot, commands: commands, available: available)
                    if !grouped.isEmpty {
                        if grouped.contains(where: { $0.status == .ready }) { grouped.forEach { add($0) }; return }
                        if fallback == nil { fallback = grouped.first }
                        continue
                    }
                    if let model = inspect(snapshot, name: name, hint: hint) {
                        if model.status == .ready || model.status == .memory { add(model); return }
                        if fallback == nil { fallback = model }
                    }
                }
                add(fallback)
                return
            }
            if names.contains("diffusion_models") || names.contains("checkpoints") || names.contains("t5_encoder.safetensors")
                || items.contains(where: { MediaFamily.identify($0.lastPathComponent).video }) {
                let grouped = VideoWeights.inspect(dir, commands: commands, available: available)
                if !grouped.isEmpty {
                    grouped.forEach { add($0) }
                    // Flat / ComfyUI weights can coexist with model directories in the same root.
                    for child in items where !VideoWeights.componentFolders.contains(child.lastPathComponent) {
                        if let info = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                           info.isDirectory == true, info.isSymbolicLink != true {
                            visit(child, hint: hint, depth: depth + 1)
                        }
                    }
                    return
                }
            }
            if !names.isDisjoint(with: ["model_index.json", "transformer", "unet", "text_encoder", "vae"])
                || (names.contains("config.json") && items.contains { extensions.contains($0.pathExtension) }) {
                add(inspect(dir, name: dir.lastPathComponent, hint: hint))
                return
            }
            for file in items {
                if extensions.contains(file.pathExtension.lowercased()) {
                    add(inspect(file, name: file.deletingPathExtension().lastPathComponent, hint: hint))
                } else if let info = try? file.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                          info.isDirectory == true, info.isSymbolicLink != true,
                          !["blobs", "refs", "node_modules", "Library", "Applications", "System"].contains(file.lastPathComponent) {
                    visit(file, hint: hint, depth: depth + 1)
                }
            }
        }
        for root in roots {
            let hint: MediaModelDescriptor.Modality? = switch root.lastPathComponent {
            case "images": .image
            case "video": .video
            default: nil
            }
            visit(root.resolvingSymlinksInPath().standardizedFileURL, hint: hint, depth: 0)
        }
        return models.values.sorted {
            ($0.status != .ready ? 1 : 0, $0.estimatedBytes, $0.name, $0.id)
                < ($1.status != .ready ? 1 : 0, $1.estimatedBytes, $1.name, $1.id)
        }
    }

    /// A single selection must not silently register neighbouring checkpoints.
    /// Resolve component layouts in the same revision, including a picked HF shard.
    public func selected(_ entry: DriveModel) -> [MediaModelDescriptor] {
        let url = URL(filePath: entry.path).standardizedFileURL
        let info = try? url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey])
        let parent = url.deletingLastPathComponent()
        if info?.isDirectory == true {
            let root = url.resolvingSymlinksInPath()
            if parent.lastPathComponent == "snapshots",
               let model = inspect(root, name: parent.deletingLastPathComponent().lastPathComponent.components(separatedBy: "--").last ?? "", hint: nil),
               !model.family.video { return [model] }
            let found = Self(roots: [root], commands: commands, available: available).scan()
            if !found.isEmpty { return found }
            if MediaFamily.identify(root.lastPathComponent) != .unknown,
               let model = inspect(root, name: root.lastPathComponent, hint: entry.hint) { return [model] }
        } else if info?.isRegularFile == true {
            let root = VideoWeights.componentFolders.contains(parent.lastPathComponent) ? parent.deletingLastPathComponent() : parent
            let videos = VideoWeights.inspect(root, commands: commands, available: available)
            if let match = videos.first(where: { $0.url.standardizedFileURL.path == url.path }) { return [match] }
            let related = videos.filter { $0.videoWeights?.files.contains(url) == true }
            if !related.isEmpty { return related }
            let revision = parent.deletingLastPathComponent()
            if ["transformer", "unet", "text_encoder", "text_encoder_2", "vae"].contains(parent.lastPathComponent),
               (fm.fileExists(atPath: revision.appending(path: "model_index.json").path) ||
                revision.deletingLastPathComponent().lastPathComponent == "snapshots") {
                return selected(DriveModel(url: revision, hint: entry.hint))
            }
            if let model = inspect(url, name: url.deletingPathExtension().lastPathComponent, hint: entry.hint) { return [model] }
        }
        let unavailable = info == nil
        return [.init(url: url, name: url.lastPathComponent, modality: entry.hint, family: .unknown,
                      format: url.pathExtension.isEmpty ? "Folder" : url.pathExtension, requiredComponents: [],
                      estimatedBytes: 0, compatibleEngines: [], status: unavailable ? .missing : .unsupported,
                      detail: unavailable ? "Reconnect this drive and rescan." : "No supported model layout found here.", mfluxBase: nil)]
    }

    private func inspect(_ url: URL, name: String, hint: MediaModelDescriptor.Modality?) -> MediaModelDescriptor? {
        let single = extensions.contains(url.pathExtension.lowercased())
        let index = single ? [:] : json(url.appending(path: "model_index.json"))
        let config = single ? [:] : json(url.appending(path: "config.json"))
        let metadata = [index["_class_name"], config["_class_name"], config["model_type"], config["architectures"]]
            .compactMap { $0.map { String(describing: $0) } }.joined(separator: " ")
        var family = MediaFamily.identify(metadata)
        if family == .unknown { family = MediaFamily.identify(name) }
        guard family != .unknown || hint != nil || !index.isEmpty || metadata.contains("Pipeline") else { return nil }
        let video = family.video || (family == .unknown && (hint == .video || metadata.lowercased().contains("video")))
        let items = single ? [url] : files(url)
        var missing = [String](), components = [String](), weights = [URL]()
        func bytes(_ file: URL) -> UInt64 {
            guard let values = try? file.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true, let size = values.fileSize else { return 0 }
            return UInt64(size)
        }
        func check(_ part: String, in entries: [URL]) {
            components.append(part)
            let found = entries.filter { extensions.contains($0.pathExtension.lowercased()) && bytes($0) > 0 }
            var complete = !found.isEmpty
            for manifest in entries where manifest.lastPathComponent.hasSuffix(".index.json") {
                let map = json(manifest)["weight_map"] as? [String: String] ?? [:]
                let names = Set(found.map(\.lastPathComponent))
                if map.isEmpty || !Set(map.values).isSubset(of: names) { complete = false }
            }
            if !complete { missing.append(part) }
            weights += found
        }
        let pipeline = !single && (!index.isEmpty || items.contains { ["transformer","unet","vae","text_encoder"].contains($0.lastPathComponent) })
        if pipeline {
            let network = index["unet"] != nil || items.contains { $0.lastPathComponent == "unet" } ? "unet" : "transformer"
            var parts = [network, "vae", "text_encoder"]
            if [.flux, .sdxl, .sd3].contains(family) { parts.append("text_encoder_2") }
            for part in ["text_encoder_2", "text_encoder_3", "image_encoder"] where index[part] is [String] && !parts.contains(part) {
                parts.append(part)
            }
            for part in parts { check(part, in: files(url.appending(path: part))) }
            var tokens = index["processor"] != nil ? ["processor"] : ["tokenizer"]
            if parts.contains("text_encoder_2") { tokens.append("tokenizer_2") }
            for part in tokens {
                components.append(part)
                if !files(url.appending(path: part)).contains(where: {
                    ["tokenizer.json", "vocab.json", "spiece.model", "tokenizer.model"].contains($0.lastPathComponent) && bytes($0) > 0
                }) { missing.append(part) }
            }
        } else {
            check("weights", in: items)
            if [.qwen, .flux, .zImage].contains(family) || video {
                components += ["text encoder", "VAE"]
                missing += ["text encoder", "VAE"]
            }
        }
        let lower = name.lowercased()
        let turbo = lower.contains("turbo")
        let base: String? = switch family {
        case .zImage: turbo ? "z-image-turbo" : "z-image"
        case .qwen where lower.contains("edit"): nil
        case .qwen where lower.contains("2.1") || metadata.contains("QwenImage21"): turbo ? "qwen-image-2.1-turbo" : "qwen-image-2.1"
        case .qwen: "qwen-image"
        case .flux where lower.contains("schnell"): "schnell"
        case .flux where lower.contains("dev") && !lower.contains("flux2") && !lower.contains("flux3"): "dev"
        default: nil
        }
        let total = weights.reduce(UInt64(0)) { $0 + bytes($1) }
        let estimate = total + total / 3 + (video ? 6 : 3) * 1_073_741_824
        let format = Set(weights.map { $0.pathExtension.lowercased() }).sorted().joined(separator: ", ")
        let checkpoint = !pipeline && [.stable, .sdxl, .sd3].contains(family) && weights.count == 1 && format == "safetensors"
        let engines: [MediaEngine] = if video { [] }
            else if pipeline && base != nil && format == "safetensors" { [.mflux] }
            else if checkpoint { [.sd] }
            else { [] }
        let ready = engines.contains { engine in
            switch engine {
            case .mflux: commands.contains(MediaModelDescriptor.command(for: base) ?? "")
            case .sd: !commands.isDisjoint(with: video ? ["sd-server", "sd-cli", "sd"] : ["sd-cli", "sd"])
            case .comfy: commands.contains("comfy")
            case .diffusers, .mlxVideo, .remote: false
            }
        }
        let status: MediaModelDescriptor.Status
        let detail: String
        if family == .unknown || ["ckpt", "mlx", "bin"].contains(format) {
            status = .unsupported
            detail = "Use a recognised pipeline or a supported SafeTensors checkpoint."
        } else if !missing.isEmpty {
            status = .missing
            detail = "Add " + missing.joined(separator: ", ") + " to the same model revision."
        } else if engines.isEmpty {
            status = .unsupported
            detail = "No local runner supports this weight layout yet."
        } else if estimate > available {
            status = .memory
            detail = "Free memory before starting. This model needs about " + MacMemoryTelemetry.formatBytesGB(estimate) + "."
        } else if !ready {
            status = .missing
            detail = "Install " + (MediaModelDescriptor.command(for: base) ?? (video ? "ComfyUI or sd-server" : "sd-cli")) + " in Media Engines."
        } else {
            status = .ready
            detail = MacMemoryTelemetry.formatBytesGB(estimate) + " estimated"
        }
        var model = MediaModelDescriptor(url: checkpoint ? weights[0] : url, name: name, modality: video ? .video : .image,
                     family: family, format: format.isEmpty ? "Unknown" : format, requiredComponents: components,
                     estimatedBytes: estimate, compatibleEngines: engines, status: status, detail: detail, mfluxBase: base)
        model.recordWeights(total, files: weights)
        return model
    }
}

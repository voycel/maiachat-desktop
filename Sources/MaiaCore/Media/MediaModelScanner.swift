import Foundation

public enum MediaEngine: String, CaseIterable, Codable, Sendable {
    case remote = "Remote GPU"
    public static var localEngines: [Self] { allCases.filter { $0 != .remote } }
    case mflux = "MFLUX", sd = "stable-diffusion.cpp", comfy = "ComfyUI", mlxVideo = "mlx-video", diffusers = "Diffusers"
}

public enum MediaFamily: String, Codable, Sendable, CaseIterable {
    case zImage = "Z-Image", qwen = "Qwen-Image", flux = "FLUX", ernie = "ERNIE-Image"
    case krea2 = "Krea-2", ideogram = "Ideogram", moss = "MOSS-Image", fibo = "FIBO"
    case anima = "Anima", iris = "Iris", ming = "Ming", boogu = "Boogu", lens = "Lens"
    case sdxl = "SDXL", sd3 = "SD3"
    case stable = "Stable Diffusion", wan = "Wan", ltx = "LTX", hunyuan = "HunyuanVideo"
    case h3 = "MiniMax H3", unknown = "Unknown"

    public var video: Bool { [.wan, .ltx, .hunyuan, .h3].contains(self) }

    public static func identify(_ name: String) -> Self {
        let lower = name.lowercased()
        let key = lower.filter { $0.isLetter || $0.isNumber }
        if key.contains("qwenimage") { return .qwen }
        if key.contains("zimage") { return .zImage }
        if key.contains("ernieimage") { return .ernie }
        if key.contains("hunyuanvideo") { return .hunyuan }
        if key.contains("minimaxh3") { return .h3 }
        if lower.range(of: #"\bwan(?:[.\d_-]|video|pipeline|transformer|\b)"#, options: .regularExpression) != nil { return .wan }
        if lower.range(of: #"\bltx(?:[.\d_-]|video|pipeline|v[.\d_-]|\b)"#, options: .regularExpression) != nil { return .ltx }
        if lower.range(of: #"\bflux(?:[.\d_-]|pipeline|transformer|\b)"#, options: .regularExpression) != nil
            || key.contains("kreadev") || key.contains("devkrea") { return .flux }
        if key.contains("krea2") || lower.range(of: #"\bkrea[-_.]?2\b"#, options: .regularExpression) != nil { return .krea2 }
        if key.contains("ideogram") { return .ideogram }
        if key.contains("mossimage") { return .moss }
        if lower.range(of: #"\bfibo(?:2|[-_.]?lite|[-_.]?mflux|[-_.]?edit)\b"#, options: .regularExpression) != nil
            || key == "fibo" || lower.contains("briaai/fibo") { return .fibo }
        if key.contains("animaaesthetic") || key.contains("animaturbo") || key.contains("animabase")
            || lower.contains("circlestone-labs/anima") { return .anima }
        if key.contains("iris3b") || lower.contains("speridlabs/iris") { return .iris }
        if key.contains("mingimage") || key.contains("mingdesign") { return .ming }
        if key.contains("booguimage") || lower.contains("boogu/") { return .boogu }
        if key.contains("lensturbo") { return .lens }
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
        if base.hasPrefix("flux3") { return "mflux-generate-flux3" }
        if base.hasPrefix("flux2") { return "mflux-generate-flux2" }
        if base.hasPrefix("krea-2") { return "mflux-generate-krea2" }
        if base.hasPrefix("ideogram") { return "mflux-generate-ideogram4" }
        if base.hasPrefix("qwen-image-2.1") { return "mflux-generate-qwen-2.1" }
        if base == "qwen-image" { return "mflux-generate-qwen" }
        if base.hasPrefix("z-image") { return "mflux-generate-" + base }
        if base == "ernie-image-turbo" { return "mflux-generate-ernie-image-turbo" }
        if base == "ernie-image" { return "mflux-generate-ernie-image" }
        if base.hasPrefix("moss-image") { return "mflux-generate-moss-image" }
        if base.hasPrefix("fibo2") { return "mflux-generate-fibo2" }
        if base.hasPrefix("fibo") { return "mflux-generate-fibo" }
        if base.hasPrefix("anima") { return "mflux-generate-anima" }
        if base.hasPrefix("iris") { return "mflux-generate-iris" }
        if base.hasPrefix("ming") { return "mflux-generate-ming" }
        if base.hasPrefix("boogu") { return "mflux-generate-boogu" }
        if base.hasPrefix("lens") { return "mflux-generate-lens" }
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

    /// Pure `readlink` inspection: if `url` is a symlink targeting `/Volumes/<VolumeName>/...`,
    /// returns `"/Volumes/<VolumeName>"` without calling `stat`/`open` on the external drive
    /// (preventing unexpected macOS Removable Volume TCC prompts when external drives are disabled).
    public static func externalVolumeRoot(
        forSymlinkAt url: URL,
        fileManager: FileManager = .default
    ) -> String? {
        guard let rawDest = try? fileManager.destinationOfSymbolicLink(atPath: url.path) else {
            return nil
        }
        let targetPath: String
        if rawDest.hasPrefix("/") {
            targetPath = URL(fileURLWithPath: rawDest).standardizedFileURL.path
        } else {
            targetPath = URL(fileURLWithPath: rawDest, relativeTo: url.deletingLastPathComponent()).standardizedFileURL.path
        }
        guard targetPath.hasPrefix("/Volumes/") else { return nil }
        let remainder = targetPath.dropFirst("/Volumes/".count)
        guard let volumeName = remainder.split(separator: "/").first, !volumeName.isEmpty else {
            return nil
        }
        return "/Volumes/\(volumeName)"
    }

    /// Excludes any root directory whose symlink points onto an external `/Volumes/<Name>` drive
    /// unless that exact volume is explicitly opted-in via `enabledVolumes`.
    public static func filterUnenabledExternalSymlinkRoots(
        _ roots: [URL],
        enabledVolumes: [String],
        fileManager: FileManager = .default
    ) -> [URL] {
        let enabledSet = Set(enabledVolumes.map { URL(fileURLWithPath: $0).standardizedFileURL.path })
        return roots.filter { root in
            guard let volumeRoot = externalVolumeRoot(forSymlinkAt: root, fileManager: fileManager) else {
                return true
            }
            return enabledSet.contains(volumeRoot)
        }
    }

    /// Resolves the exact safe local model folder/file to move to Trash for a discovered `MediaModelDescriptor`.
    /// Strictly scoped to direct model entries inside MaiaChat's local media folders (`~/AI-Models/media/{images,video}`,
    /// legacy `~/AI-Models/{images,video}`) or top-level Hugging Face repo folders (`models--*` under `hf-cache/hub`
    /// or `~/.cache/huggingface/hub`). Never targets external drives, hidden runtime dirs (`.engines`, `.hf-cache`),
    /// or any root folder itself.
    public static func trashTargetURL(
        for model: MediaModelDescriptor,
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL? {
        guard model.remoteID == nil else { return nil }
        let path = model.url.resolvingSymlinksInPath().standardizedFileURL.path
        let base = LocalEngineScanner.defaultAIModelsDirectory(homeDirectory: home, environment: environment)
            .resolvingSymlinksInPath().standardizedFileURL

        let mediaRoots = [
            base.appending(path: "media/images"),
            base.appending(path: "media/video"),
            base.appending(path: "images"),
            base.appending(path: "video"),
        ].map { $0.resolvingSymlinksInPath().standardizedFileURL }

        for root in mediaRoots {
            let prefix = root.path + "/"
            guard path.hasPrefix(prefix) else { continue }
            let remainder = String(path.dropFirst(prefix.count))
            guard let topName = remainder.split(separator: "/").first.map(String.init),
                  !topName.isEmpty,
                  !topName.hasPrefix(".") else { return nil }
            return root.appending(path: topName)
        }

        let hubRoots = [
            base.appending(path: "hf-cache/hub"),
            home.appending(path: ".cache/huggingface/hub"),
        ].map { $0.resolvingSymlinksInPath().standardizedFileURL }

        for hub in hubRoots {
            let prefix = hub.path + "/"
            guard path.hasPrefix(prefix) else { continue }
            let remainder = String(path.dropFirst(prefix.count))
            guard let topName = remainder.split(separator: "/").first.map(String.init),
                  topName.hasPrefix("models--") else { return nil }
            return hub.appending(path: topName)
        }

        return nil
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
        func visit(_ dir: URL, hint: MediaModelDescriptor.Modality?, depth: Int, into bucket: inout [String: MediaModelDescriptor]) {
            guard depth < 12, !Task.isCancelled, seen.insert(dir.path).inserted else { return }
            func addLocal(_ model: MediaModelDescriptor?) {
                if let model { bucket[model.id] = model }
            }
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
                        if grouped.contains(where: { $0.status == .ready }) { grouped.forEach { addLocal($0) }; return }
                        if fallback == nil { fallback = grouped.first }
                        continue
                    }
                    if let model = inspect(snapshot, name: name, hint: hint) {
                        if model.status == .ready || model.status == .memory { addLocal(model); return }
                        if fallback == nil { fallback = model }
                    }
                }
                addLocal(fallback)
                return
            }
            if names.contains("diffusion_models") || names.contains("checkpoints") || names.contains("t5_encoder.safetensors")
                || items.contains(where: { MediaFamily.identify($0.lastPathComponent).video }) {
                let grouped = VideoWeights.inspect(dir, commands: commands, available: available)
                if !grouped.isEmpty {
                    grouped.forEach { addLocal($0) }
                    // Flat / ComfyUI weights can coexist with model directories in the same root.
                    for child in items where !VideoWeights.componentFolders.contains(child.lastPathComponent) {
                        if let info = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                           info.isDirectory == true, info.isSymbolicLink != true {
                            visit(child, hint: hint, depth: depth + 1, into: &bucket)
                        }
                    }
                    return
                }
            }
            if !names.isDisjoint(with: ["model_index.json", "transformer", "unet", "text_encoder", "vae"])
                || (names.contains("config.json") && items.contains { extensions.contains($0.pathExtension) }) {
                addLocal(inspect(dir, name: dir.lastPathComponent, hint: hint))
                return
            }
            for file in items {
                if extensions.contains(file.pathExtension.lowercased()) {
                    addLocal(inspect(file, name: file.deletingPathExtension().lastPathComponent, hint: hint))
                } else if let info = try? file.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                          info.isDirectory == true, info.isSymbolicLink != true,
                          !["blobs", "refs", "node_modules", "Library", "Applications", "System"].contains(file.lastPathComponent) {
                    if depth == 0 && file.lastPathComponent.lowercased() != "checkpoints" {
                        // Isolate each top-level child directory so a multi-file weight pack with no runnable
                        // pipeline (e.g., 25+ loose GGUF/SafeTensors quant variants) collapses cleanly into 1
                        // folder-level diagnostic entry instead of flooding the model selector.
                        var subModels: [String: MediaModelDescriptor] = [:]
                        visit(file, hint: hint, depth: depth + 1, into: &subModels)
                        let subList = Array(subModels.values)
                        if subList.count >= 2 && !subList.contains(where: { $0.status == .ready || $0.status == .memory }) {
                            addLocal(collapsedPackDescriptor(for: file, items: subList, hint: hint))
                        } else {
                            for (k, v) in subModels { bucket[k] = v }
                        }
                    } else {
                        visit(file, hint: hint, depth: depth + 1, into: &bucket)
                    }
                }
            }
        }
        for root in roots {
            let hint: MediaModelDescriptor.Modality? = switch root.lastPathComponent {
            case "images": .image
            case "video": .video
            default: nil
            }
            visit(root.resolvingSymlinksInPath().standardizedFileURL, hint: hint, depth: 0, into: &models)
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

    private func collapsedPackDescriptor(
        for folder: URL,
        items: [MediaModelDescriptor],
        hint: MediaModelDescriptor.Modality?
    ) -> MediaModelDescriptor {
        let family = MediaFamily.identify(folder.lastPathComponent) != .unknown
            ? MediaFamily.identify(folder.lastPathComponent)
            : (items.first(where: { $0.family != .unknown })?.family ?? .unknown)
        let modality = hint ?? (family.video ? .video : (items.first?.modality ?? .image))
        let formats = Set(items.flatMap { $0.format.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } })
            .filter { !$0.isEmpty && $0 != "Unknown" }
            .sorted()
            .joined(separator: ", ")
        let detail = "Multi-file weight pack (\(items.count) standalone files) without a runnable local pipeline (missing VAE, text encoder, or supported runner). Download a complete single-model package instead."
        return MediaModelDescriptor(
            url: folder,
            name: folder.lastPathComponent,
            modality: modality,
            family: family,
            format: formats.isEmpty ? "Multi-file pack" : formats,
            requiredComponents: [],
            estimatedBytes: items.map(\.estimatedBytes).max() ?? 0,
            compatibleEngines: [],
            status: .unsupported,
            detail: detail,
            mfluxBase: nil
        )
    }

    /// Detects non-official MFLUX fork exports of Qwen-Image 2.1 (e.g. `vanch007/mflux`) that strip
    /// `language_model.norm.weight` / `norm.weight` and fail official MFLUX's `_validate_weights` check.
    public static func isIncompleteQwen21TextEncoderWeightMap(_ weightMap: [String: String]) -> Bool {
        guard !weightMap.isEmpty else { return false }
        let looksLikeQwenLM = weightMap.keys.contains(where: { $0.hasPrefix("language_model.layers.") || $0.hasPrefix("layers.") })
        guard looksLikeQwenLM else { return false }
        return weightMap["language_model.norm.weight"] == nil && weightMap["norm.weight"] == nil
    }

    private func inspect(_ url: URL, name: String, hint: MediaModelDescriptor.Modality?) -> MediaModelDescriptor? {
        let single = extensions.contains(url.pathExtension.lowercased())
        let index = single ? [:] : json(url.appending(path: "model_index.json"))
        let config = single ? [:] : json(url.appending(path: "config.json"))
        let mfluxModel = single ? [:] : json(url.appending(path: "mflux_model.json"))
        let mfluxConfig = single ? [:] : json(url.appending(path: "mflux_model_config.json"))
        let manifest = single ? [:] : json(url.appending(path: "manifest.json"))
        let transformerConfig = single ? [:] : json(url.appending(path: "transformer/config.json"))
        let metadata = [
            index["_class_name"], config["_class_name"], config["model_type"], config["architectures"],
            mfluxModel["base_model"], mfluxModel["model_name"],
            mfluxConfig["base_model"], mfluxConfig["model_name"],
            manifest["base_model"], manifest["model_name"],
            transformerConfig["_class_name"], transformerConfig["model_type"]
        ].compactMap { $0.map { String(describing: $0) } }.joined(separator: " ")
        var family = MediaFamily.identify(metadata)
        if family == .unknown { family = MediaFamily.identify(name) }
        guard family != .unknown || hint != nil || !index.isEmpty || metadata.contains("Pipeline") else { return nil }
        let video = family.video || (family == .unknown && (hint == .video || metadata.lowercased().contains("video")))
        let items = single ? [url] : files(url)
        let lower = name.lowercased()
        let metaLower = metadata.lowercased()
        let isFlux3 = lower.contains("flux3") || lower.contains("flux-3") || lower.contains("flux.3")
            || metaLower.contains("flux3") || metaLower.contains("flux-3")
        let isFlux2 = !isFlux3 && (lower.contains("flux2") || lower.contains("flux-2") || lower.contains("flux.2")
            || metaLower.contains("flux2") || metaLower.contains("flux.2"))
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
            let hasUnetDir = index["unet"] != nil || items.contains { $0.lastPathComponent == "unet" }
            let hasTransformerDir = items.contains { $0.lastPathComponent == "transformer" }
            let hasRootSafetensors = items.contains { $0.pathExtension.lowercased() == "safetensors" && bytes($0) > 0 }
            // Krea-2 MFLUX checkpoints store sharded transformer weights at the model root alongside text_encoder/tokenizer/vae.
            let networkAtRoot = !hasUnetDir && !hasTransformerDir && hasRootSafetensors
            let network = hasUnetDir ? "unet" : "transformer"
            var parts = [network, "vae", "text_encoder"]
            if [.sdxl, .sd3].contains(family) || (family == .flux && !isFlux2 && !isFlux3) { parts.append("text_encoder_2") }
            if items.contains(where: { $0.lastPathComponent == "unconditional_transformer" }) {
                parts.append("unconditional_transformer")
            }
            for part in ["text_encoder_2", "text_encoder_3", "image_encoder"] where index[part] is [String] && !parts.contains(part) {
                parts.append(part)
            }
            for part in parts {
                if part == network && networkAtRoot {
                    check(part, in: items)
                } else {
                    check(part, in: files(url.appending(path: part)))
                }
            }
            let tokenizerFiles: Set<String> = ["tokenizer.json", "vocab.json", "spiece.model", "tokenizer.model"]
            func hasTokenizerFiles(in dir: URL) -> Bool {
                files(dir).contains { tokenizerFiles.contains($0.lastPathComponent) && bytes($0) > 0 }
            }
            let hasProcessorDir = items.contains { $0.lastPathComponent == "processor" }
            let hasTokenizerDir = items.contains { $0.lastPathComponent == "tokenizer" }
            // FLUX 3 Image Klein packages tokenizer.json directly inside text_encoder/ with no separate tokenizer/ directory.
            let embeddedTextEncoderTokenizer = !hasProcessorDir && !hasTokenizerDir
                && hasTokenizerFiles(in: url.appending(path: "text_encoder"))
            var tokens: [String]
            if index["processor"] != nil || hasProcessorDir {
                tokens = ["processor"]
            } else if embeddedTextEncoderTokenizer {
                tokens = ["text_encoder"]
            } else {
                tokens = ["tokenizer"]
            }
            if parts.contains("text_encoder_2") { tokens.append("tokenizer_2") }
            for part in tokens {
                if !components.contains(part) { components.append(part) }
                if !hasTokenizerFiles(in: url.appending(path: part)) { missing.append(part) }
            }
        } else {
            check("weights", in: items)
            if [.qwen, .flux, .zImage, .ernie, .krea2, .ideogram, .moss, .fibo, .anima, .iris, .ming, .boogu, .lens].contains(family) || video {
                components += ["text encoder", "VAE"]
                missing += ["text encoder", "VAE"]
            }
        }
        let turbo = lower.contains("turbo") || metaLower.contains("turbo")
        let nonText2ImgUtility = lower.range(
            of: #"(?:^|[-_./\s])(edit|controlnet|upscaler?|kontext|catvton|in-context|fill|depth|redux|rmbg|seedvr2?)(?:$|[-_./\s\d])"#,
            options: .regularExpression
        ) != nil
        let base: String? = if nonText2ImgUtility { nil } else {
            switch family {
            case .zImage: turbo ? "z-image-turbo" : "z-image"
            case .qwen where lower.contains("2.1") || lower.contains("2-1") || metadata.contains("QwenImage21") || metaLower.contains("qwen-image-2.1"):
                turbo ? "qwen-image-2.1-turbo" : "qwen-image-2.1"
            case .qwen: "qwen-image"
            case .flux where isFlux3:
                (lower.contains("base") || metaLower.contains("klein-base")) ? "flux3-image-klein-base" : "flux3-image-klein"
            case .flux where isFlux2:
                if lower.contains("-kv") || lower.contains("_kv") || metaLower.contains("9b-kv") {
                    "flux2-klein-9b-kv"
                } else if lower.contains("base") || metaLower.contains("klein-base") {
                    (lower.contains("9b") || metaLower.contains("9b")) ? "flux2-klein-base-9b" : "flux2-klein-base-4b"
                } else {
                    (lower.contains("9b") || metaLower.contains("9b")) ? "flux2-klein-9b" : "flux2-klein-4b"
                }
            case .flux where lower.contains("krea") || metaLower.contains("krea-dev"): "krea-dev"
            case .flux where lower.contains("schnell"): "schnell"
            case .flux where lower.contains("dev"): "dev"
            case .ernie: turbo ? "ernie-image-turbo" : "ernie-image"
            case .krea2: (lower.contains("raw") || metaLower.contains("krea-2-raw")) ? "krea-2-raw" : "krea-2"
            case .ideogram: "ideogram-4-fp8"
            case .moss: (lower.contains("base") || metaLower.contains("moss-image-base")) ? "moss-image-base" : "moss-image-sft"
            case .fibo:
                if lower.contains("fibo2") || lower.contains("fibo-2") || metaLower.contains("fibo2") { "fibo2" }
                else if lower.contains("lite") || metaLower.contains("fibo-lite") { "fibo-lite" }
                else { "fibo" }
            case .anima:
                if turbo { "anima-turbo" }
                else if lower.contains("base") || metaLower.contains("anima-base") { "anima-base" }
                else { "anima-aesthetic" }
            case .iris: (lower.contains("base") || metaLower.contains("iris-3b-base")) ? "iris-3b-base" : "iris-3b"
            case .ming: "ming-image-design"
            case .boogu: "boogu-image-turbo"
            case .lens: "lens-turbo"
            default: nil
            }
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
        let qwen21MissingNorm: Bool = {
            guard pipeline, family == .qwen, base?.hasPrefix("qwen-image-2.1") == true else { return false }
            let idx = json(url.appending(path: "text_encoder/model.safetensors.index.json"))
            guard let weightMap = idx["weight_map"] as? [String: String] else { return false }
            return Self.isIncompleteQwen21TextEncoderWeightMap(weightMap)
        }()
        let status: MediaModelDescriptor.Status
        let detail: String
        if qwen21MissingNorm {
            status = .unsupported
            detail = "Incompatible Qwen-Image 2.1 text encoder (missing norm.weight — exported by a non-official MFLUX fork). Download a verified MFLUX model instead."
        } else if family == .unknown || ["ckpt", "mlx", "bin"].contains(format) {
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

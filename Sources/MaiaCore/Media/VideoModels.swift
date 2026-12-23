import Foundation

extension MediaModelDescriptor {
    public var wanFP16: Bool {
        family == .wan && videoWeights?.mlx == false && format.lowercased() == "safetensors" &&
            url.lastPathComponent.lowercased().contains("fp16")
    }
}

public enum VideoPreset: String, CaseIterable, Codable, Sendable {
    case draft = "360p", fast = "480p", standard = "720p", hd = "1080p"

    public static func supported(by engine: MediaEngine?) -> [VideoPreset] {
        // The pinned MLX TI2V runner silently reduces anything beyond 1280 × 704.
        engine == .mlxVideo ? [.draft, .fast, .standard] : allCases
    }

    public var title: String {
        switch self {
        case .draft: "Draft"
        case .fast: "Fast"
        case .standard: "Standard"
        case .hd: "HD"
        }
    }

    public func dimensions(multiple: Int = 32) -> (Int, Int) {
        let (width, height) = switch self {
        case .draft: (640, 360)
        case .fast: (832, 480)
        case .standard: (1280, 720)
        case .hd: (1920, 1080)
        }
        // Break ties down to stay inside the resolution budget.
        let m = multiple == 16 ? 16 : 32
        func snap(_ n: Int) -> Int { (n + (m - 1) / 2) / m * m }
        return (snap(width), snap(height))
    }

    public var label: String {
        let (w, h) = dimensions()
        return "\(title) \(rawValue) · \(w) × \(h)"
    }

    public static func parse(_ value: String) -> Self? {
        allCases.first {
            let (w, h) = $0.dimensions()
            return [$0.rawValue, $0.title.lowercased(), "\($0.title.lowercased()) \($0.rawValue)", "\(w)x\(h)"].contains(value.lowercased())
        }
    }
}

public struct VideoSettings: Codable, Equatable, Sendable {
    public static let frameRates = [8, 12, 16, 24, 30]
    public var preset: VideoPreset = .draft
    public var seconds = 1
    public var fps = 16
    public var tiled = true
    public init() {}
    public var frames: Int { seconds * fps }
    public var valid: Bool { (1...5).contains(seconds) && Self.frameRates.contains(fps) }
    public var label: String { "\(preset.label) · \(fps) fps · \(seconds) s" }

    // Diffusion operates on temporal groups. Trim the decoded batch to the requested length.
    public func latentFrames(_ family: MediaFamily) -> Int {
        let (stride, offset) = switch family {
        case .ltx: (8, 1)
        case .h3: (17, 5)
        default: (4, 1)
        }
        return ((frames - offset + stride - 1) / stride) * stride + offset
    }

    public func memory(_ model: MediaModelDescriptor) -> UInt64 {
        let (w, h) = preset.dimensions()
        let pixels = UInt64(w * h * latentFrames(model.family))
        return model.estimatedBytes + pixels * (tiled ? 44 : 112)
    }
}

extension MediaSettings {
    public var outputLabel: String { video?.label ?? size.rawValue }
    public static func videoDefaults(_ family: MediaFamily) -> Self {
        var settings = Self()
        settings.video = VideoSettings()
        // Short Wan text-only drafts showed colour breakup at 16–20 steps.
        settings.steps = family == .ltx ? 8 : family == .h3 ? 4 : 32
        settings.guidance = family == .wan ? 5 : 1
        if family == .h3 { settings.video?.fps = 24 }
        return settings
    }
}

/// A complete variant, scoped to one directory or one HF snapshot. These paths are data
/// only. They never select an executable, Python module, or a user-supplied node graph.
public struct VideoWeights: Codable, Hashable, Sendable {
    let network: URL
    let encoder: URL
    let vae: URL?
    let adapter: URL?
    let mlx: Bool
    var files: [URL] { [network, encoder, vae, adapter].compactMap { $0 } }

    static let componentFolders = ["checkpoints", "diffusion_models", "text_encoders", "vae", "loras"]

    static func inspect(_ root: URL, commands: Set<String>, available: UInt64, tokenizer: @autoclosure () -> Bool = VideoWeights.hasTokenizer) -> [MediaModelDescriptor] {
        let fm = FileManager.default
        func entries(_ dir: URL) -> [URL] {
            (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        }
        let files = entries(root) + componentFolders.flatMap { entries(root.appending(path: $0)) }
        func find(_ name: String) -> URL {
            files.first { $0.lastPathComponent.lowercased() == name.lowercased() } ?? root.appending(path: name)
        }
        func size(_ file: URL) -> UInt64 {
            guard let info = try? file.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  info.isRegularFile == true, let bytes = info.fileSize else { return 0 }
            return UInt64(bytes)
        }
        var result: [MediaModelDescriptor] = []
        func add(_ name: String, _ family: MediaFamily, _ weights: VideoWeights, _ engines: [MediaEngine], supported: Bool = true) {
            var missing = weights.files.filter { size($0) == 0 }.map(\.lastPathComponent)
            if weights.mlx && !tokenizer() { missing.append("offline UMT5 tokenizer") }
            let total = weights.files.reduce(UInt64(0)) { $0 + size($1) }
            let estimate = total + total / 3 + 6 * 1_073_741_824
            let installed = engines.filter {
                switch $0 {
                case .comfy: commands.contains("comfy-managed")
                case .mlxVideo: commands.contains("mlx_video.wan_2.generate") && commands.contains("ffmpeg")
                case .sd: commands.contains("sd-cli") && commands.contains("ffmpeg")
                default: false
                }
            }
            let status: MediaModelDescriptor.Status
            let detail: String
            if !supported {
                status = .unsupported
                detail = "This precision or architecture has no verified Apple silicon workflow."
            } else if !missing.isEmpty {
                status = .missing
                detail = "Add " + missing.joined(separator: ", ") + " to this model folder."
            } else if estimate > available {
                status = .memory
                detail = "Needs about " + MacMemoryTelemetry.formatBytesGB(estimate) + " before decoding."
            } else if installed.isEmpty {
                status = .missing
                detail = "Install " + engines.map(\.rawValue).joined(separator: " or ") + (engines.contains(.comfy) ? " in Media Engines." : " and ffmpeg.")
            } else {
                status = .ready
                detail = MacMemoryTelemetry.formatBytesGB(estimate) + " estimated"
            }
            result.append(.init(url: weights.network, name: supported ? name : weights.network.deletingPathExtension().lastPathComponent, modality: .video, family: family,
                                format: weights.mlx ? "MLX" : weights.network.pathExtension,
                                requiredComponents: weights.files.map(\.lastPathComponent), estimatedBytes: estimate,
                                compatibleEngines: installed.isEmpty ? engines : installed, status: status,
                                detail: detail, mfluxBase: nil, videoWeights: weights))
            result[result.count - 1].recordWeights(total, files: weights.files)
        }
        let config = find("config.json")
        if files.contains(where: { $0.lastPathComponent == "t5_encoder.safetensors" }) || root.lastPathComponent.lowercased().contains("wan") {
            if size(config) > 0, size(config) < 1_000_000, let data = try? Data(contentsOf: config),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               json["model_type"] as? String == "ti2v", json["vae_z_dim"] as? Int == 48 {
                let bits = (json["quantization"] as? [String: Any])?["bits"] as? Int
                add("Wan 2.2 TI2V 5B · MLX" + (bits.map { " Q\($0)" } ?? ""), .wan,
                    .init(network: find("model.safetensors"), encoder: find("t5_encoder.safetensors"),
                          vae: find("vae.safetensors"), adapter: nil, mlx: true), [.mlxVideo])
                return result
            }
        }
        // A partial component download represents one model, never an encoder or LoRA model of its own.
        var candidates = files
        for (component, network) in [
            ("minimax_h3_video_vae_fp16.safetensors", "minimax_h3_fl2va_pruned_bf16.safetensors"),
            ("wan2.2_vae.safetensors", "wan2.2_ti2v_5B_fp16.safetensors")
        ] where size(find(component)) > 0 {
            let prefix = component.hasPrefix("wan") ? "wan22ti2v5b" : "minimaxh3fl2va"
            if !files.contains(where: { $0.pathExtension != "part" && $0.lastPathComponent.lowercased().filter { $0.isLetter || $0.isNumber }.hasPrefix(prefix) }) {
                candidates.append(find(network))
            }
        }
        for network in candidates {
            let file = network.lastPathComponent.lowercased()
            let key = file.filter { $0.isLetter || $0.isNumber }
            guard file.hasSuffix(".safetensors") || file.hasSuffix(".gguf") else { continue }
            if key.hasPrefix("wan22ti2v5b") {
                let gguf = file.hasSuffix(".gguf")
                // The pinned sd-cli produced decodable but severely discoloured FP16
                // frames on Metal with both tiled and full VAE decode. Keep it for GGUF.
                add("Wan 2.2 TI2V 5B · " + (gguf ? network.deletingPathExtension().lastPathComponent : "FP16"), .wan,
                    .init(network: network, encoder: find("umt5_xxl_fp16.safetensors"), vae: find("wan2.2_vae.safetensors"),
                          adapter: nil, mlx: false), gguf ? [.sd] : [.comfy], supported: gguf || file.contains("fp16"))
            } else if file.hasPrefix("ltxv-2b-") {
                add("LTX-Video 2B · 0.9.8 Distilled", .ltx, .init(network: network, encoder: find("t5xxl_fp16.safetensors"),
                    vae: nil, adapter: nil, mlx: false), [.comfy], supported: file == "ltxv-2b-0.9.8-distilled.safetensors")
            } else if file.hasPrefix("minimax_h3_fl2va_") {
                add("MiniMax H3 · Turbo 4-step", .h3, .init(network: network, encoder: find("qwen3vl_32b_minimax_h3_bf16.safetensors"),
                    vae: find("minimax_h3_video_vae_fp16.safetensors"), adapter: find("minimax_h3_fl2v_turbo_4step_v1.0_768p_comfyui_bf16.safetensors"),
                    mlx: false), [.comfy], supported: file == "minimax_h3_fl2va_pruned_bf16.safetensors")
            }
        }
        return result
    }

    static var cache: URL {
        LocalEngineScanner.defaultAIModelsDirectory().appending(path: "media/video/.hf-cache").resolvingSymlinksInPath()
    }
    static var hasTokenizer: Bool {
        let repo = cache.appending(path: "hub/models--google--umt5-xxl")
        guard let ref = try? String(contentsOf: repo.appending(path: "refs/main"), encoding: .utf8) else { return false }
        return FileManager.default.isReadableFile(atPath: repo.appending(path: "snapshots/\(ref.trimmingCharacters(in: .whitespacesAndNewlines))/tokenizer.json").path)
    }
}

import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Compact summary of one ready local or remote Media Studio model surfaced to Code Studio agents.
public struct MediaStudioModelChoice: Hashable, Codable, Sendable {
    public let id: String
    public let name: String
    public let modality: MediaModelDescriptor.Modality
    public let family: MediaFamily
    public let engineLabel: String
    public let isRemote: Bool
    public let isDefault: Bool
    public let estimatedMemoryLabel: String

    public init(
        id: String,
        name: String,
        modality: MediaModelDescriptor.Modality,
        family: MediaFamily,
        engineLabel: String,
        isRemote: Bool,
        isDefault: Bool,
        estimatedMemoryLabel: String
    ) {
        self.id = id
        self.name = name
        self.modality = modality
        self.family = family
        self.engineLabel = engineLabel
        self.isRemote = isRemote
        self.isDefault = isDefault
        self.estimatedMemoryLabel = estimatedMemoryLabel
    }
}

/// Snapshot of currently ready MaiaChat Media Studio image/video generation capabilities.
/// Injected into Code Studio system prompts so even text-only local models know they can generate
/// real images and videos directly into project workspace files via built-in tools.
public struct MediaStudioCapabilitySummary: Hashable, Codable, Sendable {
    public let imageModels: [MediaStudioModelChoice]
    public let videoModels: [MediaStudioModelChoice]
    public let defaultImageModel: String?
    public let defaultVideoModel: String?
    public let hasScanned: Bool
    public let localAPIBaseURL: String?

    public init(
        imageModels: [MediaStudioModelChoice] = [],
        videoModels: [MediaStudioModelChoice] = [],
        defaultImageModel: String? = nil,
        defaultVideoModel: String? = nil,
        hasScanned: Bool = false,
        localAPIBaseURL: String? = nil
    ) {
        self.imageModels = imageModels
        self.videoModels = videoModels
        self.defaultImageModel = defaultImageModel
        self.defaultVideoModel = defaultVideoModel
        self.hasScanned = hasScanned
        self.localAPIBaseURL = localAPIBaseURL
    }

    public var hasReadyImageModel: Bool { !imageModels.isEmpty }
    public var hasReadyVideoModel: Bool { !videoModels.isEmpty }
    public var hasAnyReadyModel: Bool { hasReadyImageModel || hasReadyVideoModel }

    /// Builds a capability snapshot from Media Studio's discovered local + remote descriptors.
    public static func from(
        models: [MediaModelDescriptor],
        selectedImageID: String?,
        selectedVideoID: String?,
        hasScanned: Bool,
        localAPIBaseURL: String? = nil
    ) -> MediaStudioCapabilitySummary {
        let readyImages = models.filter { $0.modality == .image && $0.status == .ready }
        let readyVideos = models.filter { $0.modality == .video && $0.status == .ready }

        let resolvedDefaultImageID = readyImages.first(where: { $0.id == selectedImageID })?.id ?? readyImages.first?.id
        let resolvedDefaultVideoID = readyVideos.first(where: { $0.id == selectedVideoID })?.id ?? readyVideos.first?.id

        let imageChoices = readyImages.map { model in
            MediaStudioModelChoice(
                id: model.id,
                name: model.name,
                modality: .image,
                family: model.family,
                engineLabel: model.compatibleEngines.first?.rawValue ?? (model.remoteID != nil ? MediaEngine.remote.rawValue : "Local"),
                isRemote: model.remoteID != nil,
                isDefault: model.id == resolvedDefaultImageID,
                estimatedMemoryLabel: model.remoteID != nil ? "Remote GPU" : MacMemoryTelemetry.formatBytesGB(model.estimatedBytes)
            )
        }
        let videoChoices = readyVideos.map { model in
            MediaStudioModelChoice(
                id: model.id,
                name: model.name,
                modality: .video,
                family: model.family,
                engineLabel: model.compatibleEngines.first?.rawValue ?? (model.remoteID != nil ? MediaEngine.remote.rawValue : "Local"),
                isRemote: model.remoteID != nil,
                isDefault: model.id == resolvedDefaultVideoID,
                estimatedMemoryLabel: model.remoteID != nil ? "Remote GPU" : MacMemoryTelemetry.formatBytesGB(model.estimatedBytes)
            )
        }

        return MediaStudioCapabilitySummary(
            imageModels: imageChoices,
            videoModels: videoChoices,
            defaultImageModel: imageChoices.first(where: \.isDefault)?.name,
            defaultVideoModel: videoChoices.first(where: \.isDefault)?.name,
            hasScanned: hasScanned,
            localAPIBaseURL: localAPIBaseURL
        )
    }

    /// Formats a detailed human- and LLM-readable inventory for `list_media_models`.
    public func formattedInventory(modalityFilter: String? = nil) -> String {
        let normalizedFilter = modalityFilter?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let showImages = normalizedFilter == nil || normalizedFilter == "" || normalizedFilter == "all" || normalizedFilter == "image" || normalizedFilter == "images"
        let showVideos = normalizedFilter == nil || normalizedFilter == "" || normalizedFilter == "all" || normalizedFilter == "video" || normalizedFilter == "videos"

        var lines: [String] = ["MaiaChat Media Studio — Ready Generation Models:"]
        if showImages {
            if imageModels.isEmpty {
                lines.append("Image models: none ready right now (download or select an image model in Media Studio, or connect a Remote GPU server).")
            } else {
                lines.append("Image models (\(imageModels.count) ready):")
                for model in imageModels {
                    let defTag = model.isDefault ? " [DEFAULT]" : ""
                    let whereTag = model.isRemote ? "Remote GPU" : "Local · \(model.engineLabel), ~\(model.estimatedMemoryLabel)"
                    lines.append("- \(model.name) (\(whereTag))\(defTag)")
                }
                lines.append("Image sizes: draft (512x512, fastest), square (1024x1024, default), landscape (1152x768, heroes/banners), portrait (768x1152), wide (1280x720, 16:9).")
            }
        }
        if showVideos {
            if videoModels.isEmpty {
                lines.append("Video models: none ready right now (download or select a video model in Media Studio, or connect a Remote GPU server).")
            } else {
                lines.append("Video models (\(videoModels.count) ready):")
                for model in videoModels {
                    let defTag = model.isDefault ? " [DEFAULT]" : ""
                    let whereTag = model.isRemote ? "Remote GPU" : "Local · \(model.engineLabel), ~\(model.estimatedMemoryLabel)"
                    lines.append("- \(model.name) (\(whereTag))\(defTag)")
                }
                lines.append("Video presets: 360p (draft), 480p (fast, default), 720p (standard), 1080p (hd); duration: 1-5 seconds.")
            }
        }
        if let base = localAPIBaseURL, !base.isEmpty {
            lines.append("Local API Server: \(base) (/images/generations, /videos)")
        }
        return lines.joined(separator: "\n")
    }

    /// Concise system-prompt protocol block informing any coding model (including text-only local LLMs)
    /// that MaiaChat includes built-in local/remote Media Studio image & video generation tools.
    public func systemPromptBlock(forCLITransport: Bool = false, isAskMode: Bool = false) -> String {
        if isAskMode {
            if hasAnyReadyModel {
                let imgNames = imageModels.prefix(4).map(\.name).joined(separator: ", ")
                let vidNames = videoModels.prefix(3).map(\.name).joined(separator: ", ")
                var parts: [String] = []
                if !imgNames.isEmpty { parts.append("images (\(imgNames))") }
                if !vidNames.isEmpty { parts.append("videos (\(vidNames))") }
                return "MAIA MEDIA STUDIO: MaiaChat includes built-in local/remote Media Studio generation ready for \(parts.joined(separator: " and ")). Ask mode is read-only; tell the user to switch to Agent mode if they want you to generate and save image/video assets directly into workspace files."
            }
            return "MAIA MEDIA STUDIO: MaiaChat includes a built-in Media Studio for local Apple Silicon and Remote GPU image/video generation. No ready media models are currently detected; the user can download or pick models in the Media Studio sidebar tab."
        }

        if forCLITransport {
            var lines: [String] = [
                "MAIA MEDIA STUDIO CAPABILITIES:",
                "This project runs inside MaiaChat Desktop, which has a built-in Media Studio for local Apple Silicon and Remote GPU image/video generation.",
            ]
            if !imageModels.isEmpty {
                lines.append("- Ready image models: \(imageModels.prefix(5).map { $0.isDefault ? "\($0.name) [default]" : $0.name }.joined(separator: ", ")).")
            }
            if !videoModels.isEmpty {
                lines.append("- Ready video models: \(videoModels.prefix(4).map { $0.isDefault ? "\($0.name) [default]" : $0.name }.joined(separator: ", ")).")
            }
            if let base = localAPIBaseURL, !base.isEmpty {
                lines.append("- MaiaChat Local API Server is active at \(base) (supports OpenAI-compatible POST /images/generations and POST /videos when authorized).")
            } else {
                lines.append("- Direct built-in `generate_image` / `generate_video` tools are available on all Local Engine, OpenRouter, and API routes inside Code Studio (external CLI transports can also call MaiaChat Local API Server if enabled in Settings).")
            }
            return lines.joined(separator: "\n")
        }

        var lines: [String] = [
            "MAIA MEDIA STUDIO (BUILT-IN LOCAL & REMOTE IMAGE / VIDEO GENERATION):",
            "Even if you are a text-only language model, MaiaChat gives you built-in Media Studio tools so you CAN generate real high-resolution images and videos directly into this project workspace:",
            "- `list_media_models`: inspect ready local Apple Silicon and Remote GPU image/video models.",
            "- `generate_image(prompt, path, size?, model?, reference_path?)`: render a real PNG or JPG directly to a workspace path (e.g. `public/images/hero.png`). Sizes: `draft` (512x512, fast), `square` (1024x1024, default), `landscape` (1152x768, ideal for website heroes/banners), `portrait` (768x1152), `wide` (1280x720, 16:9). Omit `model` to use the default ready model.",
            "- `generate_video(prompt, path, preset?, seconds?, fps?, model?, reference_path?)`: render a real MP4 clip directly to a workspace path (e.g. `public/videos/intro.mp4`). Presets: `360p`, `480p` (default), `720p`, `1080p`; duration: `1`–`5` seconds.",
        ]

        if !imageModels.isEmpty {
            let list = imageModels.prefix(6).map { $0.isDefault ? "\($0.name) [default]" : $0.name }.joined(separator: ", ")
            lines.append("- Ready image models now: \(list).")
        } else {
            lines.append("- Ready image models now: none detected yet (you may call `list_media_models` to refresh, or tell the user to download/pick a model in MaiaChat Media Studio).")
        }

        if !videoModels.isEmpty {
            let list = videoModels.prefix(4).map { $0.isDefault ? "\($0.name) [default]" : $0.name }.joined(separator: ", ")
            lines.append("- Ready video models now: \(list).")
        } else {
            lines.append("- Ready video models now: none detected yet.")
        }

        lines.append("BEST PRACTICE: When building websites, apps, games, or documents that need real photos, artwork, hero visuals, product shots, or video clips — and a ready model is available — call `generate_image` (or `generate_video`) to create real local assets inside the project folder and reference their relative paths in your HTML/CSS/code instead of using broken external URLs or crude placeholder boxes. Every generated asset is also saved to MaiaChat Media Studio Library.")
        return lines.joined(separator: "\n")
    }
}

/// Workspace-validated image generation request passed from `LocalAgentLoopRunner` to `MediaStudioToolHandler`.
public struct MediaStudioImageToolRequest: Hashable, Sendable {
    public let prompt: String
    public let outputURL: URL
    public let relativeOutputPath: String
    public let modelQuery: String?
    public let size: MediaSettings.Size
    public let negativePrompt: String?
    public let steps: Int?
    public let guidance: Double?
    public let seed: UInt32?
    public let referenceImageURL: URL?

    public init(
        prompt: String,
        outputURL: URL,
        relativeOutputPath: String,
        modelQuery: String? = nil,
        size: MediaSettings.Size = .square,
        negativePrompt: String? = nil,
        steps: Int? = nil,
        guidance: Double? = nil,
        seed: UInt32? = nil,
        referenceImageURL: URL? = nil
    ) {
        self.prompt = prompt
        self.outputURL = outputURL
        self.relativeOutputPath = relativeOutputPath
        self.modelQuery = modelQuery
        self.size = size
        self.negativePrompt = negativePrompt
        self.steps = steps
        self.guidance = guidance
        self.seed = seed
        self.referenceImageURL = referenceImageURL
    }
}

/// Workspace-validated video generation request passed from `LocalAgentLoopRunner` to `MediaStudioToolHandler`.
public struct MediaStudioVideoToolRequest: Hashable, Sendable {
    public let prompt: String
    public let outputURL: URL
    public let relativeOutputPath: String
    public let modelQuery: String?
    public let preset: VideoPreset
    public let seconds: Int
    public let fps: Int?
    public let steps: Int?
    public let guidance: Double?
    public let seed: UInt32?
    public let referenceImageURL: URL?

    public init(
        prompt: String,
        outputURL: URL,
        relativeOutputPath: String,
        modelQuery: String? = nil,
        preset: VideoPreset = .fast,
        seconds: Int = 2,
        fps: Int? = nil,
        steps: Int? = nil,
        guidance: Double? = nil,
        seed: UInt32? = nil,
        referenceImageURL: URL? = nil
    ) {
        self.prompt = prompt
        self.outputURL = outputURL
        self.relativeOutputPath = relativeOutputPath
        self.modelQuery = modelQuery
        self.preset = preset
        self.seconds = max(1, min(5, seconds))
        self.fps = fps
        self.steps = steps
        self.guidance = guidance
        self.seed = seed
        self.referenceImageURL = referenceImageURL
    }
}

/// Result returned by a `MediaStudioToolHandler` image or video generation invocation.
public struct MediaStudioToolResult: Equatable, Sendable {
    public let ok: Bool
    public let message: String
    public let savedRelativePath: String?
    public let assetID: UUID?
    public let modelName: String?
    public let dimensions: String?
    public let durationSeconds: Double?
    public let byteCount: Int?

    public init(
        ok: Bool,
        message: String,
        savedRelativePath: String? = nil,
        assetID: UUID? = nil,
        modelName: String? = nil,
        dimensions: String? = nil,
        durationSeconds: Double? = nil,
        byteCount: Int? = nil
    ) {
        self.ok = ok
        self.message = message
        self.savedRelativePath = savedRelativePath
        self.assetID = assetID
        self.modelName = modelName
        self.dimensions = dimensions
        self.durationSeconds = durationSeconds
        self.byteCount = byteCount
    }
}

/// Sendable runtime bridge injected by `MaiaChat` (connecting `MediaStudioStore` + `MediaJobQueue`)
/// into `LocalAgentLoopRunner` and `StudioSwarmRunner` without coupling `MaiaCore` to SwiftUI/AppKit.
public struct MediaStudioToolHandler: Sendable {
    public let listModels: @Sendable (_ modalityFilter: String?) async -> MediaStudioCapabilitySummary
    public let generateImage: @Sendable (_ request: MediaStudioImageToolRequest) async -> MediaStudioToolResult
    public let generateVideo: @Sendable (_ request: MediaStudioVideoToolRequest) async -> MediaStudioToolResult

    public init(
        listModels: @escaping @Sendable (_ modalityFilter: String?) async -> MediaStudioCapabilitySummary,
        generateImage: @escaping @Sendable (_ request: MediaStudioImageToolRequest) async -> MediaStudioToolResult,
        generateVideo: @escaping @Sendable (_ request: MediaStudioVideoToolRequest) async -> MediaStudioToolResult
    ) {
        self.listModels = listModels
        self.generateImage = generateImage
        self.generateVideo = generateVideo
    }
}

/// Tool definitions, parameter parsing, workspace confinement, model matching, and image/video file writing
/// powering Code Studio's native Media Studio tools (`list_media_models`, `generate_image`, `generate_video`).
public enum MediaStudioToolBridge {
    public static let listModelsToolName = "list_media_models"
    public static let generateImageToolName = "generate_image"
    public static let generateVideoToolName = "generate_video"

    public static let listModelsToolDefinition = LocalToolDefinition(
        name: listModelsToolName,
        description: "List ready local Apple Silicon and Remote GPU image and video generation models in MaiaChat Media Studio, including active defaults, image sizes, and video presets. Read-only.",
        parametersJSON: #"{"type":"object","properties":{"modality":{"type":"string","enum":["all","image","video"],"description":"Optional filter: all (default), image, or video"}}}"#
    )

    public static let generateImageToolDefinition = LocalToolDefinition(
        name: generateImageToolName,
        description: "Generate a real high-resolution image using MaiaChat Media Studio (local Apple Silicon or connected Remote GPU) and save it directly into a workspace file (PNG or JPG). Available to all models including text-only local LLMs.",
        parametersJSON: #"{"type":"object","properties":{"prompt":{"type":"string","description":"Detailed visual description of the image to generate (subject, composition, lighting, style, framing)"},"path":{"type":"string","description":"Workspace-relative output file path (e.g. public/images/hero.png or assets/cover.jpg). Parent folders are created automatically."},"size":{"type":"string","enum":["draft","square","landscape","portrait","wide"],"description":"Output resolution/aspect: draft (512x512, fastest), square (1024x1024, default), landscape (1152x768, ideal for website heroes/banners), portrait (768x1152), wide (1280x720, 16:9)."},"model":{"type":"string","description":"Optional ready image model name from list_media_models. Omit to use the active default ready image model."},"negative_prompt":{"type":"string","description":"Optional elements to avoid (ignored by distilled turbo models)."},"steps":{"type":"integer","description":"Optional inference step count (omit for optimal model default, e.g. 4 for Turbo models, 20 for standard models)."},"guidance":{"type":"number","description":"Optional CFG guidance scale (omit for model default)."},"seed":{"type":"integer","description":"Optional integer seed for reproducible output."},"reference_path":{"type":"string","description":"Optional workspace-relative input image path for image-to-image variation/editing."}},"required":["prompt","path"]}"#
    )

    public static let generateVideoToolDefinition = LocalToolDefinition(
        name: generateVideoToolName,
        description: "Generate a short video clip (MP4) using MaiaChat Media Studio (local Apple Silicon or connected Remote GPU) and save it directly into a workspace file (e.g. public/videos/intro.mp4).",
        parametersJSON: #"{"type":"object","properties":{"prompt":{"type":"string","description":"Detailed motion and scene description for the video clip"},"path":{"type":"string","description":"Workspace-relative output MP4 path (e.g. public/videos/hero.mp4). Parent folders are created automatically."},"preset":{"type":"string","enum":["360p","480p","720p","1080p"],"description":"Resolution preset: 360p (draft), 480p (fast, default), 720p (standard), 1080p (hd)."},"seconds":{"type":"integer","description":"Clip duration in seconds (1 to 5, default 2)."},"fps":{"type":"integer","enum":[8,12,16,24,30],"description":"Frame rate (default 16, or 24 for MiniMax H3)."},"model":{"type":"string","description":"Optional ready video model name from list_media_models. Omit to use the active default ready video model."},"steps":{"type":"integer","description":"Optional inference step count (omit for optimal model default)."},"seed":{"type":"integer","description":"Optional integer seed for reproducible output."},"reference_path":{"type":"string","description":"Optional workspace-relative reference image path for image-to-video generation."}},"required":["prompt","path"]}"#
    )

    /// Parses image size strings flexibly so smaller local models that emit `"16:9"`, `"1024x1024"`,
    /// or `"landscape"` all map cleanly to `MediaSettings.Size`.
    public static func parseImageSize(_ raw: String?) -> MediaSettings.Size {
        guard let raw else { return .square }
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalized.isEmpty { return .square }

        if let exact = MediaSettings.Size.allCases.first(where: { $0.rawValue.lowercased() == normalized }) {
            return exact
        }
        let compact = normalized
            .replacingOccurrences(of: "×", with: "x")
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "_", with: "")
            .replacingOccurrences(of: "-", with: "")

        switch compact {
        case "draft", "small", "fast", "512", "512x512", "thumb", "thumbnail", "icon":
            return .draft
        case "square", "1024", "1024x1024", "1:1", "default", "medium":
            return .square
        case "landscape", "horizontal", "hero", "banner", "1152x768", "3:2", "4:3", "1200x800":
            return .landscape
        case "portrait", "vertical", "tall", "poster", "card", "768x1152", "2:3", "3:4":
            return .portrait
        case "wide", "widescreen", "cinematic", "16:9", "1280x720", "720p", "hd", "1920x1080":
            return .wide
        default:
            if compact.contains("512") { return .draft }
            if compact.contains("1280") || compact.contains("16:9") || compact.contains("wide") { return .wide }
            if compact.contains("1152x768") || compact.contains("landscape") { return .landscape }
            if compact.contains("768x1152") || compact.contains("portrait") { return .portrait }
            return .square
        }
    }

    /// Parses video resolution presets flexibly (`360p`, `480p`, `720p`, `1080p`, `draft`, `fast`, `standard`, `hd`).
    public static func parseVideoPreset(_ raw: String?) -> VideoPreset {
        guard let raw else { return .fast }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .fast }
        if let parsed = VideoPreset.parse(trimmed) { return parsed }
        let lower = trimmed.lowercased()
        if lower.contains("360") || lower.contains("draft") { return .draft }
        if lower.contains("720") || lower.contains("standard") { return .standard }
        if lower.contains("1080") || lower.contains("hd") { return .hd }
        return .fast
    }

    /// Resolves a user/model-supplied query string to a ready `MediaModelDescriptor`.
    public static func resolveModel(
        query: String?,
        among candidates: [MediaModelDescriptor],
        preferredID: String?,
        modality: MediaModelDescriptor.Modality
    ) -> Result<MediaModelDescriptor, MediaFailure> {
        let ready = candidates.filter { $0.modality == modality && $0.status == .ready }
        let kindWord = modality == .image ? "image" : "video"
        guard !ready.isEmpty else {
            return .failure(MediaFailure(
                "No ready \(kindWord) generation model is available in MaiaChat Media Studio. Open the Media Studio tab in MaiaChat to download or pick a \(kindWord) model (or connect a Remote GPU server)."
            ))
        }

        let trimmed = query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let lower = trimmed.lowercased()

        if trimmed.isEmpty || lower == "default" || lower == "auto" {
            if let preferredID, let preferred = ready.first(where: { $0.id == preferredID }) {
                return .success(preferred)
            }
            return .success(ready[0])
        }

        if lower == "local" {
            if let preferredID, let preferredLocal = ready.first(where: { $0.id == preferredID && $0.remoteID == nil }) {
                return .success(preferredLocal)
            }
            if let firstLocal = ready.first(where: { $0.remoteID == nil }) {
                return .success(firstLocal)
            }
            return .success(ready[0])
        }

        if lower == "remote" || lower == "remote gpu" {
            if let preferredID, let preferredRemote = ready.first(where: { $0.id == preferredID && $0.remoteID != nil }) {
                return .success(preferredRemote)
            }
            if let firstRemote = ready.first(where: { $0.remoteID != nil }) {
                return .success(firstRemote)
            }
        }

        // 1. Exact ID or exact display name (case-insensitive)
        if let exact = ready.first(where: {
            $0.id.caseInsensitiveCompare(trimmed) == .orderedSame
                || $0.name.caseInsensitiveCompare(trimmed) == .orderedSame
        }) {
            return .success(exact)
        }

        // 2. Substring or alphanumeric-key match on display name, mfluxBase, family, or ID
        let queryKey = lower.filter { $0.isLetter || $0.isNumber }
        if let matched = ready.first(where: { model in
            let nameLower = model.name.lowercased()
            let baseLower = (model.mfluxBase ?? "").lowercased()
            let familyLower = model.family.rawValue.lowercased()
            let nameKey = nameLower.filter { $0.isLetter || $0.isNumber }
            let baseKey = baseLower.filter { $0.isLetter || $0.isNumber }
            return nameLower.contains(lower)
                || (!baseLower.isEmpty && baseLower.contains(lower))
                || familyLower.contains(lower)
                || (!queryKey.isEmpty && (nameKey.contains(queryKey) || (!baseKey.isEmpty && baseKey.contains(queryKey))))
        }) {
            return .success(matched)
        }

        let names = ready.map(\.name).joined(separator: ", ")
        return .failure(MediaFailure(
            "Model '\(trimmed)' is not among ready Media Studio \(kindWord) models. Available ready models: \(names). Omit 'model' to use the active default."
        ))
    }

    /// Writes a rendered PNG image from Media Studio Library into the target workspace file,
    /// transparently converting to JPEG when the requested workspace path ends in `.jpg`/`.jpeg`.
    public static func writeRenderedImage(
        from sourcePNG: URL,
        to destinationURL: URL
    ) throws -> (finalURL: URL, byteCount: Int, formatLabel: String) {
        let fm = FileManager.default
        let ext = destinationURL.pathExtension.lowercased()
        let finalURL: URL
        let wantsJPEG: Bool

        if ext == "jpg" || ext == "jpeg" {
            finalURL = destinationURL
            wantsJPEG = true
        } else if ext == "png" {
            finalURL = destinationURL
            wantsJPEG = false
        } else if ext.isEmpty {
            finalURL = destinationURL.appendingPathExtension("png")
            wantsJPEG = false
        } else {
            // Media Studio outputs PNG/JPEG reliably for web & native targets.
            finalURL = destinationURL.deletingPathExtension().appendingPathExtension("png")
            wantsJPEG = false
        }

        try fm.createDirectory(at: finalURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        if wantsJPEG {
            guard let source = CGImageSourceCreateWithURL(sourcePNG as CFURL, nil),
                  let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                throw MediaFailure("Could not decode rendered PNG image for JPEG conversion.")
            }
            let tmpURL = finalURL.deletingLastPathComponent()
                .appending(path: ".\(UUID().uuidString).tmp.jpg")
            defer { try? fm.removeItem(at: tmpURL) }
            guard let dest = CGImageDestinationCreateWithURL(tmpURL as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
                throw MediaFailure("Could not create JPEG encoder for \(finalURL.lastPathComponent).")
            }
            let props: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.92]
            CGImageDestinationAddImage(dest, cgImage, props as CFDictionary)
            guard CGImageDestinationFinalize(dest) else {
                throw MediaFailure("Failed to write JPEG image to \(finalURL.lastPathComponent).")
            }
            let jpegData = try Data(contentsOf: tmpURL)
            try jpegData.write(to: finalURL, options: .atomic)
            return (finalURL, jpegData.count, "JPEG")
        } else {
            let pngData = try Data(contentsOf: sourcePNG)
            try pngData.write(to: finalURL, options: .atomic)
            return (finalURL, pngData.count, "PNG")
        }
    }

    /// Writes a rendered MP4 video from Media Studio Library atomically into the target workspace file.
    public static func writeRenderedVideo(
        from sourceMP4: URL,
        to destinationURL: URL
    ) throws -> (finalURL: URL, byteCount: Int) {
        let fm = FileManager.default
        let ext = destinationURL.pathExtension.lowercased()
        let finalURL: URL
        if ext == "mp4" {
            finalURL = destinationURL
        } else if ext.isEmpty {
            finalURL = destinationURL.appendingPathExtension("mp4")
        } else {
            finalURL = destinationURL.deletingPathExtension().appendingPathExtension("mp4")
        }

        try fm.createDirectory(at: finalURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let tmpURL = finalURL.deletingLastPathComponent()
            .appending(path: ".\(UUID().uuidString).tmp.mp4")
        defer { try? fm.removeItem(at: tmpURL) }
        try fm.copyItem(at: sourceMP4, to: tmpURL)
        if fm.fileExists(atPath: finalURL.path) {
            _ = try fm.replaceItemAt(finalURL, withItemAt: tmpURL)
        } else {
            try fm.moveItem(at: tmpURL, to: finalURL)
        }
        let size = (try? finalURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return (finalURL, size)
    }

    /// Executes `list_media_models` (read-only).
    public static func executeListModels(
        arguments: [String: Any],
        handler: MediaStudioToolHandler?,
        fallbackCapabilities: MediaStudioCapabilitySummary?
    ) async -> (output: String, isError: Bool) {
        let filter = arguments["modality"] as? String
        if let handler {
            let summary = await handler.listModels(filter)
            return (summary.formattedInventory(modalityFilter: filter), false)
        }
        if let fallbackCapabilities {
            return (fallbackCapabilities.formattedInventory(modalityFilter: filter), false)
        }
        return ("MaiaChat Media Studio is not attached in this session. Open MaiaChat Desktop to use Media Studio image/video tools.", true)
    }

    /// Executes `generate_image` with full workspace path confinement & Swarm file-ownership enforcement.
    public static func executeGenerateImage(
        arguments: [String: Any],
        workspaceURL: URL,
        allowedWritePaths: Set<String>?,
        handler: MediaStudioToolHandler?
    ) async -> (output: String, isError: Bool) {
        guard let handler else {
            return ("ERROR: Media Studio bridge is not available in this session.", true)
        }
        guard let prompt = (arguments["prompt"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !prompt.isEmpty else {
            return ("Missing required argument: prompt", true)
        }
        guard let rawPath = (arguments["path"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawPath.isEmpty else {
            return ("Missing required argument: path (e.g. public/images/hero.png)", true)
        }
        guard let outputURL = LocalAgentLoopRunner.resolveSafePath(rawPath, within: workspaceURL) else {
            return ("Refused to write generated image outside workspace: \(rawPath)", true)
        }
        if let allowedWritePaths,
           !LocalAgentLoopRunner.isWritePathAllowed(outputURL, within: workspaceURL, allowedWritePaths: allowedWritePaths) {
            let sorted = allowedWritePaths.sorted().joined(separator: ", ")
            return ("Write refused by Swarm file ownership guardrail: '\(rawPath)' is outside your owned files [\(sorted)].", true)
        }

        var referenceURL: URL?
        if let rawRef = (arguments["reference_path"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawRef.isEmpty {
            guard let resolvedRef = LocalAgentLoopRunner.resolveSafePath(rawRef, within: workspaceURL) else {
                return ("Refused to read reference image outside workspace: \(rawRef)", true)
            }
            guard FileManager.default.isReadableFile(atPath: resolvedRef.path) else {
                return ("Reference image not found or unreadable: \(rawRef)", true)
            }
            referenceURL = resolvedRef
        }

        let size = parseImageSize(arguments["size"] as? String)
        let modelQuery = (arguments["model"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let negativePrompt = (arguments["negative_prompt"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let steps = parseInt(arguments["steps"])
        let guidance = parseDouble(arguments["guidance"])
        let seed = parseUInt32(arguments["seed"])

        let relativePath = workspaceRelativePath(for: outputURL, within: workspaceURL)
        let request = MediaStudioImageToolRequest(
            prompt: prompt,
            outputURL: outputURL,
            relativeOutputPath: relativePath,
            modelQuery: modelQuery?.isEmpty == true ? nil : modelQuery,
            size: size,
            negativePrompt: negativePrompt?.isEmpty == true ? nil : negativePrompt,
            steps: steps,
            guidance: guidance,
            seed: seed,
            referenceImageURL: referenceURL
        )
        let result = await handler.generateImage(request)
        return (result.message, !result.ok)
    }

    /// Executes `generate_video` with full workspace path confinement & Swarm file-ownership enforcement.
    public static func executeGenerateVideo(
        arguments: [String: Any],
        workspaceURL: URL,
        allowedWritePaths: Set<String>?,
        handler: MediaStudioToolHandler?
    ) async -> (output: String, isError: Bool) {
        guard let handler else {
            return ("ERROR: Media Studio bridge is not available in this session.", true)
        }
        guard let prompt = (arguments["prompt"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !prompt.isEmpty else {
            return ("Missing required argument: prompt", true)
        }
        guard let rawPath = (arguments["path"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawPath.isEmpty else {
            return ("Missing required argument: path (e.g. public/videos/intro.mp4)", true)
        }
        guard let outputURL = LocalAgentLoopRunner.resolveSafePath(rawPath, within: workspaceURL) else {
            return ("Refused to write generated video outside workspace: \(rawPath)", true)
        }
        if let allowedWritePaths,
           !LocalAgentLoopRunner.isWritePathAllowed(outputURL, within: workspaceURL, allowedWritePaths: allowedWritePaths) {
            let sorted = allowedWritePaths.sorted().joined(separator: ", ")
            return ("Write refused by Swarm file ownership guardrail: '\(rawPath)' is outside your owned files [\(sorted)].", true)
        }

        var referenceURL: URL?
        if let rawRef = (arguments["reference_path"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawRef.isEmpty {
            guard let resolvedRef = LocalAgentLoopRunner.resolveSafePath(rawRef, within: workspaceURL) else {
                return ("Refused to read reference image outside workspace: \(rawRef)", true)
            }
            guard FileManager.default.isReadableFile(atPath: resolvedRef.path) else {
                return ("Reference image not found or unreadable: \(rawRef)", true)
            }
            referenceURL = resolvedRef
        }

        let preset = parseVideoPreset(arguments["preset"] as? String)
        let seconds = max(1, min(5, parseInt(arguments["seconds"]) ?? 2))
        let rawFPS = parseInt(arguments["fps"])
        let fps = rawFPS.flatMap { VideoSettings.frameRates.contains($0) ? $0 : nil }
        let modelQuery = (arguments["model"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let steps = parseInt(arguments["steps"])
        let guidance = parseDouble(arguments["guidance"])
        let seed = parseUInt32(arguments["seed"])

        let relativePath = workspaceRelativePath(for: outputURL, within: workspaceURL)
        let request = MediaStudioVideoToolRequest(
            prompt: prompt,
            outputURL: outputURL,
            relativeOutputPath: relativePath,
            modelQuery: modelQuery?.isEmpty == true ? nil : modelQuery,
            preset: preset,
            seconds: seconds,
            fps: fps,
            steps: steps,
            guidance: guidance,
            seed: seed,
            referenceImageURL: referenceURL
        )
        let result = await handler.generateVideo(request)
        return (result.message, !result.ok)
    }

    public static func workspaceRelativePath(for url: URL, within workspaceURL: URL) -> String {
        let root = workspaceURL.resolvingSymlinksInPath().standardizedFileURL.path
        let prefix = root.hasSuffix("/") ? root : root + "/"
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL.path
        if resolved.hasPrefix(prefix) {
            return String(resolved.dropFirst(prefix.count))
        }
        return url.lastPathComponent
    }

    private static func parseInt(_ raw: Any?) -> Int? {
        if let i = raw as? Int { return i }
        if let d = raw as? Double { return Int(d) }
        if let s = raw as? String { return Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    private static func parseDouble(_ raw: Any?) -> Double? {
        if let d = raw as? Double { return d }
        if let i = raw as? Int { return Double(i) }
        if let s = raw as? String { return Double(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    private static func parseUInt32(_ raw: Any?) -> UInt32? {
        guard let i = parseInt(raw), i >= 0 else { return nil }
        return UInt32(min(Int(UInt32.max), i))
    }
}

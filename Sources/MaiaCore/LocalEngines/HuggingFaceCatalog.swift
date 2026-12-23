import Foundation
import os

/// Local Apple Silicon weight format supported by `HuggingFaceCatalog` downloads.
public enum HuggingFaceModelFormat: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case mlx = "mlx"
    case gguf = "gguf"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .mlx: return "MLX (Apple Silicon)"
        case .gguf: return "GGUF (llama.cpp / Splash)"
        }
    }

    /// Subfolder inside `~/AI-Models/` per Unified AI Model Storage layout.
    public var unifiedStorageSubfolder: String { rawValue }
}

/// Sort order passed to `https://huggingface.co/api/models`.
public enum HuggingFaceSortOrder: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case trending = "trendingScore"
    case newest = "createdAt"
    case downloads = "downloads"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .trending: return "Trending"
        case .newest: return "Newest"
        case .downloads: return "Most Downloaded"
        }
    }
}

/// Model metadata fetched from `https://huggingface.co/api/models`.
public struct HuggingFaceModel: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let author: String?
    public let format: HuggingFaceModelFormat
    public let downloads: Int
    public let likes: Int
    public let trendingScore: Double?
    public let createdAt: String?
    public let lastModified: String?
    public let tags: [String]
    public let pipelineTag: String?

    public init(
        id: String,
        author: String? = nil,
        format: HuggingFaceModelFormat,
        downloads: Int = 0,
        likes: Int = 0,
        trendingScore: Double? = nil,
        createdAt: String? = nil,
        lastModified: String? = nil,
        tags: [String] = [],
        pipelineTag: String? = nil
    ) {
        self.id = id
        self.author = author
        self.format = format
        self.downloads = downloads
        self.likes = likes
        self.trendingScore = trendingScore
        self.createdAt = createdAt
        self.lastModified = lastModified
        self.tags = tags
        self.pipelineTag = pipelineTag
    }

    /// Clean local directory basename derived from the repo ID (never contains `/` or `..`).
    public var shortName: String {
        HuggingFaceCatalog.sanitizedFolderName(for: id)
    }

    public var hubURL: URL {
        URL(string: "https://huggingface.co/\(id)") ?? URL(string: "https://huggingface.co")!
    }
}

/// Resolved download destination, environment, and shell command strictly targeting `~/AI-Models/{mlx,gguf}/<name>`.
public struct HuggingFaceDownloadPlan: Hashable, Sendable {
    public let repoID: String
    public let format: HuggingFaceModelFormat
    public let destinationDirectory: URL
    public let hfHomeDirectory: URL
    public let environment: [String: String]
    public let shellCommand: String

    public init(
        repoID: String,
        format: HuggingFaceModelFormat,
        destinationDirectory: URL,
        hfHomeDirectory: URL,
        environment: [String: String],
        shellCommand: String
    ) {
        self.repoID = repoID
        self.format = format
        self.destinationDirectory = destinationDirectory
        self.hfHomeDirectory = hfHomeDirectory
        self.environment = environment
        self.shellCommand = shellCommand
    }
}

public enum HuggingFaceCatalogError: LocalizedError, Sendable {
    case httpError(status: Int, message: String)
    case invalidRepoID(String)

    public var errorDescription: String? {
        switch self {
        case .httpError(let status, let message):
            return "Hugging Face HTTP \(status): \(message)"
        case .invalidRepoID(let id):
            return "Invalid Hugging Face repository ID: \(id)"
        }
    }
}

/// Lightweight client for discovering trending/fresh Apple Silicon MLX & GGUF models on Hugging Face
/// and downloading them strictly into Unified AI Model Storage (`~/AI-Models/mlx/<name>` or `~/AI-Models/gguf/<name>`
/// with `HF_HOME=~/AI-Models/hf-cache`).
public actor HuggingFaceCatalog {
    private let session: URLSession
    private let homeDirectory: URL

    public init(
        session: URLSession? = nil,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) {
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 20
            config.timeoutIntervalForResource = 45
            config.httpShouldSetCookies = false
            config.urlCache = nil
            self.session = URLSession(configuration: config)
        }
        self.homeDirectory = homeDirectory
    }

    /// Builds `https://huggingface.co/api/models?...` filtered for `mlx` or `gguf` and sorted descending.
    public static func buildCatalogURL(
        format: HuggingFaceModelFormat,
        sort: HuggingFaceSortOrder = .trending,
        query: String? = nil,
        limit: Int = 30
    ) -> URL {
        var components = URLComponents(string: "https://huggingface.co/api/models")!
        var items: [URLQueryItem] = [
            URLQueryItem(name: "filter", value: format.rawValue),
            URLQueryItem(name: "sort", value: sort.rawValue),
            URLQueryItem(name: "direction", value: "-1"),
            URLQueryItem(name: "limit", value: String(min(100, max(1, limit)))),
        ]
        if let trimmed = query?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
            items.append(URLQueryItem(name: "search", value: trimmed))
        }
        components.queryItems = items
        return components.url!
    }

    /// Fetches trending or newest Apple Silicon MLX / GGUF models from Hugging Face Hub.
    public func fetchModels(
        format: HuggingFaceModelFormat,
        sort: HuggingFaceSortOrder = .trending,
        query: String? = nil,
        limit: Int = 30,
        token: String? = nil
    ) async throws -> [HuggingFaceModel] {
        let url = Self.buildCatalogURL(format: format, sort: sort, query: query, limit: limit)
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("MaiaChat-macOS", forHTTPHeaderField: "User-Agent")
        if let token = token?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw HuggingFaceCatalogError.httpError(status: 0, message: "No HTTP response from Hugging Face.")
        }
        guard (200..<300).contains(http.statusCode) else {
            let msg = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw HuggingFaceCatalogError.httpError(status: http.statusCode, message: msg.isEmpty ? "Request failed" : msg)
        }
        return Self.parseModelsJSON(data, fallbackFormat: format)
    }

    /// Pure parser for `GET https://huggingface.co/api/models` JSON array.
    public static func parseModelsJSON(
        _ data: Data,
        fallbackFormat: HuggingFaceModelFormat
    ) -> [HuggingFaceModel] {
        guard let array = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else {
            return []
        }
        return array.compactMap { item in
            guard let id = (item["id"] as? String) ?? (item["modelId"] as? String),
                  !id.isEmpty else {
                return nil
            }
            let tags = (item["tags"] as? [String]) ?? []
            let lowerID = id.lowercased()
            let lowerTags = Set(tags.map { $0.lowercased() })
            let detectedFormat: HuggingFaceModelFormat
            if lowerTags.contains("mlx") || lowerID.contains("mlx") {
                detectedFormat = .mlx
            } else if lowerTags.contains("gguf") || lowerID.contains("gguf") {
                detectedFormat = .gguf
            } else {
                detectedFormat = fallbackFormat
            }
            let author = (item["author"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? (id.contains("/") ? String(id.split(separator: "/").first ?? "") : nil)
            let downloads = (item["downloads"] as? Int) ?? 0
            let likes = (item["likes"] as? Int) ?? 0
            let trending: Double?
            if let d = item["trendingScore"] as? Double {
                trending = d
            } else if let i = item["trendingScore"] as? Int {
                trending = Double(i)
            } else if let n = item["trendingScore"] as? NSNumber {
                trending = n.doubleValue
            } else {
                trending = nil
            }
            return HuggingFaceModel(
                id: id,
                author: author,
                format: detectedFormat,
                downloads: downloads,
                likes: likes,
                trendingScore: trending,
                createdAt: item["createdAt"] as? String,
                lastModified: item["lastModified"] as? String,
                tags: tags,
                pipelineTag: item["pipeline_tag"] as? String
            )
        }
    }

    /// Sanitizes a Hugging Face repo ID (`owner/Model-Name`) into a safe single directory name.
    public static func sanitizedFolderName(for repoID: String) -> String {
        let tail = repoID
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: "/")
            .last
            .map(String.init) ?? repoID
        let cleaned = tail
            .replacingOccurrences(of: "..", with: "-")
            .replacingOccurrences(of: "\\", with: "-")
            .replacingOccurrences(of: "/", with: "-")
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        return cleaned.isEmpty ? "hf-model" : cleaned
    }

    /// Returns the strict Unified AI Model Storage target directory:
    /// `~/AI-Models/mlx/<name>` or `~/AI-Models/gguf/<name>`.
    public static func targetDirectory(
        for repoID: String,
        format: HuggingFaceModelFormat,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        let folderName = sanitizedFolderName(for: repoID)
        return homeDirectory
            .appending(path: "AI-Models", directoryHint: .isDirectory)
            .appending(path: format.unifiedStorageSubfolder, directoryHint: .isDirectory)
            .appending(path: folderName, directoryHint: .isDirectory)
            .standardizedFileURL
    }

    /// Resolves `hf` or `huggingface-cli` if installed in standard macOS paths.
    public static func resolveDownloaderCLI(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> String? {
        let home = homeDirectory.path
        let candidates = [
            "\(home)/.local/bin/hf",
            "/opt/homebrew/bin/hf",
            "/usr/local/bin/hf",
            "\(home)/.omlx/bin/hf",
            "\(home)/.local/bin/huggingface-cli",
            "/opt/homebrew/bin/huggingface-cli",
            "/usr/local/bin/huggingface-cli",
            "\(home)/.omlx/bin/huggingface-cli",
        ]
        let fm = FileManager.default
        return candidates.first { fm.isExecutableFile(atPath: $0) }
    }

    /// Builds a self-contained download plan & shell command strictly targeting
    /// `~/AI-Models/mlx/<name>` or `~/AI-Models/gguf/<name>` with `HF_HOME=~/AI-Models/hf-cache`.
    public static func buildDownloadPlan(
        repoID: String,
        format: HuggingFaceModelFormat,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        preferredCLI: String? = nil
    ) -> HuggingFaceDownloadPlan {
        let aiModelsRoot = homeDirectory.appending(path: "AI-Models", directoryHint: .isDirectory).standardizedFileURL
        let hfHome = aiModelsRoot.appending(path: "hf-cache", directoryHint: .isDirectory).standardizedFileURL
        let destination = targetDirectory(for: repoID, format: format, homeDirectory: homeDirectory)

        let env: [String: String] = [
            "AI_MODELS_DIR": aiModelsRoot.path,
            "HF_HOME": hfHome.path,
        ]

        let qRepo = EngineLaunchCommand.shellQuote(repoID.trimmingCharacters(in: .whitespacesAndNewlines))
        let qDest = EngineLaunchCommand.shellQuote(destination.path)
        let qHFHome = EngineLaunchCommand.shellQuote(hfHome.path)
        let qModelsDir = EngineLaunchCommand.shellQuote(aiModelsRoot.path)

        let envPrefix = "AI_MODELS_DIR=\(qModelsDir) HF_HOME=\(qHFHome)"
        let resolvedCLI = preferredCLI ?? resolveDownloaderCLI(homeDirectory: homeDirectory)

        let downloadStep: String
        if let cli = resolvedCLI, !cli.isEmpty {
            downloadStep = "\(envPrefix) \(EngineLaunchCommand.shellQuote(cli)) download \(qRepo) --local-dir \(qDest)"
        } else {
            downloadStep = """
            if command -v hf >/dev/null 2>&1; then \
            \(envPrefix) hf download \(qRepo) --local-dir \(qDest); \
            elif command -v huggingface-cli >/dev/null 2>&1; then \
            \(envPrefix) huggingface-cli download \(qRepo) --local-dir \(qDest); \
            else \
            \(envPrefix) uvx --from huggingface_hub hf download \(qRepo) --local-dir \(qDest); \
            fi
            """
        }

        let shellCommand = "mkdir -p \(qDest) && \(downloadStep)"
        return HuggingFaceDownloadPlan(
            repoID: repoID,
            format: format,
            destinationDirectory: destination,
            hfHomeDirectory: hfHome,
            environment: env,
            shellCommand: shellCommand
        )
    }

    /// Streams a Hugging Face model download into `~/AI-Models/{mlx,gguf}/<name>`, cancelling cleanly on task cancellation.
    public func downloadModel(
        repoID: String,
        format: HuggingFaceModelFormat
    ) -> AsyncStream<String> {
        let plan = Self.buildDownloadPlan(repoID: repoID, format: format, homeDirectory: homeDirectory)
        let home = homeDirectory.path

        return AsyncStream { continuation in
            let processBox = OSAllocatedUnfairLock<Process?>(initialState: nil)
            let worker = Task.detached(priority: .userInitiated) {
                continuation.yield("Downloading \(repoID) -> \(plan.destinationDirectory.path)")
                continuation.yield("$ \(plan.shellCommand)")

                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/bin/zsh")
                process.arguments = ["-lc", plan.shellCommand]

                var env = ProcessInfo.processInfo.environment
                env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:\(home)/.local/bin:\(home)/.omlx/bin:" + (env["PATH"] ?? "/usr/bin:/bin")
                for (k, v) in plan.environment {
                    env[k] = v
                }
                process.environment = env

                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = pipe
                process.standardInput = FileHandle.nullDevice

                pipe.fileHandleForReading.readabilityHandler = { handle in
                    let data = handle.availableData
                    guard !data.isEmpty else { return }
                    let text = String(decoding: data, as: UTF8.self)
                    for line in text.components(separatedBy: .newlines) where !line.isEmpty {
                        continuation.yield(LocalEngineScanner.stripANSI(line))
                    }
                }

                processBox.withLock { $0 = process }
                do {
                    try process.run()
                    process.waitUntilExit()
                    pipe.fileHandleForReading.readabilityHandler = nil
                    let tail = pipe.fileHandleForReading.readDataToEndOfFile()
                    if !tail.isEmpty {
                        let text = String(decoding: tail, as: UTF8.self)
                        for line in text.components(separatedBy: .newlines) where !line.isEmpty {
                            continuation.yield(LocalEngineScanner.stripANSI(line))
                        }
                    }
                    processBox.withLock { $0 = nil }
                    if process.terminationStatus == 0 {
                        continuation.yield("Download finished cleanly (exit 0) in \(plan.destinationDirectory.path).")
                    } else {
                        continuation.yield("Download exited with status \(process.terminationStatus).")
                    }
                } catch {
                    pipe.fileHandleForReading.readabilityHandler = nil
                    processBox.withLock { $0 = nil }
                    continuation.yield("Download launch error: \(error.localizedDescription)")
                }
                continuation.finish()
            }

            continuation.onTermination = { _ in
                worker.cancel()
                processBox.withLock { proc in
                    if let proc, proc.isRunning { proc.terminate() }
                }
            }
        }
    }
}

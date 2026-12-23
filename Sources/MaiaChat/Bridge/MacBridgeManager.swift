import Foundation
import MaiaCore
import Observation

/// Manages the local MaiaChat Device Bridge on this Mac and detects all 13 Apple Silicon local engines
/// via `LocalEngineScanner` plus installed subscription CLIs (Codex, Claude Code, Copilot, OpenCode, etc.).
@Observable @MainActor
final class MacBridgeManager {
    struct LocalRuntimeStatus: Identifiable, Hashable, Sendable {
        let id: String
        let name: String
        let detail: String
        let detected: Bool
    }

    enum ScopePreset: String, CaseIterable, Identifiable {
        case modelsOnly = "Models & Subscriptions (Apps only)"
        case codingTools = "Models + Coding Tools (Apps, Files, Shell)"

        var id: String { rawValue }

        var scopesArg: String {
            switch self {
            case .modelsOnly: return "apps"
            case .codingTools: return "apps,files,shell"
            }
        }

        var destructiveArg: String {
            switch self {
            case .modelsOnly: return "block"
            case .codingTools: return "ask"
            }
        }
    }

    private(set) var nodePath: String?
    private(set) var detectedEngines: [EngineStatus] = []
    private(set) var localOllamaModels: [String] = []
    private(set) var localLMStudioModels: [String] = []
    private(set) var installedCLIs: [LocalRuntimeStatus] = []
    private(set) var config: LocalBridgeConfig?
    private(set) var scriptInstalled = false
    private(set) var running = false
    private(set) var busy = false
    private(set) var statusMessage: String?
    private(set) var error: String?
    private(set) var logs: [String] = []

    @ObservationIgnored private let scanner = LocalEngineScanner()
    @ObservationIgnored private var process: Process?
    @ObservationIgnored private var outputPipe: Pipe?

    private nonisolated static let searchPaths = [
        "/opt/homebrew/bin",
        "/usr/local/bin",
        "/usr/bin",
        "/bin",
        NSString("~/.local/node/bin").expandingTildeInPath,
        NSString("~/.bun/bin").expandingTildeInPath,
        NSString("~/.cargo/bin").expandingTildeInPath,
        NSString("~/.nvm/current/bin").expandingTildeInPath,
        NSString("~/.volta/bin").expandingTildeInPath,
        NSString("~/.local/bin").expandingTildeInPath,
        NSString("~/.npm-global/bin").expandingTildeInPath,
    ]

    var bridgeDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: ".maiachat")
    }

    var bridgeScriptURL: URL {
        bridgeDirectory.appending(path: "maia-device-bridge.mjs")
    }

    var bridgeConfigURL: URL {
        bridgeDirectory.appending(path: "device-bridge.json")
    }

    var liveLocalEngines: [EngineStatus] {
        detectedEngines.filter(\.isLive)
    }

    var totalLiveLocalModels: Int {
        liveLocalEngines.reduce(0) { partial, engine in
            partial + max(engine.availableModelIDs.count, engine.loadedModelIDs.count)
        }
    }

    var isPaired: Bool {
        config != nil && scriptInstalled
    }

    /// Scans this Mac for Node, all 13 local Apple Silicon engines, local subscription CLIs, and existing pairing config.
    func scan(autoStartIfPaired: Bool = false) async {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let scriptPath = bridgeScriptURL.path
        let configPath = bridgeConfigURL.path

        let foundNode = await Task.detached { Self.findExecutable("node") }.value
        nodePath = foundNode
        scriptInstalled = FileManager.default.fileExists(atPath: scriptPath)

        if let data = try? Data(contentsOf: URL(filePath: configPath)),
           let parsed = try? JSONDecoder().decode(LocalBridgeConfig.self, from: data) {
            config = parsed
        } else {
            config = nil
        }

        async let enginesTask = scanner.scanEngines()
        async let clisTask = Task.detached { Self.probeCLIs(home: home) }.value

        let engines = await enginesTask
        detectedEngines = engines
        localOllamaModels = engines.first(where: { $0.id == .ollama })?.availableModelIDs ?? []
        localLMStudioModels = engines.first(where: { $0.id == .lmstudio })?.availableModelIDs ?? []
        installedCLIs = await clisTask

        if autoStartIfPaired && isPaired && !running && foundNode != nil {
            start()
        }
    }

    /// Downloads the bridge script from the server, pairs with the issued code, and starts the bridge.
    func pairAndStart(server: String, code: String, scriptBytes: Data, preset: ScopePreset) async -> Bool {
        guard let node = nodePath ?? Self.findExecutable("node") else {
            error = "Node.js isn't installed on this Mac (tried Homebrew, /usr/local/bin and PATH). Install Node 20+ to run the bridge."
            return false
        }
        nodePath = node
        busy = true
        error = nil
        statusMessage = "Installing bridge script…"
        defer { busy = false }

        do {
            try FileManager.default.createDirectory(at: bridgeDirectory, withIntermediateDirectories: true)
            try scriptBytes.write(to: bridgeScriptURL, options: .atomic)
            scriptInstalled = true

            statusMessage = "Pairing this Mac with \(server)…"
            let args = [
                bridgeScriptURL.path, "pair",
                "--server", server,
                "--code", code,
                "--scopes", preset.scopesArg,
                "--destructive-policy", preset.destructiveArg,
            ]
            let (exitCode, output) = try await Self.runOneShot(executable: node, arguments: args)
            appendLogs(output)
            guard exitCode == 0 else {
                error = output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "Bridge pairing exited with status \(exitCode)."
                    : String(output.trimmingCharacters(in: .whitespacesAndNewlines).suffix(400))
                statusMessage = nil
                return false
            }
            await scan()
            statusMessage = "Paired. Starting bridge…"
            start()
            return true
        } catch {
            self.error = error.localizedDescription
            statusMessage = nil
            return false
        }
    }

    /// Starts `node ~/.maiachat/maia-device-bridge.mjs run` in the background.
    func start() {
        guard !running else { return }
        guard let node = nodePath ?? Self.findExecutable("node") else {
            error = "Node.js not found on this Mac."
            return
        }
        guard FileManager.default.fileExists(atPath: bridgeScriptURL.path) else {
            error = "Bridge script not installed yet. Pair this Mac first."
            return
        }
        guard FileManager.default.fileExists(atPath: bridgeConfigURL.path) else {
            error = "This Mac isn't paired yet. Click Pair This Mac first."
            return
        }

        error = nil
        let proc = Process()
        proc.executableURL = URL(filePath: node)
        proc.arguments = [bridgeScriptURL.path, "run"]
        var env = ProcessInfo.processInfo.environment
        let extraPath = Self.searchPaths.joined(separator: ":")
        env["PATH"] = [extraPath, env["PATH"]].compactMap { $0 }.joined(separator: ":")
        proc.environment = env

        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        outputPipe = pipe

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            Task { @MainActor [weak self] in self?.appendLogs(text) }
        }

        proc.terminationHandler = { [weak self] terminated in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.outputPipe?.fileHandleForReading.readabilityHandler = nil
                self.outputPipe = nil
                self.process = nil
                self.running = false
                if terminated.terminationStatus != 0 && terminated.terminationReason == .exit {
                    self.statusMessage = "Bridge stopped (exit \(terminated.terminationStatus))."
                } else {
                    self.statusMessage = "Bridge stopped."
                }
            }
        }

        do {
            try proc.run()
            process = proc
            running = true
            statusMessage = "Bridge running — connected to \(config?.effectiveServer ?? "MaiaChat")."
        } catch {
            self.error = "Couldn't start the bridge: \(error.localizedDescription)"
            running = false
        }
    }

    func stop() {
        outputPipe?.fileHandleForReading.readabilityHandler = nil
        if let proc = process, proc.isRunning {
            proc.terminate()
        }
        process = nil
        outputPipe = nil
        running = false
        statusMessage = "Bridge stopped."
    }

    private func appendLogs(_ chunk: String) {
        let lines = chunk.split(whereSeparator: \.isNewline).map(String.init)
        guard !lines.isEmpty else { return }
        logs.append(contentsOf: lines)
        if logs.count > 80 { logs.removeFirst(logs.count - 80) }
    }

    // MARK: Detection helpers

    private nonisolated static func findExecutable(_ name: String) -> String? {
        let fm = FileManager.default
        let envPaths = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        for dir in searchPaths + envPaths {
            let full = (dir as NSString).appendingPathComponent(name)
            if fm.isExecutableFile(atPath: full) { return full }
        }
        return nil
    }

    private nonisolated static func probeCLIs(home: URL) -> [LocalRuntimeStatus] {
        let candidates: [(id: String, name: String, bin: String)] = [
            ("claude", "Claude Code", "claude"),
            ("codex", "Codex CLI", "codex"),
            ("opencode", "OpenCode", "opencode"),
            ("agy", "Antigravity CLI", "agy"),
            ("hermes", "Hermes", "hermes"),
            ("copilot", "GitHub Copilot CLI", "copilot"),
            ("grok", "Grok CLI", "grok"),
            ("kimi", "Kimi Code", "kimi"),
            ("qwen", "Qwen Code", "qwen"),
            ("minimax", "MiniMax CLI (mmx)", "mmx"),
        ]
        let nvmDirs = (try? FileManager.default.contentsOfDirectory(at: home.appending(path: ".nvm/versions/node"), includingPropertiesForKeys: nil)) ?? []
        let extraBins = nvmDirs.map { $0.appending(path: "bin").path }
        return candidates.map { item in
            let found = findExecutable(item.bin) ?? extraBins.compactMap { dir -> String? in
                let full = (dir as NSString).appendingPathComponent(item.bin)
                return FileManager.default.isExecutableFile(atPath: full) ? full : nil
            }.first
            return LocalRuntimeStatus(
                id: item.id,
                name: item.name,
                detail: found ?? "Not installed",
                detected: found != nil
            )
        }
    }

    private nonisolated static func runOneShot(executable: String, arguments: [String]) async throws -> (Int32, String) {
        try await withCheckedThrowingContinuation { continuation in
            let proc = Process()
            proc.executableURL = URL(filePath: executable)
            proc.arguments = arguments
            var env = ProcessInfo.processInfo.environment
            let extraPath = Self.searchPaths.joined(separator: ":")
            env["PATH"] = [extraPath, env["PATH"]].compactMap { $0 }.joined(separator: ":")
            proc.environment = env
            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = pipe
            proc.terminationHandler = { finished in
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                let text = String(data: data, encoding: .utf8) ?? ""
                continuation.resume(returning: (finished.terminationStatus, text))
            }
            do {
                try proc.run()
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }
}

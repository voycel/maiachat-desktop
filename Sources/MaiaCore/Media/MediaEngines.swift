import Foundation

extension EngineDescriptor {
    public static func mediaCommands(_ engine: MediaEngine) -> [String] {
        switch engine {
        case .remote: []
        case .mflux: [
            "mflux-generate-flux3", "mflux-generate-flux2", "mflux-generate-krea2",
            "mflux-generate-ideogram4", "mflux-generate-qwen-2.1", "mflux-generate-qwen",
            "mflux-generate-z-image-turbo", "mflux-generate-z-image",
            "mflux-generate-ernie-image-turbo", "mflux-generate-ernie-image",
            "mflux-generate-moss-image", "mflux-generate-fibo2", "mflux-generate-fibo",
            "mflux-generate-anima", "mflux-generate-iris", "mflux-generate-ming",
            "mflux-generate-boogu", "mflux-generate-lens", "mflux-generate",
        ]
        case .sd: ["sd-cli", "sd", "sd-server"]
        case .comfy: ["comfy"]
        case .mlxVideo: ["mlx_video.wan_2.generate"]
        case .diffusers: ["diffusers-cli"]
        }
    }
}

public struct MediaInstallation: Identifiable, Sendable {
    public let id: MediaEngine
    public let commands: [String: URL]
    public let version: String?
    public let managed: Bool
    public var installed: Bool { !commands.isEmpty }
}

extension LocalEngineScanner {
    /// Read package metadata without running a Python interpreter or implicitly starting a server.
    public func scanMediaEngines(home: URL, managedRoot: URL) async -> [MediaInstallation] {
        let fm = FileManager.default
        let dirs = [home.appending(path: ".local/bin"), home.appending(path: ".local/share/uv/tools/mflux/bin"),
                    URL(filePath: "/opt/homebrew/bin"), URL(filePath: "/usr/local/bin")]
        var results = [MediaInstallation]()
        for engine in MediaEngine.localEngines {
            let root = managedRoot.appending(path: engine.rawValue)
            let active = try? String(contentsOf: root.appending(path: "active"), encoding: .utf8)
            let folder = active.flatMap { UUID(uuidString: $0) }.map { root.appending(path: $0.uuidString) }
            let pin = folder.flatMap { try? String(contentsOf: $0.appending(path: "version"), encoding: .utf8) }
            let bins = pin == nil ? dirs : [folder].compactMap { $0?.appending(path: "bin") }
            var commands = [String: URL]()
            var version = pin
            for name in EngineDescriptor.mediaCommands(engine) {
                if let file = bins.map({ $0.appending(path: name) }).first(where: { fm.isExecutableFile(atPath: $0.path) }) {
                    commands[name] = file
                }
            }
            if engine == .comfy {
                if let folder, let pin {
                    let script = folder.appending(path: "ComfyUI-\(pin.dropFirst())/main.py")
                    if fm.isReadableFile(atPath: script.path), fm.isExecutableFile(atPath: folder.appending(path: "bin/python").path) {
                        commands["comfy-managed"] = script
                    }
                } else if let bundle = Bundle(path: "/Applications/ComfyUI.app"), let executable = bundle.executableURL {
                    commands["comfy"] = executable
                    version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
                }
            }
            if version == nil, let binary = commands.values.first, engine == .mflux || engine == .diffusers || engine == .comfy {
                let lib = binary.resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent().appending(path: "lib")
                let prefix = engine == .comfy ? "comfy_cli-" : engine.rawValue.lowercased() + "-"
                for dir in (try? fm.contentsOfDirectory(atPath: lib.path)) ?? [] where dir.hasPrefix("python") {
                    let site = lib.appending(path: dir + "/site-packages")
                    if let package = (try? fm.contentsOfDirectory(atPath: site.path))?.first(where: {
                        $0.hasPrefix(prefix) && $0.hasSuffix(".dist-info")
                    }) {
                        version = String(package.dropFirst(prefix.count).dropLast(".dist-info".count))
                        break
                    }
                }
            }
            if (engine == .sd || engine == .mlxVideo), !commands.isEmpty,
               let ffmpeg = dirs.map({ $0.appending(path: "ffmpeg") }).first(where: { fm.isExecutableFile(atPath: $0.path) }) {
                commands["ffmpeg"] = ffmpeg
            }
            if engine == .sd && pin == nil {
                // "sd" is also the name of an unrelated search/replace tool. A version
                // probe must identify the diffusion binary before it can receive a prompt.
                for name in EngineDescriptor.mediaCommands(.sd) {
                    guard let file = commands[name] else { continue }
                    var args = ["--version"]
                    if name == "sd-server" {
                        guard let command = try? LocalEngineController.diffusionServerCommand(binary: file) else { continue }
                        args += command.arguments
                    }
                    let output = await Self.runCommandWithTimeout(executable: file.path, arguments: args, timeoutSeconds: 3) ?? ""
                    if !output.lowercased().contains("stable-diffusion.cpp") && name == "sd" {
                        commands[name] = nil
                        continue
                    }
                    if let match = output.firstMatch(of: /commit ([a-f0-9]{7,40})/) {
                        version = "commit " + String(match.1)
                    } else if let parsed = Self.parseVersion(from: output) { version = parsed }
                }
            }
            results.append(MediaInstallation(id: engine, commands: commands, version: version, managed: pin != nil))
        }
        return results
    }
}

extension LocalEngineController {
    public static func diffusionServerCommand(binary: URL, occupied: Set<Int> = []) throws -> EngineLaunchCommand {
        guard let port = (1244...1299).first(where: { !occupied.contains($0) }) else {
            throw MediaFailure("No free diffusion server port in 1244–1299.")
        }
        return EngineLaunchCommand(executable: binary.path, arguments: [
            "--listen-ip", "127.0.0.1", "--listen-port", String(port)
        ], port: port)
    }

    /// Install alongside the current engine. Switching the small active pointer is the sole
    /// cutover. Never mutate a user's existing tool environment, including on rollback.
    public func installMediaEngine(_ engine: MediaEngine, version: String, catalog: MediaEngineCatalog,
                                   root: URL) async throws {
        #if !arch(arm64)
        throw MediaFailure("The signed media builds require Apple silicon.")
        #else
        let (pin, lock) = try catalog.resolve(engine, version: version)
        let fm = FileManager.default
        let parent = root.appending(path: engine.rawValue)
        let target = parent.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try fm.createDirectory(at: target, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var activated = false
        defer { if !activated { try? fm.removeItem(at: target) } }

        func run(_ executable: URL, _ args: [String]) throws {
            let process = Process()
            process.executableURL = executable
            process.arguments = args
            process.currentDirectoryURL = target
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.environment = ["HOME": fm.homeDirectoryForCurrentUser.path, "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin",
                                   "UV_NO_CONFIG": "1", "UV_NO_PYTHON_DOWNLOADS": "1", "UV_NO_CACHE": "1"]
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                throw MediaFailure("Installation failed. Check disk space, Python 3.13 and the network. Your active engine was preserved.")
            }
        }
        if let url = pin.url, let digest = pin.sha256 {
            let (archive, response) = try await URLSession.shared.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200, MediaEngineCatalog.verify(archive, sha256: digest) else {
                throw MediaFailure("The engine archive failed SHA-256 verification.")
            }
            let zip = target.appending(path: "archive.zip")
            try archive.write(to: zip, options: .withoutOverwriting)
            let destination = engine == .sd ? target.appending(path: "bin") : target
            try run(URL(filePath: "/usr/bin/ditto"), ["-x", "-k", zip.path, destination.path])
            try fm.removeItem(at: zip)
            if engine == .sd {
                let server = try Self.diffusionServerCommand(binary: destination.appending(path: "sd-server"))
                try run(URL(filePath: server.executable), ["--version"] + server.arguments)
                try run(destination.appending(path: "sd-cli"), ["--version"])
            }
        }
        if let lock {
            guard let uv = [fm.homeDirectoryForCurrentUser.appending(path: ".local/bin/uv"),
                            URL(filePath: "/opt/homebrew/bin/uv"), URL(filePath: "/usr/local/bin/uv")]
                .first(where: { fm.isExecutableFile(atPath: $0.path) }) else {
                throw MediaFailure("Install uv and Python 3.13 before installing this engine.")
            }
            let requirements = target.appending(path: "requirements.lock")
            try lock.write(to: requirements, options: .withoutOverwriting)
            try run(uv, ["venv", "--python", "3.13", "--allow-existing", target.path])
            try run(uv, ["pip", "install", "--python", target.appending(path: "bin/python").path,
                         "--require-hashes", "--only-binary", ":all:", "--no-deps", "-r", requirements.path])
            if engine == .mlxVideo, let revision = pin.url?.lastPathComponent {
                // The PyPI namesake is unrelated. Build the verified source with locked dependencies.
                try run(uv, ["pip", "install", "--python", target.appending(path: "bin/python").path,
                             "--no-index", "--no-build-isolation", "--no-deps", target.appending(path: "mlx-video-" + revision).path])
            }
        }
        let required = switch engine {
        case .remote: throw MediaFailure("A remote service cannot be installed locally.")
        case .mlxVideo: "bin/mlx_video.wan_2.generate"
        case .mflux: "bin/mflux-generate"
        case .sd: "bin/sd-cli"
        case .comfy: "ComfyUI-\(version.dropFirst())/main.py"
        case .diffusers: "bin/diffusers-cli"
        }
        guard fm.isReadableFile(atPath: target.appending(path: required).path) else {
            throw MediaFailure("Incomplete installation. The previous engine is still active.")
        }
        try Task.checkCancellation()
        try version.write(to: target.appending(path: "version"), atomically: true, encoding: .utf8)
        try target.lastPathComponent.write(to: parent.appending(path: "active"), atomically: true, encoding: .utf8)
        activated = true
        #endif
    }
}

import Darwin
import Foundation
import ImageIO

extension LocalEngineController {
    static func renderMedia(_ request: MediaRequest, output: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard request.engine != .remote else { throw MediaFailure("Select a local engine.") }
        guard let video = request.settings.video else {
            return try await renderImage(request, output: output, progress: progress)
        }
        let fm = FileManager.default
        guard let weights = request.model.videoWeights, weights.files.allSatisfy({ fm.isReadableFile(atPath: $0.path) }) else {
            throw MediaFailure("Reconnect the model folder, rescan and retry.")
        }
        let scratch = output.deletingLastPathComponent().appending(path: "." + UUID().uuidString)
        try fm.createDirectory(at: scratch, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: scratch) }
        if request.engine == .comfy {
            try await ComfyRender.run(request, weights: weights, scratch: scratch, output: output, progress: progress)
        } else {
            guard let ffmpeg = request.ffmpeg else { throw MediaFailure("Install ffmpeg to encode video.") }
            let raw = scratch.appending(path: request.engine == .sd ? "original.avi" : "original.mp4")
            func generate() async throws {
                try await runMediaCommand(request.command(output: raw), request: request, output: raw) { progress($0 * 0.94) }
            }
            if request.engine == .mlxVideo {
                try await MLXStartupFailure.run {
                    if fm.fileExists(atPath: raw.path) { try fm.removeItem(at: raw) }
                    try await generate()
                }
            } else {
                try await generate()
            }
            // MLX writes at the checkpoint's training rate. Preserve one decoded frame per
            // output frame, trimming temporal padding and assigning the requested time base.
            let args = ["-nostdin", "-loglevel", "error", "-y", "-i", raw.path, "-an", "-frames:v", String(video.frames),
                        "-vf", "settb=1/90000,setpts=N/(\(video.fps)*TB)", "-r", String(video.fps), "-c:v", "libx264",
                        "-crf", "16", "-pix_fmt", "yuv420p", "-movflags", "+faststart", output.path]
            let encode = EngineLaunchCommand(executable: ffmpeg.path, arguments: args, environment: [:], port: 0)
            try await runMediaCommand(encode, request: request, output: output) { _ in }
        }
    }
}

/// Each render owns one loopback process, one private model namespace and one queue.
/// Closing the process releases MPS memory before the next shared scheduler admission.
enum ComfyRender {
    static let ports = 18840...18899
    static func freePort(occupied: Set<Int> = []) throws -> Int {
        for port in ports.shuffled() where !occupied.contains(port) {
            let socket = Darwin.socket(AF_INET, SOCK_STREAM, 0)
            guard socket >= 0 else { break }
            defer { Darwin.close(socket) }
            var address = sockaddr_in()
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            address.sin_family = sa_family_t(AF_INET)
            address.sin_port = UInt16(port).bigEndian
            address.sin_addr.s_addr = inet_addr("127.0.0.1")
            let ok = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.bind(socket, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
                }
            }
            if ok { return port }
        }
        throw MediaFailure("All dedicated video ports are busy. Try again later.")
    }

    static func launch(script: URL, base: URL, port: Int) -> EngineLaunchCommand {
        let python = script.deletingLastPathComponent().deletingLastPathComponent().appending(path: "bin/python")
        let args = [script.path, "--listen", "127.0.0.1", "--port", String(port), "--base-directory", base.path,
                    "--disable-auto-launch", "--disable-all-custom-nodes", "--offline", "--disable-metadata",
                    "--database-url", "sqlite:///:memory:", "--use-pytorch-cross-attention"]
        return EngineLaunchCommand(executable: python.path, arguments: args, environment: MediaRequest.videoEnvironment, port: port)
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    static func run(_ request: MediaRequest, weights: VideoWeights, scratch: URL, output: URL,
                    progress: @escaping @Sendable (Double) -> Void) async throws {
        let fm = FileManager.default
        func link(_ file: URL, _ folder: String, name: String? = nil) throws {
            let dir = scratch.appending(path: "models/" + folder)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try fm.createSymbolicLink(at: dir.appending(path: name ?? file.lastPathComponent), withDestinationURL: file)
        }
        let nonce = UUID().uuidString
        let encoder = nonce + ".safetensors"
        try link(weights.network, request.model.family == .ltx ? "checkpoints" : "diffusion_models")
        try link(weights.encoder, "text_encoders", name: encoder)
        if let vae = weights.vae { try link(vae, "vae") }
        if let adapter = weights.adapter { try link(adapter, "loras") }
        if let reference = request.settings.reference {
            let input = scratch.appending(path: "input")
            try fm.createDirectory(at: input, withIntermediateDirectories: true)
            try VideoReference.write(source: CGImageSourceCreateWithURL(reference as CFURL, nil), to: input.appending(path: "first.png"))
        }

        let cmd = launch(script: request.executable, base: scratch, port: try freePort())
        let server = Process()
        server.executableURL = URL(filePath: cmd.executable)
        server.currentDirectoryURL = scratch
        server.arguments = cmd.arguments
        server.environment = ProcessInfo.processInfo.environment.filter { ["HOME", "TMPDIR", "LANG", "PATH", "USER"].contains($0.key) }
            .merging(cmd.environment) { _, new in new }
        let log = scratch.appending(path: "engine.log")
        fm.createFile(atPath: log.path, contents: nil)
        let handle = try FileHandle(forWritingTo: log)
        defer { try? handle.close() }
        server.standardOutput = handle
        server.standardError = handle
        try Task.checkCancellation()
        try server.run()
        defer {
            if server.isRunning { server.terminate() }
            server.waitUntilExit()
        }
        let base = URL(string: "http://127.0.0.1:\(cmd.port)")!
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        config.urlCache = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        let session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        func call(_ path: String, body: Data? = nil) async throws -> Data {
            guard server.isRunning else { throw MediaFailure("ComfyUI exited. Verify the managed installation and available memory.") }
            var query = URLRequest(url: base.appending(path: path), timeoutInterval: 10)
            if let body {
                query.httpMethod = "POST"
                query.setValue("application/json", forHTTPHeaderField: "Content-Type")
                query.httpBody = body
            }
            let (data, response) = try await session.data(for: query)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw MediaFailure("ComfyUI rejected the workflow. Check the pinned version and model components.")
            }
            return data
        }
        try await withTaskCancellationHandler {
            let deadline = ContinuousClock.now + .seconds(180)
            // A free-port probe alone cannot authenticate the process after bind. Only
            // our child can enumerate this per-job random encoder alias.
            while true {
                try Task.checkCancellation()
                guard server.isRunning, ContinuousClock.now < deadline else {
                    throw MediaFailure("Managed ComfyUI could not start. Check Media Engines and retry.")
                }
                if let data = try? await call("object_info/CLIPLoader"), data.range(of: Data(encoder.utf8)) != nil { break }
                try await Task.sleep(for: .milliseconds(350))
            }
            let socket = session.webSocketTask(with: URL(string: "ws://127.0.0.1:\(cmd.port)/ws?clientId=\(nonce)")!)
            socket.resume()
            defer { socket.cancel(with: .goingAway, reason: nil) }
            _ = try await call("queue")
            let graph = try request.workflow(encoder: encoder)
            var payload = Data("{\"client_id\":\"\(nonce)\",\"prompt\":".utf8)
            payload.append(graph)
            payload.append(125)
            let reply = try await call("prompt", body: payload)
            guard let obj = try JSONSerialization.jsonObject(with: reply) as? [String: Any],
                  let id = obj["prompt_id"] as? String, UUID(uuidString: id) != nil else { throw LocalAPIError.unavailable }
            progress(0.03)
            let events = Task {
                while !Task.isCancelled {
                    guard let packet = try? await socket.receive() else { return }
                    guard case .string(let text) = packet,
                          let event = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
                          let data = event["data"] as? [String: Any], data["prompt_id"] as? String == id else { continue }
                    if event["type"] as? String == "progress", let value = data["value"] as? Double,
                       let total = data["max"] as? Double, total > 0 {
                        progress(0.08 + 0.80 * value / total)
                    } else if let node = data["node"] as? String {
                        if node == "12" { progress(0.08) }
                        if node == "14" { progress(0.90) }
                        if node == "17" { progress(0.96) }
                    }
                }
            }
            defer { events.cancel() }
            let limit = ContinuousClock.now + .seconds(7200)
            while ContinuousClock.now < limit {
                try await Task.sleep(for: .milliseconds(500))
                let history = try await call("history/" + id)
                guard let rows = try JSONSerialization.jsonObject(with: history) as? [String: Any],
                      let row = rows[id] as? [String: Any] else { continue }
                guard let status = row["status"] as? [String: Any], status["completed"] as? Bool == true,
                      let outputs = row["outputs"] as? [String: Any], let result = outputs["17"] as? [String: Any],
                      let file = result.values.compactMap({ ($0 as? [[String: Any]])?.first?["filename"] as? String }).first,
                      file.range(of: #"^maia_[0-9]+_\.mp4$"#, options: .regularExpression) != nil else {
                    throw MediaFailure("ComfyUI failed to render. Check the weights or try a smaller preset.")
                }
                let url = base.appending(path: "view").appending(queryItems: [.init(name: "filename", value: file), .init(name: "type", value: "output")])
                let (tmp, response) = try await session.download(from: url)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw MediaFailure("Video download failed.") }
                try fm.moveItem(at: tmp, to: output)
                return
            }
            throw MediaFailure("Render timed out after two hours.")
        } onCancel: {
            if server.isRunning { server.terminate() }
        }
    }
}

enum VideoReference {
    static func write(source: CGImageSource?, to url: URL) throws {
        guard let source, let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int, let height = props[kCGImagePropertyPixelHeight] as? Int,
              (1...8192).contains(width), (1...8192).contains(height), width * height <= 25_000_000,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 2048] as CFDictionary),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
            throw MediaFailure("Choose a valid reference image up to 25 megapixels.")
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { throw MediaFailure("Could not save the reference frame.") }
    }
}

import CryptoKit
import Foundation
import Security

/// Active loopback connection established over Google Colab's official SSH-over-WebSocket bridge.
public struct ColabActiveConnection: Equatable, Sendable {
    public let sessionName: String
    public let accelerator: ColabAccelerator
    public let localPort: Int
    public let bearerToken: String
    public let startedAt: Date
    public let storageMode: ColabModelStorageMode

    public init(
        sessionName: String,
        accelerator: ColabAccelerator,
        localPort: Int,
        bearerToken: String,
        startedAt: Date,
        storageMode: ColabModelStorageMode
    ) {
        self.sessionName = sessionName
        self.accelerator = accelerator
        self.localPort = localPort
        self.bearerToken = bearerToken
        self.startedAt = startedAt
        self.storageMode = storageMode
    }

    public var baseURL: URL {
        URL(string: "http://127.0.0.1:\(localPort)")!
    }

    public var v1BaseURL: URL {
        URL(string: "http://127.0.0.1:\(localPort)/v1")!
    }
}

/// Out-of-process controller wrapping Google's official Apache-2.0 `google-colab-cli` and OpenSSH
/// to provision paid Google Colab runtimes, mount Google Drive model cache, upload/start the
/// loopback-only `maia_colab_worker.py` daemon, maintain a single `127.0.0.1` SSH tunnel, and
/// guarantee clean VM teardown (`colab stop`) so idle Compute Units are never leaked.
public actor ColabRuntimeController {
    private var tunnelProcess: Process?
    private var activeConnection: ColabActiveConnection?
    private let session: URLSession

    public init() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpShouldSetCookies = false
        cfg.urlCredentialStorage = nil
        cfg.urlCache = nil
        cfg.connectionProxyDictionary = [:]
        self.session = URLSession(configuration: cfg)
    }

    // MARK: - CLI & Key Discovery (Zero Hardcoded User Paths)

    public nonisolated static func resolveColabCLIExecutable() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [
            "\(home)/.local/bin/colab",
            "\(home)/.maiachat/tools/colab/bin/colab",
            "/opt/homebrew/bin/colab",
            "/usr/local/bin/colab",
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        let envPath = ProcessInfo.processInfo.environment["PATH"] ?? ""
        for dir in envPath.split(separator: ":") {
            let candidate = "\(dir)/colab"
            if FileManager.default.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    public nonisolated static func resolveSSHExecutable() -> String? {
        for path in ["/usr/bin/ssh", "/opt/homebrew/bin/ssh", "/usr/local/bin/ssh"]
        where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    public nonisolated static func resolveSSHKeygenExecutable() -> String? {
        for path in ["/usr/bin/ssh-keygen", "/opt/homebrew/bin/ssh-keygen", "/usr/local/bin/ssh-keygen"]
        where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    /// Resolves an Ed25519 or ECDSA key accepted by Google Colab (`colab ssh` rejects RSA keys).
    public nonisolated static func existingCompatibleSSHKeyPath() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [
            "\(home)/.maiachat/colab/id_ed25519",
            "\(home)/.ssh/id_ed25519",
            "\(home)/.ssh/id_ecdsa",
        ]
        for priv in candidates {
            if FileManager.default.isReadableFile(atPath: priv),
               FileManager.default.isReadableFile(atPath: priv + ".pub") {
                return priv
            }
        }
        return nil
    }

    /// Generates a dedicated passwordless Ed25519 key in `~/.maiachat/colab/id_ed25519` (0600) if none exists.
    public func ensureCompatibleSSHKey() async throws -> String {
        if let existing = Self.existingCompatibleSSHKeyPath() {
            return existing
        }
        guard let keygen = Self.resolveSSHKeygenExecutable() else {
            throw ColabError.tunnelFailed("OpenSSH `ssh-keygen` was not found on this Mac.")
        }
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appending(path: ".maiachat/colab", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let privPath = dir.appending(path: "id_ed25519").path
        let result = try await runProcess(
            executable: keygen,
            arguments: ["-t", "ed25519", "-N", "", "-C", "maiachat-colab", "-f", privPath],
            timeout: 15
        )
        guard result.exitCode == 0 else {
            throw ColabError.tunnelFailed("Could not generate an Ed25519 SSH key for Colab: \(result.combinedOutput)")
        }
        return privPath
    }

    public func inspectCLIStatus() async -> ColabCLIStatus {
        let colabPath = Self.resolveColabCLIExecutable()
        let sshAvailable = Self.resolveSSHExecutable() != nil
        let keyPath = Self.existingCompatibleSSHKeyPath()

        guard let colabPath else {
            return ColabCLIStatus(
                executablePath: nil,
                version: nil,
                latestVersion: nil,
                sshAvailable: sshAvailable,
                sshKeyPath: keyPath
            )
        }

        let res = try? await runProcess(executable: colabPath, arguments: ["version"], timeout: 10)
        let parsed = ColabCLIStatus.parseVersion(res?.combinedOutput ?? "")
        return ColabCLIStatus(
            executablePath: colabPath,
            version: parsed.current,
            latestVersion: parsed.latest,
            sshAvailable: sshAvailable,
            sshKeyPath: keyPath
        )
    }

    /// Installs or upgrades `google-colab-cli` using `uv tool install` (preferred) or `pip3 install --user`.
    public func installOrUpdateCLI() async throws -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let uvCandidates = ["\(home)/.local/bin/uv", "/opt/homebrew/bin/uv", "/usr/local/bin/uv"]
        if let uv = uvCandidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) {
            let res = try await runProcess(
                executable: uv,
                arguments: ["tool", "install", "--upgrade", "google-colab-cli"],
                timeout: 180
            )
            guard res.exitCode == 0 else {
                throw ColabError.commandFailed("`uv tool install google-colab-cli` failed: \(res.combinedOutput.prefix(400))")
            }
            return res.combinedOutput
        }
        let pipCandidates = ["/opt/homebrew/bin/pip3", "/usr/local/bin/pip3", "/usr/bin/pip3"]
        if let pip = pipCandidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) {
            let res = try await runProcess(
                executable: pip,
                arguments: ["install", "--user", "--upgrade", "google-colab-cli"],
                timeout: 180
            )
            guard res.exitCode == 0 else {
                throw ColabError.commandFailed("`pip3 install google-colab-cli` failed: \(res.combinedOutput.prefix(400))")
            }
            return res.combinedOutput
        }
        throw ColabError.commandFailed("Neither `uv` nor `pip3` was found. Install `uv` (`brew install uv`) and retry.")
    }

    // MARK: - Account Balance & Session Discovery

    public func fetchUsage() async throws -> ColabUsageInfo {
        guard let colabPath = Self.resolveColabCLIExecutable() else {
            throw ColabError.cliNotInstalled
        }
        let res = try await runProcess(executable: colabPath, arguments: ["usage"], timeout: 25)
        if let info = ColabUsageInfo.parse(res.combinedOutput) {
            return info
        }
        let lower = res.combinedOutput.lowercased()
        if lower.contains("visit this url") || lower.contains("authorization code") || lower.contains("not authenticated") || lower.contains("401") {
            throw ColabError.authenticationRequired("Sign in with Google Colab to read your Compute Unit balance.")
        }
        throw ColabError.commandFailed("Could not read Colab usage: \(Self.cleanOutput(res.combinedOutput))")
    }

    public func fetchSessions() async throws -> [ColabSessionRecord] {
        guard let colabPath = Self.resolveColabCLIExecutable() else {
            throw ColabError.cliNotInstalled
        }
        let res = try await runProcess(executable: colabPath, arguments: ["sessions"], timeout: 25)
        let lower = res.combinedOutput.lowercased()
        if lower.contains("visit this url") || lower.contains("authorization code") {
            throw ColabError.authenticationRequired("Sign in with Google Colab first.")
        }
        return ColabSessionRecord.parseList(res.combinedOutput)
    }

    /// Generates a cryptographically strong 256-bit bearer token (ASCII URL-safe, no spaces).
    public nonisolated static func generateSessionToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    // MARK: - Full Runtime Lifecycle (Provision -> Drive Mount -> Upload Worker -> SSH Tunnel -> Ready)

    public func startRuntime(
        config rawConfig: ColabRuntimeConfiguration,
        huggingFaceToken: String?,
        onProgress: @Sendable (String) -> Void
    ) async throws -> ColabActiveConnection {
        let config = rawConfig.normalized()
        try config.validateForStart()

        guard let colabPath = Self.resolveColabCLIExecutable() else {
            throw ColabError.cliNotInstalled
        }
        guard let sshPath = Self.resolveSSHExecutable() else {
            throw ColabError.tunnelFailed("OpenSSH (`/usr/bin/ssh`) is required for loopback port forwarding.")
        }

        // 1. Enforce Google Colab ToS paid balance rule BEFORE creating any SSH/inference runtime.
        onProgress("Verifying paid Colab Compute Unit balance…")
        let usage = try await fetchUsage()
        guard usage.meetsPaidToSRequirement else {
            throw ColabError.paidBalanceRequired(currentBalance: usage.currentBalance)
        }

        // 2. Ensure Ed25519 SSH key exists (Colab rejects RSA keys).
        onProgress("Checking Ed25519 SSH key…")
        let sshKeyPath = try await ensureCompatibleSSHKey()

        // 3. Reuse existing session if already running, or allocate a new one with optional GPU fallback.
        let existingSessions = (try? await fetchSessions()) ?? []
        var chosenAccelerator = config.accelerator
        if existingSessions.contains(where: { $0.name == config.sessionName }) {
            onProgress("Reusing active Colab session “\(config.sessionName)”…")
        } else {
            let candidates = config.enableGPUFallback
                ? ColabAccelerator.fallbackOrder(startingWith: config.accelerator)
                : [config.accelerator]
            var allocated = false
            var lastError = ""
            for candidate in candidates {
                onProgress("Allocating Colab \(candidate.displayName) runtime…")
                var args = ["new", "-s", config.sessionName]
                args.append(contentsOf: candidate.cliArguments(highMem: config.highMemory))
                let res = try await runProcess(executable: colabPath, arguments: args, timeout: 150)
                if res.exitCode == 0 {
                    chosenAccelerator = candidate
                    allocated = true
                    break
                }
                lastError = Self.cleanOutput(res.combinedOutput)
            }
            guard allocated else {
                throw ColabError.runtimeAllocationFailed(
                    "Could not allocate Colab \(config.accelerator.displayName) runtime: \(lastError)"
                )
            }
        }

        // 4. Mount Google Drive if persistent Drive model cache is enabled.
        if config.storageMode == .googleDriveCache {
            onProgress("Mounting Google Drive cache at /content/drive…")
            let mountRes = try? await runProcess(
                executable: colabPath,
                arguments: ["drivemount", "-s", config.sessionName, "/content/drive"],
                timeout: 60
            )
            if mountRes?.exitCode != 0 {
                onProgress("Google Drive mount unavailable in headless mode — falling back to fast VM SSD cache.")
            }
        }

        // 5. Upload worker script & private 0600 env config with random 256-bit Bearer token.
        let sessionToken = Self.generateSessionToken()
        let tempDir = FileManager.default.temporaryDirectory
            .appending(path: "maiachat-colab-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let localScript = tempDir.appending(path: "maia_colab_worker.py")
        try Data(ColabWorkerScript.source.utf8).write(to: localScript, options: .atomic)

        var envPayload: [String: Any] = [
            "token": sessionToken,
            "workload_mode": config.workloadMode.rawValue,
            "llm_backend": config.llmBackend.rawValue,
            "chat_model": config.chatModelRepoID.trimmingCharacters(in: .whitespacesAndNewlines),
            "image_model": config.imageModelRepoID.trimmingCharacters(in: .whitespacesAndNewlines),
            "video_model": config.videoModelRepoID.trimmingCharacters(in: .whitespacesAndNewlines),
            "storage_mode": config.storageMode.rawValue,
            "drive_folder": config.driveFolderName,
        ]
        if let hf = huggingFaceToken?.trimmingCharacters(in: .whitespacesAndNewlines), !hf.isEmpty {
            envPayload["hf_token"] = hf
        }
        let localEnv = tempDir.appending(path: "maia_colab_env.json")
        let envData = try JSONSerialization.data(withJSONObject: envPayload)
        try envData.write(to: localEnv, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: localEnv.path)

        onProgress("Uploading MaiaChat loopback worker to Colab VM…")
        let upScript = try await runProcess(
            executable: colabPath,
            arguments: ["upload", "-s", config.sessionName, localScript.path, ColabWorkerScript.remoteScriptPath],
            timeout: 45
        )
        guard upScript.exitCode == 0 else {
            throw ColabError.workerBootstrapFailed("Failed to upload worker script: \(Self.cleanOutput(upScript.combinedOutput))")
        }
        let upEnv = try await runProcess(
            executable: colabPath,
            arguments: ["upload", "-s", config.sessionName, localEnv.path, ColabWorkerScript.remoteEnvPath],
            timeout: 45
        )
        guard upEnv.exitCode == 0 else {
            throw ColabError.workerBootstrapFailed("Failed to upload session config: \(Self.cleanOutput(upEnv.combinedOutput))")
        }

        // 6. Launch worker detached on 127.0.0.1:8090 via `colab exec`.
        onProgress("Starting loopback worker daemon on Colab GPU…")
        let launchCode = """
        import os, subprocess, time
        os.chmod('\(ColabWorkerScript.remoteEnvPath)', 0o600)
        subprocess.run(['pkill', '-f', 'maia_colab_worker.py'], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        time.sleep(0.3)
        fh = open('\(ColabWorkerScript.remoteLogPath)', 'ab')
        subprocess.Popen(
            ['python3', '\(ColabWorkerScript.remoteScriptPath)'],
            stdout=fh,
            stderr=subprocess.STDOUT,
            start_new_session=True,
        )
        print('MAIA_WORKER_STARTED')
        """
        let launchRes = try await runProcess(
            executable: colabPath,
            arguments: ["exec", "-s", config.sessionName, "--timeout", "45"],
            stdinText: launchCode,
            timeout: 60
        )
        guard launchRes.exitCode == 0 || launchRes.combinedOutput.contains("MAIA_WORKER_STARTED") else {
            throw ColabError.workerBootstrapFailed("Failed to start Colab worker: \(Self.cleanOutput(launchRes.combinedOutput))")
        }

        // 7. Open a single multiplexed 127.0.0.1 SSH port-forward through official `colab ssh --proxy-mode`.
        onProgress("Opening private 127.0.0.1 SSH tunnel…")
        stopTunnelOnly()
        let tunnelPort = config.localTunnelPort
        let proxyCmd = "\(Self.shellQuote(colabPath)) ssh --proxy-mode -s \(Self.shellQuote(config.sessionName)) -i \(Self.shellQuote(sshKeyPath))"
        let proc = Process()
        proc.executableURL = URL(filePath: sshPath)
        proc.arguments = [
            "-N",
            "-T",
            "-i", sshKeyPath,
            "-o", "ProxyCommand=\(proxyCmd)",
            "-o", "StrictHostKeyChecking=no",
            "-o", "UserKnownHostsFile=/dev/null",
            "-o", "ExitOnForwardFailure=yes",
            "-o", "ServerAliveInterval=20",
            "-o", "ServerAliveCountMax=3",
            "-L", "127.0.0.1:\(tunnelPort):127.0.0.1:\(ColabWorkerScript.remotePort)",
            "root@colab-\(config.sessionName)",
        ]
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        try proc.run()
        tunnelProcess = proc

        let connection = ColabActiveConnection(
            sessionName: config.sessionName,
            accelerator: chosenAccelerator,
            localPort: tunnelPort,
            bearerToken: sessionToken,
            startedAt: Date(),
            storageMode: config.storageMode
        )

        // 8. Wait for `/v1/status` over 127.0.0.1 tunnel.
        onProgress("Waiting for Colab GPU worker handshake…")
        var verified = false
        for _ in 0..<25 {
            if !proc.isRunning {
                break
            }
            if (try? await fetchWorkerStatus(connection: connection)) != nil {
                verified = true
                break
            }
            try await Task.sleep(for: .seconds(1))
        }
        guard verified else {
            stopTunnelOnly()
            throw ColabError.tunnelFailed(
                "Could not reach Colab worker over 127.0.0.1:\(tunnelPort). Ensure your Google Colab account has a positive Compute Unit balance and SSH is permitted."
            )
        }

        activeConnection = connection
        return connection
    }

    public func stopTunnelOnly() {
        if let proc = tunnelProcess, proc.isRunning {
            proc.terminate()
        }
        tunnelProcess = nil
        activeConnection = nil
    }

    /// Tears down the local SSH tunnel AND calls `colab stop -s <session>` to halt Compute Unit billing.
    public func stopRuntime(sessionName: String) async throws {
        stopTunnelOnly()
        guard let colabPath = Self.resolveColabCLIExecutable(),
              ColabValidation.isValidSessionName(sessionName) else {
            return
        }
        let res = try await runProcess(
            executable: colabPath,
            arguments: ["stop", "-s", sessionName],
            timeout: 30
        )
        if res.exitCode != 0 && !res.combinedOutput.lowercased().contains("not found") && !res.combinedOutput.lowercased().contains("no session") {
            throw ColabError.commandFailed("`colab stop` reported: \(Self.cleanOutput(res.combinedOutput))")
        }
    }

    /// Synchronous best-effort cleanup for `NSApplicationDelegate.applicationWillTerminate`.
    public func stopSyncOnTermination(sessionName: String?, keepRemoteRunning: Bool) async {
        stopTunnelOnly()
        if !keepRemoteRunning, let name = sessionName, ColabValidation.isValidSessionName(name) {
            try? await stopRuntime(sessionName: name)
        }
    }

    // MARK: - Authenticated Loopback Worker RPCs

    public func fetchWorkerStatus(connection: ColabActiveConnection) async throws -> ColabWorkerStatus {
        let data = try await workerRequest(connection: connection, path: "status", method: "GET", timeout: 10)
        return try JSONDecoder().decode(ColabWorkerStatus.self, from: data)
    }

    public func loadModel(
        connection: ColabActiveConnection,
        repoID: String,
        modality: ColabModelModality,
        saveToDrive: Bool
    ) async throws -> ColabModelDownloadJob {
        guard ColabValidation.isValidHuggingFaceRepoID(repoID) else {
            throw ColabError.invalidConfiguration("Enter a valid Hugging Face repo ID (e.g. Qwen/Qwen3-14B).")
        }
        let body: [String: Any] = [
            "repoID": repoID.trimmingCharacters(in: .whitespacesAndNewlines),
            "modality": modality.rawValue,
            "saveToDrive": saveToDrive,
        ]
        let data = try await workerRequest(connection: connection, path: "colab/models/load", method: "POST", body: body, timeout: 30)
        return try JSONDecoder().decode(ColabModelDownloadJob.self, from: data)
    }

    public func pollDownloadJob(connection: ColabActiveConnection, jobID: String) async throws -> ColabModelDownloadJob {
        let data = try await workerRequest(connection: connection, path: "colab/models/jobs/\(jobID)", method: "GET", timeout: 10)
        return try JSONDecoder().decode(ColabModelDownloadJob.self, from: data)
    }

    public func syncModelsToDrive(connection: ColabActiveConnection) async throws -> Bool {
        struct Response: Decodable { let ok: Bool }
        let data = try await workerRequest(connection: connection, path: "colab/drive/sync", method: "POST", body: [:], timeout: 300)
        return (try? JSONDecoder().decode(Response.self, from: data).ok) ?? false
    }

    public func executePython(
        connection: ColabActiveConnection,
        code: String,
        timeoutSeconds: Int = 120
    ) async throws -> ColabPythonExecutionResult {
        let body: [String: Any] = ["code": code, "timeoutSeconds": timeoutSeconds]
        let data = try await workerRequest(
            connection: connection,
            path: "colab/exec",
            method: "POST",
            body: body,
            timeout: TimeInterval(timeoutSeconds + 15)
        )
        return try JSONDecoder().decode(ColabPythonExecutionResult.self, from: data)
    }

    private func workerRequest(
        connection: ColabActiveConnection,
        path: String,
        method: String,
        body: [String: Any]? = nil,
        timeout: TimeInterval
    ) async throws -> Data {
        var req = URLRequest(url: connection.v1BaseURL.appending(path: path), timeoutInterval: timeout)
        req.httpMethod = method
        req.setValue("Bearer \(connection.bearerToken)", forHTTPHeaderField: "Authorization")
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            let msg = String(decoding: data.prefix(300), as: UTF8.self)
            throw ColabError.commandFailed("Colab worker returned HTTP \(code): \(msg)")
        }
        return data
    }

    // MARK: - Subprocess Helper

    private struct ProcessOutput: Sendable {
        let exitCode: Int32
        let stdout: String
        let stderr: String
        var combinedOutput: String {
            [stdout, stderr].filter { !$0.isEmpty }.joined(separator: "\n")
        }
    }

    private func runProcess(
        executable: String,
        arguments: [String],
        stdinText: String? = nil,
        timeout: TimeInterval
    ) async throws -> ProcessOutput {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let result = try Self.runProcessSync(
                        executable: executable,
                        arguments: arguments,
                        stdinText: stdinText,
                        timeout: timeout
                    )
                    continuation.resume(returning: result)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private nonisolated static func runProcessSync(
        executable: String,
        arguments: [String],
        stdinText: String? = nil,
        timeout: TimeInterval
    ) throws -> ProcessOutput {
        let process = Process()
        process.executableURL = URL(filePath: executable)
        process.arguments = arguments

        // Preserve PATH with user tool dirs so `colab` / `uv` / `python3` always resolve cleanly.
        var env = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let extra = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]
        let currentPath = env["PATH"] ?? ""
        env["PATH"] = (extra + [currentPath]).filter { !$0.isEmpty }.joined(separator: ":")
        process.environment = env

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        if let stdinText {
            let inPipe = Pipe()
            process.standardInput = inPipe
            try process.run()
            if let data = stdinText.data(using: .utf8) {
                inPipe.fileHandleForWriting.write(data)
            }
            try? inPipe.fileHandleForWriting.close()
        } else {
            // Never inherit parent stdin: prevents interactive OAuth prompts from hanging until timeout.
            process.standardInput = FileHandle.nullDevice
            try process.run()
        }

        let outBox = LockedData()
        let errBox = LockedData()
        let group = DispatchGroup()

        group.enter()
        DispatchQueue.global(qos: .utility).async {
            outBox.set(outPipe.fileHandleForReading.readDataToEndOfFile())
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .utility).async {
            errBox.set(errPipe.fileHandleForReading.readDataToEndOfFile())
            group.leave()
        }

        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        if finished.wait(timeout: .now() + timeout) == .timedOut {
            if process.isRunning { process.terminate() }
            _ = finished.wait(timeout: .now() + 2)
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
        _ = group.wait(timeout: .now() + 3)

        return ProcessOutput(
            exitCode: process.terminationStatus,
            stdout: String(decoding: outBox.get(), as: UTF8.self),
            stderr: String(decoding: errBox.get(), as: UTF8.self)
        )
    }

    private final class LockedData: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        func set(_ newValue: Data) { lock.lock(); data = newValue; lock.unlock() }
        func get() -> Data { lock.lock(); defer { lock.unlock() }; return data }
    }

    private nonisolated static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private nonisolated static func cleanOutput(_ raw: String) -> String {
        raw.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("[colab]") }
            .prefix(4)
            .joined(separator: " ")
    }
}

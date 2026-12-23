import Darwin
import Foundation
import os

/// Health status of a local `dexter-server` instance.
public struct DexterHealthStatus: Equatable, Sendable {
    public let healthy: Bool
    public let host: String
    public let port: Int
    public let webSocketURL: String
    public let message: String

    public init(healthy: Bool, host: String, port: Int, message: String) {
        self.healthy = healthy
        self.host = host
        self.port = port
        self.webSocketURL = "ws://\(host):\(port)/ws"
        self.message = message
    }
}

/// Lifecycle state returned when ensuring `dexter-server` is running.
public struct DexterServerStatus: Equatable, Sendable {
    public let running: Bool
    public let host: String
    public let port: Int
    public let processIdentifier: Int32?
    public let message: String

    public init(
        running: Bool,
        host: String,
        port: Int,
        processIdentifier: Int32?,
        message: String
    ) {
        self.running = running
        self.host = host
        self.port = port
        self.processIdentifier = processIdentifier
        self.message = message
    }
}

/// Stop condition passed to Dexter-1's System-1 pointer execution loop.
public enum DexterPointerEndMode: String, Codable, Hashable, Sendable {
    /// Stops after the first button release or timeout (best for clicks).
    case release
    /// Runs until Dexter predicts `complete`/`impossible` or timeout (best for drags/scrolls).
    case status
}

/// Structured result from a safety-gated Dexter-1 mouse action.
public struct DexterMouseActionResult: Equatable, Sendable {
    public let ok: Bool
    public let message: String
    public let blockedBySafety: Bool
    public let requiresConfirmation: Bool
    public let confirmationReasons: [String]
    public let missingPermission: Bool
    public let elapsedMs: Double?

    public init(
        ok: Bool,
        message: String,
        blockedBySafety: Bool = false,
        requiresConfirmation: Bool = false,
        confirmationReasons: [String] = [],
        missingPermission: Bool = false,
        elapsedMs: Double? = nil
    ) {
        self.ok = ok
        self.message = message
        self.blockedBySafety = blockedBySafety
        self.requiresConfirmation = requiresConfirmation
        self.confirmationReasons = confirmationReasons
        self.missingPermission = missingPermission
        self.elapsedMs = elapsedMs
    }
}

/// Dynamic runtime configuration & lifecycle manager for isolated local `Steelman-Labs/dexter` (`Dexter-1 0.8B` MLX).
/// All paths resolve dynamically from `FileManager.default.homeDirectoryForCurrentUser` / environment variables
/// so MaiaChat remains 100% portable across any Apple Silicon Mac.
public final class DexterBridge: Sendable {
    public static let defaultHost = "127.0.0.1"
    public static let defaultPort = 8765
    public static let modelRepoID = "SteelmanLabs/Dexter-1-0.8B"
    public static let repositoryURL = "https://github.com/Steelman-Labs/dexter"

    public static var defaultInstallRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: ".maiachat/tools/dexter", directoryHint: .isDirectory)
    }

    private struct ManagedServerState: Sendable {
        var pid: Int32?
        var host: String
        var port: Int
    }

    public let installRoot: URL
    private let keyboardBridge: MacKeyboardBridge
    private let serverState: OSAllocatedUnfairLock<ManagedServerState>

    public init(
        installRoot: URL = DexterBridge.defaultInstallRoot,
        keyboardBridge: MacKeyboardBridge = MacKeyboardBridge()
    ) {
        self.installRoot = installRoot
        self.keyboardBridge = keyboardBridge
        self.serverState = OSAllocatedUnfairLock(
            initialState: ManagedServerState(pid: nil, host: Self.defaultHost, port: Self.defaultPort)
        )
    }

    // MARK: - Dynamic Runtime & Storage Discovery

    /// Detects the `uv` executable across common user-local, Homebrew, and `$PATH` locations.
    public static func detectUVExecutable(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        var candidates: [String] = [
            "\(home)/.local/bin/uv",
            "\(home)/.cargo/bin/uv",
            "/opt/homebrew/bin/uv",
            "/usr/local/bin/uv",
            "/usr/bin/uv",
        ]
        if let pathEnv = environment["PATH"] {
            for dir in pathEnv.split(separator: ":") {
                candidates.append(String(dir) + "/uv")
            }
        }
        var seen = Set<String>()
        for path in candidates where seen.insert(path).inserted {
            if fm.isExecutableFile(atPath: path) {
                return URL(fileURLWithPath: path)
            }
        }
        return nil
    }

    /// Resolves `HF_HOME` dynamically:
    /// 1. Explicit `HF_HOME` in `environment` if non-empty.
    /// 2. `~/AI-Models/hf-cache` when the unified `~/AI-Models` directory exists on the user's Mac.
    /// 3. Standard Hugging Face cache fallback `~/.cache/huggingface`.
    public static func resolvedHFHome(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        if let raw = environment["HF_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            let expanded = (raw as NSString).expandingTildeInPath
            return URL(fileURLWithPath: expanded, isDirectory: true)
        }
        let unifiedModelsRoot = homeDirectory.appending(path: "AI-Models", directoryHint: .isDirectory)
        let unifiedHFCache = unifiedModelsRoot.appending(path: "hf-cache", directoryHint: .isDirectory)
        if FileManager.default.fileExists(atPath: unifiedModelsRoot.path) {
            return unifiedHFCache
        }
        return homeDirectory.appending(path: ".cache/huggingface", directoryHint: .isDirectory)
    }

    /// Returns the isolated `dexter-server` executable inside `<installRoot>/server/.venv/bin/dexter-server` if installed.
    public func detectServerExecutable() -> URL? {
        let candidate = installRoot
            .appending(path: "server/.venv/bin/dexter-server", directoryHint: .notDirectory)
        return FileManager.default.isExecutableFile(atPath: candidate.path) ? candidate : nil
    }

    /// Returns the isolated client Python interpreter inside `<installRoot>/.venv/bin/python` if installed.
    public func detectClientPython() -> URL? {
        let candidate = installRoot
            .appending(path: ".venv/bin/python", directoryHint: .notDirectory)
        return FileManager.default.isExecutableFile(atPath: candidate.path) ? candidate : nil
    }

    /// Returns `true` when the isolated Dexter runtime (server venv + repository) is installed on disk.
    public var isRuntimeInstalled: Bool {
        detectServerExecutable() != nil
    }

    /// Portable 1-click shell installer script for any Apple Silicon Mac (zero hardcoded usernames).
    public static func installRuntimeScript() -> String {
        """
        #!/usr/bin/env bash
        set -euo pipefail

        DEXTER_ROOT="$HOME/.maiachat/tools/dexter"
        if [ -z "${HF_HOME:-}" ]; then
          if [ -d "$HOME/AI-Models" ]; then
            export HF_HOME="$HOME/AI-Models/hf-cache"
          else
            export HF_HOME="$HOME/.cache/huggingface"
          fi
        fi
        mkdir -p "$HOME/.maiachat/tools" "$HF_HOME"

        if ! command -v uv >/dev/null 2>&1; then
          echo "Installing uv package manager..."
          curl -LsSf https://astral.sh/uv/install.sh | sh
          export PATH="$HOME/.local/bin:$PATH"
        fi

        if [ -d "$DEXTER_ROOT/.git" ]; then
          echo "Updating Dexter repository in $DEXTER_ROOT..."
          git -C "$DEXTER_ROOT" pull --ff-only
        else
          echo "Cloning Steelman-Labs/dexter into $DEXTER_ROOT..."
          git clone --depth 1 \(Self.repositoryURL) "$DEXTER_ROOT"
        fi

        echo "Syncing Dexter client & protocol packages (Python 3.13)..."
        (cd "$DEXTER_ROOT" && uv sync --python 3.13 --all-packages)

        echo "Syncing Dexter MLX server packages (Python 3.13)..."
        (cd "$DEXTER_ROOT/server" && uv sync --python 3.13)

        echo "Dexter-1 runtime installed cleanly at $DEXTER_ROOT (HF_HOME=$HF_HOME)."
        """
    }

    // MARK: - Server Lifecycle & Health Check

    /// Checks whether `dexter-server` is listening on `host:port` using a fast, non-destructive TCP probe
    /// (avoids occupying Dexter's single active WebSocket client slot).
    public func healthCheck(
        host: String = DexterBridge.defaultHost,
        port: Int = DexterBridge.defaultPort,
        timeoutSeconds: TimeInterval = 2.0
    ) async -> DexterHealthStatus {
        let clampedTimeout = max(0.2, min(timeoutSeconds, 10.0))
        let reachable = await Task.detached(priority: .utility) {
            Self.probeTCPPort(host: host, port: port, timeoutSeconds: clampedTimeout)
        }.value

        if reachable {
            return DexterHealthStatus(
                healthy: true,
                host: host,
                port: port,
                message: "Dexter-1 MLX server reachable at ws://\(host):\(port)/ws."
            )
        }
        return DexterHealthStatus(
            healthy: false,
            host: host,
            port: port,
            message: "Dexter-1 server is not listening on \(host):\(port)."
        )
    }

    /// Starts `dexter-server serve --host <host> --port <port> --device mlx` if not already listening.
    public func ensureServerRunning(
        port: Int = DexterBridge.defaultPort,
        host: String = DexterBridge.defaultHost,
        startupTimeoutSeconds: TimeInterval = 45.0
    ) async -> DexterServerStatus {
        let preCheck = await healthCheck(host: host, port: port, timeoutSeconds: 1.0)
        if preCheck.healthy {
            let pid = serverState.withLock { $0.pid }
            return DexterServerStatus(
                running: true,
                host: host,
                port: port,
                processIdentifier: pid,
                message: "Dexter-1 server already running on \(host):\(port)."
            )
        }

        let serverDir = installRoot.appending(path: "server", directoryHint: .isDirectory)
        let serverExe = detectServerExecutable()
        let uvExe = Self.detectUVExecutable()

        guard serverExe != nil || (uvExe != nil && FileManager.default.fileExists(atPath: serverDir.path)) else {
            return DexterServerStatus(
                running: false,
                host: host,
                port: port,
                processIdentifier: nil,
                message: "Dexter runtime is not installed at \(installRoot.path). Run DexterBridge.installRuntimeScript() to install."
            )
        }

        var env = ProcessInfo.processInfo.environment
        let hfHome = Self.resolvedHFHome(environment: env)
        try? FileManager.default.createDirectory(at: hfHome, withIntermediateDirectories: true)
        env["HF_HOME"] = hfHome.path
        let homeBin = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".local/bin").path
        env["PATH"] = "\(homeBin):/opt/homebrew/bin:/usr/local/bin:" + (env["PATH"] ?? "/usr/bin:/bin")

        let process = Process()
        process.currentDirectoryURL = serverDir
        process.environment = env
        if let serverExe {
            process.executableURL = serverExe
            process.arguments = ["serve", "--host", host, "--port", String(port), "--device", "mlx"]
        } else if let uvExe {
            process.executableURL = uvExe
            process.arguments = ["run", "dexter-server", "serve", "--host", host, "--port", String(port), "--device", "mlx"]
        }

        let logPipe = Pipe()
        process.standardOutput = logPipe
        process.standardError = logPipe

        do {
            try process.run()
        } catch {
            return DexterServerStatus(
                running: false,
                host: host,
                port: port,
                processIdentifier: nil,
                message: "Failed to launch dexter-server: \(error.localizedDescription)"
            )
        }

        let launchedPID = process.processIdentifier
        serverState.withLock { state in
            state.pid = launchedPID
            state.host = host
            state.port = port
        }

        let deadline = Date().addingTimeInterval(max(3.0, startupTimeoutSeconds))
        while Date() < deadline {
            if !process.isRunning {
                let errData = logPipe.fileHandleForReading.readDataToEndOfFile()
                let tail = String(data: errData, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .suffix(500) ?? ""
                serverState.withLock { $0.pid = nil }
                return DexterServerStatus(
                    running: false,
                    host: host,
                    port: port,
                    processIdentifier: nil,
                    message: "dexter-server exited prematurely (code \(process.terminationStatus)): \(tail)"
                )
            }
            let check = await healthCheck(host: host, port: port, timeoutSeconds: 0.5)
            if check.healthy {
                return DexterServerStatus(
                    running: true,
                    host: host,
                    port: port,
                    processIdentifier: launchedPID,
                    message: "Started Dexter-1 MLX server (PID \(launchedPID)) on ws://\(host):\(port)/ws."
                )
            }
            try? await Task.sleep(for: .milliseconds(350))
        }

        await stopServer()
        return DexterServerStatus(
            running: false,
            host: host,
            port: port,
            processIdentifier: nil,
            message: "Timed out after \(Int(startupTimeoutSeconds))s waiting for dexter-server on \(host):\(port)."
        )
    }

    /// Gracefully stops the managed `dexter-server` process (`SIGTERM`, escalating to `SIGKILL` after 3s).
    public func stopServer() async {
        let pidToStop = serverState.withLock { state -> Int32? in
            let current = state.pid
            state.pid = nil
            return current
        }
        guard let pid = pidToStop, pid > 0 else { return }

        _ = Darwin.kill(pid, SIGTERM)
        let deadline = Date().addingTimeInterval(3.0)
        while Date() < deadline {
            if Darwin.kill(pid, 0) != 0 {
                return
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        _ = Darwin.kill(pid, SIGKILL)
    }

    // MARK: - Safety-Gated Mouse Execution

    /// Executes one atomic Dexter-1 System-1 mouse gesture after enforcing `ComputerUseSafetyGuard`,
    /// `PanicStop`, per-turn action budget, and macOS Accessibility + Screen Recording permissions.
    public func executeMouseAction(
        instruction: String,
        targetApp: String?,
        targetBundleID: String? = nil,
        scope: ComputerControlScope? = nil,
        safetyGuard: ComputerUseSafetyGuard = .shared,
        userConfirmedSensitive: Bool = false,
        port: Int = DexterBridge.defaultPort,
        host: String = DexterBridge.defaultHost,
        endMode: DexterPointerEndMode = .release,
        timeoutSeconds: TimeInterval? = nil
    ) async -> DexterMouseActionResult {
        let decision = safetyGuard.evaluateAction(
            instruction: instruction,
            targetAppName: targetApp,
            targetBundleID: targetBundleID,
            scope: scope,
            userConfirmedSensitive: userConfirmedSensitive
        )

        switch decision {
        case .blocked(let reason):
            return DexterMouseActionResult(
                ok: false,
                message: reason,
                blockedBySafety: true
            )
        case .requiresConfirmation(let reasons):
            return DexterMouseActionResult(
                ok: false,
                message: "Action requires explicit user confirmation before executing (\(reasons.joined(separator: ", "))).",
                requiresConfirmation: true,
                confirmationReasons: reasons
            )
        case .allow:
            break
        }

        let permissions = keyboardBridge.permissionStatus()
        guard permissions.allGranted else {
            return DexterMouseActionResult(
                ok: false,
                message: permissions.actionableGuidance ?? "Missing macOS Accessibility or Screen Recording permission.",
                missingPermission: true
            )
        }

        guard let clientPython = detectClientPython() else {
            return DexterMouseActionResult(
                ok: false,
                message: "Dexter client Python environment not found at \(installRoot.path)/.venv/bin/python. Install via DexterBridge.installRuntimeScript()."
            )
        }

        guard safetyGuard.consumeActionBudget() else {
            return DexterMouseActionResult(
                ok: false,
                message: "Computer-Use action rejected because Panic-Stop is active or per-turn action budget was exhausted.",
                blockedBySafety: true
            )
        }

        if let targetApp, !targetApp.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let focusResult = keyboardBridge.focusApp(named: targetApp)
            if !focusResult.ok {
                return DexterMouseActionResult(
                    ok: false,
                    message: "Aborted mouse action: \(focusResult.message)"
                )
            }
        }

        let serverStatus = await ensureServerRunning(port: port, host: host)
        guard serverStatus.running else {
            return DexterMouseActionResult(ok: false, message: serverStatus.message)
        }

        let effectiveTimeout = max(1.0, min(timeoutSeconds ?? safetyGuard.actionTimeoutSeconds, safetyGuard.actionTimeoutSeconds))
        let start = Date()

        return await runDexterPointerHelper(
            clientPython: clientPython,
            instruction: instruction,
            wsURL: "ws://\(host):\(port)/ws",
            endMode: endMode,
            timeoutSeconds: effectiveTimeout,
            safetyGuard: safetyGuard,
            startTime: start
        )
    }

    // MARK: - Helpers

    private func runDexterPointerHelper(
        clientPython: URL,
        instruction: String,
        wsURL: String,
        endMode: DexterPointerEndMode,
        timeoutSeconds: TimeInterval,
        safetyGuard: ComputerUseSafetyGuard,
        startTime: Date
    ) async -> DexterMouseActionResult {
        let helperCode = """
        import json, sys, time
        from dexter_client.session import Backend, KeyStatus, ScreenLock, SessionHost
        from dexter_client.setup import ServerAddress

        ws_url = sys.argv[1]
        instruction = sys.argv[2]
        end_mode = sys.argv[3]
        timeout_s = float(sys.argv[4])

        backend = Backend(ServerAddress(url=ws_url), KeyStatus(present=False))
        host = SessionHost(backend, ScreenLock())
        try:
            host.open_session()
            result = host.player.act([{"tool": "pointer", "instruction": instruction, "end": end_mode, "timeout_s": timeout_s}])
            print(json.dumps({"ok": True, "result": str(result)}))
        finally:
            host.close_session()
        """

        var env = ProcessInfo.processInfo.environment
        env["HF_HOME"] = Self.resolvedHFHome(environment: env).path

        let process = Process()
        process.currentDirectoryURL = installRoot
        process.environment = env
        process.executableURL = clientPython
        process.arguments = ["-c", helperCode, wsURL, instruction, endMode.rawValue, String(format: "%.2f", timeoutSeconds)]

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        do {
            try process.run()
        } catch {
            return DexterMouseActionResult(
                ok: false,
                message: "Failed to invoke Dexter pointer client: \(error.localizedDescription)"
            )
        }

        let hardDeadline = Date().addingTimeInterval(timeoutSeconds + 5.0)
        while process.isRunning {
            if safetyGuard.isPanicked {
                process.interrupt()
                try? await Task.sleep(for: .milliseconds(150))
                if process.isRunning { process.terminate() }
                return DexterMouseActionResult(
                    ok: false,
                    message: "Dexter mouse action aborted immediately by Panic-Stop.",
                    blockedBySafety: true,
                    elapsedMs: Date().timeIntervalSince(startTime) * 1000.0
                )
            }
            if Date() > hardDeadline {
                process.terminate()
                return DexterMouseActionResult(
                    ok: false,
                    message: "Dexter mouse action timed out after \(Int(timeoutSeconds))s.",
                    elapsedMs: Date().timeIntervalSince(startTime) * 1000.0
                )
            }
            try? await Task.sleep(for: .milliseconds(50))
        }

        let elapsedMs = Date().timeIntervalSince(startTime) * 1000.0
        let outText = String(data: stdoutPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let errText = String(data: stderrPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        if process.terminationStatus == 0 {
            return DexterMouseActionResult(
                ok: true,
                message: outText.isEmpty ? "Completed Dexter pointer gesture." : outText,
                elapsedMs: elapsedMs
            )
        }

        let detail = errText.isEmpty ? outText : errText
        return DexterMouseActionResult(
            ok: false,
            message: "Dexter pointer action failed (exit \(process.terminationStatus)): \(detail.suffix(400))",
            elapsedMs: elapsedMs
        )
    }

    private static func probeTCPPort(host: String, port: Int, timeoutSeconds: TimeInterval) -> Bool {
        guard port > 0 && port <= 65535 else { return false }

        var hints = addrinfo(
            ai_flags: 0,
            ai_family: AF_UNSPEC,
            ai_socktype: SOCK_STREAM,
            ai_protocol: IPPROTO_TCP,
            ai_addrlen: 0,
            ai_canonname: nil,
            ai_addr: nil,
            ai_next: nil
        )
        var result: UnsafeMutablePointer<addrinfo>?
        let status = getaddrinfo(host, String(port), &hints, &result)
        guard status == 0, let firstAddr = result else { return false }
        defer { freeaddrinfo(firstAddr) }

        var ptr: UnsafeMutablePointer<addrinfo>? = firstAddr
        while let current = ptr {
            let fd = Darwin.socket(current.pointee.ai_family, current.pointee.ai_socktype, current.pointee.ai_protocol)
            if fd >= 0 {
                defer { Darwin.close(fd) }
                let flags = fcntl(fd, F_GETFL, 0)
                _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)

                let connectRes = Darwin.connect(fd, current.pointee.ai_addr, current.pointee.ai_addrlen)
                if connectRes == 0 {
                    return true
                }
                if errno == EINPROGRESS {
                    var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                    let pollMs = Int32(max(100, Int(timeoutSeconds * 1000.0)))
                    if Darwin.poll(&pfd, 1, pollMs) > 0 {
                        var soError: Int32 = 0
                        var len = socklen_t(MemoryLayout<Int32>.size)
                        if getsockopt(fd, SOL_SOCKET, SO_ERROR, &soError, &len) == 0 && soError == 0 {
                            return true
                        }
                    }
                }
            }
            ptr = current.pointee.ai_next
        }
        return false
    }
}

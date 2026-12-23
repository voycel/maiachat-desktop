import Darwin
import Foundation
import os

/// Native macOS runtime lifecycle manager and safety-gated HTTPS client for NVIDIA NOCA
/// (`computer_controller`, `browser_controller`, and optional `terminal_controller`).
///
/// Installs cleanly into `~/.maiachat/tools/noca/` (100% portable, zero hardcoded usernames),
/// binds strictly to `127.0.0.1` on non-colliding ports (`18800 / 18801 / 18802`) with mandatory
/// local TLS + bearer auth, and enforces `ComputerUseSafetyGuard` on every mutating call.
public final class NOCABridge: Sendable {
    public static let shared = NOCABridge()
    public static let repositoryURL = "https://github.com/NVIDIA/NOCA.git"
    public static let pinnedPythonVersion = "3.12"

    public static var defaultInstallRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: ".maiachat/tools/noca", directoryHint: .isDirectory)
    }

    private struct ManagedState: Sendable {
        var pids: [NOCAServiceKind: Int32] = [:]
        var activeConfig: NOCAConfig = NOCAConfig()
    }

    public let installRoot: URL
    public let runtimeRoot: URL
    private let keyboardBridge: MacKeyboardBridge
    private let stateLock: OSAllocatedUnfairLock<ManagedState>

    public init(
        installRoot: URL = NOCABridge.defaultInstallRoot,
        runtimeRoot: URL? = nil,
        keyboardBridge: MacKeyboardBridge = MacKeyboardBridge()
    ) {
        self.installRoot = installRoot
        self.runtimeRoot = runtimeRoot ?? installRoot.appending(path: "runtime", directoryHint: .isDirectory)
        self.keyboardBridge = keyboardBridge
        self.stateLock = OSAllocatedUnfairLock(initialState: ManagedState())
    }

    // MARK: - Portable Discovery & 1-Click Installer

    /// Isolated Python interpreter for NOCA controllers (`~/.maiachat/tools/noca/controllers/.venv/bin/python`).
    public func detectControllersPython() -> URL? {
        let candidate = installRoot
            .appending(path: "controllers/.venv/bin/python", directoryHint: .notDirectory)
        return FileManager.default.isExecutableFile(atPath: candidate.path) ? candidate : nil
    }

    /// Isolated `noca-agent` CLI executable (`~/.maiachat/tools/noca/agent/.venv/bin/noca-agent`).
    public func detectAgentExecutable() -> URL? {
        let candidate = installRoot
            .appending(path: "agent/.venv/bin/noca-agent", directoryHint: .notDirectory)
        return FileManager.default.isExecutableFile(atPath: candidate.path) ? candidate : nil
    }

    /// Detects an installed Chromium-family browser on macOS for NOCA's `browser_controller`.
    public static func detectChromiumBrowserExecutable(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL? {
        let fm = FileManager.default
        let home = homeDirectory.path
        let candidates = [
            "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
            "/Applications/Chromium.app/Contents/MacOS/Chromium",
            "\(home)/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
            "/Applications/Brave Browser.app/Contents/MacOS/Brave Browser",
            "/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge",
            "/Applications/Arc.app/Contents/MacOS/Arc",
        ]
        for path in candidates where fm.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        return nil
    }

    public var isControllersInstalled: Bool {
        detectControllersPython() != nil
            && FileManager.default.fileExists(atPath: installRoot.appending(path: "controllers/computer_controller/main.py").path)
    }

    public var isAgentInstalled: Bool {
        detectAgentExecutable() != nil
    }

    public var isRuntimeInstalled: Bool {
        isControllersInstalled && isAgentInstalled
    }

    /// Portable 1-click shell installer script for NVIDIA NOCA on macOS (zero Docker, zero hardcoded usernames).
    public static func installRuntimeScript() -> String {
        """
        #!/usr/bin/env bash
        set -euo pipefail

        NOCA_ROOT="$HOME/.maiachat/tools/noca"
        mkdir -p "$HOME/.maiachat/tools"

        if ! command -v uv >/dev/null 2>&1; then
          echo "Installing uv package manager..."
          curl -LsSf https://astral.sh/uv/install.sh | sh
          export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
        fi

        if [ -d "$NOCA_ROOT/.git" ]; then
          echo "Updating NVIDIA/NOCA repository in $NOCA_ROOT..."
          git -C "$NOCA_ROOT" pull --ff-only || true
        else
          echo "Cloning NVIDIA/NOCA (Apache-2.0) into $NOCA_ROOT..."
          git clone --depth 1 \(Self.repositoryURL) "$NOCA_ROOT"
        fi

        echo "Creating isolated Python \(Self.pinnedPythonVersion) environment for NOCA native macOS controllers..."
        uv venv --python \(Self.pinnedPythonVersion) --allow-existing "$NOCA_ROOT/controllers/.venv"
        uv pip install --python "$NOCA_ROOT/controllers/.venv/bin/python" -r "$NOCA_ROOT/controllers/requirements.txt"

        echo "Syncing noca-agent CLI (Python \(Self.pinnedPythonVersion))..."
        (cd "$NOCA_ROOT/agent" && uv sync --python \(Self.pinnedPythonVersion) --no-dev)

        echo "NVIDIA NOCA native macOS runtime installed cleanly at $NOCA_ROOT."
        """
    }

    // MARK: - Service Lifecycle & Health

    /// Probes one NOCA controller over pinned loopback HTTPS with Bearer authentication.
    public func healthCheck(
        service: NOCAServiceKind,
        config: NOCAConfig = NOCAConfig(),
        timeoutSeconds: TimeInterval = 3.0
    ) async -> NOCAServiceHealth {
        let host = NOCAConfig.sanitizedLoopbackHost(config.host) ?? NOCAConfig.defaultHost
        let port = config.port(for: service)
        let pid = stateLock.withLock { $0.pids[service] }

        guard let credentials = try? NOCACertificateAndTokenManager.ensureCredentials(in: runtimeRoot),
              let session = try? NOCACertificateAndTokenManager.makePinnedSession(
                caCertFile: credentials.caCertFile,
                timeoutInterval: timeoutSeconds
              ),
              let liveURL = URL(string: "https://\(host):\(port)\(service.livenessPath)")
        else {
            return NOCAServiceHealth(
                service: service,
                healthy: false,
                ready: false,
                host: host,
                port: port,
                pid: pid,
                detail: "Local NOCA TLS credentials unavailable."
            )
        }
        defer { session.finishTasksAndInvalidate() }

        var liveReq = URLRequest(url: liveURL)
        liveReq.httpMethod = "GET"
        liveReq.setValue("Bearer \(credentials.authToken)", forHTTPHeaderField: "Authorization")

        do {
            let (_, liveResp) = try await session.data(for: liveReq)
            guard let http = liveResp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                let code = (liveResp as? HTTPURLResponse)?.statusCode ?? -1
                return NOCAServiceHealth(
                    service: service,
                    healthy: false,
                    ready: false,
                    host: host,
                    port: port,
                    pid: pid,
                    detail: "\(service.displayName) returned HTTP \(code) on \(host):\(port)."
                )
            }

            var ready = true
            if service == .computer, let readyURL = URL(string: "https://\(host):\(port)\(service.readinessPath)") {
                var readyReq = URLRequest(url: readyURL)
                readyReq.httpMethod = "GET"
                readyReq.setValue("Bearer \(credentials.authToken)", forHTTPHeaderField: "Authorization")
                if let (_, readyResp) = try? await session.data(for: readyReq),
                   let readyHTTP = readyResp as? HTTPURLResponse {
                    ready = (200..<300).contains(readyHTTP.statusCode)
                }
            }

            return NOCAServiceHealth(
                service: service,
                healthy: true,
                ready: ready,
                host: host,
                port: port,
                pid: pid,
                detail: "\(service.displayName) listening on https://\(host):\(port)"
            )
        } catch {
            return NOCAServiceHealth(
                service: service,
                healthy: false,
                ready: false,
                host: host,
                port: port,
                pid: pid,
                detail: "\(service.displayName) is stopped (:\(port))."
            )
        }
    }

    /// Returns combined installation, macOS permissions, and service health status.
    public func clusterStatus(config: NOCAConfig = NOCAConfig()) async -> NOCAClusterStatus {
        let servicesToCheck = config.enabledServices
        var healths: [NOCAServiceHealth] = []
        for service in servicesToCheck {
            let h = await healthCheck(service: service, config: config, timeoutSeconds: 1.5)
            healths.append(h)
        }
        return NOCAClusterStatus(
            controllersInstalled: isControllersInstalled,
            agentInstalled: isAgentInstalled,
            uvAvailable: DexterBridge.detectUVExecutable() != nil,
            opensslAvailable: NOCACertificateAndTokenManager.detectOpenSSLExecutable() != nil,
            chromeAvailable: Self.detectChromiumBrowserExecutable() != nil,
            services: healths,
            permissions: keyboardBridge.permissionStatus()
        )
    }

    /// Starts all enabled local NOCA controllers strictly on `127.0.0.1` (`18800 / 18801 [/ 18802]`).
    public func startServices(
        config: NOCAConfig = NOCAConfig(),
        startupTimeoutSeconds: TimeInterval = 30.0
    ) async -> [NOCAServiceHealth] {
        guard let safeHost = NOCAConfig.sanitizedLoopbackHost(config.host) else {
            return config.enabledServices.map {
                NOCAServiceHealth(
                    service: $0,
                    healthy: false,
                    ready: false,
                    host: config.host,
                    port: config.port(for: $0),
                    detail: "Refused non-loopback host '\(config.host)'. NOCA controllers must bind strictly to 127.0.0.1."
                )
            }
        }

        guard let pythonExe = detectControllersPython() else {
            return config.enabledServices.map {
                NOCAServiceHealth(
                    service: $0,
                    healthy: false,
                    ready: false,
                    host: safeHost,
                    port: config.port(for: $0),
                    detail: "NOCA controllers are not installed at \(installRoot.path). Click Install NOCA first."
                )
            }
        }

        let credentials: NOCAServiceCredentials
        do {
            credentials = try NOCACertificateAndTokenManager.ensureCredentials(in: runtimeRoot)
        } catch {
            return config.enabledServices.map {
                NOCAServiceHealth(
                    service: $0,
                    healthy: false,
                    ready: false,
                    host: safeHost,
                    port: config.port(for: $0),
                    detail: error.localizedDescription
                )
            }
        }

        stateLock.withLock { $0.activeConfig = config }

        var results: [NOCAServiceHealth] = []
        for service in config.enabledServices {
            let h = await ensureServiceRunning(
                service: service,
                pythonExe: pythonExe,
                credentials: credentials,
                host: safeHost,
                config: config,
                timeoutSeconds: startupTimeoutSeconds
            )
            results.append(h)
        }
        return results
    }

    /// Gracefully stops a single managed NOCA controller (`SIGTERM` → `SIGKILL` after 2.5s).
    public func stopService(_ service: NOCAServiceKind) async {
        let pidToStop = stateLock.withLock { state -> Int32? in
            state.pids.removeValue(forKey: service)
        }
        guard let pid = pidToStop, pid > 0 else { return }
        await Self.terminatePID(pid)
    }

    /// Gracefully stops all managed NOCA controller processes. Safe to invoke on app quit or Panic-Stop.
    public func stopAllServices() async {
        let pidsToStop = stateLock.withLock { state -> [Int32] in
            let values = Array(state.pids.values)
            state.pids.removeAll()
            return values
        }
        for pid in pidsToStop where pid > 0 {
            await Self.terminatePID(pid)
        }
    }

    /// Synchronous best-effort teardown for `applicationWillTerminate` / Panic-Stop hotkeys.
    public func stopAllServicesSynchronously() {
        let pidsToStop = stateLock.withLock { state -> [Int32] in
            let values = Array(state.pids.values)
            state.pids.removeAll()
            return values
        }
        for pid in pidsToStop where pid > 0 {
            _ = Darwin.kill(pid, SIGTERM)
        }
    }

    // MARK: - Direct NOCA Computer Controller Client (Read-Only Observation)

    /// Lists open desktop windows reported by NOCA's `computer_controller /accessibility/windows`.
    public func listWindows(
        config: NOCAConfig = NOCAConfig(),
        limit: Int = 60
    ) async -> (ok: Bool, windows: [NOCAWindowRoot], message: String) {
        let resp = await sendServiceJSON(
            service: .computer,
            method: "GET",
            path: "/accessibility/windows?limit=\(max(1, min(limit, 500)))",
            body: nil,
            config: config
        )
        guard resp.ok, let json = resp.json else {
            return (false, [], resp.message)
        }

        let data = (json["data"] as? [String: Any]) ?? json
        let rawRoots = (data["roots"] as? [[String: Any]]) ?? []
        let parsed: [NOCAWindowRoot] = rawRoots.compactMap { item in
            guard let id = item["root_id"] as? String ?? item["id"] as? String else { return nil }
            let title = (item["title"] as? String) ?? (item["name"] as? String) ?? ""
            let appDict = item["app"] as? [String: Any]
            let appName = (item["app_name"] as? String)
                ?? (appDict?["name"] as? String)
                ?? (item["process_name"] as? String)
                ?? "Window"
            let bundleID = (item["bundle_id"] as? String) ?? (appDict?["bundle_id"] as? String)
            let pid = (item["pid"] as? Int) ?? (appDict?["pid"] as? Int)
            let kind = (item["kind"] as? String) ?? "window"
            let capabilities = (item["capabilities"] as? [String]) ?? []
            let focused = (item["focused"] as? Bool) ?? (item["is_focused"] as? Bool) ?? false
            return NOCAWindowRoot(
                id: id,
                title: title,
                appName: appName,
                bundleID: bundleID,
                pid: pid,
                kind: kind,
                capabilities: capabilities,
                focused: focused
            )
        }
        return (true, parsed, "Found \(parsed.count) desktop window(s) via NOCA computer_controller.")
    }

    /// Captures a semantic macOS Accessibility snapshot for `rootID` (or active window) via `POST /accessibility/snapshot`.
    public func observeAccessibility(
        rootID: String? = nil,
        maxDepth: Int = 12,
        config: NOCAConfig = NOCAConfig()
    ) async -> NOCAAccessibilitySnapshot {
        let trimmedRoot = rootID?.trimmingCharacters(in: .whitespacesAndNewlines)
        let scopeObj: [String: Any] = if let trimmedRoot, !trimmedRoot.isEmpty {
            ["type": "root", "root_id": trimmedRoot]
        } else {
            ["type": "active_window"]
        }
        let payload: [String: Any] = [
            "scope": scopeObj,
            "deadline_ms": 10_000,
            "max_depth": max(1, min(maxDepth, 100)),
        ]
        var resp = await sendServiceJSON(
            service: .computer,
            method: "POST",
            path: "/accessibility/snapshot",
            body: payload,
            config: config
        )
        // Ephemeral macOS root_ids can expire between window list and snapshot; fall back cleanly to active_window.
        if !resp.ok, resp.statusCode == 404, trimmedRoot != nil {
            resp = await sendServiceJSON(
                service: .computer,
                method: "POST",
                path: "/accessibility/snapshot",
                body: [
                    "scope": ["type": "active_window"],
                    "deadline_ms": 10_000,
                    "max_depth": max(1, min(maxDepth, 100)),
                ],
                config: config
            )
        }
        guard resp.ok, let json = resp.json else {
            return NOCAAccessibilitySnapshot(ok: false, summaryText: resp.message, rawJSON: resp.rawText)
        }
        let data = (json["data"] as? [String: Any]) ?? json
        let state = (data["state"] as? [String: Any]) ?? (data["export"] as? [String: Any]) ?? data
        let header = state["header"] as? [String: Any]
        let stateID = (header?["state_id"] as? String)
            ?? (state["state_id"] as? String)
            ?? (state["observation_id"] as? String)
            ?? (data["state_id"] as? String)
        let resolvedRoot = (header?["root_id"] as? String)
            ?? (state["root_id"] as? String)
            ?? (data["root_id"] as? String)
            ?? trimmedRoot
        let nodes = (state["outline"] as? [[String: Any]])
            ?? (state["nodes"] as? [[String: Any]])
            ?? (data["nodes"] as? [[String: Any]])
            ?? []
        var lines: [String] = []
        if let stateID { lines.append("state_id: \(stateID)") }
        if let resolvedRoot { lines.append("root_id: \(resolvedRoot)") }
        lines.append("nodes: \(nodes.count)")
        for node in nodes.prefix(40) {
            let ref = (node["ref"] as? String) ?? (node["node_index"].map { "#\($0)" }) ?? "?"
            let role = (node["role"] as? String) ?? "element"
            let name = Self.extractSemanticText(node["name"]) ?? Self.extractSemanticText(node["title"]) ?? ""
            let value = Self.extractSemanticText(node["value"]) ?? Self.extractSemanticText(node["text"]) ?? ""
            let suffix = [name.isEmpty ? nil : "\"\(name)\"", value.isEmpty ? nil : "value=\(value.prefix(48))"]
                .compactMap { $0 }
                .joined(separator: " ")
            lines.append("- [\(ref)] \(role)\(suffix.isEmpty ? "" : " " + suffix)")
        }
        return NOCAAccessibilitySnapshot(
            ok: true,
            stateID: stateID,
            rootID: resolvedRoot,
            nodeCount: nodes.count,
            summaryText: lines.joined(separator: "\n"),
            rawJSON: resp.rawText
        )
    }

    /// Captures a screenshot via `GET /screenshot/` and decodes inline base64 or fetches `/artifacts/{id}`.
    public func captureScreenshot(
        rootID: String? = nil,
        mediaType: String = "image/png",
        config: NOCAConfig = NOCAConfig()
    ) async -> NOCAScreenshotResult {
        var queryItems = ["media_type=\(mediaType.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "image/png")"]
        if let rootID, !rootID.isEmpty,
           let encoded = rootID.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            queryItems.append("root_id=\(encoded)")
        }
        let path = "/screenshot/?" + queryItems.joined(separator: "&")
        var resp = await sendServiceJSON(
            service: .computer,
            method: "GET",
            path: path,
            body: nil,
            config: config
        )
        if !resp.ok, resp.statusCode == 404, rootID != nil {
            let fallbackPath = "/screenshot/?media_type=\(mediaType.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "image/png")"
            resp = await sendServiceJSON(
                service: .computer,
                method: "GET",
                path: fallbackPath,
                body: nil,
                config: config
            )
        }
        guard resp.ok, let json = resp.json else {
            return NOCAScreenshotResult(ok: false, message: resp.message)
        }

        let data = (json["data"] as? [String: Any]) ?? json
        let state = (data["state"] as? [String: Any]) ?? data
        let header = state["header"] as? [String: Any]
        let stateID = (header?["state_id"] as? String)
            ?? (state["state_id"] as? String)
            ?? (data["state_id"] as? String)
        let imageMeta = (state["image"] as? [String: Any]) ?? (data["image"] as? [String: Any])
        let geom = state["geometry"] as? [String: Any]
        let artifactID = (imageMeta?["artifact_id"] as? String) ?? (data["artifact_id"] as? String)
        let width = (geom?["image_width_px"] as? Int) ?? (imageMeta?["width"] as? Int) ?? (data["width"] as? Int)
        let height = (geom?["image_height_px"] as? Int) ?? (imageMeta?["height"] as? Int) ?? (data["height"] as? Int)

        var imageBytes: Data?
        if let inlineB64 = (imageMeta?["base64"] as? String)
            ?? (imageMeta?["data"] as? String)
            ?? (data["image_base64"] as? String),
           let decoded = Data(base64Encoded: inlineB64) {
            imageBytes = decoded
        } else if let artifactID, !artifactID.isEmpty {
            imageBytes = await fetchArtifactBytes(artifactID: artifactID, config: config)
        }

        return NOCAScreenshotResult(
            ok: true,
            stateID: stateID,
            artifactID: artifactID,
            mediaType: mediaType,
            imageData: imageBytes,
            width: width,
            height: height,
            message: "Captured screenshot\(stateID.map { " (\($0))" } ?? "")."
        )
    }

    // MARK: - Direct NOCA Computer Controller Actions (Safety-Gated)

    /// Executes a safety-gated mouse click via NOCA `POST /mouse/click`.
    public func executeMouseClick(
        stateID: String,
        targetRef: String? = nil,
        point: NOCAPointTarget? = nil,
        button: String = "left",
        count: Int = 1,
        instructionSummary: String,
        targetApp: String?,
        targetBundleID: String? = nil,
        scope: ComputerControlScope? = nil,
        safetyGuard: ComputerUseSafetyGuard = .shared,
        userConfirmedSensitive: Bool = false,
        config: NOCAConfig = NOCAConfig()
    ) async -> NOCAActionResult {
        if let rejection = preflightMutation(
            instruction: instructionSummary,
            targetApp: targetApp,
            targetBundleID: targetBundleID,
            scope: scope,
            safetyGuard: safetyGuard,
            userConfirmedSensitive: userConfirmedSensitive
        ) {
            return rejection
        }

        let targetObj: [String: Any]
        if let targetRef, !targetRef.isEmpty {
            targetObj = ["ref": targetRef]
        } else if let point {
            targetObj = [
                "point": [
                    "space": point.space,
                    "x": point.x,
                    "y": point.y,
                ],
            ]
        } else {
            return NOCAActionResult(ok: false, message: "Click requires either a semantic element ref or visual (x, y) point.")
        }

        let body: [String: Any] = [
            "state_id": stateID,
            "target": targetObj,
            "button": button.lowercased(),
            "count": max(1, min(count, 3)),
        ]
        return await dispatchComputerMutation(path: "/mouse/click", body: body, config: config)
    }

    /// Executes a safety-gated mouse scroll via NOCA `POST /mouse/scroll`.
    public func executeMouseScroll(
        stateID: String,
        targetRef: String? = nil,
        point: NOCAPointTarget? = nil,
        direction: String,
        amount: Int = 3,
        instructionSummary: String,
        targetApp: String?,
        targetBundleID: String? = nil,
        scope: ComputerControlScope? = nil,
        safetyGuard: ComputerUseSafetyGuard = .shared,
        userConfirmedSensitive: Bool = false,
        config: NOCAConfig = NOCAConfig()
    ) async -> NOCAActionResult {
        if let rejection = preflightMutation(
            instruction: instructionSummary,
            targetApp: targetApp,
            targetBundleID: targetBundleID,
            scope: scope,
            safetyGuard: safetyGuard,
            userConfirmedSensitive: userConfirmedSensitive
        ) {
            return rejection
        }

        let targetObj: [String: Any]
        if let targetRef, !targetRef.isEmpty {
            targetObj = ["ref": targetRef]
        } else if let point {
            targetObj = [
                "point": [
                    "space": point.space,
                    "x": point.x,
                    "y": point.y,
                ],
            ]
        } else {
            return NOCAActionResult(ok: false, message: "Scroll requires either a semantic element ref or visual (x, y) point.")
        }

        let body: [String: Any] = [
            "state_id": stateID,
            "target": targetObj,
            "direction": direction.lowercased(),
            "amount": max(1, min(amount, 10_000)),
        ]
        return await dispatchComputerMutation(path: "/mouse/scroll", body: body, config: config)
    }

    /// Executes safety-gated text typing via NOCA `POST /keyboard/type`.
    public func executeKeyboardType(
        stateID: String,
        text: String,
        targetRef: String? = nil,
        replace: Bool = false,
        targetApp: String?,
        targetBundleID: String? = nil,
        scope: ComputerControlScope? = nil,
        safetyGuard: ComputerUseSafetyGuard = .shared,
        userConfirmedSensitive: Bool = false,
        config: NOCAConfig = NOCAConfig()
    ) async -> NOCAActionResult {
        if let rejection = preflightMutation(
            instruction: text,
            targetApp: targetApp,
            targetBundleID: targetBundleID,
            scope: scope,
            safetyGuard: safetyGuard,
            userConfirmedSensitive: userConfirmedSensitive
        ) {
            return rejection
        }

        let targetObj: [String: Any] = if let targetRef, !targetRef.isEmpty {
            ["ref": targetRef]
        } else {
            ["focused": true]
        }

        let body: [String: Any] = [
            "state_id": stateID,
            "target": targetObj,
            "text": text,
            "replace": replace,
        ]
        return await dispatchComputerMutation(path: "/keyboard/type", body: body, config: config)
    }

    /// Executes a safety-gated keyboard shortcut via NOCA `POST /keyboard/hotkey`.
    public func executeKeyboardHotkey(
        stateID: String,
        keys: [String],
        targetApp: String?,
        targetBundleID: String? = nil,
        scope: ComputerControlScope? = nil,
        safetyGuard: ComputerUseSafetyGuard = .shared,
        userConfirmedSensitive: Bool = false,
        config: NOCAConfig = NOCAConfig()
    ) async -> NOCAActionResult {
        let summary = "hotkey " + keys.joined(separator: "+")
        if let rejection = preflightMutation(
            instruction: summary,
            targetApp: targetApp,
            targetBundleID: targetBundleID,
            scope: scope,
            safetyGuard: safetyGuard,
            userConfirmedSensitive: userConfirmedSensitive
        ) {
            return rejection
        }

        let body: [String: Any] = [
            "state_id": stateID,
            "target": ["focused": true],
            "keys": keys,
        ]
        return await dispatchComputerMutation(path: "/keyboard/hotkey", body: body, config: config)
    }

    // MARK: - Direct NOCA Browser Controller Client (Safety-Gated)

    public func browserInitiateSession(
        config: NOCAConfig = NOCAConfig()
    ) async -> (ok: Bool, sessionID: String?, message: String) {
        let resp = await sendServiceJSON(
            service: .browser,
            method: "POST",
            path: "/session/initiate",
            body: [:],
            config: config
        )
        guard resp.ok, let json = resp.json, let sid = json["session_id"] as? String else {
            return (false, nil, resp.message)
        }
        return (true, sid, "Created NOCA browser session \(sid).")
    }

    public func browserNavigate(
        sessionID: String,
        url: String,
        scope: ComputerControlScope? = nil,
        safetyGuard: ComputerUseSafetyGuard = .shared,
        userConfirmedSensitive: Bool = false,
        config: NOCAConfig = NOCAConfig()
    ) async -> NOCAActionResult {
        if let rejection = preflightMutation(
            instruction: "Navigate browser to \(url)",
            targetApp: "Google Chrome",
            targetBundleID: "com.google.chrome",
            scope: scope,
            safetyGuard: safetyGuard,
            userConfirmedSensitive: userConfirmedSensitive,
            requireMacPermissions: false
        ) {
            return rejection
        }
        let resp = await sendServiceJSON(
            service: .browser,
            method: "POST",
            path: "/navigation/go_to_url",
            body: ["session_id": sessionID, "url": url],
            config: config
        )
        return NOCAActionResult(
            ok: resp.ok,
            message: resp.ok ? "Navigated browser session \(sessionID) to \(url)." : resp.message,
            rawJSON: resp.rawText
        )
    }

    public func browserGetState(
        sessionID: String,
        config: NOCAConfig = NOCAConfig()
    ) async -> (ok: Bool, summary: String, rawJSON: String) {
        let resp = await sendServiceJSON(
            service: .browser,
            method: "POST",
            path: "/state/get_current_state",
            body: ["session_id": sessionID],
            config: config
        )
        return (resp.ok, resp.ok ? resp.rawText : resp.message, resp.rawText)
    }

    public func browserClickElement(
        sessionID: String,
        index: Int,
        description: String = "",
        scope: ComputerControlScope? = nil,
        safetyGuard: ComputerUseSafetyGuard = .shared,
        userConfirmedSensitive: Bool = false,
        config: NOCAConfig = NOCAConfig()
    ) async -> NOCAActionResult {
        if let rejection = preflightMutation(
            instruction: description.isEmpty ? "Click browser element #\(index)" : description,
            targetApp: "Google Chrome",
            targetBundleID: "com.google.chrome",
            scope: scope,
            safetyGuard: safetyGuard,
            userConfirmedSensitive: userConfirmedSensitive,
            requireMacPermissions: false
        ) {
            return rejection
        }
        let resp = await sendServiceJSON(
            service: .browser,
            method: "POST",
            path: "/interaction/click_element",
            body: ["session_id": sessionID, "index": index],
            config: config
        )
        return NOCAActionResult(ok: resp.ok, message: resp.ok ? "Clicked element #\(index)." : resp.message, rawJSON: resp.rawText)
    }

    public func browserInputText(
        sessionID: String,
        index: Int,
        text: String,
        scope: ComputerControlScope? = nil,
        safetyGuard: ComputerUseSafetyGuard = .shared,
        userConfirmedSensitive: Bool = false,
        config: NOCAConfig = NOCAConfig()
    ) async -> NOCAActionResult {
        if let rejection = preflightMutation(
            instruction: "Input text into browser element #\(index): \(text)",
            targetApp: "Google Chrome",
            targetBundleID: "com.google.chrome",
            scope: scope,
            safetyGuard: safetyGuard,
            userConfirmedSensitive: userConfirmedSensitive,
            requireMacPermissions: false
        ) {
            return rejection
        }
        let resp = await sendServiceJSON(
            service: .browser,
            method: "POST",
            path: "/interaction/input_text",
            body: ["session_id": sessionID, "index": index, "text": text],
            config: config
        )
        return NOCAActionResult(ok: resp.ok, message: resp.ok ? "Typed text into element #\(index)." : resp.message, rawJSON: resp.rawText)
    }

    public func browserCleanupSession(
        sessionID: String,
        config: NOCAConfig = NOCAConfig()
    ) async -> Bool {
        let resp = await sendServiceJSON(
            service: .browser,
            method: "POST",
            path: "/session/cleanup",
            body: ["session_id": sessionID],
            config: config
        )
        return resp.ok
    }

    // MARK: - Internal Helpers

    private func preflightMutation(
        instruction: String,
        targetApp: String?,
        targetBundleID: String?,
        scope: ComputerControlScope?,
        safetyGuard: ComputerUseSafetyGuard,
        userConfirmedSensitive: Bool,
        requireMacPermissions: Bool = true
    ) -> NOCAActionResult? {
        let decision = safetyGuard.evaluateAction(
            instruction: instruction,
            targetAppName: targetApp,
            targetBundleID: targetBundleID,
            scope: scope,
            userConfirmedSensitive: userConfirmedSensitive
        )
        switch decision {
        case .blocked(let reason):
            return NOCAActionResult(ok: false, message: reason, blockedBySafety: true)
        case .requiresConfirmation(let reasons):
            return NOCAActionResult(
                ok: false,
                message: "Action requires explicit user confirmation before executing (\(reasons.joined(separator: ", "))).",
                requiresConfirmation: true,
                confirmationReasons: reasons
            )
        case .allow:
            break
        }

        if requireMacPermissions {
            let perms = keyboardBridge.permissionStatus()
            if !perms.allGranted {
                return NOCAActionResult(
                    ok: false,
                    message: perms.actionableGuidance ?? "Missing macOS Accessibility or Screen Recording permission.",
                    missingPermission: true
                )
            }
        }

        guard safetyGuard.consumeActionBudget() else {
            return NOCAActionResult(
                ok: false,
                message: "Computer-Use action rejected because Panic-Stop is active or the per-turn action budget was exhausted.",
                blockedBySafety: true
            )
        }
        return nil
    }

    private func dispatchComputerMutation(
        path: String,
        body: [String: Any],
        config: NOCAConfig
    ) async -> NOCAActionResult {
        let start = Date()
        let resp = await sendServiceJSON(
            service: .computer,
            method: "POST",
            path: path,
            body: body,
            config: config
        )
        let elapsed = Date().timeIntervalSince(start) * 1000.0
        let newStateID = ((resp.json?["data"] as? [String: Any])?["state_id"] as? String)
            ?? (resp.json?["state_id"] as? String)
        return NOCAActionResult(
            ok: resp.ok,
            message: resp.ok ? "NOCA executed \(path) cleanly." : resp.message,
            stateID: newStateID,
            elapsedMs: elapsed,
            rawJSON: resp.rawText
        )
    }

    private func ensureServiceRunning(
        service: NOCAServiceKind,
        pythonExe: URL,
        credentials: NOCAServiceCredentials,
        host: String,
        config: NOCAConfig,
        timeoutSeconds: TimeInterval
    ) async -> NOCAServiceHealth {
        let preCheck = await healthCheck(service: service, config: config, timeoutSeconds: 1.0)
        if preCheck.healthy {
            return preCheck
        }

        let controllersDir = installRoot.appending(path: "controllers", directoryHint: .isDirectory)
        let logsDir = runtimeRoot.appending(path: "logs", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)

        let port = config.port(for: service)
        var env = ProcessInfo.processInfo.environment
        env["NOCA_SERVICE_TLS_CERT_FILE"] = credentials.serverCertFile.path
        env["NOCA_SERVICE_TLS_KEY_FILE"] = credentials.serverKeyFile.path
        env["NOCA_SERVICE_AUTH_TOKEN_FILE"] = credentials.authTokenFile.path
        env["NOCA_SERVICE_AUTH_PUBLIC_DOCS"] = "false"

        let cwd: URL
        let moduleTarget: String
        var extraUvicornArgs: [String] = []

        switch service {
        case .computer:
            cwd = controllersDir
            moduleTarget = "computer_controller.main:app"
            env["PYTHONPATH"] = controllersDir.path
            env["COMPUTER_INTERACTION_HOST"] = host
            env["COMPUTER_INTERACTION_PORT"] = String(port)
            env["COMPUTER_INTERACTION_RELOAD"] = "false"
            extraUvicornArgs = ["--http", "h11", "--ws", "none"]
        case .browser:
            let browserDir = controllersDir.appending(path: "browser_controller", directoryHint: .isDirectory)
            cwd = browserDir
            moduleTarget = "main:app"
            env["PYTHONPATH"] = "\(controllersDir.path):\(browserDir.path)"
            let browserRoot = runtimeRoot.appending(path: "browser", directoryHint: .isDirectory)
            let profileDir = browserRoot.appending(path: "profile", directoryHint: .isDirectory)
            try? FileManager.default.createDirectory(at: profileDir, withIntermediateDirectories: true)
            env["NOCA_BROWSER_ROOT"] = browserRoot.path
            env["BROWSER_USER_DATA_DIR"] = profileDir.path
            if env["BROWSER_EXECUTABLE_PATH"] == nil,
               let chrome = Self.detectChromiumBrowserExecutable() {
                env["BROWSER_EXECUTABLE_PATH"] = chrome.path
            }
            extraUvicornArgs = ["--ws", "websockets"]
        case .terminal:
            let termDir = controllersDir.appending(path: "terminal_controller", directoryHint: .isDirectory)
            cwd = termDir
            moduleTarget = "main:app"
            env["PYTHONPATH"] = "\(controllersDir.path):\(termDir.path)"
            env["TERMINAL_USE_HOST"] = host
            env["TERMINAL_USE_PORT"] = String(port)
            env["TERMINAL_USE_RELOAD"] = "false"
            extraUvicornArgs = ["--ws", "websockets"]
        }

        let logFile = logsDir.appending(path: "\(service.rawValue)_controller.log")
        FileManager.default.createFile(atPath: logFile.path, contents: nil)
        let logHandle = try? FileHandle(forWritingTo: logFile)
        try? logHandle?.truncate(atOffset: 0)

        let process = Process()
        process.currentDirectoryURL = cwd
        process.executableURL = pythonExe
        process.environment = env
        process.arguments = [
            "-m", "uvicorn", moduleTarget,
            "--host", host,
            "--port", String(port),
            "--ssl-certfile", credentials.serverCertFile.path,
            "--ssl-keyfile", credentials.serverKeyFile.path,
            "--log-level", "info",
        ] + extraUvicornArgs
        if let logHandle {
            process.standardOutput = logHandle
            process.standardError = logHandle
        }
        process.standardInput = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            try? logHandle?.close()
            return NOCAServiceHealth(
                service: service,
                healthy: false,
                ready: false,
                host: host,
                port: port,
                detail: "Failed to spawn \(service.displayName): \(error.localizedDescription)"
            )
        }
        try? logHandle?.close()

        let pid = process.processIdentifier
        stateLock.withLock { $0.pids[service] = pid }

        let deadline = Date().addingTimeInterval(max(3.0, timeoutSeconds))
        while Date() < deadline {
            if !process.isRunning {
                let tail = (try? String(contentsOf: logFile, encoding: .utf8))?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .suffix(400) ?? ""
                stateLock.withLock { _ = $0.pids.removeValue(forKey: service) }
                return NOCAServiceHealth(
                    service: service,
                    healthy: false,
                    ready: false,
                    host: host,
                    port: port,
                    detail: "\(service.displayName) exited early (code \(process.terminationStatus)): \(tail)"
                )
            }
            let check = await healthCheck(service: service, config: config, timeoutSeconds: 0.75)
            if check.healthy {
                return check
            }
            try? await Task.sleep(for: .milliseconds(350))
        }

        await stopService(service)
        return NOCAServiceHealth(
            service: service,
            healthy: false,
            ready: false,
            host: host,
            port: port,
            detail: "Timed out waiting for \(service.displayName) on https://\(host):\(port)."
        )
    }

    private func sendServiceJSON(
        service: NOCAServiceKind,
        method: String,
        path: String,
        body: [String: Any]?,
        config: NOCAConfig
    ) async -> (ok: Bool, statusCode: Int, json: [String: Any]?, rawText: String, message: String) {
        guard let safeHost = NOCAConfig.sanitizedLoopbackHost(config.host) else {
            return (false, 0, nil, "", "Refused non-loopback host '\(config.host)'.")
        }
        let port = config.port(for: service)
        let normalizedPath = path.hasPrefix("/") ? path : "/" + path
        guard let url = URL(string: "https://\(safeHost):\(port)\(normalizedPath)") else {
            return (false, 0, nil, "", "Invalid NOCA service URL.")
        }

        let credentials: NOCAServiceCredentials
        let session: URLSession
        do {
            credentials = try NOCACertificateAndTokenManager.ensureCredentials(in: runtimeRoot)
            session = try NOCACertificateAndTokenManager.makePinnedSession(
                caCertFile: credentials.caCertFile,
                timeoutInterval: config.requestTimeoutSeconds
            )
        } catch {
            return (false, 0, nil, "", error.localizedDescription)
        }
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(credentials.authToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }

        do {
            let (data, response) = try await session.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            let rawText = String(decoding: data, as: UTF8.self)
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]

            if (200..<300).contains(code) {
                if let okFlag = json?["ok"] as? Bool, !okFlag {
                    let errMsg = ((json?["error"] as? [String: Any])?["message"] as? String)
                        ?? (json?["detail"] as? String)
                        ?? "NOCA service reported failure."
                    return (false, code, json, rawText, errMsg)
                }
                return (true, code, json, rawText, "OK")
            }

            let detail = ((json?["error"] as? [String: Any])?["message"] as? String)
                ?? (json?["detail"] as? String)
                ?? String(rawText.prefix(240))
            return (false, code, json, rawText, "NOCA \(service.displayName) HTTP \(code): \(detail)")
        } catch {
            return (false, 0, nil, "", "Could not reach NOCA \(service.displayName) on https://\(safeHost):\(port): \(error.localizedDescription)")
        }
    }

    private func fetchArtifactBytes(artifactID: String, config: NOCAConfig) async -> Data? {
        guard let safeHost = NOCAConfig.sanitizedLoopbackHost(config.host),
              let encoded = artifactID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://\(safeHost):\(config.computerPort)/artifacts/\(encoded)"),
              let credentials = try? NOCACertificateAndTokenManager.ensureCredentials(in: runtimeRoot),
              let session = try? NOCACertificateAndTokenManager.makePinnedSession(caCertFile: credentials.caCertFile, timeoutInterval: 15)
        else {
            return nil
        }
        defer { session.finishTasksAndInvalidate() }

        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("Bearer \(credentials.authToken)", forHTTPHeaderField: "Authorization")
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              !data.isEmpty
        else {
            return nil
        }
        return data
    }

    private static func extractSemanticText(_ raw: Any?) -> String? {
        if let str = raw as? String, !str.isEmpty {
            return str
        }
        if let dict = raw as? [String: Any], let val = dict["value"] as? String, !val.isEmpty {
            return val
        }
        return nil
    }

    private static func terminatePID(_ pid: Int32) async {
        _ = Darwin.kill(pid, SIGTERM)
        let deadline = Date().addingTimeInterval(2.5)
        while Date() < deadline {
            if Darwin.kill(pid, 0) != 0 {
                return
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        _ = Darwin.kill(pid, SIGKILL)
    }
}

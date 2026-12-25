import Foundation
import Testing
@testable import MaiaCore

struct NOCATests {
    // MARK: - Port Non-Collision & Loopback Enforcement

    @Test func defaultPortsAvoidLocalEngineAndAPICollisions() {
        let config = NOCAConfig()
        #expect(config.host == "127.0.0.1")
        #expect(config.computerPort == 18800)
        #expect(config.browserPort == 18801)
        #expect(config.terminalPort == 18802)

        // Must never collide with oMLX (8000), LM Studio (1234), Ollama (11434), Dexter (8765), or LocalAPIServer (18765)
        let reservedPorts: Set<Int> = [8000, 1234, 11434, 8765, 18765]
        for service in NOCAServiceKind.allCases {
            #expect(!reservedPorts.contains(config.port(for: service)))
        }

        // Terminal controller stays off by default on native Mac for defense-in-depth
        #expect(config.enableBrowserController == true)
        #expect(config.enableTerminalController == false)
        #expect(config.autoApproveTools == false)
        #expect(config.enabledServices == [.computer, .browser])
    }

    @Test func loopbackHostValidationRejectsWildcardAndExternalHosts() async {
        #expect(NOCAConfig.isLoopbackHost("127.0.0.1"))
        #expect(NOCAConfig.isLoopbackHost("localhost"))
        #expect(NOCAConfig.isLoopbackHost("::1"))
        #expect(!NOCAConfig.isLoopbackHost("0.0.0.0"))
        #expect(!NOCAConfig.isLoopbackHost("192.168.1.42"))
        #expect(!NOCAConfig.isLoopbackHost("example.com"))

        let tempDir = FileManager.default.temporaryDirectory
            .appending(path: "noca-loopback-test-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let bridge = NOCABridge(installRoot: tempDir)
        let badConfig = NOCAConfig(host: "0.0.0.0")
        let statuses = await bridge.startServices(config: badConfig)
        #expect(!statuses.isEmpty)
        for status in statuses {
            #expect(!status.healthy)
            #expect(status.detail.localizedCaseInsensitiveContains("loopback"))
        }
    }

    // MARK: - Local TLS Certificate & Bearer Token Security

    @Test func generatesPinnedLocalhostTLSAndRestrictedBearerToken() throws {
        let tempRuntime = FileManager.default.temporaryDirectory
            .appending(path: "noca-creds-test-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: tempRuntime) }

        let creds = try NOCACertificateAndTokenManager.ensureCredentials(in: tempRuntime)
        let fm = FileManager.default
        #expect(fm.fileExists(atPath: creds.caCertFile.path))
        #expect(fm.fileExists(atPath: creds.serverCertFile.path))
        #expect(fm.fileExists(atPath: creds.serverKeyFile.path))
        #expect(fm.fileExists(atPath: creds.authTokenFile.path))
        #expect(creds.authToken.count == 64)

        // Verify POSIX 0600 permissions on secret token and private key
        let tokenAttrs = try fm.attributesOfItem(atPath: creds.authTokenFile.path)
        let tokenMode = (tokenAttrs[.posixPermissions] as? NSNumber)?.intValue
        #expect(tokenMode == 0o600)

        // Verify token file contains ZERO newline characters (strictly required by noca-agent credentials.py)
        let rawTokenFile = try String(contentsOf: creds.authTokenFile, encoding: .utf8)
        #expect(rawTokenFile == creds.authToken)
        #expect(!rawTokenFile.contains("\n"))
        #expect(!rawTokenFile.contains("\r"))

        let keyAttrs = try fm.attributesOfItem(atPath: creds.serverKeyFile.path)
        let keyMode = (keyAttrs[.posixPermissions] as? NSNumber)?.intValue
        #expect(keyMode == 0o600)

        // Verify CA certificate parses cleanly into SecCertificate for TLS pinning
        _ = try NOCACertificateAndTokenManager.loadSecCertificate(fromPEMFile: creds.caCertFile)

        // Second call must be idempotent and retain the same token
        let creds2 = try NOCACertificateAndTokenManager.ensureCredentials(in: tempRuntime)
        #expect(creds2.authToken == creds.authToken)
    }

    // MARK: - Secret-Free agent.toml Generation & URL Normalization

    @Test func normalizesOpenAIEndpointsAndRejectsCLITransports() {
        let localOmlx = LocalEndpointConfig(
            engineID: .omlx,
            baseURL: URL(string: "http://127.0.0.1:8000")!,
            dialect: .openAI,
            apiKey: nil,
            modelID: "qwen3-coder-30b"
        )
        let mappedLocal = NOCAAgentConfigBuilder.makeRoleEndpoint(role: .default, from: localOmlx)
        #expect(mappedLocal?.baseURL == "http://127.0.0.1:8000/v1")
        #expect(mappedLocal?.modelID == "qwen3-coder-30b")

        let openRouter = LocalEndpointConfig.openRouter(
            modelID: "openai/gpt-5.4",
            apiKey: "sk-or-v1-supersecret"
        )
        let mappedOR = NOCAAgentConfigBuilder.makeRoleEndpoint(role: .planner, from: openRouter)
        #expect(mappedOR?.baseURL == "https://openrouter.ai/api/v1")
        #expect(mappedOR?.apiKey == "sk-or-v1-supersecret")

        let maiaCloud = LocalEndpointConfig(
            engineID: nil,
            baseURL: URL(string: "https://maiachat.com")!,
            dialect: .maiaCloudChat,
            apiKey: "maia_sk_test123",
            modelID: "claude-sonnet"
        )
        let mappedCloud = NOCAAgentConfigBuilder.makeRoleEndpoint(role: .default, from: maiaCloud)
        #expect(mappedCloud?.baseURL == "https://maiachat.com/api/v1")

        let cliEndpoint = LocalEndpointConfig.claudeCLI(modelID: "opus")
        #expect(NOCAAgentConfigBuilder.makeRoleEndpoint(role: .default, from: cliEndpoint) == nil)
    }

    @Test func generatedAgentTOMLContainsZeroPlaintextSecrets() throws {
        let tempRuntime = FileManager.default.temporaryDirectory
            .appending(path: "noca-toml-test-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: tempRuntime) }

        let creds = try NOCACertificateAndTokenManager.ensureCredentials(in: tempRuntime)
        let secretKey = "sk-or-v1-NEVER-WRITE-TO-TOML-9999"
        let plannerSecret = "sk-planner-TOP-SECRET-8888"

        let built = NOCAAgentConfigBuilder.build(
            config: NOCAConfig(),
            defaultEndpoint: NOCARoleEndpoint(
                role: .default,
                baseURL: "https://openrouter.ai/api/v1",
                modelID: "anthropic/claude-sonnet-4.6",
                apiKey: secretKey,
                reasoningEffort: "high"
            ),
            roleOverrides: [
                NOCARoleEndpoint(
                    role: .planner,
                    baseURL: "http://127.0.0.1:8000/v1",
                    modelID: "local-planner",
                    apiKey: plannerSecret
                ),
            ],
            credentials: creds,
            stateDir: tempRuntime.appending(path: "agent-state", directoryHint: .isDirectory)
        )

        // Verify structure and non-colliding ports
        #expect(built.toml.contains("base_host = \"127.0.0.1\""))
        #expect(built.toml.contains("computer_use_port = 18800"))
        #expect(built.toml.contains("browser_port = 18801"))
        #expect(built.toml.contains("terminal_use_port = 18802"))
        #expect(built.toml.contains("[models.default]"))
        #expect(built.toml.contains("[models.planner]"))
        #expect(built.toml.contains("auth_token_file ="))

        // CRITICAL: Zero plaintext secrets inside agent.toml
        #expect(!built.toml.contains(secretKey))
        #expect(!built.toml.contains(plannerSecret))
        #expect(!built.toml.contains(creds.authToken))

        // Secrets passed strictly via namespaced env vars
        #expect(built.environment["NOCA_AGENT_MODELS__DEFAULT__API_KEY"] == secretKey)
        #expect(built.environment["NOCA_AGENT_MODELS__PLANNER__API_KEY"] == plannerSecret)
    }

    // MARK: - Safety Guardrails & Archon Boundary

    @Test func safetyGuardEnforcesPanicStopScopeProtectedAppsAndSensitiveConfirmationOnNOCA() async {
        let tempRoot = FileManager.default.temporaryDirectory
            .appending(path: "noca-safety-test-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let grantedBridge = MacKeyboardBridge(accessibilityChecker: { true }, screenRecordingChecker: { true })
        let noca = NOCABridge(installRoot: tempRoot, keyboardBridge: grantedBridge)

        // 1. Browser-Only blocks Finder
        let browserGuard = ComputerUseSafetyGuard(scope: .browserOnly)
        let finderBlocked = await noca.executeMouseClick(
            stateID: "state_1",
            targetRef: "el_1",
            instructionSummary: "Click Desktop folder",
            targetApp: "Finder",
            targetBundleID: "com.apple.finder",
            safetyGuard: browserGuard
        )
        #expect(!finderBlocked.ok)
        #expect(finderBlocked.blockedBySafety)

        // 2. All Open Apps still blocks 1Password / Keychain / System Settings
        let allAppsGuard = ComputerUseSafetyGuard(scope: .allOpenApps)
        let vaultBlocked = await noca.executeKeyboardType(
            stateID: "state_1",
            text: "hello",
            targetApp: "1Password",
            targetBundleID: "com.1password.1password",
            safetyGuard: allAppsGuard
        )
        #expect(!vaultBlocked.ok)
        #expect(vaultBlocked.blockedBySafety)

        // 3. Sensitive action keywords require explicit confirmation
        let paymentPrompt = await noca.executeMouseClick(
            stateID: "state_1",
            targetRef: "el_pay",
            instructionSummary: "Click Confirm Order and checkout payment",
            targetApp: "Safari",
            targetBundleID: "com.apple.Safari",
            safetyGuard: browserGuard,
            userConfirmedSensitive: false
        )
        #expect(!paymentPrompt.ok)
        #expect(paymentPrompt.requiresConfirmation)
        #expect(!paymentPrompt.confirmationReasons.isEmpty)

        // 4. Panic-Stop blocks immediately
        browserGuard.triggerPanicStop(reason: "Unit test emergency stop")
        let panicBlocked = await noca.browserNavigate(
            sessionID: "sess_1",
            url: "https://example.com",
            safetyGuard: browserGuard
        )
        #expect(!panicBlocked.ok)
        #expect(panicBlocked.blockedBySafety)
    }

    @Test func archonHardBlocksNOCAComputerAndBrowserToolsEvenInFullWorkspaceMode() {
        let computerApproval = WatchedPendingApproval(
            toolCallID: "tc_1",
            toolName: "noca_computer_action",
            summary: "click Submit",
            argumentsJSON: #"{"action":"click","state_id":"s1","target_app":"Safari"}"#,
            isMutating: true
        )
        let (c1, v1) = ArchonSafetyGuard.inspect(
            approval: computerApproval,
            workspacePath: "/tmp/project"
        )
        #expect(v1.isBlocked)
        #expect(c1 == .destructiveOrExternal)

        let browserApproval = WatchedPendingApproval(
            toolCallID: "tc_2",
            toolName: "noca_browser_action",
            summary: "navigate",
            argumentsJSON: #"{"action":"navigate","session_id":"1","url":"https://example.com"}"#,
            isMutating: true
        )
        let (c2, v2) = ArchonSafetyGuard.inspect(
            approval: browserApproval,
            workspacePath: "/tmp/project"
        )
        #expect(v2.isBlocked)
        #expect(c2 == .destructiveOrExternal)
    }

    @Test func agentLoopExposesAndGatesNOCAToolsProperly() {
        let tools = LocalAgentLoopRunner.tools(for: .agent)
        let names = Set(tools.map(\.name))
        #expect(names.contains("computer_observe"))
        #expect(names.contains("noca_computer_action"))
        #expect(names.contains("noca_browser_action"))

        #expect(!LocalAgentLoopRunner.isMutatingTool("computer_observe"))
        #expect(LocalAgentLoopRunner.isMutatingTool("noca_computer_action"))
        #expect(LocalAgentLoopRunner.isMutatingTool("noca_browser_action"))

        // Sensitive NOCA action must require explicit user confirmation even in Auto mode
        let sensitiveCall = LocalToolCall(
            id: "call_1",
            name: "noca_computer_action",
            argumentsJSON: #"{"action":"click","state_id":"s1","target_app":"Safari","instruction":"Click delete account"}"#
        )
        #expect(LocalAgentLoopRunner.requiresApproval(for: sensitiveCall, policy: .autoWorkspace))

        #expect(LocalAgentLoopRunner.shouldInjectComputerUseProtocol(for: "Use NOCA to control my computer"))
    }

    // MARK: - Portable Installer & CLI Envelope Parsing

    @Test func installScriptIsPortableAndDetectsOptionalTool() throws {
        let script = NOCABridge.installRuntimeScript()
        #expect(script.contains("$HOME/.maiachat/tools/noca"))
        #expect(script.contains("NVIDIA/NOCA.git"))
        #expect(script.contains("3.12"))
        #expect(!script.contains("/Users/"))

        let fakeHome = FileManager.default.temporaryDirectory
            .appending(path: "noca-home-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: fakeHome) }

        let before = LocalEngineController.inspectOptionalTool(.nocaComputerUse, homeDirectory: fakeHome)
        #expect(!before.isInstalled)

        // Create expected isolated venv markers
        let fm = FileManager.default
        let controllersPy = fakeHome.appending(path: ".maiachat/tools/noca/controllers/.venv/bin/python")
        let mainPy = fakeHome.appending(path: ".maiachat/tools/noca/controllers/computer_controller/main.py")
        let agentExe = fakeHome.appending(path: ".maiachat/tools/noca/agent/.venv/bin/noca-agent")
        for url in [controllersPy, mainPy, agentExe] {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("#!/bin/sh\nexit 0\n".utf8).write(to: url)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }

        let after = LocalEngineController.inspectOptionalTool(.nocaComputerUse, homeDirectory: fakeHome)
        #expect(after.isInstalled)
        #expect(after.executablePath == agentExe.path)
    }

    @Test func parsesNOCACLIEnvelopesIncludingPendingApprovals() {
        let approvalJSON = """
        {"command":"run","task_id":"t1","ok":true,"data":{"status":"waiting_approval","pending_request":{"request_id":"req_42","kind":"approval","tool":"mouse_click","summary":"Click Save button","arguments":{"ref":"ax_12"}}}}
        """
        let parsedApproval = NOCAAgentRunner.parseCLIRunEnvelope(
            taskID: "t1",
            stdout: approvalJSON,
            stderr: "",
            exitCode: 0
        )
        #expect(parsedApproval.status == .waitingApproval)
        #expect(parsedApproval.pendingApproval?.requestID == "req_42")
        #expect(parsedApproval.pendingApproval?.toolName == "mouse_click")

        let successJSON = """
        {"command":"run","task_id":"t2","ok":true,"data":{"status":"succeeded","final_answer":"Exported report to Downloads."}}
        """
        let parsedSuccess = NOCAAgentRunner.parseCLIRunEnvelope(
            taskID: "t2",
            stdout: successJSON,
            stderr: "",
            exitCode: 0
        )
        #expect(parsedSuccess.status == .succeeded)
        #expect(parsedSuccess.finalAnswer == "Exported report to Downloads.")

        let errJSON = """
        {"command":"run","task_id":"t3","ok":false,"error":{"code":"invalid_configuration","message":"Missing model"}}
        """
        let parsedErr = NOCAAgentRunner.parseCLIRunEnvelope(
            taskID: "t3",
            stdout: errJSON,
            stderr: "",
            exitCode: 2
        )
        #expect(parsedErr.status == .failed)
        #expect(parsedErr.errorMessage?.contains("invalid_configuration") == true)

        // Exact real noca-agent `awaiting_input` + `requests[].payload.approvals` schema
        let realAwaitingInputJSON = """
        {"command":"result","task_id":"t4","ok":true,"data":{"status":"awaiting_input","final":null,"requests":[{"id":"request-abc","kind":"input","status":"pending","payload":{"request_id":"request-abc","question":"Approve or deny these tool calls before continuing.","approvals":[{"call_id":"c1","tool":"browser","args":{"command":"state"},"step_id":"inspect_active_browser","profile":"browser_use"}]}}]}}
        """
        let parsedRealApproval = NOCAAgentRunner.parseCLIRunEnvelope(
            taskID: "t4",
            stdout: realAwaitingInputJSON,
            stderr: "",
            exitCode: 0
        )
        #expect(parsedRealApproval.status == .waitingApproval)
        #expect(parsedRealApproval.pendingApproval?.requestID == "request-abc")
        #expect(parsedRealApproval.pendingApproval?.toolName == "browser")
        #expect(parsedRealApproval.pendingApproval?.summary.contains("browser") == true)

        // Exact real noca-agent `final.conclusion` Assessment schema
        let realFinalJSON = """
        {"command":"result","task_id":"t5","ok":true,"data":{"status":"succeeded","final":{"conclusion":"Active Safari window shows 3 tabs: MaiaChat, GitHub, and Docs.","requirements":[{"requirement_id":"r1","status":"satisfied","reason":"Observed 3 browser tabs without clicking."}]},"requests":[]}}
        """
        let parsedRealFinal = NOCAAgentRunner.parseCLIRunEnvelope(
            taskID: "t5",
            stdout: realFinalJSON,
            stderr: "",
            exitCode: 0
        )
        #expect(parsedRealFinal.status == .succeeded)
        #expect(parsedRealFinal.finalAnswer?.contains("Active Safari window shows 3 tabs") == true)

        // Exact real noca-agent event item using `data` instead of `payload`
        let realAuditEvent: [String: Any] = [
            "seq": 15,
            "kind": "audit",
            "data": [
                "phase": "executor",
                "event": "model_request",
                "step_id": "inspect_active_browser",
                "model": "Muse-Glimmer-1.5-30B",
                "turn": 1,
            ],
        ]
        let parsedEv = NOCAAgentRunner.parseEventItem(taskID: "t4", item: realAuditEvent, fallbackSequence: 15)
        #expect(parsedEv?.title == "Executor · model request")
        #expect(parsedEv?.detail.contains("Muse-Glimmer-1.5-30B") == true)
        #expect(parsedEv?.stepID == "inspect_active_browser")
    }

    // MARK: - Live Loopback Pinned-HTTPS Round-Trip Integration Test

    @Test func livePinnedHTTPSRoundTripWithMockNOCAController() async throws {
        let tempRuntime = FileManager.default.temporaryDirectory
            .appending(path: "noca-https-e2e-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: tempRuntime) }

        let creds = try NOCACertificateAndTokenManager.ensureCredentials(in: tempRuntime)

        // Pick a free ephemeral loopback port and run a minimal TLS Python server validating Bearer auth
        let serverScript = """
        import http.server, json, ssl, sys

        cert_file, key_file, expected_token = sys.argv[1], sys.argv[2], sys.argv[3]

        class Handler(http.server.BaseHTTPRequestHandler):
            def log_message(self, format, *args):
                pass
            def _auth_ok(self):
                return self.headers.get("Authorization") == f"Bearer {expected_token}"
            def _send(self, code, payload):
                raw = json.dumps(payload).encode("utf-8")
                self.send_response(code)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(raw)))
                self.end_headers()
                self.wfile.write(raw)
            def do_GET(self):
                if not self._auth_ok():
                    return self._send(401, {"ok": False, "error": {"code": "invalid_bearer", "message": "unauthorized"}})
                if self.path.startswith("/health"):
                    return self._send(200, {"ok": True, "status": "healthy"})
                if self.path.startswith("/accessibility/windows"):
                    return self._send(200, {
                        "ok": True,
                        "data": {
                            "roots": [
                                {"root_id": "win_1", "title": "Safari — MaiaChat", "app_name": "Safari", "bundle_id": "com.apple.Safari", "focused": True}
                            ]
                        }
                    })
                self._send(404, {"ok": False})
            def do_POST(self):
                if not self._auth_ok():
                    return self._send(401, {"ok": False})
                length = int(self.headers.get("Content-Length", "0"))
                raw_body = self.rfile.read(length) if length > 0 else b""
                if self.path == "/accessibility/snapshot":
                    body = json.loads(raw_body.decode("utf-8")) if raw_body else {}
                    if "scope" not in body:
                        return self._send(422, {"ok": False, "error": {"code": "validation_error", "message": "missing scope"}})
                    return self._send(200, {
                        "ok": True,
                        "data": {
                            "retained": True,
                            "state": {
                                "header": {"state_id": "state_live_1", "root_id": "win_1"},
                                "outline": [{"ref": "@e1", "role": "button", "name": {"status": "present", "value": "Refresh"}}]
                            }
                        }
                    })
                if self.path == "/mouse/click":
                    return self._send(200, {"ok": True, "data": {"state_id": "state_live_2"}})
                self._send(404, {"ok": False})

        httpd = http.server.HTTPServer(("127.0.0.1", 0), Handler)
        port = httpd.server_address[1]
        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        ctx.load_cert_chain(certfile=cert_file, keyfile=key_file)
        httpd.socket = ctx.wrap_socket(httpd.socket, server_side=True)
        print(f"PORT={port}", flush=True)
        httpd.serve_forever()
        """

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = [
            "python3", "-c", serverScript,
            creds.serverCertFile.path,
            creds.serverKeyFile.path,
            creds.authToken,
        ]
        let outPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        defer {
            if process.isRunning { process.terminate() }
        }

        // Wait briefly for `PORT=<n>` line
        var boundPort: Int?
        let deadline = Date().addingTimeInterval(5.0)
        var buffer = ""
        while Date() < deadline && boundPort == nil {
            let chunk = outPipe.fileHandleForReading.availableData
            if !chunk.isEmpty {
                buffer += String(decoding: chunk, as: UTF8.self)
                if let range = buffer.range(of: "PORT=") {
                    let rest = buffer[range.upperBound...].prefix { $0.isNumber }
                    if let p = Int(rest), p > 0 {
                        boundPort = p
                    }
                }
            } else {
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
        let port = try #require(boundPort)

        let grantedBridge = MacKeyboardBridge(accessibilityChecker: { true }, screenRecordingChecker: { true })
        let bridge = NOCABridge(installRoot: tempRuntime, runtimeRoot: tempRuntime, keyboardBridge: grantedBridge)
        let cfg = NOCAConfig(host: "127.0.0.1", computerPort: port)

        // 1. Pinned HTTPS health check with Bearer auth
        let health = await bridge.healthCheck(service: .computer, config: cfg)
        #expect(health.healthy)
        #expect(health.ready)

        // 2. List windows over pinned TLS
        let winRes = await bridge.listWindows(config: cfg)
        #expect(winRes.ok)
        #expect(winRes.windows.count == 1)
        #expect(winRes.windows.first?.appName == "Safari")

        // 3. Observe accessibility tree
        let ax = await bridge.observeAccessibility(rootID: "win_1", config: cfg)
        #expect(ax.ok)
        #expect(ax.stateID == "state_live_1")
        #expect(ax.nodeCount == 1)

        // 4. Execute safety-gated mouse click against allowed browser
        let clickRes = await bridge.executeMouseClick(
            stateID: "state_live_1",
            targetRef: "ax_1",
            instructionSummary: "Click Refresh button",
            targetApp: "Safari",
            targetBundleID: "com.apple.Safari",
            scope: .browserOnly,
            safetyGuard: ComputerUseSafetyGuard(scope: .browserOnly),
            config: cfg
        )
        #expect(clickRes.ok)
        #expect(clickRes.stateID == "state_live_2")
    }
}

import Foundation
import Network
import Testing
@testable import MaiaCore

struct Phase1StudioHardeningTests {
    private final class StubHTTPServer: @unchecked Sendable {
        let port: UInt16
        private let listener: NWListener
        private let queue = DispatchQueue(label: "Phase1StubHTTPServer")

        init(handler: @escaping @Sendable (String, String) -> (Int, String, String)) throws {
            listener = try NWListener(using: .tcp, on: .any)
            let ready = DispatchSemaphore(value: 0)
            listener.stateUpdateHandler = { state in
                if case .ready = state { ready.signal() }
            }
            listener.newConnectionHandler = { [queue] conn in
                conn.start(queue: queue)
                Self.receiveMore(conn: conn, accumulated: Data(), handler: handler)
            }
            listener.start(queue: queue)
            _ = ready.wait(timeout: .now() + 5)
            port = listener.port?.rawValue ?? 0
        }

        private static func receiveMore(
            conn: NWConnection,
            accumulated: Data,
            handler: @escaping @Sendable (String, String) -> (Int, String, String)
        ) {
            conn.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, isComplete, _ in
                var buf = accumulated
                if let data { buf.append(data) }
                let raw = String(decoding: buf, as: UTF8.self)
                if let headerEnd = raw.range(of: "\r\n\r\n") {
                    let headerPart = String(raw[..<headerEnd.lowerBound])
                    let bodyPart = String(raw[headerEnd.upperBound...])
                    var contentLength = 0
                    for line in headerPart.components(separatedBy: "\r\n") {
                        if line.lowercased().hasPrefix("content-length:"),
                           let len = Int(line.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)) {
                            contentLength = len
                        }
                    }
                    if bodyPart.utf8.count < contentLength && !isComplete {
                        Self.receiveMore(conn: conn, accumulated: buf, handler: handler)
                        return
                    }
                    let firstLine = headerPart.split(separator: "\r\n", maxSplits: 1).first.map(String.init) ?? ""
                    let parts = firstLine.split(separator: " ")
                    let path = parts.count > 1 ? String(parts[1]) : "/"
                    let (status, contentType, payload) = handler(path, bodyPart)
                    let payloadData = Data(payload.utf8)
                    let response = "HTTP/1.1 \(status) OK\r\nContent-Type: \(contentType)\r\nContent-Length: \(payloadData.count)\r\nConnection: close\r\n\r\n"
                    var out = Data(response.utf8)
                    out.append(payloadData)
                    conn.send(content: out, completion: .contentProcessed { _ in conn.cancel() })
                    return
                }
                if !isComplete {
                    Self.receiveMore(conn: conn, accumulated: buf, handler: handler)
                } else {
                    conn.cancel()
                }
            }
        }

        func stop() { listener.cancel() }
    }

    // MARK: - 1. LocalThinkingEffort Payload Injection

    @Test func shouldInjectLocalThinkingEffortPayloadsForOpenAIAndOllamaAndOmitForAuto() throws {
        let messages = [LocalChatMessage(role: .user, content: "Refactor the parser")]

        let omlxEndpoint = LocalEndpointConfig(
            engineID: .omlx,
            baseURL: URL(string: "http://127.0.0.1:8000")!,
            dialect: .openAI,
            modelID: "Qwen4-35B-A3B-oQ6e-mtp"
        )

        // 1. `.off` -> chat_template_kwargs: {"enable_thinking": false}, no reasoning_effort, no Ollama think
        let offReq = try LocalDirectClient.buildURLRequest(
            endpoint: omlxEndpoint,
            messages: messages,
            tools: [],
            temperature: 0.2,
            maxTokens: nil,
            systemPrompt: nil,
            thinkingEffort: .off
        )
        let offData = try #require(offReq.httpBody)
        let offJSON = try #require(JSONSerialization.jsonObject(with: offData) as? [String: Any])
        let offKwargs = try #require(offJSON["chat_template_kwargs"] as? [String: Any])
        #expect(offKwargs["enable_thinking"] as? Bool == false)
        #expect(offJSON["reasoning_effort"] == nil)
        #expect(offJSON["think"] == nil)

        // 2. `.high` -> reasoning_effort: "high" + chat_template_kwargs: {"enable_thinking": true}
        let highReq = try LocalDirectClient.buildURLRequest(
            endpoint: omlxEndpoint,
            messages: messages,
            tools: [],
            temperature: 0.2,
            maxTokens: nil,
            systemPrompt: nil,
            thinkingEffort: .high
        )
        let highData = try #require(highReq.httpBody)
        let highJSON = try #require(JSONSerialization.jsonObject(with: highData) as? [String: Any])
        let highKwargs = try #require(highJSON["chat_template_kwargs"] as? [String: Any])
        #expect(highJSON["reasoning_effort"] as? String == "high")
        #expect(highKwargs["enable_thinking"] as? Bool == true)
        #expect(highJSON["think"] == nil)

        // 3. `.auto` -> omits all thinking overrides (server default)
        let autoReq = try LocalDirectClient.buildURLRequest(
            endpoint: omlxEndpoint,
            messages: messages,
            tools: [],
            temperature: 0.2,
            maxTokens: nil,
            systemPrompt: nil,
            thinkingEffort: .auto
        )
        let autoData = try #require(autoReq.httpBody)
        let autoJSON = try #require(JSONSerialization.jsonObject(with: autoData) as? [String: Any])
        #expect(autoJSON["chat_template_kwargs"] == nil)
        #expect(autoJSON["reasoning_effort"] == nil)
        #expect(autoJSON["think"] == nil)

        // 4. Ollama native `think` flag for `.off` and `.medium`
        let ollamaEndpoint = LocalEndpointConfig(
            engineID: .ollama,
            baseURL: URL(string: "http://127.0.0.1:11434")!,
            dialect: .openAI,
            modelID: "qwen3:32b",
            thinkingEffort: .off
        )
        let ollamaOffReq = try LocalDirectClient.buildURLRequest(
            endpoint: ollamaEndpoint,
            messages: messages,
            tools: [],
            temperature: 0.2,
            maxTokens: nil,
            systemPrompt: nil
        )
        let ollamaOffData = try #require(ollamaOffReq.httpBody)
        let ollamaOffJSON = try #require(JSONSerialization.jsonObject(with: ollamaOffData) as? [String: Any])
        #expect(ollamaOffJSON["think"] as? Bool == false)
        let ollamaOffKwargs = try #require(ollamaOffJSON["chat_template_kwargs"] as? [String: Any])
        #expect(ollamaOffKwargs["enable_thinking"] as? Bool == false)

        let ollamaMedReq = try LocalDirectClient.buildURLRequest(
            endpoint: ollamaEndpoint,
            messages: messages,
            tools: [],
            temperature: 0.2,
            maxTokens: nil,
            systemPrompt: nil,
            thinkingEffort: .medium
        )
        let ollamaMedData = try #require(ollamaMedReq.httpBody)
        let ollamaMedJSON = try #require(JSONSerialization.jsonObject(with: ollamaMedData) as? [String: Any])
        #expect(ollamaMedJSON["think"] as? Bool == true)
        #expect(ollamaMedJSON["reasoning_effort"] as? String == "medium")

        // 5. Non-local OpenRouter does NOT get local chat_template_kwargs/think overrides
        let orEndpoint = LocalEndpointConfig.openRouter(modelID: "anthropic/claude-sonnet-4", apiKey: "sk-or-test")
        let orReq = try LocalDirectClient.buildURLRequest(
            endpoint: orEndpoint,
            messages: messages,
            tools: [],
            temperature: 0.2,
            maxTokens: nil,
            systemPrompt: nil,
            thinkingEffort: .off
        )
        let orData = try #require(orReq.httpBody)
        let orJSON = try #require(JSONSerialization.jsonObject(with: orData) as? [String: Any])
        #expect(orJSON["chat_template_kwargs"] == nil)
        #expect(orJSON["think"] == nil)
    }

    // MARK: - 2. StudioPersistedSettings Round-Trip & Restart Restoration

    @Test func shouldRoundTripStudioPersistedSettingsAndRestoreAcrossUserDefaultsRestart() throws {
        let suite = "com.maiachat.tests.persistedSettings.\(UUID().uuidString)"
        let store = StudioPersistedSettingsStore(suiteName: suite)
        defer {
            store.clear()
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        }

        let original = StudioPersistedSettings(
            lastWorkspacePath: "/Users/testuser/Projects/DemoApp",
            selectedLocalEngineID: .omlx,
            selectedLocalModelID: "Qwen4-35B-A3B-oQ6e-mtp",
            executionMode: .orchestratorCoder,
            orchestratorEndpointID: "claude-cli",
            orchestratorProvider: "claude-cli",
            orchestratorModelID: "opus",
            orchestratorLabel: "Claude Code · Opus 5.5",
            orchestratorEffort: "xhigh",
            fallbackOrchestratorEndpointID: "codex-cli",
            fallbackOrchestratorProvider: "codex-cli",
            fallbackOrchestratorModelID: "",
            fallbackOrchestratorLabel: "OpenAI Codex",
            localThinkingEffort: .low,
            verificationCommand: "pytest -q",
            maxCoderIterations: 40,
            maxReviewRounds: 4,
            autoApproveReadOnly: false,
            rightInspectorVisible: true,
            selectedRightInspectorTab: "Preview",
            rightInspectorWidth: 460
        )

        store.save(original)

        // Simulate app relaunch with a fresh store reading the same suite.
        let reloadedStore = StudioPersistedSettingsStore(suiteName: suite)
        let restored = try #require(reloadedStore.load())
        #expect(restored == original)
        #expect(restored.executionMode.hybridExecutionMode == .orchestratorAndWorker)

        // Phase 2 `.swarm` mode round-trips cleanly and maps directly to `HybridExecutionMode.swarm`.
        var swarmCopy = original
        swarmCopy.executionMode = .swarm
        let encodedSwarm = try JSONEncoder().encode(swarmCopy)
        let decodedSwarm = try JSONDecoder().decode(StudioPersistedSettings.self, from: encodedSwarm)
        #expect(decodedSwarm.executionMode == .swarm)
        #expect(decodedSwarm.executionMode.hybridExecutionMode == .swarm)

        // Backward-compatible partial JSON decoding with clamping and normalization.
        let partialJSON = Data(#"{"orchestratorEffort":"invalid","maxCoderIterations":999,"rightInspectorWidth":120}"#.utf8)
        let partial = try JSONDecoder().decode(StudioPersistedSettings.self, from: partialJSON)
        #expect(partial.orchestratorEffort == "high")
        #expect(partial.maxCoderIterations == 60)
        #expect(partial.rightInspectorWidth == 260)
        #expect(partial.localThinkingEffort == .auto)
        #expect(partial.selectedRightInspectorTab == "Files")
        #expect(partial.rightInspectorVisible == true)
    }

    // MARK: - 3. Server Loaded Context Detection & Proactive 80% Compaction

    @Test func shouldParseServerLoadedContextLengthsFromOpenAIOMLXAndOllama() {
        let openAIModelsJSON = Data(#"""
        {
          "data": [
            {"id": "Qwen4-35B-A3B-oQ6e-mtp", "max_model_len": 131072},
            {"id": "qwen3-coder-30b", "context_length": 65536},
            {"id": "llama-3.3-70b", "meta": {"n_ctx_train": 131072, "n_ctx": 32768}}
          ]
        }
        """#.utf8)

        let parsedOpenAI = LocalEngineScanner.parseOpenAIModelsWithContext(openAIModelsJSON)
        #expect(parsedOpenAI.ids.count == 3)
        #expect(parsedOpenAI.contextLengths["Qwen4-35B-A3B-oQ6e-mtp"] == 131_072)
        #expect(parsedOpenAI.contextLengths["qwen3-coder-30b"] == 65_536)
        #expect(parsedOpenAI.contextLengths["llama-3.3-70b"] == 32_768)

        let omlxStatusJSON = Data(#"""
        {
          "models": [
            {"id": "Qwen4-35B-A3B-oQ6e-mtp", "max_context_window": 131072}
          ]
        }
        """#.utf8)
        let parsedOMLX = LocalEngineScanner.parseOpenAIModelsWithContext(omlxStatusJSON)
        #expect(parsedOMLX.contextLengths["Qwen4-35B-A3B-oQ6e-mtp"] == 131_072)

        let ollamaShowParams = Data(#"""
        {
          "parameters": "temperature 0.7\nnum_ctx 131072\nstop <|im_end|>",
          "model_info": {"qwen2.context_length": 262144}
        }
        """#.utf8)
        #expect(LocalEngineScanner.parseOllamaShowContextLength(ollamaShowParams) == 131_072)

        let ollamaShowInfoOnly = Data(#"""
        {
          "parameters": "temperature 0.7",
          "model_info": {"llama.context_length": 131072}
        }
        """#.utf8)
        #expect(LocalEngineScanner.parseOllamaShowContextLength(ollamaShowInfoOnly) == 131_072)

        let status = EngineStatus(
            descriptor: EngineDescriptor.descriptor(for: .omlx),
            isInstalled: true,
            state: .running,
            modelContextLengths: parsedOMLX.contextLengths
        )
        #expect(status.loadedContextLength(for: "Qwen4-35B-A3B-oQ6e-mtp") == 131_072)
        #expect(status.loadedContextLength(for: "qwen4-35b-a3b-oq6e-mtp") == 131_072)

        // Server error message context-limit parser
        #expect(
            LocalAgentLoopRunner.parseReportedContextLimit(
                from: "HTTP 400: This model's maximum context length is 131072 tokens. However, you requested 131205 tokens."
            ) == 131_072
        )
        #expect(
            LocalAgentLoopRunner.parseReportedContextLimit(
                from: "context_length_exceeded: 131205 tokens > 131072"
            ) == 131_072
        )
    }

    @Test func shouldTriggerProactiveCompactionAt80PercentContextThresholdAndTightenOnServerCap() async throws {
        // Pure threshold unit checks first
        #expect(
            LocalAgentLoopRunner.shouldProactivelyCompact(
                lastReportedPromptTokens: 100_000,
                estimatedPromptTokens: 40_000,
                contextLimitTokens: 131_072
            ) == false
        )
        #expect(
            LocalAgentLoopRunner.shouldProactivelyCompact(
                lastReportedPromptTokens: 105_000,
                estimatedPromptTokens: 40_000,
                contextLimitTokens: 131_072
            ) == true
        )
        #expect(
            LocalAgentLoopRunner.shouldProactivelyCompact(
                lastReportedPromptTokens: 0,
                estimatedPromptTokens: 106_000,
                contextLimitTokens: 131_072
            ) == true
        )

        // End-to-end proactive compaction inside LocalAgentLoopRunner before any HTTP 400 occurs!
        let workspace = FileManager.default.temporaryDirectory
            .appending(path: "maiachat-proactive-compact-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workspace) }

        let largeContent = String(repeating: "export const line = 'payload-content-for-compaction-test';\n", count: 140)
        try largeContent.write(to: workspace.appending(path: "big.ts"), atomically: true, encoding: .utf8)

        final class RequestRecorder: @unchecked Sendable {
            private let lock = NSLock()
            var bodies: [String] = []
            func append(_ body: String) -> Int {
                lock.lock()
                defer { lock.unlock() }
                bodies.append(body)
                return bodies.count
            }
        }
        let recorder = RequestRecorder()

        let server = try StubHTTPServer { _, body in
            let turn = recorder.append(body)
            if turn == 1 {
                let sse = [
                    #"data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_big","function":{"name":"read_file","arguments":"{\"path\":\"big.ts\"}"}}]}}]}"#,
                    #"data: {"choices":[{"delta":{},"finish_reason":"tool_calls"}],"usage":{"prompt_tokens":1800,"completion_tokens":40,"total_tokens":1840}}"#,
                    "data: [DONE]",
                ].joined(separator: "\n") + "\n"
                return (200, "text/event-stream", sse)
            } else {
                let sse = [
                    #"data: {"choices":[{"delta":{"content":"Compacted cleanly before hitting context overflow."}}]}"#,
                    #"data: {"choices":[{"delta":{},"finish_reason":"stop"}],"usage":{"prompt_tokens":600,"completion_tokens":20,"total_tokens":620}}"#,
                    "data: [DONE]",
                ].joined(separator: "\n") + "\n"
                return (200, "text/event-stream", sse)
            }
        }
        defer { server.stop() }

        let endpoint = LocalEndpointConfig(
            engineID: .omlx,
            baseURL: URL(string: "http://127.0.0.1:\(server.port)")!,
            dialect: .openAI,
            modelID: "qwen4-test"
        )

        // Pre-seed history with 6 older tool exchanges so turn 2 has older tool results to compact proactively
        var history: [LocalChatMessage] = [
            LocalChatMessage(role: .user, content: "Inspect the codebase"),
        ]
        for i in 1...6 {
            let callID = "old_call_\(i)"
            history.append(LocalChatMessage(
                role: .assistant,
                content: "",
                toolCalls: [LocalToolCall(id: callID, name: "read_file", argumentsJSON: #"{"path":"big.ts"}"#)]
            ))
            history.append(LocalChatMessage(
                role: .tool,
                content: String(repeating: "OLD_TOOL_PAYLOAD_\(i)_DATA ", count: 220),
                toolCallID: callID,
                toolName: "read_file"
            ))
        }

        let runner = LocalAgentLoopRunner()
        let config = AgentLoopConfiguration(
            mode: .agent,
            workspaceURL: workspace,
            routing: HybridRoutingConfig(primaryLocal: endpoint),
            maxIterations: 4,
            approvalPolicy: .fullAccess,
            activeContextLimitTokens: 2_000
        )

        let stream = await runner.run(prompt: "Read big.ts and summarize", history: history, configuration: config)
        var finalText = ""
        for await event in stream {
            if case .completed(let text, _, _, _) = event {
                finalText = text
            }
        }

        #expect(finalText.contains("Compacted cleanly"))
        #expect(recorder.bodies.count == 2)
        // Turn 2's request body must have proactively compacted older history BEFORE sending (zero HTTP 400!)
        #expect(recorder.bodies[1].contains("[Context compacted:"))
        #expect(!recorder.bodies[1].contains("OLD_TOOL_PAYLOAD_1_DATA"))
    }

    @Test func shouldEmitContextLimitUpdatedAndCompactWhenServerReportsMaximumContextLength() async throws {
        let workspace = FileManager.default.temporaryDirectory
            .appending(path: "maiachat-reactive-cap-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workspace) }

        final class Counter: @unchecked Sendable {
            private let lock = NSLock()
            var count = 0
            func next() -> Int {
                lock.lock()
                defer { lock.unlock() }
                count += 1
                return count
            }
        }
        let counter = Counter()

        let server = try StubHTTPServer { _, _ in
            let attempt = counter.next()
            if attempt == 1 {
                let err = #"{"error":{"message":"This model's maximum context length is 131072 tokens. However, your messages resulted in 131205 tokens."}}"#
                return (400, "application/json", err)
            }
            let sse = [
                #"data: {"choices":[{"delta":{"content":"Recovered with dynamically tightened context cap."}}]}"#,
                #"data: {"choices":[{"delta":{},"finish_reason":"stop"}],"usage":{"prompt_tokens":900,"completion_tokens":15,"total_tokens":915}}"#,
                "data: [DONE]",
            ].joined(separator: "\n") + "\n"
            return (200, "text/event-stream", sse)
        }
        defer { server.stop() }

        let endpoint = LocalEndpointConfig(
            engineID: .omlx,
            baseURL: URL(string: "http://127.0.0.1:\(server.port)")!,
            dialect: .openAI,
            modelID: "qwen4-test"
        )

        var history: [LocalChatMessage] = [
            LocalChatMessage(role: .user, content: "Inspect codebase"),
        ]
        for i in 1...8 {
            let cid = "c\(i)"
            history.append(LocalChatMessage(
                role: .assistant,
                content: "",
                toolCalls: [LocalToolCall(id: cid, name: "read_file", argumentsJSON: #"{"path":"a.swift"}"#)]
            ))
            history.append(LocalChatMessage(
                role: .tool,
                content: String(repeating: "LONG_RESULT_\(i) ", count: 250),
                toolCallID: cid,
                toolName: "read_file"
            ))
        }

        let runner = LocalAgentLoopRunner()
        let config = AgentLoopConfiguration(
            mode: .agent,
            workspaceURL: workspace,
            routing: HybridRoutingConfig(primaryLocal: endpoint),
            maxIterations: 3,
            approvalPolicy: .fullAccess
        )

        let stream = await runner.run(prompt: "Finish summary", history: history, configuration: config)
        var reportedLimits: [Int] = []
        var completedText = ""
        for await event in stream {
            switch event {
            case .contextLimitUpdated(let limit):
                reportedLimits.append(limit)
            case .completed(let text, _, _, _):
                completedText = text
            default:
                break
            }
        }

        #expect(reportedLimits.contains(131_072))
        #expect(completedText.contains("Recovered with dynamically tightened context cap"))
    }

    // MARK: - 4. Quota Error Classification & Local Preview URL Detection

    @Test func shouldClassifyQuotaAndRateLimitErrorsAndDetectLocalPreviewURLs() {
        #expect(StudioErrorClassifier.isQuotaOrRateLimitError("You've hit your 5-hour limit · resets 5pm (Europe/London)") == true)
        #expect(StudioErrorClassifier.isQuotaOrRateLimitError("Error: out of usage credits on your plan") == true)
        #expect(StudioErrorClassifier.isQuotaOrRateLimitError("HTTP 429: Too Many Requests") == true)
        #expect(StudioErrorClassifier.isQuotaOrRateLimitError("rate_limit_exceeded for model claude-opus") == true)
        #expect(StudioErrorClassifier.isQuotaOrRateLimitError("insufficient_quota: check billing") == true)

        #expect(StudioErrorClassifier.isQuotaOrRateLimitError("swift build failed with exit code 1") == false)
        #expect(StudioErrorClassifier.isQuotaOrRateLimitError("Cannot connect to 127.0.0.1:8000") == false)
        #expect(StudioErrorClassifier.isQuotaOrRateLimitError("File not found: Sources/App.swift") == false)

        // Preview URL detection
        let uvicornLog = """
        INFO:     Started server process [12345]
        INFO:     Uvicorn running on http://0.0.0.0:8000 (Press CTRL+C to quit)
        """
        #expect(StudioPreviewURLDetector.detectLocalURL(in: uvicornLog)?.absoluteString == "http://127.0.0.1:8000")

        let viteLog = """
        VITE v6.1.0  ready in 214 ms
          ➜  Local:   http://localhost:5173/studio/
        """
        #expect(StudioPreviewURLDetector.detectLocalURL(in: viteLog)?.absoluteString == "http://localhost:5173/studio/")

        let nonLocalLog = "Fetched docs from https://developer.apple.com/documentation/swiftui"
        #expect(StudioPreviewURLDetector.detectLocalURL(in: nonLocalLog) == nil)
    }

    // MARK: - 5. Per-Run .maiachat/runs/ History Persistence & Loading

    @Test func shouldArchivePerRunLedgersInMaiaChatRunsDirectoryAndLoadNewestFirst() throws {
        let workspace = FileManager.default.temporaryDirectory
            .appending(path: "maiachat-run-history-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workspace) }

        let t1 = Date(timeIntervalSince1970: 1_796_800_000)
        var olderRun = StudioRunMetrics(
            runID: "11111111-1111-1111-1111-111111111111",
            startedAt: t1,
            finishedAt: t1.addingTimeInterval(25),
            executionMode: .orchestratorAndWorker,
            workspacePath: workspace.path,
            promptPreview: "Build FastAPI backend",
            orchestratorLabel: "Claude Code · Opus 5.5",
            orchestratorIsSubscriptionCLI: true,
            coderLabel: "oMLX · Qwen4-35B-A3B-oQ6e-mtp",
            coderIsLocal: true
        )
        olderRun.recordTurn(
            role: .coder,
            modelLabel: "oMLX · Qwen4-35B-A3B-oQ6e-mtp",
            isLocal: true,
            telemetry: LocalStreamTelemetry(
                decodeTokensPerSecond: 240.0,
                promptTokens: 10_000,
                completionTokens: 1_200,
                totalTokens: 11_200,
                cachedTokens: 9_400,
                elapsedSeconds: 5.0,
                engineID: .omlx,
                modelID: "Qwen4-35B-A3B-oQ6e-mtp"
            )
        )
        olderRun.recordFileAttribution(
            path: "backend/app.py",
            action: "write_file",
            authorRole: "coder",
            modelLabel: "oMLX · Qwen4-35B-A3B-oQ6e-mtp"
        )

        let t2 = t1.addingTimeInterval(300)
        var newerRun = StudioRunMetrics(
            runID: "22222222-2222-2222-2222-222222222222",
            startedAt: t2,
            finishedAt: t2.addingTimeInterval(42),
            executionMode: .orchestratorAndWorker,
            workspacePath: workspace.path,
            promptPreview: "Add 3D UK Number Plate viewer",
            orchestratorLabel: "Claude Code · Opus 5.5",
            orchestratorIsSubscriptionCLI: true,
            coderLabel: "oMLX · Qwen4-35B-A3B-oQ6e-mtp",
            coderIsLocal: true
        )
        newerRun.recordTurn(
            role: .orchestrator,
            modelLabel: "Claude Code · Opus 5.5",
            isLocal: false,
            telemetry: LocalStreamTelemetry(
                promptTokens: 800,
                completionTokens: 400,
                totalTokens: 1_200,
                cachedTokens: 3_200,
                costUSD: 0.045,
                elapsedSeconds: 8.0,
                modelID: "opus"
            )
        )
        newerRun.recordTurn(
            role: .coder,
            modelLabel: "oMLX · Qwen4-35B-A3B-oQ6e-mtp",
            isLocal: true,
            telemetry: LocalStreamTelemetry(
                decodeTokensPerSecond: 265.0,
                promptTokens: 20_000,
                completionTokens: 2_000,
                totalTokens: 22_000,
                cachedTokens: 19_400,
                elapsedSeconds: 7.5,
                engineID: .omlx,
                modelID: "Qwen4-35B-A3B-oQ6e-mtp"
            )
        )
        newerRun.recordFileAttribution(
            path: "web/plate3d.js",
            action: "write_file",
            authorRole: "coder",
            modelLabel: "oMLX · Qwen4-35B-A3B-oQ6e-mtp"
        )

        let latestPath1 = try #require(try olderRun.writeLedger(to: workspace))
        #expect(latestPath1.lastPathComponent == StudioRunMetrics.ledgerFileName)
        let latestPath2 = try #require(try newerRun.writeLedger(to: workspace))
        #expect(FileManager.default.fileExists(atPath: latestPath2.path))

        // Add a stray malformed file in .maiachat/runs/ to verify resilient loading
        let runsDir = workspace.appending(path: StudioRunMetrics.runsDirectoryRelativePath, directoryHint: .isDirectory)
        try Data("not-valid-json".utf8).write(to: runsDir.appending(path: "corrupt.json"))

        let loaded = StudioRunMetrics.loadRunHistory(from: workspace)
        #expect(loaded.count == 2)
        #expect(loaded[0].runID == newerRun.runID)
        #expect(loaded[1].runID == olderRun.runID)

        // Verify local prefix cache hit rate (19,400 / 20,000 = 97%)
        let newerCache = try #require(loaded[0].summary.coder.cacheHitRate)
        #expect(abs(newerCache - 0.97) < 0.001)
        #expect(loaded[0].summary.filesWrittenByCoder == ["web/plate3d.js"])
        #expect(loaded[1].summary.filesWrittenByCoder == ["backend/app.py"])
    }

    @Test func shouldPersistShowReasoningSettingAndDecodeLegacyJSONAsFalse() throws {
        let legacyJSON = Data(#"{"localThinkingEffort":"high","autoApproveReadOnly":true}"#.utf8)
        let decodedLegacy = try JSONDecoder().decode(StudioPersistedSettings.self, from: legacyJSON)
        #expect(decodedLegacy.showReasoning == false)

        let suite = "com.maiachat.tests.showReasoning.\(UUID().uuidString)"
        let store = StudioPersistedSettingsStore(suiteName: suite)
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }

        let saved = StudioPersistedSettings(showReasoning: true)
        store.save(saved)
        let reloaded = try #require(StudioPersistedSettingsStore(suiteName: suite).load())
        #expect(reloaded.showReasoning == true)
    }

    @Test func shouldPreserveEarlierNarratedTurnsAndReasoningInCompletedTranscriptAfterMidRunCompaction() async throws {
        let workspace = FileManager.default.temporaryDirectory
            .appending(path: "maiachat-transcript-preserve-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workspace) }

        try Data(String(repeating: "export const line = 'audit payload data';\n", count: 250).utf8)
            .write(to: workspace.appending(path: "audit.ts"))

        final class RequestRecorder: @unchecked Sendable {
            private let lock = NSLock()
            var bodies: [String] = []
            func append(_ body: String) -> Int {
                lock.lock()
                defer { lock.unlock() }
                bodies.append(body)
                return bodies.count
            }
        }
        let recorder = RequestRecorder()

        let server = try StubHTTPServer { _, body in
            let turn = recorder.append(body)
            if turn == 1 {
                let sse = [
                    #"data: {"choices":[{"delta":{"reasoning_content":"Step 1 reasoning about deployment config."}}]}"#,
                    #"data: {"choices":[{"delta":{"content":"Let me pull the deployment config."}}]}"#,
                    #"data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_audit","function":{"name":"read_file","arguments":"{\"path\":\"audit.ts\"}"}}]}}]}"#,
                    #"data: {"choices":[{"delta":{},"finish_reason":"tool_calls"}],"usage":{"prompt_tokens":1850,"completion_tokens":45,"total_tokens":1895}}"#,
                    "data: [DONE]",
                ].joined(separator: "\n") + "\n"
                return (200, "text/event-stream", sse)
            } else {
                let sse = [
                    #"data: {"choices":[{"delta":{"reasoning_content":"Final audit synthesis."}}]}"#,
                    #"data: {"choices":[{"delta":{"content":"Audit complete: no critical flaws found."}}]}"#,
                    #"data: {"choices":[{"delta":{},"finish_reason":"stop"}],"usage":{"prompt_tokens":600,"completion_tokens":30,"total_tokens":630}}"#,
                    "data: [DONE]",
                ].joined(separator: "\n") + "\n"
                return (200, "text/event-stream", sse)
            }
        }
        defer { server.stop() }

        let endpoint = LocalEndpointConfig(
            engineID: .omlx,
            baseURL: URL(string: "http://127.0.0.1:\(server.port)")!,
            dialect: .openAI,
            modelID: "deepseek-test"
        )

        var history: [LocalChatMessage] = [
            LocalChatMessage(role: .user, content: "Run a security audit"),
        ]
        for i in 1...6 {
            let callID = "hist_call_\(i)"
            history.append(LocalChatMessage(
                role: .assistant,
                content: "Let me check area \(i).",
                reasoning: "Reasoning for area \(i)",
                toolCalls: [LocalToolCall(id: callID, name: "read_file", argumentsJSON: #"{"path":"audit.ts"}"#)]
            ))
            history.append(LocalChatMessage(
                role: .tool,
                content: String(repeating: "HIST_PAYLOAD_\(i)_DATA ", count: 220),
                toolCallID: callID,
                toolName: "read_file"
            ))
        }

        let runner = LocalAgentLoopRunner()
        let config = AgentLoopConfiguration(
            mode: .agent,
            workspaceURL: workspace,
            routing: HybridRoutingConfig(primaryLocal: endpoint),
            maxIterations: 4,
            approvalPolicy: .fullAccess,
            activeContextLimitTokens: 2_000
        )

        let stream = await runner.run(prompt: "Finish the audit", history: history, configuration: config)
        var completedMessages: [LocalChatMessage] = []
        for await event in stream {
            if case .completed(_, _, let msgs, _) = event {
                completedMessages = msgs
            }
        }

        // LLM prompt on turn 2 MUST still have been compacted proactively
        #expect(recorder.bodies.count == 2)
        #expect(recorder.bodies[1].contains("[Context compacted:"))

        // Completed user-facing transcript MUST retain every earlier narrated turn and its reasoning
        let assistantContents = completedMessages.filter { $0.role == .assistant }.map(\.content)
        #expect(assistantContents.contains("Let me check area 1."))
        #expect(assistantContents.contains("Let me pull the deployment config."))
        #expect(assistantContents.contains("Audit complete: no critical flaws found."))
        let firstAreaMsg = try #require(completedMessages.first { $0.content == "Let me check area 1." })
        #expect(firstAreaMsg.reasoning == "Reasoning for area 1")
        // Synthetic compaction notice must NOT leak into the user-visible transcript
        #expect(!completedMessages.contains { $0.content.hasPrefix("[Context compacted:") })
    }
}

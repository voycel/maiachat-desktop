import Foundation
import Network
import Testing
@testable import MaiaCore

struct Phase2CompactionAndSwarmTests {
    private final class StubHTTPServer: @unchecked Sendable {
        let port: UInt16
        private let listener: NWListener
        private let queue = DispatchQueue(label: "Phase2StubHTTPServer")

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
            conn.receive(minimumIncompleteLength: 1, maximumLength: 131_072) { data, _, isComplete, _ in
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

    // MARK: - 1. Pillar A: SessionCompactor (3 Stages, Rolling Re-Compaction, Fallback & /compact)

    @Test func shouldParseCompactSlashCommandsCleanly() {
        let plain = SessionCompactor.parseCompactSlashCommand("/compact")
        #expect(plain.isCompact == true)
        #expect(plain.focus == nil)

        let withFocus = SessionCompactor.parseCompactSlashCommand("  /COMPACT   preserve FastAPI routes and SQLite schema  ")
        #expect(withFocus.isCompact == true)
        #expect(withFocus.focus == "preserve FastAPI routes and SQLite schema")

        let notCompact1 = SessionCompactor.parseCompactSlashCommand("/compactor status")
        #expect(notCompact1.isCompact == false)

        let notCompact2 = SessionCompactor.parseCompactSlashCommand("Please compact the CSS")
        #expect(notCompact2.isCompact == false)
    }

    @Test func shouldPruneEarlyToolOutputsAndPreserveHeadTailWithoutSplittingToolGroups() {
        let bulkyEarlyOutput = String(repeating: "EARLY_FILE_LINE_DATA\n", count: 80)
        let bulkyRecentOutput = String(repeating: "RECENT_FILE_LINE_DATA\n", count: 80)

        let messages: [LocalChatMessage] = [
            LocalChatMessage(role: .system, content: "System workspace instructions"),
            LocalChatMessage(role: .user, content: "Build the UK plate backend"),
            LocalChatMessage(
                role: .assistant,
                content: "",
                toolCalls: [LocalToolCall(id: "call_1", name: "read_file", argumentsJSON: #"{"path":"app.py"}"#)]
            ),
            LocalChatMessage(role: .tool, content: bulkyEarlyOutput, toolCallID: "call_1", toolName: "read_file"),
            LocalChatMessage(role: .assistant, content: "Reviewed app.py"),
            LocalChatMessage(role: .user, content: "Now inspect routes.py"),
            // Tail boundary lands near here — assistant + tool MUST stay together!
            LocalChatMessage(
                role: .assistant,
                content: "",
                toolCalls: [LocalToolCall(id: "call_2", name: "read_file", argumentsJSON: #"{"path":"routes.py"}"#)]
            ),
            LocalChatMessage(role: .tool, content: bulkyRecentOutput, toolCallID: "call_2", toolName: "read_file"),
            LocalChatMessage(role: .assistant, content: "Reviewed routes.py"),
        ]

        // Stage 1: prune early tool outputs outside last 3 messages (safe boundary includes call_2 assistant!)
        let pruned = SessionCompactor.pruneEarlyToolOutputs(messages, protectRecentMessages: 3, maxToolChars: 600)
        #expect(pruned.count == messages.count)
        // Early tool result pruned while preserving toolCallID & toolName
        #expect(pruned[3].content.contains("Pruned earlier read_file output"))
        #expect(pruned[3].toolCallID == "call_1")
        #expect(pruned[3].toolName == "read_file")
        // Protected recent tail tool output untouched verbatim
        #expect(pruned[7].content == bulkyRecentOutput)

        // Stage 2: partition with protectRecentMessages = 2 lands on `call_2`'s `.tool` message at index 7;
        // safeTailStartIndex MUST walk back to include index 6 (the originating `.assistant` tool_calls turn)!
        let partition = SessionCompactor.partitionHeadMiddleTail(pruned, protectRecentMessages: 2)
        #expect(partition.head.count == 1)
        #expect(partition.head[0].role == .system)
        #expect(partition.tail.first?.role == .assistant)
        #expect(partition.tail.first?.toolCalls?.first?.id == "call_2")
        #expect(partition.tail.contains(where: { $0.role == .tool && $0.toolCallID == "call_2" }))
        // Middle should never start or end with an orphaned tool call without its result
        #expect(partition.middle.last?.toolCalls == nil)
    }

    @Test func shouldSynthesizeStructuredRollingLLMCheckpointWithThinkingOffAndGracefulFallback() async throws {
        final class BodyBox: @unchecked Sendable {
            private let lock = NSLock()
            var bodies: [String] = []
            func record(_ s: String) {
                lock.lock()
                defer { lock.unlock() }
                bodies.append(s)
            }
        }
        let recorder = BodyBox()

        let llmCheckpoint = """
        ## Goal
        Upgrade UK Plate Studio with FastAPI + 3D plate preview.

        ## Constraints & Preferences
        - Keep SQLite WAL files out of git diffs.
        - Preserve Studio Graphite theme.

        ## Progress
        ### Done
        - Created `backend/app.py` and `web/plate3d.js`.

        ### In Progress
        - Wiring end-to-end tests.

        ## Key Decisions & Open Issues
        - Rolled forward prior checkpoint constraints cleanly.

        ## Next Steps
        - Run pytest and verify 3D canvas renders.
        """

        let escaped = llmCheckpoint
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")

        let server = try StubHTTPServer { _, body in
            recorder.record(body)
            let sse = [
                "data: {\"choices\":[{\"delta\":{\"content\":\"\(escaped)\"}}]}",
                #"data: {"choices":[{"delta":{},"finish_reason":"stop"}],"usage":{"prompt_tokens":200,"completion_tokens":95,"total_tokens":295}}"#,
                "data: [DONE]",
            ].joined(separator: "\n") + "\n"
            return (200, "text/event-stream", sse)
        }
        defer { server.stop() }

        let endpoint = LocalEndpointConfig(
            engineID: .omlx,
            baseURL: URL(string: "http://127.0.0.1:\(server.port)")!,
            dialect: .openAI,
            modelID: "Qwen4-35B-A3B-oQ6e-mtp"
        )

        var history: [LocalChatMessage] = [
            LocalChatMessage(role: .user, content: "Build UK Plate Studio backend and 3D viewer"),
        ]
        for i in 1...8 {
            let cid = "c\(i)"
            history.append(LocalChatMessage(
                role: .assistant,
                content: "Step \(i)",
                toolCalls: [LocalToolCall(id: cid, name: "write_file", argumentsJSON: #"{"path":"backend/mod_\#(i).py","content":"x=1"}"#)]
            ))
            history.append(LocalChatMessage(
                role: .tool,
                content: String(repeating: "Wrote module \(i) details. ", count: 60),
                toolCallID: cid,
                toolName: "write_file"
            ))
        }
        history.append(LocalChatMessage(role: .user, content: "Now wire pytest"))
        history.append(LocalChatMessage(role: .assistant, content: "Starting pytest setup"))

        let compactor = SessionCompactor()
        let priorCheckpoint = "## Goal\nInitial plate scraper setup.\n## Constraints & Preferences\n- Zero external telemetry."

        let result = await compactor.compact(
            messages: history,
            priorSummary: priorCheckpoint,
            endpoint: endpoint,
            protectRecentMessages: 4,
            focusInstructions: "Preserve SQLite constraints"
        )

        #expect(result.usedLLMSummary == true)
        #expect(result.afterTokensEstimate < result.beforeTokensEstimate)
        #expect(result.messagesCompacted > 0)
        #expect(result.summaryMarkdown.contains("## Goal"))
        #expect(result.summaryMarkdown.contains("### Done"))
        #expect(result.summaryMarkdown.contains("## Next Steps"))

        // Verify local request forced thinking OFF (`enable_thinking: false`) and included prior checkpoint + focus
        #expect(recorder.bodies.count == 1)
        #expect(recorder.bodies[0].contains("\"enable_thinking\":false"))
        #expect(recorder.bodies[0].contains("PRIOR CHECKPOINT"))
        #expect(recorder.bodies[0].contains("Preserve SQLite constraints"))

        // Verify effective history builder preserves recent tail while prepending checkpoint
        let effective = SessionCompactor.buildEffectiveHistory(
            allMessages: history,
            compactedUpToMessageID: result.compactedUpToMessageID,
            summaryMarkdown: result.summaryMarkdown
        )
        #expect(effective.first?.content.hasPrefix(SessionCompactor.checkpointMarker) == true)
        #expect(effective.last?.content == "Starting pytest setup")
        #expect(effective.count < history.count)

        // Verify graceful deterministic fallback when endpoint returns HTTP 500
        let failingServer = try StubHTTPServer { _, _ in
            (500, "application/json", #"{"error":{"message":"server down"}}"#)
        }
        defer { failingServer.stop() }
        let failingEndpoint = LocalEndpointConfig(
            engineID: .omlx,
            baseURL: URL(string: "http://127.0.0.1:\(failingServer.port)")!,
            dialect: .openAI,
            modelID: "broken-local"
        )
        let fallbackResult = await compactor.compact(
            messages: history,
            priorSummary: priorCheckpoint,
            endpoint: failingEndpoint,
            protectRecentMessages: 4
        )
        #expect(fallbackResult.usedLLMSummary == false)
        #expect(fallbackResult.summaryMarkdown.contains("## Goal"))
        #expect(fallbackResult.summaryMarkdown.contains("backend/mod_1.py"))
        #expect(fallbackResult.summaryMarkdown.contains("Zero external telemetry"))
    }

    // MARK: - 2. Pillar B: SwarmPlan Parsing, Disjoint Ownership Guardrail & Parallel Execution

    @Test func shouldParseSwarmPlanDeduplicateOverlapsAndEnforceDisjointAllowedWritePaths() async throws {
        let rawOrchestratorReply = """
        Here is the parallel decomposition:
        ```json
        {
          "summary": "Split FastAPI backend and 3D WebGL frontend cleanly.",
          "verification_command": "pytest -q",
          "slices": [
            {
              "id": "worker-1",
              "role": "Backend API",
              "owned_files": ["backend/", "shared/config.json"],
              "instructions": "Build FastAPI routes inside backend/."
            },
            {
              "id": "worker-2",
              "role": "Frontend 3D",
              "owned_files": ["frontend/index.html", "backend/app.py", "shared/config.json"],
              "instructions": "Build interactive 3D plate viewer."
            },
            {
              "id": "worker-3",
              "role": "Extra Slice",
              "owned_files": ["tests/test_api.py"],
              "instructions": "Write tests."
            }
          ]
        }
        ```
        """

        // Cap at 2 workers and confirm overlapping files (`backend/app.py`, `shared/config.json`) are stripped from worker-2!
        let plan = StudioSwarmRunner.parseSwarmPlan(
            from: rawOrchestratorReply,
            maxWorkers: 2,
            fallbackPrompt: "Fallback goal"
        )
        #expect(plan.summary.contains("FastAPI backend"))
        #expect(plan.verificationCommand == "pytest -q")
        #expect(plan.slices.count == 2)
        #expect(plan.slices[0].id == "worker-1")
        #expect(plan.slices[0].ownedFiles == ["backend", "shared/config.json"])
        #expect(plan.slices[1].id == "worker-2")
        #expect(plan.slices[1].ownedFiles == ["frontend/index.html"])

        // Graceful fallback when non-JSON returned
        let fallbackPlan = StudioSwarmRunner.parseSwarmPlan(
            from: "Just do it in one pass without splitting.",
            maxWorkers: 3,
            fallbackPrompt: "Fix typo in README.md"
        )
        #expect(fallbackPlan.slices.count == 1)
        #expect(fallbackPlan.slices[0].id == "worker-1")

        // Targeted REVISE matching
        let affected = StudioSwarmRunner.parseAffectedWorkerIDs(
            from: "REVISE: Fix canvas sizing bug in frontend/index.html (worker-2).",
            slices: plan.slices
        )
        #expect(affected == ["worker-2"])

        // Disjoint `allowedWritePaths` guardrail in LocalAgentLoopRunner.executeTool
        let workspace = FileManager.default.temporaryDirectory
            .appending(path: "maiachat-swarm-ownership-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workspace) }

        try FileManager.default.createDirectory(at: workspace.appending(path: "frontend"), withIntermediateDirectories: true)
        try "<h1>Original</h1>".write(to: workspace.appending(path: "frontend/index.html"), atomically: true, encoding: .utf8)

        let worker1Owned: Set<String> = ["backend/", "shared/config.json"]

        // 1. Reading an unowned file is ALWAYS allowed
        let readUnowned = await LocalAgentLoopRunner.executeTool(
            LocalToolCall(id: "r1", name: "read_file", argumentsJSON: #"{"path":"frontend/index.html"}"#),
            workspaceURL: workspace,
            allowedWritePaths: worker1Owned
        )
        #expect(readUnowned.isError == false)
        #expect(readUnowned.output.contains("Original"))

        // 2. Writing inside an owned directory succeeds
        let writeOwnedDir = await LocalAgentLoopRunner.executeTool(
            LocalToolCall(id: "w1", name: "write_file", argumentsJSON: #"{"path":"backend/routes/plates.py","content":"ok = True\n"}"#),
            workspaceURL: workspace,
            allowedWritePaths: worker1Owned
        )
        #expect(writeOwnedDir.isError == false)
        #expect(FileManager.default.fileExists(atPath: workspace.appending(path: "backend/routes/plates.py").path))

        // 3. Writing or editing an unowned file is BLOCKED cleanly
        let writeUnowned = await LocalAgentLoopRunner.executeTool(
            LocalToolCall(id: "w2", name: "write_file", argumentsJSON: #"{"path":"frontend/index.html","content":"hacked"}"#),
            workspaceURL: workspace,
            allowedWritePaths: worker1Owned
        )
        #expect(writeUnowned.isError == true)
        #expect(writeUnowned.output.contains("Swarm file ownership guardrail"))

        let editUnowned = await LocalAgentLoopRunner.executeTool(
            LocalToolCall(id: "e1", name: "edit_file", argumentsJSON: #"{"path":"frontend/index.html","old_text":"Original","new_text":"Mutated"}"#),
            workspaceURL: workspace,
            allowedWritePaths: worker1Owned
        )
        #expect(editUnowned.isError == true)
        #expect(editUnowned.output.contains("Swarm file ownership guardrail"))

        let deleteUnowned = await LocalAgentLoopRunner.executeTool(
            LocalToolCall(id: "d1", name: "delete_file", argumentsJSON: #"{"path":"frontend/index.html"}"#),
            workspaceURL: workspace,
            allowedWritePaths: worker1Owned
        )
        #expect(deleteUnowned.isError == true)
        // Original unowned file remains completely untouched!
        let stillIntact = try String(contentsOf: workspace.appending(path: "frontend/index.html"), encoding: .utf8)
        #expect(stillIntact == "<h1>Original</h1>")
    }

    @Test func shouldExecuteParallelSwarmTaskGroupWithTargetedReviewAndAggregateRunMetrics() async throws {
        let workspace = FileManager.default.temporaryDirectory
            .appending(path: "maiachat-swarm-e2e-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workspace) }

        final class SwarmMockState: @unchecked Sendable {
            private let lock = NSLock()
            var orchestratorCalls = 0
            var worker1Calls = 0
            var worker2Calls = 0
            func nextOrch() -> Int { lock.lock(); defer { lock.unlock() }; orchestratorCalls += 1; return orchestratorCalls }
            func nextW1() -> Int { lock.lock(); defer { lock.unlock() }; worker1Calls += 1; return worker1Calls }
            func nextW2() -> Int { lock.lock(); defer { lock.unlock() }; worker2Calls += 1; return worker2Calls }
        }
        let mockState = SwarmMockState()

        // Mock Orchestrator Server:
        // Call 1: Decomposes into worker-1 (backend/api.txt) & worker-2 (frontend/ui.txt) + verification command
        // Call 2: Review Round 1 -> REVISE naming worker-2 ONLY
        // Call 3: Review Round 2 -> APPROVED
        let orchServer = try StubHTTPServer { _, _ in
            let call = mockState.nextOrch()
            let reply: String
            if call == 1 {
                reply = #"""
                ```json
                {
                  "summary": "Build backend and frontend files in parallel.",
                  "verification_command": "test -f backend/api.txt && grep -q V2 frontend/ui.txt",
                  "slices": [
                    {
                      "id": "worker-1",
                      "role": "Backend",
                      "owned_files": ["backend/api.txt"],
                      "instructions": "Write backend/api.txt"
                    },
                    {
                      "id": "worker-2",
                      "role": "Frontend",
                      "owned_files": ["frontend/ui.txt"],
                      "instructions": "Write frontend/ui.txt"
                    }
                  ]
                }
                ```
                """#
            } else if call == 2 {
                reply = "REVISE: worker-2 needs to update frontend/ui.txt to include V2."
            } else {
                reply = "APPROVED: Both backend/api.txt and frontend/ui.txt are complete and verified."
            }
            let escaped = reply
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
                .replacingOccurrences(of: "\n", with: "\\n")
            let sse = [
                "data: {\"choices\":[{\"delta\":{\"content\":\"\(escaped)\"}}]}",
                #"data: {"choices":[{"delta":{},"finish_reason":"stop"}],"usage":{"prompt_tokens":300,"completion_tokens":120,"total_tokens":420}}"#,
                "data: [DONE]",
            ].joined(separator: "\n") + "\n"
            return (200, "text/event-stream", sse)
        }
        defer { orchServer.stop() }

        // Mock Worker Server (serves both parallel workers concurrently, branching by worker ID in system prompt)
        let workerServer = try StubHTTPServer { _, body in
            if body.contains("Swarm worker `worker-1`") {
                let turn = mockState.nextW1()
                if turn == 1 {
                    let sse = [
                        #"data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"w1_call","function":{"name":"write_file","arguments":"{\"path\":\"backend/api.txt\",\"content\":\"API_READY\"}"}}]}}]}"#,
                        #"data: {"choices":[{"delta":{},"finish_reason":"tool_calls"}],"usage":{"prompt_tokens":400,"completion_tokens":50,"total_tokens":450,"generation_tokens_per_second":210.0}}"#,
                        "data: [DONE]",
                    ].joined(separator: "\n") + "\n"
                    return (200, "text/event-stream", sse)
                }
                let sse = [
                    #"data: {"choices":[{"delta":{"content":"Wrote backend/api.txt"}}]}"#,
                    #"data: {"choices":[{"delta":{},"finish_reason":"stop"}],"usage":{"prompt_tokens":450,"completion_tokens":20,"total_tokens":470,"generation_tokens_per_second":220.0}}"#,
                    "data: [DONE]",
                ].joined(separator: "\n") + "\n"
                return (200, "text/event-stream", sse)
            } else {
                let turn = mockState.nextW2()
                if turn == 1 {
                    // Round 1: writes V1 (causes verification failure & targeted REVISE for worker-2)
                    let sse = [
                        #"data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"w2_call_1","function":{"name":"write_file","arguments":"{\"path\":\"frontend/ui.txt\",\"content\":\"UI_V1\"}"}}]}}]}"#,
                        #"data: {"choices":[{"delta":{},"finish_reason":"tool_calls"}],"usage":{"prompt_tokens":420,"completion_tokens":55,"total_tokens":475,"generation_tokens_per_second":195.0}}"#,
                        "data: [DONE]",
                    ].joined(separator: "\n") + "\n"
                    return (200, "text/event-stream", sse)
                } else if turn == 2 {
                    let sse = [
                        #"data: {"choices":[{"delta":{"content":"Wrote frontend/ui.txt V1"}}]}"#,
                        #"data: {"choices":[{"delta":{},"finish_reason":"stop"}],"usage":{"prompt_tokens":460,"completion_tokens":20,"total_tokens":480,"generation_tokens_per_second":200.0}}"#,
                        "data: [DONE]",
                    ].joined(separator: "\n") + "\n"
                    return (200, "text/event-stream", sse)
                } else if turn == 3 {
                    // Round 2 (targeted re-dispatch of worker-2 ONLY): writes V2
                    let sse = [
                        #"data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"w2_call_2","function":{"name":"write_file","arguments":"{\"path\":\"frontend/ui.txt\",\"content\":\"UI_V2\"}"}}]}}]}"#,
                        #"data: {"choices":[{"delta":{},"finish_reason":"tool_calls"}],"usage":{"prompt_tokens":480,"completion_tokens":55,"total_tokens":535,"generation_tokens_per_second":230.0}}"#,
                        "data: [DONE]",
                    ].joined(separator: "\n") + "\n"
                    return (200, "text/event-stream", sse)
                }
                let sse = [
                    #"data: {"choices":[{"delta":{"content":"Updated frontend/ui.txt to V2"}}]}"#,
                    #"data: {"choices":[{"delta":{},"finish_reason":"stop"}],"usage":{"prompt_tokens":500,"completion_tokens":20,"total_tokens":520,"generation_tokens_per_second":240.0}}"#,
                    "data: [DONE]",
                ].joined(separator: "\n") + "\n"
                return (200, "text/event-stream", sse)
            }
        }
        defer { workerServer.stop() }

        let orchEndpoint = LocalEndpointConfig(
            engineID: nil,
            baseURL: URL(string: "http://127.0.0.1:\(orchServer.port)")!,
            dialect: .openAI,
            modelID: "claude-opus-5.5",
            label: "Orchestrator Opus"
        )
        let workerEndpoint = LocalEndpointConfig(
            engineID: .omlx,
            baseURL: URL(string: "http://127.0.0.1:\(workerServer.port)")!,
            dialect: .openAI,
            modelID: "Qwen4-35B-A3B-oQ6e-mtp"
        )
        let workerSpec = SwarmWorkerEndpointSpec(
            endpoint: workerEndpoint,
            label: "oMLX · Qwen4-35B",
            isLocal: true
        )

        let config = SwarmConfiguration(
            workspaceURL: workspace,
            orchestrator: orchEndpoint,
            orchestratorLabel: "Orchestrator Opus",
            defaultWorker: workerSpec,
            workerCount: 2,
            maxWorkerIterations: 6,
            maxReviewRounds: 3,
            approvalPolicy: .fullAccess,
            enforceFileOwnership: true
        )

        var runMetrics = StudioRunMetrics(
            executionMode: .swarm,
            workspacePath: workspace.path,
            promptPreview: "Build backend + frontend in parallel",
            orchestratorLabel: "Orchestrator Opus",
            orchestratorIsSubscriptionCLI: false,
            coderLabel: "oMLX · Qwen4-35B",
            coderIsLocal: true
        )

        let runner = StudioSwarmRunner()
        let stream = await runner.run(prompt: "Build backend and frontend in parallel", history: [], configuration: config)

        var reviewRounds: [(round: Int, approved: Bool, affected: [String])] = []
        var verifyExits: [Int] = []
        var completedWorkers: [SwarmWorkerState] = []

        for await event in stream {
            switch event {
            case .orchestratorTurnCompleted(let msg):
                if let t = msg.telemetry {
                    runMetrics.recordTurn(role: .orchestrator, modelLabel: "Orchestrator Opus", isLocal: false, telemetry: t)
                }
            case .workerTurnStats(let workerID, _, _, _, _, let telemetry):
                if let t = telemetry {
                    runMetrics.recordTurn(role: .coder, modelLabel: "oMLX · Qwen4-35B", isLocal: true, telemetry: t, workerID: workerID)
                }
            case .workerFileWritten(let workerID, let path, let action, let label):
                runMetrics.recordFileAttribution(path: path, action: action, authorRole: workerID, modelLabel: label, workerID: workerID)
            case .verificationCompleted(_, let exitCode, _):
                verifyExits.append(exitCode)
            case .reviewCompleted(let round, let approved, _, let affected):
                reviewRounds.append((round, approved, affected))
            case .completed(_, let workers):
                completedWorkers = workers
            default:
                break
            }
        }

        // Verify both files written cleanly on disk with V2 fix applied
        let backendContent = try String(contentsOf: workspace.appending(path: "backend/api.txt"), encoding: .utf8)
        let frontendContent = try String(contentsOf: workspace.appending(path: "frontend/ui.txt"), encoding: .utf8)
        #expect(backendContent == "API_READY")
        #expect(frontendContent == "UI_V2")

        // Verify targeted re-dispatch: worker-1 ran ONLY in Round 1 (2 calls), worker-2 ran in Round 1 & Round 2 (4 calls)
        #expect(mockState.worker1Calls == 2)
        #expect(mockState.worker2Calls == 4)
        #expect(verifyExits == [1, 0])
        #expect(reviewRounds.count == 2)
        #expect(reviewRounds[0].approved == false)
        #expect(reviewRounds[0].affected == ["worker-2"])
        #expect(reviewRounds[1].approved == true)
        #expect(completedWorkers.count == 2)
        #expect(completedWorkers.allSatisfy { $0.status == .completed })

        // Verify StudioRunMetrics captured Orchestrator + both workers + per-worker file attributions and archived to .maiachat/runs/
        let summary = runMetrics.summary
        #expect(summary.orchestrator.turnCount == 3)
        #expect(summary.coder.turnCount >= 6)
        #expect(summary.filesWrittenByCoder.contains("backend/api.txt"))
        #expect(summary.filesWrittenByCoder.contains("frontend/ui.txt"))
        let hasWorker1Attribution = runMetrics.fileAttributions.contains { $0.workerID == "worker-1" && $0.path == "backend/api.txt" }
        let hasWorker2Attribution = runMetrics.fileAttributions.contains { $0.workerID == "worker-2" && $0.path == "frontend/ui.txt" }
        #expect(hasWorker1Attribution)
        #expect(hasWorker2Attribution)

        _ = try runMetrics.writeLedger(to: workspace)
        let archived = StudioRunMetrics.loadRunHistory(from: workspace)
        #expect(archived.count == 1)
        #expect(archived[0].executionMode == .swarm)
    }

    // MARK: - 3. StudioPersistedSettings Phase 2 Persistence Round-Trip

    @Test func shouldPersistAndRestorePhase2CompactionAndSwarmSettings() throws {
        let suite = "com.maiachat.tests.phase2settings.\(UUID().uuidString)"
        let store = StudioPersistedSettingsStore(suiteName: suite)
        defer {
            store.clear()
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        }

        let settings = StudioPersistedSettings(
            executionMode: .swarm,
            autoCompactThreshold: 0.75,
            swarmWorkerCount: 4,
            swarmWorkerEndpointIDs: ["local:omlx", "", "openrouter"],
            swarmEnforceFileOwnership: false
        )
        store.save(settings)

        let reloaded = try #require(StudioPersistedSettingsStore(suiteName: suite).load())
        #expect(reloaded.executionMode == .swarm)
        #expect(reloaded.executionMode.hybridExecutionMode == .swarm)
        #expect(reloaded.autoCompactThreshold == 0.75)
        #expect(reloaded.swarmWorkerCount == 4)
        #expect(reloaded.swarmWorkerEndpointIDs == ["local:omlx", "", "openrouter"])
        #expect(reloaded.swarmEnforceFileOwnership == false)

        // Clamping & backward-compatible defaults on legacy JSON missing Phase 2 fields
        let legacyJSON = Data(#"{"executionMode":"orchestratorCoder"}"#.utf8)
        let decodedLegacy = try JSONDecoder().decode(StudioPersistedSettings.self, from: legacyJSON)
        #expect(decodedLegacy.autoCompactThreshold == 0.80)
        #expect(decodedLegacy.swarmWorkerCount == 3)
        #expect(decodedLegacy.swarmWorkerEndpointIDs.isEmpty)
        #expect(decodedLegacy.swarmEnforceFileOwnership == true)

        let clampedJSON = Data(#"{"autoCompactThreshold":0.0,"swarmWorkerCount":99}"#.utf8)
        let decodedClamped = try JSONDecoder().decode(StudioPersistedSettings.self, from: clampedJSON)
        #expect(decodedClamped.autoCompactThreshold == 0.0)
        #expect(decodedClamped.swarmWorkerCount == 4)
    }

    @Test func shouldUseWallClockElapsedAndNormalizeWorkspacePathsForSwarmMetrics() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        var metrics = StudioRunMetrics(
            startedAt: t0,
            finishedAt: t0.addingTimeInterval(600),
            executionMode: .swarm,
            workspacePath: "/tmp/demo-swarm-ws",
            orchestratorLabel: "Claude Code · Opus 5.5",
            coderLabel: "oMLX · Local",
            coderIsLocal: true
        )
        // Simulate 4 parallel workers summing to 1600s compute inside a 600s wall-clock run
        for w in 1...4 {
            metrics.recordTurn(
                role: .coder,
                modelLabel: "oMLX · Local",
                isLocal: true,
                telemetry: LocalStreamTelemetry(
                    decodeTokensPerSecond: 50,
                    promptTokens: 1000,
                    completionTokens: 500,
                    elapsedSeconds: 400
                ),
                workerID: "worker-\(w)"
            )
        }
        metrics.recordFileAttribution(
            path: "/tmp/demo-swarm-ws/js/chart.js",
            action: "write_file",
            authorRole: "worker-3",
            modelLabel: "oMLX · Local",
            workerID: "worker-3"
        )
        metrics.recordFileAttribution(
            path: "./js/chart.js",
            action: "edit_file",
            authorRole: "worker-3",
            modelLabel: "oMLX · Local",
            workerID: "worker-3"
        )

        let summary = metrics.summary
        #expect(summary.comparison.totalElapsedSeconds == 600)
        #expect(summary.coder.elapsedSeconds == 1600)
        #expect(summary.filesWrittenByCoder == ["js/chart.js"])
        #expect(metrics.uniqueFileAttributions.count == 1)
        #expect(metrics.uniqueFileAttributions[0].path == "js/chart.js")
    }

    @Test func shouldAdaptSwarmConcurrencyDownOnKVSaturationAndKeepFastModelsAtFullParallelism() async {
        // 1. Bandwidth-bound looped 3B model: starts at 4, steps 4->2->1 on KV collapse, recovers 1->2->4
        let slowGov = SwarmConcurrencyGovernor(maxWorkers: 4, enabled: true)
        #expect(await slowGov.activeLimit == 4)

        // Early fast turns at 6K context establish baseline ~45 tok/s, staying at 4
        let early = await slowGov.evaluateTelemetry(promptTokens: 6_000, decodeTPS: 45.0, activeDuringTurn: 4)
        #expect(early == nil)
        #expect(await slowGov.activeLimit == 4)

        // Moderate KV pressure at 20K ctx (22 tok/s < 50% baseline): steps 4 -> 2
        let step1 = await slowGov.evaluateTelemetry(promptTokens: 20_000, decodeTPS: 22.0, activeDuringTurn: 4)
        #expect(step1?.previousLimit == 4)
        #expect(step1?.newLimit == 2)
        #expect(await slowGov.activeLimit == 2)

        // Severe KV collapse at 40K ctx (14 tok/s): steps 2 -> 1 (single-worker peak speed)
        let step2 = await slowGov.evaluateTelemetry(promptTokens: 40_000, decodeTPS: 14.0, activeDuringTurn: 2)
        #expect(step2?.previousLimit == 2)
        #expect(step2?.newLimit == 1)
        #expect(await slowGov.activeLimit == 1)

        // Verify semaphore serialization when activeLimit == 1 (second waiter blocks until first releases)
        let firstActive = await slowGov.acquire()
        #expect(firstActive == 1)
        let secondFinished = Task {
            let active = await slowGov.acquire()
            _ = await slowGov.release(promptTokens: 8_000, decodeTPS: 55.0, activeDuringTurn: active)
            return active
        }
        try? await Task.sleep(for: .milliseconds(40))
        #expect(await slowGov.inFlight == 1)
        _ = await slowGov.release(promptTokens: 8_000, decodeTPS: 55.0, activeDuringTurn: 1)
        let secondActive = await secondFinished.value
        #expect(secondActive == 1)
        // Two consecutive fast low-context turns (55 tok/s at 8K ctx) step limit back up 1 -> 2
        #expect(await slowGov.activeLimit == 2)

        // 2. Fast hybrid MoE model (e.g. Qwen 4 35B at 105-189 tok/s): NEVER throttles
        let fastGov = SwarmConcurrencyGovernor(maxWorkers: 4, enabled: true)
        #expect(await fastGov.evaluateTelemetry(promptTokens: 8_000, decodeTPS: 130.0, activeDuringTurn: 4) == nil)
        #expect(await fastGov.evaluateTelemetry(promptTokens: 28_000, decodeTPS: 105.0, activeDuringTurn: 4) == nil)
        #expect(await fastGov.evaluateTelemetry(promptTokens: 42_000, decodeTPS: 88.0, activeDuringTurn: 4) == nil)
        #expect(await fastGov.activeLimit == 4)
    }

    @Test func shouldDetectDegenerateRepetitionLoopWithoutFalsePositivesOnNormalCode() {
        // 1. Degenerate reasoning loop repeating the same sentence 7 times -> triggers
        var detector = StreamRepetitionDetector()
        let loopingPhrase = "Wait, let me verify whether CONFIG.FPS is exported properly in js/engine.js before finishing. "
        var triggered: String?
        for _ in 0..<8 {
            if let reason = detector.ingest(loopingPhrase) {
                triggered = reason
                break
            }
        }
        #expect(triggered != nil)

        // 2. Normal JS/HTML code with varied lines and indentation -> never triggers
        var codeDetector = StreamRepetitionDetector()
        var codeTriggered: String?
        for i in 1...40 {
            let line = "const value_\(i) = Math.round(computeThroughput(workers[\(i)], bandwidthGBs) * 10) / 10;\n"
            if let reason = codeDetector.ingest(line) {
                codeTriggered = reason
                break
            }
        }
        #expect(codeTriggered == nil)
    }
}

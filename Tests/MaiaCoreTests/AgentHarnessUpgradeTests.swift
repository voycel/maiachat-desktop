import Foundation
import Network
import Testing
@testable import MaiaCore

struct AgentHarnessUpgradeTests {
    private final class StubHTTPServer: @unchecked Sendable {
        let port: UInt16
        private let listener: NWListener
        private let queue = DispatchQueue(label: "AgentHarnessUpgradeStubServer")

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

    private final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        private var items: [String] = []

        func nextAndRecord(_ body: String) -> Int {
            lock.lock()
            defer { lock.unlock() }
            count += 1
            items.append(body)
            return count
        }

        var bodies: [String] {
            lock.lock()
            defer { lock.unlock() }
            return items
        }
    }

    // MARK: - 1. Until Done Runs Seamlessly Past 16 Turns (Mock 22-Turn Loop)

    @Test func shouldRunSeamlesslyPast16TurnsInUntilDoneModeAndTerminateNaturally() async throws {
        let workspace = FileManager.default.temporaryDirectory
            .appending(path: "maia-untildone-22-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workspace) }

        let recorder = Recorder()
        let server = try StubHTTPServer { _, body in
            let turn = recorder.nextAndRecord(body)
            if turn <= 21 {
                let filename = "part_\(turn).txt"
                let sse = [
                    #"data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_\#(turn)","function":{"name":"write_file","arguments":"{\"path\":\"\#(filename)\",\"content\":\"step \#(turn)\"}"}}]}}]}"#,
                    #"data: {"choices":[{"delta":{},"finish_reason":"tool_calls"}]}"#,
                    "data: [DONE]",
                ].joined(separator: "\n") + "\n"
                return (200, "text/event-stream", sse)
            } else {
                let sse = [
                    #"data: {"choices":[{"delta":{"content":"All 21 files created cleanly in 22 turns."}}]}"#,
                    #"data: {"choices":[{"delta":{},"finish_reason":"stop"}]}"#,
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
            modelID: "Qwen4-35B-A3B-oQ4e-mtp"
        )
        // Default turnLimit must be `.untilDone` (no 16-turn wall!)
        let config = AgentLoopConfiguration(
            mode: .agent,
            workspaceURL: workspace,
            routing: HybridRoutingConfig(primaryLocal: endpoint),
            approvalPolicy: .fullAccess
        )
        #expect(config.turnLimit == .untilDone)

        let runner = LocalAgentLoopRunner()
        var startedIterations: [(Int, Int?)] = []
        var pausedEvents: [AgentLoopStopReason] = []
        var finalText = ""
        var finalIterations = 0

        for await event in await runner.run(prompt: "Build 21 modular parts", configuration: config) {
            switch event {
            case .iterationStarted(let iter, let maxIters, _):
                startedIterations.append((iter, maxIters))
            case .paused(let reason, _, _):
                pausedEvents.append(reason)
            case .completed(let text, let iters, _, _):
                finalText = text
                finalIterations = iters
            default:
                break
            }
        }

        #expect(finalIterations == 22)
        #expect(startedIterations.count == 22)
        // In `.untilDone` mode, `maxIterations` in `.iterationStarted` is `nil` so UI renders `Step 18` without `/16`
        #expect(startedIterations.allSatisfy { $0.1 == nil })
        #expect(pausedEvents.isEmpty)
        #expect(finalText.contains("All 21 files created cleanly"))
        #expect(FileManager.default.fileExists(atPath: workspace.appending(path: "part_1.txt").path))
        #expect(FileManager.default.fileExists(atPath: workspace.appending(path: "part_21.txt").path))
    }

    // MARK: - 2. Doom-Loop Detector: Nudge on Repeat #3, Halt Cleanly on Repeat #5 (+ 4-in-6 & 10-Turn No-Progress)

    @Test func shouldInjectRecoveryNudgeOnRepeat3AndHaltCleanlyOnRepeat5() async throws {
        let workspace = FileManager.default.temporaryDirectory
            .appending(path: "maia-doom-loop-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workspace) }
        try "hello world\n".write(to: workspace.appending(path: "app.swift"), atomically: true, encoding: .utf8)

        let recorder = Recorder()
        let server = try StubHTTPServer { _, body in
            let turn = recorder.nextAndRecord(body)
            // Repeatedly try an edit_file call with non-matching old_text so it fails identically every turn.
            let sse = [
                #"data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"doom_\#(turn)","function":{"name":"edit_file","arguments":"{\"path\":\"app.swift\",\"old_text\":\"NON_EXISTENT_TOKEN\",\"new_text\":\"UPDATED\"}"}}]}}]}"#,
                #"data: {"choices":[{"delta":{},"finish_reason":"tool_calls"}]}"#,
                "data: [DONE]",
            ].joined(separator: "\n") + "\n"
            return (200, "text/event-stream", sse)
        }
        defer { server.stop() }

        let endpoint = LocalEndpointConfig(
            engineID: .omlx,
            baseURL: URL(string: "http://127.0.0.1:\(server.port)")!,
            dialect: .openAI,
            modelID: "Qwen4-35B"
        )
        let config = AgentLoopConfiguration(
            mode: .agent,
            workspaceURL: workspace,
            routing: HybridRoutingConfig(primaryLocal: endpoint),
            turnLimit: .untilDone,
            approvalPolicy: .fullAccess
        )

        let runner = LocalAgentLoopRunner()
        var notices: [String] = []
        var pausedReason: AgentLoopStopReason?
        var pausedSummary = ""
        var completedText = ""
        var completedIterations = 0

        for await event in await runner.run(prompt: "Fix app.swift", configuration: config) {
            switch event {
            case .runNotice(let notice):
                notices.append(notice)
            case .paused(let reason, let summary, _):
                pausedReason = reason
                pausedSummary = summary
            case .completed(let text, let iters, _, _):
                completedText = text
                completedIterations = iters
            default:
                break
            }
        }

        // Halted cleanly right on repeat #5 instead of spinning to 250!
        #expect(completedIterations == 5)
        #expect(pausedReason == .doomLoopHalted)
        #expect(!pausedSummary.isEmpty)
        #expect(completedText.contains("repeated failing action"))
        #expect(notices.contains(where: { $0.contains("repeated failing") }))

        // Turn 4 request (index 3) must contain the recovery nudge injected after repeat #3; Turn 3 (index 2) must not.
        let bodies = recorder.bodies
        #expect(bodies.count == 5)
        #expect(!bodies[2].contains("Recovery nudge:"))
        #expect(bodies[3].contains("Recovery nudge:"))
    }

    @Test func shouldTrigger4Of6FailingNudgeAnd10TurnPostNudgeNoProgressHaltInGuardUnitChecks() {
        // 1. 4 identical failing tool signatures inside the last 6 calls triggers recovery nudge even with interleaving
        var guard4of6 = AgentDoomLoopGuard()
        let failCall = (
            toolName: "edit_file",
            argumentsJSON: #"{"new_text":"b","old_text":"missing","path":"a.swift"}"#,
            output: "Target text not found in a.swift",
            isError: true
        )
        let failCallReorderedKeys = (
            toolName: "edit_file",
            argumentsJSON: #"{"path":"a.swift","old_text":"missing","new_text":"b"}"#,
            output: "Target text not found in a.swift",
            isError: true
        )
        let readCall = (
            toolName: "read_file",
            argumentsJSON: #"{"path":"a.swift"}"#,
            output: "1: hello",
            isError: false
        )

        #expect(guard4of6.recordTurn(results: [failCall]) == .allow)
        #expect(guard4of6.recordTurn(results: [failCallReorderedKeys]) == .allow)
        #expect(guard4of6.recordTurn(results: [readCall]) == .allow)
        #expect(guard4of6.recordTurn(results: [failCall]) == .allow)
        let decision5 = guard4of6.recordTurn(results: [failCallReorderedKeys])
        if case .nudge(let notice, let prompt) = decision5 {
            #expect(notice.contains("edit_file"))
            #expect(prompt.contains("Recovery nudge:"))
        } else {
            Issue.record("Expected .nudge on 4th identical failing call in last 6, got \(decision5)")
        }

        // 2. 10 consecutive turns with zero state-changing progress after a nudge halts cleanly with .noProgressHalted
        var noProgressGuard = AgentDoomLoopGuard()
        let repeatedRead = (
            toolName: "list_files",
            argumentsJSON: "{}",
            output: "README.md",
            isError: false
        )
        #expect(noProgressGuard.recordTurn(results: [repeatedRead]) == .allow)
        #expect(noProgressGuard.recordTurn(results: [repeatedRead]) == .allow)
        let nudgeDecision = noProgressGuard.recordTurn(results: [repeatedRead])
        if case .nudge = nudgeDecision {
            // Expected at repeat #3
        } else {
            Issue.record("Expected .nudge at repeat #3, got \(nudgeDecision)")
        }

        // Now run 9 distinct read-only turns (zero state-changing progress) -> still allowed; 10th -> halts!
        for i in 1...9 {
            let d = noProgressGuard.recordTurn(results: [(
                toolName: "read_file",
                argumentsJSON: #"{"path":"f_\#(i).swift"}"#,
                output: "content \(i)",
                isError: false
            )])
            #expect(d == .allow)
        }
        let tenth = noProgressGuard.recordTurn(results: [(
            toolName: "read_file",
            argumentsJSON: #"{"path":"f_10.swift"}"#,
            output: "content 10",
            isError: false
        )])
        if case .halt(let reason, _) = tenth {
            #expect(reason == .noProgressHalted)
        } else {
            Issue.record("Expected .halt(.noProgressHalted) after 10 post-nudge no-progress turns, got \(tenth)")
        }
    }

    // MARK: - 3. Mid-Run Auto-Compaction at ~72% Context Budget

    @Test func shouldCompactOversizedOlderToolOutputsMidRunAndEmitSubtleStatusNotice() async throws {
        let workspace = FileManager.default.temporaryDirectory
            .appending(path: "maia-midrun-compact-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workspace) }

        try "export const recentData = 'FRESH_RECENT_FILE_CONTENT';\n"
            .write(to: workspace.appending(path: "recent.ts"), atomically: true, encoding: .utf8)

        let recorder = Recorder()
        let server = try StubHTTPServer { _, body in
            let turn = recorder.nextAndRecord(body)
            if turn == 1 {
                let sse = [
                    #"data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"recent_read","function":{"name":"read_file","arguments":"{\"path\":\"recent.ts\"}"}}]}}]}"#,
                    #"data: {"choices":[{"delta":{},"finish_reason":"tool_calls"}],"usage":{"prompt_tokens":2300,"completion_tokens":30,"total_tokens":2330}}"#,
                    "data: [DONE]",
                ].joined(separator: "\n") + "\n"
                return (200, "text/event-stream", sse)
            } else {
                let sse = [
                    #"data: {"choices":[{"delta":{"content":"Finished smoothly after mid-run compaction."}}]}"#,
                    #"data: {"choices":[{"delta":{},"finish_reason":"stop"}],"usage":{"prompt_tokens":750,"completion_tokens":20,"total_tokens":770}}"#,
                    "data: [DONE]",
                ].joined(separator: "\n") + "\n"
                return (200, "text/event-stream", sse)
            }
        }
        defer { server.stop() }

        // Seed history with an original user goal, an earlier write_file, and 8 oversized older tool messages
        var history: [LocalChatMessage] = [
            LocalChatMessage(role: .user, content: "ORIGINAL_USER_GOAL: Build Nobita House 3D diorama"),
        ]
        for i in 1...8 {
            let callID = "hist_\(i)"
            if i == 1 {
                history.append(LocalChatMessage(
                    role: .assistant,
                    content: "Writing base layout",
                    toolCalls: [LocalToolCall(
                        id: callID,
                        name: "write_file",
                        argumentsJSON: #"{"path":"house/base.sculta","content":""# + String(repeating: "BASE_GEOM ", count: 120) + #""}"#
                    )]
                ))
            } else {
                history.append(LocalChatMessage(
                    role: .assistant,
                    content: "Inspecting part \(i)",
                    toolCalls: [LocalToolCall(id: callID, name: "read_file", argumentsJSON: #"{"path":"part_\#(i).sculta"}"#)]
                ))
            }
            history.append(LocalChatMessage(
                role: .tool,
                content: "VERBOSE_OLD_OUTPUT_\(i)\n" + String(repeating: "DETAIL_LINE_\(i) ", count: 160),
                toolCallID: callID,
                toolName: i == 1 ? "write_file" : "read_file"
            ))
        }

        let endpoint = LocalEndpointConfig(
            engineID: .omlx,
            baseURL: URL(string: "http://127.0.0.1:\(server.port)")!,
            dialect: .openAI,
            modelID: "Qwen4-35B-A3B-oQ4e-mtp"
        )
        // Context limit 3000 -> 72% threshold is 2160 tokens, well below the seeded prompt size!
        let config = AgentLoopConfiguration(
            mode: .agent,
            workspaceURL: workspace,
            routing: HybridRoutingConfig(primaryLocal: endpoint),
            turnLimit: .untilDone,
            midRunCompactionThreshold: 0.72,
            approvalPolicy: .fullAccess,
            activeContextLimitTokens: 3_000
        )

        let runner = LocalAgentLoopRunner()
        var notices: [String] = []
        var finalText = ""

        for await event in await runner.run(prompt: "Inspect recent.ts and finish", history: history, configuration: config) {
            switch event {
            case .runNotice(let notice):
                notices.append(notice)
            case .completed(let text, _, _, _):
                finalText = text
            default:
                break
            }
        }

        #expect(finalText.contains("Finished smoothly"))
        #expect(notices.contains("Compacted earlier tool output to keep working"))

        let bodies = recorder.bodies
        #expect(bodies.count == 2)
        // Original user goal and latest tool result must remain intact while oldest verbose output was compacted
        #expect(bodies[1].contains("ORIGINAL_USER_GOAL: Build Nobita House 3D diorama"))
        #expect(bodies[1].contains("FRESH_RECENT_FILE_CONTENT"))
        #expect(!bodies[1].contains("DETAIL_LINE_1 DETAIL_LINE_1"))
    }

    // MARK: - 4. Fixed Cap (.fixed(16)) Enforces Cap & Emits Non-Blank Continuation Summary

    @Test func shouldEnforceFixed16TurnCapAndEmitClearContinuationSummaryInsteadOfBlankStop() async throws {
        let workspace = FileManager.default.temporaryDirectory
            .appending(path: "maia-fixed-16-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workspace) }

        let recorder = Recorder()
        let server = try StubHTTPServer { _, body in
            let turn = recorder.nextAndRecord(body)
            // Keep writing distinct files every turn with zero assistant prose (reproduces the old blank-stop bug!)
            let sse = [
                #"data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"fix_\#(turn)","function":{"name":"write_file","arguments":"{\"path\":\"module_\#(turn).swift\",\"content\":\"let v\#(turn) = \#(turn)\"}"}}]}}]}"#,
                #"data: {"choices":[{"delta":{},"finish_reason":"tool_calls"}]}"#,
                "data: [DONE]",
            ].joined(separator: "\n") + "\n"
            return (200, "text/event-stream", sse)
        }
        defer { server.stop() }

        let endpoint = LocalEndpointConfig(
            engineID: .omlx,
            baseURL: URL(string: "http://127.0.0.1:\(server.port)")!,
            dialect: .openAI,
            modelID: "Qwen4-35B-A3B-oQ4e-mtp"
        )
        let config = AgentLoopConfiguration(
            mode: .agent,
            workspaceURL: workspace,
            routing: HybridRoutingConfig(primaryLocal: endpoint),
            turnLimit: .fixed(16),
            approvalPolicy: .fullAccess
        )

        let runner = LocalAgentLoopRunner()
        var startedIterations: [(Int, Int?)] = []
        var pausedReason: AgentLoopStopReason?
        var pausedSummary = ""
        var finalText = ""
        var finalIterations = 0
        var finalMessages: [LocalChatMessage] = []

        for await event in await runner.run(prompt: "Generate 30 modules", configuration: config) {
            switch event {
            case .iterationStarted(let iter, let maxIters, _):
                startedIterations.append((iter, maxIters))
            case .paused(let reason, let summary, _):
                pausedReason = reason
                pausedSummary = summary
            case .completed(let text, let iters, let msgs, _):
                finalText = text
                finalIterations = iters
                finalMessages = msgs
            default:
                break
            }
        }

        #expect(finalIterations == 16)
        #expect(startedIterations.count == 16)
        #expect(startedIterations.allSatisfy { $0.1 == 16 })
        #expect(pausedReason == .fixedTurnLimitReached)
        #expect(!pausedSummary.isEmpty)
        #expect(finalText.contains("Paused at the 16-turn limit"))
        #expect(finalText.contains("Continue"))
        #expect(finalText.contains("module_1.swift"))
        // Last message in transcript must be the structured assistant stop summary, NEVER blank!
        let lastAssistant = try #require(finalMessages.last)
        #expect(lastAssistant.role == .assistant)
        #expect(!lastAssistant.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    // MARK: - 5. AgentTurnLimit & StudioPersistedSettings Default/Persistence Verification

    @Test func shouldDefaultPersistedTurnLimitToUntilDoneAndRoundTripFixedCaps() throws {
        // Legacy persisted JSON (with old `maxCoderIterations: 16`, missing `turnLimit`) upgrades to `.untilDone`
        let legacyJSON = Data(#"{"maxCoderIterations":16,"executionMode":"single"}"#.utf8)
        let decodedLegacy = try JSONDecoder().decode(StudioPersistedSettings.self, from: legacyJSON)
        #expect(decodedLegacy.turnLimit == .untilDone)
        #expect(decodedLegacy.turnLimit.displayName == "Until done")
        #expect(decodedLegacy.turnLimit.displayName != "Auto")

        // Round-trip `.fixed(128)` cleanly
        let custom = StudioPersistedSettings(turnLimit: .fixed(128))
        let encoded = try JSONEncoder().encode(custom)
        let decoded = try JSONDecoder().decode(StudioPersistedSettings.self, from: encoded)
        #expect(decoded.turnLimit == .fixed(128))
        #expect(decoded.turnLimit.fixedLimit == 128)
        #expect(decoded.turnLimit.displayName == "128 turns")
    }

    // MARK: - 6. Regression: Varying-Args Failure Storm (edit_file & sculta_3d), Global Streaks, and Unconditional Zero-Progress Breaker

    @Test func shouldNudgeAt3AndHardPauseAt6OnVaryingArgsEditFileFailureStorm() async throws {
        let workspace = FileManager.default.temporaryDirectory
            .appending(path: "maia-varying-edit-storm-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workspace) }
        try "let wallHeight = 2.4\nlet roofPitch = 30.0\nlet houseWidth = 6.0\n"
            .write(to: workspace.appending(path: "house.swift"), atomically: true, encoding: .utf8)

        let recorder = Recorder()
        let server = try StubHTTPServer { _, body in
            let turn = recorder.nextAndRecord(body)
            // Vary `old_text` on every turn so exact-fingerprint detection would NEVER match!
            let sse = [
                #"data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"vary_\#(turn)","function":{"name":"edit_file","arguments":"{\"path\":\"house.swift\",\"old_text\":\"let wallHeight = 99.\#(turn)\",\"new_text\":\"let wallHeight = 3.0\"}"}}]}}]}"#,
                #"data: {"choices":[{"delta":{},"finish_reason":"tool_calls"}]}"#,
                "data: [DONE]",
            ].joined(separator: "\n") + "\n"
            return (200, "text/event-stream", sse)
        }
        defer { server.stop() }

        let endpoint = LocalEndpointConfig(
            engineID: .omlx,
            baseURL: URL(string: "http://127.0.0.1:\(server.port)")!,
            dialect: .openAI,
            modelID: "Qwen4-35B-A3B-oQ4e-mtp"
        )
        let config = AgentLoopConfiguration(
            mode: .agent,
            workspaceURL: workspace,
            routing: HybridRoutingConfig(primaryLocal: endpoint),
            turnLimit: .untilDone,
            approvalPolicy: .fullAccess
        )

        let runner = LocalAgentLoopRunner()
        var notices: [String] = []
        var toolOutputs: [(String, Bool)] = []
        var pausedReason: AgentLoopStopReason?
        var completedText = ""
        var completedIterations = 0

        for await event in await runner.run(prompt: "Update wallHeight in house.swift", configuration: config) {
            switch event {
            case .runNotice(let notice):
                notices.append(notice)
            case .toolCompleted(_, _, let output, let isError):
                toolOutputs.append((output, isError))
            case .paused(let reason, _, _):
                pausedReason = reason
            case .completed(let text, let iters, _, _):
                completedText = text
                completedIterations = iters
            default:
                break
            }
        }

        // Must hard-pause at failure #6 (NOT spin to 250!)
        #expect(completedIterations == 6)
        #expect(pausedReason == .doomLoopHalted)
        #expect(completedText.contains("edit_file"))
        #expect(notices.contains(where: { $0.contains("3 consecutive `edit_file` failures") }))

        // Enriched edit_file mismatch diagnostic must include line count, nearest match, and read_file/write_file guidance
        let firstOutput = try #require(toolOutputs.first)
        #expect(firstOutput.1 == true)
        #expect(firstOutput.0.contains("4 lines") || firstOutput.0.contains("3 lines"))
        #expect(firstOutput.0.contains("L1: let wallHeight = 2.4"))
        #expect(firstOutput.0.contains("write_file"))

        // Turn 4 request (index 3) must contain the tool-specific edit_file recovery nudge injected after failure #3
        let bodies = recorder.bodies
        #expect(bodies.count == 6)
        #expect(!bodies[2].contains("Recovery nudge:"))
        #expect(bodies[3].contains("Recovery nudge:"))
        #expect(bodies[3].contains("read_file"))
        #expect(bodies[3].contains("write_file"))
    }

    @Test func shouldBreakVaryingArgsScultaStormGlobalFailureStreak10Of12StormAndUnconditionalZeroProgressSpin() {
        // 1. Exact reproduction of nobita-3d `_t1.sculta`..`_t303.sculta` varying-path sculta_3d failure storm:
        //    must nudge at #3 (with sculta_3d spec hint) and hard-halt at #6!
        var scultaGuard = AgentDoomLoopGuard()
        for i in 1...6 {
            let decision = scultaGuard.recordTurn(results: [(
                toolName: "sculta_3d",
                argumentsJSON: #"{"action":"eval","path":"_t\#(i).sculta","script":"inst(b, rot=[(0,0,90)]*11)"}"#,
                output: "SCULTA EVAL FAIL(exit=1) [0.00ms] parts=0 V=0 F=0 tris=0 WT=n/a NM=0 bbox=n/a\nERROR: line 3: arithmetic: expected number",
                isError: true
            )])
            if i == 3 {
                if case .nudge(_, let prompt) = decision {
                    #expect(prompt.contains(#"sculta_3d(action: "spec")"#))
                    #expect(prompt.contains("line 3: arithmetic: expected number"))
                } else {
                    Issue.record("Expected sculta_3d tool-specific nudge at failure #3, got \(decision)")
                }
            } else if i == 6 {
                if case .halt(let reason, let detail) = decision {
                    #expect(reason == .doomLoopHalted)
                    #expect(detail.contains("sculta_3d"))
                    #expect(detail.contains("line 3: arithmetic: expected number"))
                } else {
                    Issue.record("Expected hard halt at sculta_3d failure #6, got \(decision)")
                }
            } else {
                #expect(decision == .allow)
            }
        }

        // 2. Global consecutive failure streak across alternating tools: nudge at #4, hard-halt at #8
        var globalGuard = AgentDoomLoopGuard()
        let alternatingTools = ["edit_file", "run_command", "sculta_3d", "write_file"]
        for i in 1...8 {
            let tool = alternatingTools[(i - 1) % alternatingTools.count]
            let decision = globalGuard.recordTurn(results: [(
                toolName: tool,
                argumentsJSON: #"{"attempt":\#(i)}"#,
                output: "Error: attempt \(i) failed",
                isError: true
            )])
            if i == 4 {
                if case .nudge(let notice, _) = decision {
                    #expect(notice.contains("4 consecutive tool failures"))
                } else {
                    Issue.record("Expected global failure nudge at #4, got \(decision)")
                }
            } else if i == 8 {
                if case .halt(let reason, let detail) = decision {
                    #expect(reason == .doomLoopHalted)
                    #expect(detail.contains("8 consecutive tool calls failed"))
                } else {
                    Issue.record("Expected global failure hard halt at #8, got \(decision)")
                }
            } else {
                #expect(decision == .allow)
            }
        }

        // 3. >= 10 failures out of last 12 calls with zero successful writes (interleaved with read_file so consecutive streak resets)
        var stormGuard = AgentDoomLoopGuard()
        var haltedOnStorm = false
        let pattern: [(String, Bool)] = [
            ("edit_file", true), ("edit_file", true), ("read_file", false),
            ("edit_file", true), ("edit_file", true), ("edit_file", true),
            ("read_file", false),
            ("edit_file", true), ("edit_file", true), ("edit_file", true),
            ("edit_file", true), ("edit_file", true),
        ]
        for (idx, step) in pattern.enumerated() {
            let decision = stormGuard.recordTurn(results: [(
                toolName: step.0,
                argumentsJSON: #"{"path":"f\#(idx).swift"}"#,
                output: step.1 ? "Target text not found" : "1: ok",
                isError: step.1
            )])
            if case .halt(let reason, let detail) = decision {
                #expect(reason == .doomLoopHalted)
                #expect(detail.contains("zero successful file writes"))
                haltedOnStorm = true
                break
            }
        }
        #expect(haltedOnStorm)

        // 4. Unconditional zero-progress spin breaker (NO prior identical-args nudge!):
        //    14 distinct read_file calls with zero writes/edits -> nudges at turn 10, hard-halts at turn 14!
        var spinGuard = AgentDoomLoopGuard()
        for turn in 1...14 {
            let decision = spinGuard.recordTurn(results: [(
                toolName: "read_file",
                argumentsJSON: #"{"path":"file_\#(turn).swift"}"#,
                output: "1: let x = \(turn)",
                isError: false
            )])
            if turn == 10 {
                if case .nudge(let notice, let prompt) = decision {
                    #expect(notice.contains("10 turns"))
                    #expect(prompt.contains("zero successful file writes"))
                } else {
                    Issue.record("Expected unconditional zero-progress nudge at turn 10, got \(decision)")
                }
            } else if turn == 14 {
                if case .halt(let reason, let detail) = decision {
                    #expect(reason == .noProgressHalted)
                    #expect(detail.contains("14 consecutive turns"))
                } else {
                    Issue.record("Expected unconditional zero-progress halt at turn 14, got \(decision)")
                }
            } else {
                #expect(decision == .allow)
            }
        }

        // 5. Defensive `inferToolIsError` catches non-throwing error strings without false-positiving on read_file content
        #expect(LocalAgentLoopRunner.inferToolIsError(toolName: "edit_file", output: "Error: something broke", reportedIsError: false))
        #expect(LocalAgentLoopRunner.inferToolIsError(toolName: "sculta_3d", output: "SCULTA EVAL FAIL(exit=1) ...", reportedIsError: false))
        #expect(LocalAgentLoopRunner.inferToolIsError(toolName: "run_command", output: "exit 2\nbuild failed", reportedIsError: false))
        #expect(!LocalAgentLoopRunner.inferToolIsError(toolName: "run_command", output: "exit 0\nall tests passed", reportedIsError: false))
        #expect(!LocalAgentLoopRunner.inferToolIsError(toolName: "read_file", output: "Error: this is a comment inside source code", reportedIsError: false))
    }

    @Test func shouldBreakNumberedScratchFileChurnLoopAtFourAndHaltAtSeven() {
        // Exact reproduction of the `_t304.sculta`..`_t397.sculta` successful-scratch-file churn loop:
        // distinct outputs and `isError == false`, yet sequentially numbered temp files keep piling up.
        var scratchGuard = AgentDoomLoopGuard()
        let normalized = AgentDoomLoopGuard.normalizeNumberedPath("_t396.sculta")
        #expect(normalized.isNumberedScratch)
        #expect(normalized.stemPattern == "_t<n>.sculta")

        for idx in 1...7 {
            let fileNum = 303 + idx
            let decision = scratchGuard.recordTurn(results: [(
                toolName: "sculta_3d",
                argumentsJSON: #"{"action":"eval","path":"_t\#(fileNum).sculta"}"#,
                output: "SCULTA EVAL OK(exit=0) [14.2ms] parts=\(idx) V=\(idx * 8) F=\(idx * 6) tris=\(idx * 12) WT=ok NM=0",
                isError: false
            )])

            if idx == 4 {
                if case .nudge(_, let prompt) = decision {
                    #expect(prompt.contains("Stop creating numbered temp files"))
                    #expect(prompt.contains("edit the target file directly"))
                } else {
                    Issue.record("Expected scratch-file churn nudge at #4, got \(decision)")
                }
            } else if idx == 7 {
                if case .halt(let reason, let detail) = decision {
                    #expect(reason == .doomLoopHalted)
                    #expect(detail.contains("_t<n>.sculta"))
                } else {
                    Issue.record("Expected hard halt at scratch file #7, got \(decision)")
                }
            } else {
                #expect(decision == .allow)
            }
        }

        // Mutating a real non-scratch target file resets the scratch churn counter cleanly.
        var resetGuard = AgentDoomLoopGuard()
        for idx in 1...3 {
            _ = resetGuard.recordTurn(results: [(
                toolName: "write_file",
                argumentsJSON: #"{"path":"_t\#(idx).sculta","content":"box(1,1,1)"}"#,
                output: "Wrote \(10 + idx) bytes to _t\(idx).sculta.",
                isError: false
            )])
        }
        let targetEdit = resetGuard.recordTurn(results: [(
            toolName: "write_file",
            argumentsJSON: #"{"path":"house.sculta","content":"box(2,2,2)"}"#,
            output: "Wrote 10 bytes to house.sculta.",
            isError: false
        )])
        #expect(targetEdit == .allow)

        let nextScratch = resetGuard.recordTurn(results: [(
            toolName: "write_file",
            argumentsJSON: #"{"path":"_t4.sculta","content":"box(1,1,1)"}"#,
            output: "Wrote 14 bytes to _t4.sculta.",
            isError: false
        )])
        #expect(nextScratch == .allow)
    }

    @Test func shouldBreakConsecutiveIdenticalOutputToolCyclesAtThreeAndHaltAtSeven() {
        var outputGuard = AgentDoomLoopGuard()
        for idx in 1...7 {
            let decision = outputGuard.recordTurn(results: [(
                toolName: "run_command",
                argumentsJSON: #"{"command":"echo check \#(idx)"}"#,
                output: "exit 0\nall checks unchanged",
                isError: false
            )])
            if idx == 3 {
                if case .nudge(let notice, let prompt) = decision {
                    #expect(notice.contains("identical"))
                    #expect(prompt.contains("identical output"))
                } else {
                    Issue.record("Expected identical-output nudge at #3, got \(decision)")
                }
            } else if idx == 7 {
                if case .halt(let reason, let detail) = decision {
                    #expect(reason == .doomLoopHalted)
                    #expect(detail.contains("identical output"))
                } else {
                    Issue.record("Expected identical-output halt at #7, got \(decision)")
                }
            } else {
                #expect(decision == .allow)
            }
        }
    }

    @Test func shouldClassifyReadOnlyVsMutatingShellCommandsAccurately() {
        // Pure read-only inspection commands (including real audit patterns)
        let readOnlyCommands = [
            #"ls -la "/Users/test/Project""#,
            #"cd "/Users/test/Project" && cat Dockerfile && echo "---""#,
            #"cd "/Users/test/Project" && find . -maxdepth 4 -not -path "*/node_modules/*""#,
            #"cd "/Users/test/Project" && grep -n -iE "coolify|public" README.md"#,
            #"cd "/Users/test/Project" && sed -n '790,800p' tasks/todo.md"#,
            #"curl -sS --max-time 15 https://example.com/login 2>&1 | grep -oiE "regist""#,
            #"curl -sS -D - -o /dev/null https://example.com/"#,
            #"curl -sS -D - -o /tmp/approot.html https://example.com/"#,
            #"cd "/Users/test/Project" && tar -tzf baseline.tar.gz | head -40"#,
            #"cd "/Users/test/Project" && tar -xOzf baseline.tar.gz src/server.js | head -80"#,
            #"cd "/Users/test/Project" && sqlite3 app.db "SELECT id, email FROM app_users LIMIT 10;""#,
            #"cd "/Users/test/Project" && sqlite3 app.db ".tables""#,
            #"for p in 22 80 443; do (nc -z -w 3 127.0.0.1 $p && echo "$p open"); done"#,
            #"lsof -iTCP -sTCP:LISTEN -P -n 2>/dev/null | grep -E "3100""#,
            #"echo | openssl s_client -connect 127.0.0.1:443 2>/dev/null | openssl x509 -noout -dates"#,
            #"git status && git diff --stat && git log -n 5"#,
            #"dig +short example.com"#,
        ]
        for cmd in readOnlyCommands {
            #expect(AgentDoomLoopGuard.isReadOnlyShellCommand(cmd), "Expected read-only: \(cmd)")
        }

        // Mutating, build, test, or write commands must NEVER be classified as read-only
        let mutatingCommands = [
            "swift test",
            "swift build -c release",
            "npm test",
            "npm run build",
            "python3 scripts/fix.py",
            "mkdir -p dist && cp a b",
            "rm -rf /tmp/foo",
            #"sed -i '' 's/old/new/g' app.js"#,
            #"find . -name '*.tmp' -delete"#,
            #"git add . && git commit -m "fix""#,
            #"tar -xzf baseline.tar.gz"#,
            #"sqlite3 app.db "DELETE FROM app_sessions;""#,
            #"curl -sS -X POST -d '{"x":1}' https://example.com/api"#,
            #"curl -sS -o src/index.html https://example.com/"#,
            #"echo "hello" > output.txt"#,
            #"cat a.txt >> b.txt"#,
        ]
        for cmd in mutatingCommands {
            #expect(!AgentDoomLoopGuard.isReadOnlyShellCommand(cmd), "Expected mutating/progress: \(cmd)")
        }
    }

    @Test func shouldBreakReadOnlyRunCommandAuditLoopAndInterleavedDuplicateLoopWithoutBlockingRealEdits() {
        // 1. Replay of the 86-turn DeepSeek read-only `run_command` audit spin (2 varied read-only commands/turn):
        //    must nudge to wrap up at turn 10 and hard-halt cleanly at turn 14 instead of spinning forever!
        var auditGuard = AgentDoomLoopGuard()
        for turn in 1...14 {
            let d = auditGuard.recordTurn(results: [
                (
                    toolName: "run_command",
                    argumentsJSON: #"{"command":"cd /repo && grep -n coolify file_\#(turn).md"}"#,
                    output: "exit 0\nmatch \(turn)",
                    isError: false
                ),
                (
                    toolName: "run_command",
                    argumentsJSON: #"{"command":"curl -sS -o /dev/null -w '%{http_code}' https://example.com/check/\#(turn)"}"#,
                    output: "exit 0\n200-\(turn)",
                    isError: false
                ),
            ])
            if turn == 10 {
                if case .nudge(let notice, let prompt) = d {
                    #expect(notice.contains("10 turns"))
                    #expect(prompt.contains("audit/analysis"))
                } else {
                    Issue.record("Expected wrap-up nudge at turn 10 of read-only run_command loop, got \(d)")
                }
            } else if turn == 14 {
                if case .halt(let reason, _) = d {
                    #expect(reason == .noProgressHalted)
                } else {
                    Issue.record("Expected .noProgressHalted at turn 14 of read-only run_command loop, got \(d)")
                }
            } else {
                #expect(d == .allow)
            }
        }

        // 2. Interleaved 2-calls-per-turn A/B identical read-only loop triggers recovery nudge on turn 3
        var abGuard = AgentDoomLoopGuard()
        let cmdA = (toolName: "run_command", argumentsJSON: #"{"command":"curl -sS https://example.com/login"}"#, output: "exit 0\nlogin", isError: false)
        let cmdB = (toolName: "run_command", argumentsJSON: #"{"command":"tar -tzf backup.tar.gz"}"#, output: "exit 0\n.env", isError: false)
        #expect(abGuard.recordTurn(results: [cmdA, cmdB]) == .allow)
        #expect(abGuard.recordTurn(results: [cmdA, cmdB]) == .allow)
        let turn3 = abGuard.recordTurn(results: [cmdA, cmdB])
        if case .nudge(let notice, _) = turn3 {
            #expect(notice.contains("repeated"))
        } else {
            Issue.record("Expected interleaved A/B repeat nudge on turn 3, got \(turn3)")
        }

        // 3. Real build/test `run_command` or `write_file` resets the no-progress counter cleanly
        var codingGuard = AgentDoomLoopGuard()
        for turn in 1...8 {
            #expect(codingGuard.recordTurn(results: [(
                toolName: "run_command",
                argumentsJSON: #"{"command":"grep -rn pattern src/dir_\#(turn)"}"#,
                output: "exit 0\nline \(turn)",
                isError: false
            )]) == .allow)
        }
        #expect(codingGuard.recordTurn(results: [(
            toolName: "run_command",
            argumentsJSON: #"{"command":"swift test"}"#,
            output: "exit 0\nall tests passed",
            isError: false
        )]) == .allow)
        // After a real progress turn, 8 more read-only turns remain allowed (counter was reset)
        for turn in 9...16 {
            #expect(codingGuard.recordTurn(results: [(
                toolName: "run_command",
                argumentsJSON: #"{"command":"cat src/file_\#(turn).swift"}"#,
                output: "exit 0\nsource \(turn)",
                isError: false
            )]) == .allow)
        }

        // 4. Plan (read-only) mode caps runaway exploration at 16 nudge / 22 halt
        var planGuard = AgentDoomLoopGuard()
        for turn in 1...22 {
            let d = planGuard.recordTurn(results: [(
                toolName: "read_file",
                argumentsJSON: #"{"path":"plan_\#(turn).swift"}"#,
                output: "1: struct S\(turn) {}",
                isError: false
            )], isReadOnlyMode: true)
            if turn == 16 {
                if case .nudge(let notice, _) = d {
                    #expect(notice.contains("16"))
                } else {
                    Issue.record("Expected Plan mode wrap-up nudge at turn 16, got \(d)")
                }
            } else if turn == 22 {
                if case .halt(let reason, _) = d {
                    #expect(reason == .noProgressHalted)
                } else {
                    Issue.record("Expected Plan mode halt at turn 22, got \(d)")
                }
            } else {
                #expect(d == .allow)
            }
        }
    }
}

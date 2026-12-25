import Foundation
import Network
import Testing
@testable import MaiaCore

struct CloudAutonomousTaskTests {
    // MARK: - Slug Sanitization & Execution Target

    @Test func shouldSanitizeWorkspaceSlugsAndRejectPathTraversal() {
        #expect(StudioExecutionTarget.thisMac.rawValue == "This Mac")
        #expect(StudioExecutionTarget.maiaCloud.rawValue == "MaiaChat Cloud")
        #expect(StudioExecutionTarget.allCases == [.thisMac, .maiaCloud])

        #expect(CloudProjectBookmark.sanitizeWorkspaceSlug(from: "My Awesome App") == "my-awesome-app")
        #expect(CloudProjectBookmark.sanitizeWorkspaceSlug(from: "  Maia_Chat 2.0!  ") == "maia_chat-2-0")
        #expect(CloudProjectBookmark.sanitizeWorkspaceSlug(from: "Café Demo") == "cafe-demo")

        // Path traversal and leading/trailing dots/slashes
        let passwdSlug = CloudProjectBookmark.sanitizeWorkspaceSlug(from: "../../etc/passwd")
        #expect(!passwdSlug.contains(".."))
        #expect(!passwdSlug.contains("/"))
        #expect(passwdSlug == "etc-passwd")

        #expect(CloudProjectBookmark.sanitizeWorkspaceSlug(from: "../secret-project") == "secret-project")
        #expect(CloudProjectBookmark.sanitizeWorkspaceSlug(from: "foo..bar") == "foo-bar")
        #expect(CloudProjectBookmark.sanitizeWorkspaceSlug(from: "a/../b") == "a-b")
        #expect(CloudProjectBookmark.sanitizeWorkspaceSlug(from: "..\\windows\\temp") == "windows-temp")
        #expect(CloudProjectBookmark.sanitizeWorkspaceSlug(from: "/.hidden-app./") == "hidden-app")

        // Empty / invalid / traversal-only inputs fall back to "cloud-project"
        for emptyCase in ["", "   ", ".", "..", "../..", "///", "---___---", "!!!@@@"] {
            #expect(CloudProjectBookmark.sanitizeWorkspaceSlug(from: emptyCase) == "cloud-project")
        }
    }

    // MARK: - StartCloudAutonomousTaskRequest

    @Test func shouldBuildExactStartAutonomousTaskRequestBody() {
        let req = StartCloudAutonomousTaskRequest(
            prompt: "Build a REST API in TypeScript",
            modelId: "openrouter/anthropic/claude-sonnet-4.6",
            projectWorkspace: "my-cloud-api",
            conversationId: "11111111-1111-1111-1111-111111111111",
            runtimeMode: "full-access",
            maxSteps: 45,
            handoffSummary: "Continue from local draft README"
        )
        let body = req.toRequestBody()
        #expect(JSONSerialization.isValidJSONObject(body))
        #expect(body["prompt"] as? String == "Build a REST API in TypeScript")
        #expect(body["modelId"] as? String == "openrouter/anthropic/claude-sonnet-4.6")
        #expect(body["workspaceSource"] as? String == "server")
        #expect(body["runtimeMode"] as? String == "full-access")
        #expect(body["maxSteps"] as? Int == 45)
        #expect(body["projectWorkspace"] as? String == "my-cloud-api")
        #expect(body["conversationId"] as? String == "11111111-1111-1111-1111-111111111111")

        let config = body["config"] as? [String: Any]
        #expect(config?["toolsEnabled"] as? Bool == true)
        let workBoard = config?["workBoard"] as? [String: Any]
        #expect(workBoard?["handoffSummary"] as? String == "Continue from local draft README")

        // Clamping maxSteps (1...200), default runtimeMode, and omitting nil/blank optional fields
        let low = StartCloudAutonomousTaskRequest(
            prompt: "Ping",
            modelId: "m1",
            projectWorkspace: "   ",
            conversationId: "",
            runtimeMode: "unknown-mode",
            maxSteps: 0,
            handoffSummary: "  \n "
        )
        let lowBody = low.toRequestBody()
        #expect(lowBody["maxSteps"] as? Int == 1)
        #expect(lowBody["runtimeMode"] as? String == "supervised")
        #expect(lowBody["projectWorkspace"] == nil)
        #expect(lowBody["conversationId"] == nil)
        let lowConfig = lowBody["config"] as? [String: Any]
        #expect(lowConfig?["toolsEnabled"] as? Bool == true)
        #expect(lowConfig?["workBoard"] == nil)

        var high = StartCloudAutonomousTaskRequest(prompt: "Big", modelId: "m1", maxSteps: 999)
        #expect(high.maxSteps == 200)
        high.maxSteps = 500
        #expect(high.toRequestBody()["maxSteps"] as? Int == 200)

        let defaults = StartCloudAutonomousTaskRequest(prompt: "Default", modelId: "m1")
        #expect(defaults.maxSteps == 30)
        #expect(defaults.runtimeMode == "supervised")
    }

    // MARK: - Stream Event Parsing

    @Test func shouldParseCloudAutonomousStreamEventsSafely() {
        // init
        let initLine = #"{"type":"init","taskKey":"task_01","step":0,"timestamp":"2026-12-09T14:00:00.000Z","data":{"maxSteps":30,"modelId":"claude-sonnet-4.6","workspaceSource":"server","projectWorkspace":"demo-proj","conversationId":"conv_1"}}"#
        let initEvent = CloudAutonomousStreamParser.parseLine(initLine)
        #expect(initEvent?.type == "init")
        #expect(initEvent?.kind == .initialized)
        #expect(initEvent?.taskKey == "task_01")
        #expect(initEvent?.step == 0)
        #expect(initEvent?.maxSteps == 30)
        #expect(initEvent?.modelId == "claude-sonnet-4.6")
        #expect(initEvent?.projectWorkspace == "demo-proj")
        #expect(initEvent?.conversationId == "conv_1")
        #expect(initEvent?.isTerminal == false)

        // step_start
        let stepEvent = CloudAutonomousStreamParser.parseLine(#"{"type":"step_start","taskKey":"task_01","step":2,"timestamp":"2026-12-09T14:00:01.000Z"}"#)
        #expect(stepEvent?.type == "step_start")
        #expect(stepEvent?.kind == .stepStart)
        #expect(stepEvent?.step == 2)

        // text_delta & text_complete
        let deltaEvent = CloudAutonomousStreamParser.parseLine(#"{"type":"text_delta","taskKey":"task_01","step":2,"data":{"delta":"Inspecting repo..."}}"#)
        #expect(deltaEvent?.kind == .textDelta)
        #expect(deltaEvent?.delta == "Inspecting repo...")

        let textCompleteEvent = CloudAutonomousStreamParser.parseLine(#"{"type":"text_complete","taskKey":"task_01","step":2,"data":{"content":"Done inspecting."}}"#)
        #expect(textCompleteEvent?.kind == .textComplete)
        #expect(textCompleteEvent?.content == "Done inspecting.")

        // tool_call with nested object args
        let toolCallLine = #"{"type":"tool_call","taskKey":"task_01","step":2,"data":{"toolName":"file_write","toolCallId":"call_99","args":{"path":"src/index.ts","nested":{"overwrite":true,"lines":[1,2,3]}}}}"#
        let toolCallEvent = CloudAutonomousStreamParser.parseLine(toolCallLine)
        #expect(toolCallEvent?.kind == .toolCall)
        #expect(toolCallEvent?.toolName == "file_write")
        #expect(toolCallEvent?.toolCallId == "call_99")
        #expect(toolCallEvent?.argsSummary?.contains("src/index.ts") == true)
        #expect(toolCallEvent?.argsSummary?.contains("overwrite") == true)

        // tool_result with dynamic object result
        let toolResultLine = #"{"type":"tool_result","taskKey":"task_01","step":2,"data":{"toolName":"file_write","toolCallId":"call_99","result":{"success":true,"bytes":128}}}"#
        let toolResultEvent = CloudAutonomousStreamParser.parseLine(toolResultLine)
        #expect(toolResultEvent?.kind == .toolResult)
        #expect(toolResultEvent?.toolName == "file_write")
        #expect(toolResultEvent?.resultSummary?.contains("128") == true)

        // file_created
        let fileCreatedLine = #"{"type":"file_created","taskKey":"task_01","data":{"file":{"path":"src/index.ts","resolvedPath":"/srv/workspaces/demo-proj/src/index.ts","name":"index.ts","size":128,"content":"export const x = 1;","language":"typescript","isNew":true}}}"#
        let fileCreatedEvent = CloudAutonomousStreamParser.parseLine(fileCreatedLine)
        #expect(fileCreatedEvent?.kind == .fileCreated)
        #expect(fileCreatedEvent?.file?.id == "/srv/workspaces/demo-proj/src/index.ts")
        #expect(fileCreatedEvent?.file?.path == "src/index.ts")
        #expect(fileCreatedEvent?.file?.name == "index.ts")
        #expect(fileCreatedEvent?.file?.size == 128)
        #expect(fileCreatedEvent?.file?.language == "typescript")
        #expect(fileCreatedEvent?.file?.isNew == true)

        // command_executed
        let cmdLine = #"{"type":"command_executed","taskKey":"task_01","data":{"command":"npm test","exitCode":0,"stdout":"All 12 tests passed","stderr":""}}"#
        let cmdEvent = CloudAutonomousStreamParser.parseLine(cmdLine)
        #expect(cmdEvent?.kind == .commandExecuted)
        #expect(cmdEvent?.command == "npm test")
        #expect(cmdEvent?.exitCode == 0)
        #expect(cmdEvent?.stdout == "All 12 tests passed")
        #expect(cmdEvent?.stderr == "")

        // progress & steer_received
        let progressEvent = CloudAutonomousStreamParser.parseLine(#"{"type":"progress","taskKey":"task_01","step":3,"data":{"summary":"Running tests","totalTokens":2400}}"#)
        #expect(progressEvent?.kind == .progress)
        #expect(progressEvent?.summary == "Running tests")
        #expect(progressEvent?.totalTokens == 2400)

        let steerEvent = CloudAutonomousStreamParser.parseLine(#"{"type":"steer_received","taskKey":"task_01","step":3,"data":{"steerMessage":"Add README"}}"#)
        #expect(steerEvent?.kind == .steerReceived)
        #expect(steerEvent?.steerMessage == "Add README")

        // complete with filesCreated & filesModified
        let completeLine = #"{"type":"complete","taskKey":"task_01","step":4,"data":{"finalOutput":"Project ready.","totalSteps":4,"totalToolCalls":7,"totalTokens":5120,"filesCreated":[{"path":"src/index.ts","name":"index.ts","isNew":true}],"filesModified":[{"path":"package.json","name":"package.json","isNew":false}]}}"#
        let completeEvent = CloudAutonomousStreamParser.parseLine(completeLine)
        #expect(completeEvent?.kind == .complete)
        #expect(completeEvent?.isTerminal == true)
        #expect(completeEvent?.finalOutput == "Project ready.")
        #expect(completeEvent?.totalSteps == 4)
        #expect(completeEvent?.totalToolCalls == 7)
        #expect(completeEvent?.totalTokens == 5120)
        #expect(completeEvent?.filesCreated.count == 1)
        #expect(completeEvent?.filesCreated.first?.path == "src/index.ts")
        #expect(completeEvent?.filesModified.count == 1)
        #expect(completeEvent?.filesModified.first?.path == "package.json")

        // error / aborted / timeout
        let errorEvent = CloudAutonomousStreamParser.parseLine(#"{"type":"error","taskKey":"task_01","step":4,"data":{"error":"API quota exceeded"}}"#)
        #expect(errorEvent?.kind == .error)
        #expect(errorEvent?.isTerminal == true)
        #expect(errorEvent?.error == "API quota exceeded")

        #expect(CloudAutonomousStreamParser.parseLine(#"{"type":"aborted","taskKey":"task_01"}"#)?.isTerminal == true)
        #expect(CloudAutonomousStreamParser.parseLine(#"{"type":"timeout","taskKey":"task_01","data":{"error":"Timed out"}}"#)?.isTerminal == true)

        // Malformed / blank lines return nil safely
        #expect(CloudAutonomousStreamParser.parseLine("") == nil)
        #expect(CloudAutonomousStreamParser.parseLine("   \n  ") == nil)
        #expect(CloudAutonomousStreamParser.parseLine("{not valid json") == nil)
        #expect(CloudAutonomousStreamParser.parseLine("[1,2,3]") == nil)
        #expect(CloudAutonomousStreamParser.parseLine(#"{"taskKey":"missing_type"}"#) == nil)
    }

    // MARK: - CloudAutonomousTask Decoding

    @Test func shouldDecodeFullAndPartialCloudAutonomousTasksResiliently() throws {
        let fullJSON = Data(#"""
        {
          "id": "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa",
          "userId": "u1",
          "conversationId": "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb",
          "codingSessionId": "cccccccc-cccc-cccc-cccc-cccccccccccc",
          "taskKey": "task_live_1",
          "initialPrompt": "  Build a dashboard\nwith charts  ",
          "status": "running",
          "currentStep": 3,
          "maxSteps": 30,
          "progressSummary": "Writing components",
          "toolCallsCount": 6,
          "modelId": "openrouter/anthropic/claude-sonnet-4.6",
          "provider": "openrouter",
          "runtime": "server",
          "finalOutput": null,
          "errorMessage": null,
          "totalTokensUsed": 4200,
          "controlMode": "agent",
          "pauseKind": null,
          "startedAt": "2026-12-09T14:00:00.000Z",
          "completedAt": null,
          "lastActivityAt": "2026-12-09T14:01:00.000Z",
          "createdAt": "2026-12-09T13:59:59.000Z",
          "incidents": [],
          "isRunning": true
        }
        """#.utf8)
        let full = try JSONDecoder().decode(CloudAutonomousTask.self, from: fullJSON)
        #expect(full.id == "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa")
        #expect(full.taskKey == "task_live_1")
        #expect(full.isActive == true)
        #expect(full.displayTitle == "Build a dashboard")
        #expect(full.currentStep == 3)
        #expect(full.totalTokensUsed == 4200)

        // Minimal partial payload never throws
        let partialJSON = Data(#"{"taskKey":"task_partial","status":"completed","isRunning":false}"#.utf8)
        let partial = try JSONDecoder().decode(CloudAutonomousTask.self, from: partialJSON)
        #expect(partial.id == "task_partial")
        #expect(partial.taskKey == "task_partial")
        #expect(partial.isActive == false)
        #expect(partial.displayTitle == "task_partial")
    }

    // MARK: - WorkspaceManager Cloud Projects

    @Test func shouldPersistDeduplicateAndRemoveCloudProjects() async {
        let suiteName = "com.maiachat.tests.cloud-projects.\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName) }

        let manager = WorkspaceManager(defaultsSuiteName: suiteName)
        #expect(await manager.cloudProjects().isEmpty)

        let first = await manager.createCloudProject(name: "My Cloud App", gitRepoURL: "https://github.com/acme/cloud-app")
        #expect(first.workspaceSlug == "my-cloud-app")
        #expect(first.gitRepoURL == "https://github.com/acme/cloud-app")

        let second = await manager.createCloudProject(name: "Second Project")
        #expect(second.workspaceSlug == "second-project")
        #expect(await manager.cloudProjects().map(\.workspaceSlug) == ["second-project", "my-cloud-app"])

        // Creating again with an equivalent slug deduplicates, keeps ID + gitRepoURL, and moves to front
        let reopened = await manager.createCloudProject(name: "my cloud app!")
        #expect(reopened.id == first.id)
        #expect(reopened.workspaceSlug == "my-cloud-app")
        #expect(reopened.gitRepoURL == "https://github.com/acme/cloud-app")
        #expect(await manager.cloudProjects().map(\.workspaceSlug) == ["my-cloud-app", "second-project"])

        // Upsert updates metadata and survives reload across WorkspaceManager instances
        var updatedSecond = second
        updatedSecond.conversationId = "conv_123"
        updatedSecond.lastTaskKey = "task_999"
        let afterUpsert = await manager.upsertCloudProject(updatedSecond)
        #expect(afterUpsert.first?.id == second.id)
        #expect(afterUpsert.first?.lastTaskKey == "task_999")

        let reloaded = WorkspaceManager(defaultsSuiteName: suiteName)
        let persisted = await reloaded.cloudProjects()
        #expect(persisted.count == 2)
        #expect(persisted.first?.conversationId == "conv_123")
        #expect(persisted.first?.lastTaskKey == "task_999")

        await reloaded.removeCloudProject(id: first.id)
        #expect(await reloaded.cloudProjects().map(\.id) == [second.id])
    }

    // MARK: - LocalSession Backward Compatibility

    @Test func shouldDecodeLegacyLocalSessionAndPersistCloudSessionFields() async throws {
        // Legacy persisted JSON without executionTarget / cloudProjectID / cloudTaskKey
        let legacyJSON = Data(#"""
        {
          "id": "legacy-1",
          "title": "Old Local Session",
          "mode": "Agent",
          "workspacePath": "/tmp/demo",
          "messages": [],
          "createdAt": "2026-12-08T10:00:00Z",
          "updatedAt": "2026-12-08T10:05:00Z"
        }
        """#.utf8)
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let decoded = try dec.decode(LocalSession.self, from: legacyJSON)
        #expect(decoded.id == "legacy-1")
        #expect(decoded.executionTarget == nil)
        #expect(decoded.cloudProjectID == nil)
        #expect(decoded.cloudTaskKey == nil)
        #expect(decoded.pinned == false)
        #expect(decoded.hasUnread == false)

        // Round-trip via LocalSessionStore with cloud + unread/pinned fields populated
        let tmpFile = FileManager.default.temporaryDirectory
            .appending(path: "maia-cloud-sessions-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tmpFile) }

        let store = LocalSessionStore(fileURL: tmpFile)
        var created = try await store.createSession(
            title: "Cloud Thread",
            executionTarget: .maiaCloud,
            cloudProjectID: "proj-1",
            cloudTaskKey: "task_abc"
        )
        created.pinned = true
        created.hasUnread = true
        try await store.upsert(created)
        #expect(created.executionTarget == .maiaCloud)
        #expect(created.cloudProjectID == "proj-1")
        #expect(created.cloudTaskKey == "task_abc")

        let reloaded = LocalSessionStore(fileURL: tmpFile)
        let fetched = await reloaded.session(id: created.id)
        #expect(fetched?.executionTarget == .maiaCloud)
        #expect(fetched?.cloudProjectID == "proj-1")
        #expect(fetched?.cloudTaskKey == "task_abc")
        #expect(fetched?.pinned == true)
        #expect(fetched?.hasUnread == true)
    }

    // MARK: - APIClient Cloud Autonomous Endpoints

    private final class StubHTTPServer: @unchecked Sendable {
        let port: UInt16
        private let listener: NWListener
        private let queue = DispatchQueue(label: "CloudAutonomousStubHTTPServer")

        init(handler: @escaping @Sendable (String, String, [String: String], String) -> (Int, String, String)) throws {
            listener = try NWListener(using: .tcp, on: .any)
            let ready = DispatchSemaphore(value: 0)
            listener.stateUpdateHandler = { state in
                if case .ready = state { ready.signal() }
            }
            listener.newConnectionHandler = { [queue] conn in
                conn.start(queue: queue)
                @Sendable func readMore(accumulated: Data) {
                    conn.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, isComplete, _ in
                        var buf = accumulated
                        if let data { buf.append(data) }
                        let raw = String(decoding: buf, as: UTF8.self)
                        if let sep = raw.range(of: "\r\n\r\n") {
                            let headerPart = String(raw[..<sep.lowerBound])
                            let bodyPart = String(raw[sep.upperBound...])
                            var headers: [String: String] = [:]
                            let lines = headerPart.components(separatedBy: "\r\n")
                            for line in lines.dropFirst() {
                                if let colon = line.firstIndex(of: ":") {
                                    let k = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                                    let v = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                                    headers[k] = v
                                }
                            }
                            let contentLength = headers["content-length"].flatMap(Int.init) ?? 0
                            if bodyPart.utf8.count >= contentLength || isComplete {
                                let firstLine = lines.first ?? ""
                                let parts = firstLine.split(separator: " ")
                                let method = parts.count > 0 ? String(parts[0]) : "GET"
                                let path = parts.count > 1 ? String(parts[1]) : "/"
                                let (status, contentType, payload) = handler(method, path, headers, bodyPart)
                                let payloadData = Data(payload.utf8)
                                let response = "HTTP/1.1 \(status) OK\r\nContent-Type: \(contentType)\r\nContent-Length: \(payloadData.count)\r\nConnection: close\r\n\r\n"
                                var out = Data(response.utf8)
                                out.append(payloadData)
                                conn.send(content: out, completion: .contentProcessed { _ in conn.cancel() })
                                return
                            }
                        }
                        if !isComplete {
                            readMore(accumulated: buf)
                        } else {
                            conn.cancel()
                        }
                    }
                }
                readMore(accumulated: Data())
            }
            listener.start(queue: queue)
            _ = ready.wait(timeout: .now() + 5)
            port = listener.port?.rawValue ?? 0
        }

        func stop() { listener.cancel() }
    }

    @MainActor
    @Test func shouldCallListGetStartSteerAndAbortAutonomousTaskEndpoints() async throws {
        let server = try StubHTTPServer { method, path, headers, body in
            switch (method, path) {
            case ("GET", "/api/task/autonomous?limit=10&status=running"):
                return (
                    200,
                    "application/json",
                    #"{"success":true,"tasks":[{"id":"t1","taskKey":"task_alpha","initialPrompt":"Ship feature","status":"running","currentStep":2,"maxSteps":30,"isRunning":true}]}"#
                )

            case ("GET", "/api/task/autonomous?taskKey=task_alpha%201"):
                return (
                    200,
                    "application/json",
                    #"{"success":true,"task":{"id":"t1","taskKey":"task_alpha 1","initialPrompt":"Ship feature","status":"completed","currentStep":5,"maxSteps":30,"finalOutput":"Done","isRunning":false}}"#
                )

            case ("POST", "/api/task/autonomous"):
                #expect(headers["origin"] != nil)
                let parsed = (try? JSONSerialization.jsonObject(with: Data(body.utf8))) as? [String: Any]
                #expect(parsed?["workspaceSource"] as? String == "server")
                #expect(parsed?["runtimeMode"] as? String == "full-access")
                #expect(parsed?["projectWorkspace"] as? String == "demo-app")
                let cfg = parsed?["config"] as? [String: Any]
                #expect(cfg?["toolsEnabled"] as? Bool == true)
                let ndjson = """
                {"type":"init","taskKey":"task_stream_1","step":0,"data":{"maxSteps":20,"modelId":"m1","projectWorkspace":"demo-app"}}
                {"type":"text_delta","taskKey":"task_stream_1","step":1,"data":{"delta":"Hello Cloud"}}
                {"type":"complete","taskKey":"task_stream_1","step":1,"data":{"finalOutput":"Hello Cloud","totalSteps":1}}

                """
                return (200, "text/plain; charset=utf-8", ndjson)

            case ("POST", "/api/task/autonomous/task%2Falpha%201/steer"):
                #expect(headers["origin"] != nil)
                let parsed = (try? JSONSerialization.jsonObject(with: Data(body.utf8))) as? [String: Any]
                #expect(parsed?["message"] as? String == "Prioritize unit tests")
                return (200, "application/json", #"{"success":true,"message":"Steering message queued","controlVersion":2}"#)

            case ("DELETE", "/api/task/autonomous?taskKey=task_alpha%201"):
                #expect(headers["origin"] != nil)
                return (200, "application/json", #"{"success":true,"status":"aborted","message":"Task cancellation queued"}"#)

            default:
                return (404, "application/json", #"{"error":"Unexpected request: \#(method) \#(path)"}"#)
            }
        }
        defer { server.stop() }

        let base = URL(string: "http://127.0.0.1:\(server.port)")!
        let tmpCache = FileManager.default.temporaryDirectory.appending(path: "maia-cloud-api-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpCache) }
        let store = KeychainStore(service: "com.maiachat.mac.test.cloudapi.\(UUID().uuidString)")
        defer { store.clear() }
        try store.save(NativeSession(cookieName: "better-auth.session_token", cookieValue: "tok", user: nil))

        let client = APIClient(baseURL: base, store: store, userAgent: "MaiaChat-test/1", cacheDirectory: tmpCache)

        // 1. listAutonomousTasks
        let listed = try await client.listAutonomousTasks(limit: 10, status: "running")
        #expect(listed.count == 1)
        #expect(listed.first?.taskKey == "task_alpha")
        #expect(listed.first?.isActive == true)

        // 2. getAutonomousTask
        let fetched = try await client.getAutonomousTask(taskKey: "task_alpha 1")
        #expect(fetched.taskKey == "task_alpha 1")
        #expect(fetched.finalOutput == "Done")
        #expect(fetched.isActive == false)

        // 3. startAutonomousTaskStream (NDJSON end-to-end)
        let req = StartCloudAutonomousTaskRequest(
            prompt: "Hello",
            modelId: "m1",
            projectWorkspace: "demo-app",
            runtimeMode: "full-access",
            maxSteps: 20
        )
        let bytes = try await client.startAutonomousTaskStream(req)
        var events: [CloudAutonomousStreamEvent] = []
        for try await line in bytes.lines {
            if let ev = CloudAutonomousStreamParser.parseLine(line) {
                events.append(ev)
            }
        }
        #expect(events.count == 3)
        #expect(events[0].kind == .initialized)
        #expect(events[0].taskKey == "task_stream_1")
        #expect(events[1].kind == .textDelta)
        #expect(events[1].delta == "Hello Cloud")
        #expect(events[2].kind == .complete)
        #expect(events[2].finalOutput == "Hello Cloud")

        // 4. steerAutonomousTask
        try await client.steerAutonomousTask(taskKey: "task/alpha 1", message: "Prioritize unit tests")

        // 5. abortAutonomousTask
        try await client.abortAutonomousTask(taskKey: "task_alpha 1")
    }
}

import Foundation
import Network
import Testing
@testable import MaiaCore

struct SpecialistRosterTests {
    // MARK: - Lightweight Local Stub HTTP Server

    private final class StubOMLXServer: @unchecked Sendable {
        private(set) var port: UInt16 = 0
        private let listener: NWListener
        private let queue = DispatchQueue(label: "SpecialistRosterStubOMLX")
        private let lock = NSLock()
        private var recordedRequests: [(method: String, path: String)] = []

        init(handler: @escaping @Sendable (String, String) -> (Int, String)) throws {
            listener = try NWListener(using: .tcp, on: .any)
            let ready = DispatchSemaphore(value: 0)
            listener.stateUpdateHandler = { state in
                if case .ready = state { ready.signal() }
            }
            listener.newConnectionHandler = { [weak self, queue] conn in
                conn.start(queue: queue)
                Self.receive(conn: conn, buffer: Data(), server: self, handler: handler)
            }
            listener.start(queue: queue)
            _ = ready.wait(timeout: .now() + 5)
            port = listener.port?.rawValue ?? 0
        }

        var requests: [(method: String, path: String)] {
            lock.lock()
            defer { lock.unlock() }
            return recordedRequests
        }

        private func record(method: String, path: String) {
            lock.lock()
            recordedRequests.append((method, path))
            lock.unlock()
        }

        private static func receive(
            conn: NWConnection,
            buffer: Data,
            server: StubOMLXServer?,
            handler: @escaping @Sendable (String, String) -> (Int, String)
        ) {
            conn.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, isComplete, _ in
                var buf = buffer
                if let data { buf.append(data) }
                let raw = String(decoding: buf, as: UTF8.self)
                if let headerEnd = raw.range(of: "\r\n\r\n") {
                    let headerPart = String(raw[..<headerEnd.lowerBound])
                    let firstLine = headerPart.split(separator: "\r\n", maxSplits: 1).first.map(String.init) ?? ""
                    let parts = firstLine.split(separator: " ")
                    let method = parts.count > 0 ? String(parts[0]) : "GET"
                    let path = parts.count > 1 ? String(parts[1]) : "/"
                    server?.record(method: method, path: path)

                    let (status, jsonPayload) = handler(method, path)
                    let payloadData = Data(jsonPayload.utf8)
                    let response = "HTTP/1.1 \(status) OK\r\nContent-Type: application/json\r\nContent-Length: \(payloadData.count)\r\nConnection: close\r\n\r\n"
                    var out = Data(response.utf8)
                    out.append(payloadData)
                    conn.send(content: out, completion: .contentProcessed { _ in conn.cancel() })
                    return
                }
                if !isComplete {
                    Self.receive(conn: conn, buffer: buf, server: server, handler: handler)
                } else {
                    conn.cancel()
                }
            }
        }

        func stop() {
            listener.cancel()
        }
    }

    // MARK: - 1. 4-Role Specialist Roster Persistence & exclusiveGPUSlot Default

    @Test func shouldDefaultExclusiveGPUSlotToFalseAndRoundTripAllFourRoles() throws {
        let defaults = SpecialistRosterConfig()
        #expect(defaults.exclusiveGPUSlot == false)
        #expect(defaults.enabled == false)
        #expect(defaults.assignedCount == 0)
        #expect(SpecialistRole.allCases == [.planner, .coder, .computerOperator, .fastUtility])

        var roster = SpecialistRosterConfig(enabled: true)
        #expect(roster.exclusiveGPUSlot == false)
        roster[.planner] = .local(engineID: .omlx, modelID: "Inkling-2-Mini-BF16-mtp")
        roster[.coder] = .local(engineID: .omlx, modelID: "Qwen4-35B-A3B-oQ8e-mtp")
        roster[.computerOperator] = SpecialistSlotConfig(
            endpointID: "openrouter",
            provider: "openrouter",
            modelID: "steelman/dexter-1-0.8b",
            label: "Dexter-1 0.8B",
            pinResident: true
        )
        roster[.fastUtility] = .local(engineID: .omlx, modelID: "Nanbeige4.3-3B-oQ8e")
        #expect(roster.assignedCount == 4)

        let settings = StudioPersistedSettings(
            selectedLocalEngineID: .omlx,
            selectedLocalModelID: "Qwen4-35B-A3B-oQ8e-mtp",
            specialistRoster: roster
        )

        // JSON Codable round-trip
        let encoded = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(StudioPersistedSettings.self, from: encoded)
        #expect(decoded.specialistRoster == roster)
        #expect(decoded.specialistRoster.exclusiveGPUSlot == false)
        #expect(decoded.specialistRoster.enabled == true)
        #expect(decoded.specialistRoster[.planner]?.modelID == "Inkling-2-Mini-BF16-mtp")
        #expect(decoded.specialistRoster[.coder]?.modelID == "Qwen4-35B-A3B-oQ8e-mtp")
        #expect(decoded.specialistRoster[.computerOperator]?.modelID == "steelman/dexter-1-0.8b")
        #expect(decoded.specialistRoster[.fastUtility]?.modelID == "Nanbeige4.3-3B-oQ8e")

        // UserDefaults suite store round-trip
        let suiteName = "com.maiachat.tests.roster.\(UUID().uuidString)"
        let store = StudioPersistedSettingsStore(suiteName: suiteName)
        defer {
            store.clear()
            UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        }
        store.save(settings)
        let loaded = store.load()
        #expect(loaded?.specialistRoster == roster)
        #expect(loaded?.specialistRoster.exclusiveGPUSlot == false)

        // Legacy persisted JSON without specialistRoster field must decode cleanly with exclusiveGPUSlot == false
        let legacyJSON = #"{"executionMode":"single","autoApproveReadOnly":true}"#
        let legacyDecoded = try JSONDecoder().decode(StudioPersistedSettings.self, from: Data(legacyJSON.utf8))
        #expect(legacyDecoded.specialistRoster.exclusiveGPUSlot == false)
        #expect(legacyDecoded.specialistRoster.assignedCount == 0)
    }

    // MARK: - 2. oMLX Multi-Model RAM / Loaded Status Parsing

    @Test func shouldParseOMLXModelsStatusWithResidentMemoryAndCeiling() {
        let json = """
        {
          "loaded_count": 3,
          "model_count": 4,
          "current_model_memory": 68719476736,
          "final_ceiling": 240518168576,
          "models": [
            { "id": "Inkling-2-Mini-BF16-mtp", "loaded": true, "pinned": true, "actual_size": 22763326668, "engine_type": "vlm" },
            { "id": "Qwen4-35B-A3B-oQ8e-mtp", "loaded": true, "pinned": true, "actual_size": 40802189312, "engine_type": "llm" },
            { "id": "Nanbeige4.3-3B-oQ8e", "loaded": true, "pinned": false, "actual_size": 4939212390, "engine_type": "llm" },
            { "id": "Qwen4-35B-A3B-oQ4e-mtp", "loaded": false, "pinned": false, "estimated_size": 22548578304, "engine_type": "llm" }
          ]
        }
        """

        let pool = LocalEngineScanner.parseOMLXModelsStatus(Data(json.utf8), port: 8000)
        #expect(pool.isReachable == true)
        #expect(pool.port == 8000)
        #expect(pool.loadedCount == 3)
        #expect(pool.totalModelCount == 4)
        #expect(pool.loadedModelIDs.count == 3)
        #expect(abs(pool.memoryUsedGB - 64.0) < 0.01)
        #expect(pool.memoryCeilingGB != nil)
        #expect(abs((pool.memoryCeilingGB ?? 0) - 224.0) < 0.1)
        #expect(pool.formattedMemorySummary.contains("3 loaded"))
        #expect(pool.formattedMemorySummary.contains("64.0 GB"))
    }

    // MARK: - 3. Co-Resident Roster Warmup & Graceful Degradation Without oMLX

    @Test func shouldWarmCoResidentOMLXRosterWithoutUnloadingAndDegradeGracefullyWhenOffline() async throws {
        let stateLock = NSLock()
        nonisolated(unsafe) var loadedSet: Set<String> = ["Inkling-2-Mini-BF16-mtp"]

        let server = try StubOMLXServer { method, path in
            if method == "GET", path == "/v1/models/status" {
                stateLock.lock()
                let snapshot = loadedSet
                stateLock.unlock()
                let modelsJSON = [
                    "Inkling-2-Mini-BF16-mtp",
                    "Qwen4-35B-A3B-oQ8e-mtp",
                    "Nanbeige4.3-3B-oQ8e",
                ].map { id in
                    let isLoaded = snapshot.contains(id)
                    let size: Int64 = isLoaded ? 10_737_418_240 : 0
                    return #"{"id":"\#(id)","loaded":\#(isLoaded),"actual_size":\#(size)}"#
                }.joined(separator: ",")
                let memUsed = Int64(snapshot.count) * 10_737_418_240
                return (200, #"{"loaded_count":\#(snapshot.count),"model_count":3,"current_model_memory":\#(memUsed),"final_ceiling":240518168576,"models":[\#(modelsJSON)]}"#)
            }
            if method == "POST", path.hasPrefix("/v1/models/"), path.hasSuffix("/load") {
                let rawID = path
                    .replacingOccurrences(of: "/v1/models/", with: "")
                    .replacingOccurrences(of: "/load", with: "")
                    .removingPercentEncoding ?? ""
                stateLock.lock()
                loadedSet.insert(rawID)
                stateLock.unlock()
                return (200, #"{"status":"loaded","id":"\#(rawID)"}"#)
            }
            return (404, #"{"error":"not found"}"#)
        }
        defer { server.stop() }

        let tempHome = FileManager.default.temporaryDirectory
            .appending(path: "maiachat-roster-test-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: tempHome, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempHome) }

        let scanner = LocalEngineScanner(homeDirectory: tempHome)
        let controller = LocalEngineController(scanner: scanner, homeDirectory: tempHome)

        var roster = SpecialistRosterConfig(enabled: true)
        #expect(roster.exclusiveGPUSlot == false)
        roster[.planner] = .local(engineID: .omlx, modelID: "Inkling-2-Mini-BF16-mtp")
        roster[.coder] = .local(engineID: .omlx, modelID: "Qwen4-35B-A3B-oQ8e-mtp")
        roster[.computerOperator] = SpecialistSlotConfig(
            endpointID: "openrouter",
            provider: "openrouter",
            modelID: "anthropic/claude-sonnet-4",
            label: "Cloud Operator"
        )
        roster[.fastUtility] = .local(engineID: .omlx, modelID: "Nanbeige4.3-3B-oQ8e")

        let report = await controller.warmRoster(roster, omlxPortOverride: Int(server.port))
        #expect(report.exclusiveGPUSlotUsed == false)
        #expect(report.poolStatus.isReachable == true)
        #expect(report.loadedCount == 3)
        #expect(abs(report.memoryUsedGB - 30.0) < 0.1)

        // Verify already-loaded Planner was skipped, Coder & Utility were loaded, Cloud was skipped, and ZERO unloads occurred!
        let byRole = Dictionary(uniqueKeysWithValues: report.results.map { ($0.role, $0.outcome) })
        #expect(byRole[.planner] == .alreadyLoaded)
        #expect(byRole[.coder] == .loaded)
        #expect(byRole[.computerOperator] == .skippedCloud)
        #expect(byRole[.fastUtility] == .loaded)

        let unloadCalls = server.requests.filter { $0.path.contains("/unload") }
        #expect(unloadCalls.isEmpty)

        // Graceful degradation when oMLX is offline / absent on a brand-new Mac
        let offlineReport = await controller.warmRoster(roster, omlxPortOverride: 1)
        #expect(offlineReport.poolStatus.isReachable == false)
        #expect(offlineReport.results.contains { result in
            guard result.role == .coder else { return false }
            if case .engineUnavailable = result.outcome { return true }
            return false
        })
    }

    // MARK: - 4. Portable Optional Tool Installers (~/.maiachat/tools/)

    @Test func shouldResolveOptionalToolsUnderDynamicUserHomeDirectory() {
        let fakeHome = URL(fileURLWithPath: "/tmp/maia-brother-mac-home", isDirectory: true)
        let sculta = LocalEngineController.inspectOptionalTool(.sculta3D, homeDirectory: fakeHome, environment: ["PATH": ""])
        let dexter = LocalEngineController.inspectOptionalTool(.dexterComputerUse, homeDirectory: fakeHome, environment: ["PATH": ""])

        #expect(sculta.installDirectory.path == "/tmp/maia-brother-mac-home/.maiachat/tools/sculta")
        #expect(dexter.installDirectory.path == "/tmp/maia-brother-mac-home/.maiachat/tools/dexter")
        #expect(sculta.installCommand.contains("$HOME/.maiachat/tools/sculta"))
        #expect(dexter.installCommand.contains("$HOME/.maiachat/tools/dexter"))
        #expect(!sculta.installCommand.contains("/Users/"))
        #expect(!dexter.installCommand.contains("/Users/"))
    }

    // MARK: - 5. Static Portability Guard (Zero hardcoded /Users/ paths in Sources/ & build-app.sh)

    @Test func shouldContainZeroHardcodedDeveloperHomePathsInSourcesAndBuildScript() throws {
        let testFileURL = URL(fileURLWithPath: #filePath)
        // .../Tests/MaiaCoreTests/SpecialistRosterTests.swift -> repo root
        let packageRoot = testFileURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        let sourcesDir = packageRoot.appending(path: "Sources", directoryHint: .isDirectory)
        let buildScript = packageRoot.appending(path: "scripts/build-app.sh")
        let fm = FileManager.default
        #expect(fm.fileExists(atPath: sourcesDir.path))
        #expect(fm.fileExists(atPath: buildScript.path))

        var filesToScan: [URL] = [buildScript]
        if let enumerator = fm.enumerator(
            at: sourcesDir,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) {
            for case let fileURL as URL in enumerator {
                if fileURL.pathExtension == "swift" {
                    filesToScan.append(fileURL)
                }
            }
        }
        #expect(filesToScan.count > 10)

        let forbiddenNeedle = "/Users/"
        var violations: [String] = []
        for fileURL in filesToScan {
            let content = try String(contentsOf: fileURL, encoding: .utf8)
            for (idx, line) in content.components(separatedBy: .newlines).enumerated() {
                if line.contains(forbiddenNeedle) {
                    violations.append("\(fileURL.lastPathComponent):\(idx + 1): \(line.trimmingCharacters(in: .whitespaces))")
                }
            }
        }

        #expect(violations.isEmpty, "Found hardcoded developer paths: \(violations.joined(separator: "; "))")
    }
}

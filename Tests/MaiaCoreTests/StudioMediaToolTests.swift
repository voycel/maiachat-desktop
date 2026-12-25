import Foundation
import ImageIO
import os
import Testing
import UniformTypeIdentifiers
@testable import MaiaCore

/// Thread-safe mock URLProtocol for verifying multi-turn 30B local text-model tool calls into Media Studio.
private final class MockMediaAgentURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

private func writeSolidPNG(to url: URL, width: Int = 512, height: Int = 512) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    guard let ctx = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        throw MediaFailure("Failed to create CGContext")
    }
    ctx.setFillColor(red: 0.16, green: 0.24, blue: 0.36, alpha: 1.0)
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    guard let img = ctx.makeImage(),
          let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        throw MediaFailure("Failed to create PNG destination")
    }
    CGImageDestinationAddImage(dest, img, nil)
    guard CGImageDestinationFinalize(dest) else {
        throw MediaFailure("Failed to finalize PNG")
    }
}

private func makeDescriptor(
    name: String,
    modality: MediaModelDescriptor.Modality,
    family: MediaFamily,
    status: MediaModelDescriptor.Status = .ready,
    engine: MediaEngine = .mflux,
    mfluxBase: String? = "z-image-turbo",
    remoteID: String? = nil
) -> MediaModelDescriptor {
    let url = remoteID == nil
        ? URL(filePath: "/tmp/models/\(name)")
        : URL(string: "maia-remote://host/\(modality.rawValue)/\(remoteID!)")!
    var desc = MediaModelDescriptor(
        url: url,
        name: name,
        modality: modality,
        family: family,
        format: remoteID == nil ? "safetensors" : "remote",
        requiredComponents: ["transformer", "vae", "text_encoder"],
        estimatedBytes: 4 * 1_073_741_824,
        compatibleEngines: [engine],
        status: status,
        detail: "Ready",
        mfluxBase: mfluxBase
    )
    desc.remoteID = remoteID
    return desc
}

@Suite("Studio Media Studio Tool Integration", .serialized)
struct StudioMediaToolTests {

    @Test func toolDefinitionsClassificationsAndApprovals() {
        let planTools = LocalAgentLoopRunner.tools(for: .plan)
        let agentTools = LocalAgentLoopRunner.tools(for: .agent)

        #expect(planTools.contains(where: { $0.name == MediaStudioToolBridge.listModelsToolName }))
        #expect(!planTools.contains(where: { $0.name == MediaStudioToolBridge.generateImageToolName }))
        #expect(!planTools.contains(where: { $0.name == MediaStudioToolBridge.generateVideoToolName }))

        #expect(agentTools.contains(where: { $0.name == MediaStudioToolBridge.listModelsToolName }))
        #expect(agentTools.contains(where: { $0.name == MediaStudioToolBridge.generateImageToolName }))
        #expect(agentTools.contains(where: { $0.name == MediaStudioToolBridge.generateVideoToolName }))

        #expect(!LocalAgentLoopRunner.isMutatingTool(MediaStudioToolBridge.listModelsToolName))
        #expect(LocalAgentLoopRunner.isMutatingTool(MediaStudioToolBridge.generateImageToolName))
        #expect(LocalAgentLoopRunner.isMutatingTool(MediaStudioToolBridge.generateVideoToolName))

        #expect(AgentDoomLoopGuard.isFileWriteOrEditTool(MediaStudioToolBridge.generateImageToolName, normalizedArgs: "{}"))
        #expect(AgentDoomLoopGuard.isFileWriteOrEditTool(MediaStudioToolBridge.generateVideoToolName, normalizedArgs: "{}"))
        #expect(!AgentDoomLoopGuard.isFileWriteOrEditTool(MediaStudioToolBridge.listModelsToolName, normalizedArgs: "{}"))

        let imgCall = LocalToolCall(
            id: "img-1",
            name: MediaStudioToolBridge.generateImageToolName,
            argumentsJSON: #"{"prompt":"Coffee cup","path":"public/hero.png"}"#
        )
        let listCall = LocalToolCall(
            id: "list-1",
            name: MediaStudioToolBridge.listModelsToolName,
            argumentsJSON: "{}"
        )

        #expect(!LocalAgentLoopRunner.requiresApproval(for: listCall, policy: .askEveryTime, autoApproveReadOnlyTools: true))
        #expect(LocalAgentLoopRunner.requiresApproval(for: imgCall, policy: .askEveryTime))
        #expect(!LocalAgentLoopRunner.requiresApproval(for: imgCall, policy: .autoWorkspace))
        #expect(!LocalAgentLoopRunner.requiresApproval(for: imgCall, policy: .fullAccess))
    }

    @Test func archonSafetyGuardEnforcesWorkspaceConfinementOnMediaTools() {
        let workspace = "/tmp/studio-media-archon-ws"
        let listApproval = WatchedPendingApproval(
            toolCallID: "1",
            toolName: MediaStudioToolBridge.listModelsToolName,
            summary: "list_media_models",
            argumentsJSON: "{}",
            isMutating: false
        )
        let (listCap, listVerdict) = ArchonSafetyGuard.inspect(
            approval: listApproval,
            workspacePath: workspace
        )
        #expect(!listVerdict.isBlocked)
        #expect(listCap == .readInspection)

        let safeImageApproval = WatchedPendingApproval(
            toolCallID: "2",
            toolName: MediaStudioToolBridge.generateImageToolName,
            summary: "generate_image: public/images/hero.png",
            argumentsJSON: #"{"prompt":"Studio lamp","path":"public/images/hero.png"}"#,
            isMutating: true
        )
        let (safeCap, safeVerdict) = ArchonSafetyGuard.inspect(
            approval: safeImageApproval,
            workspacePath: workspace
        )
        #expect(!safeVerdict.isBlocked)
        #expect(safeCap == .scopedFileEdits)

        let escapeApproval = WatchedPendingApproval(
            toolCallID: "3",
            toolName: MediaStudioToolBridge.generateImageToolName,
            summary: "generate_image: ../../outside.png",
            argumentsJSON: #"{"prompt":"Escape","path":"../../outside.png"}"#,
            isMutating: true
        )
        #expect(ArchonSafetyGuard.inspect(approval: escapeApproval, workspacePath: workspace).verdict.isBlocked)

        let sensitiveApproval = WatchedPendingApproval(
            toolCallID: "4",
            toolName: MediaStudioToolBridge.generateImageToolName,
            summary: "generate_image: .env.png",
            argumentsJSON: #"{"prompt":"Sensitive","path":".env.png"}"#,
            isMutating: true
        )
        #expect(ArchonSafetyGuard.inspect(approval: sensitiveApproval, workspacePath: workspace).verdict.isBlocked)

        // When scopedFileEdits is .alwaysAsk in the Trust Matrix, safe media generation queues for human confirmation rather than auto-executing.
        var askMatrix = CapabilityTrustMatrix()
        askMatrix.setLevel(.alwaysAsk, for: .scopedFileEdits)
        let mediaSession = WatchedSessionSnapshot(
            id: "media_s1",
            title: "Hero",
            projectName: "Site",
            workspacePath: workspace,
            status: .waitingApproval,
            pendingApproval: safeImageApproval
        )
        let evalResult = SymbolicPolicyEvaluator.evaluate(
            event: .approvalRequested(sessionID: mediaSession.id),
            session: mediaSession,
            config: ArchonConfig(mode: .enforced),
            trustMatrix: askMatrix,
            policies: [],
            runtime: ArchonRuntimeState()
        )
        let wasQueuedForHuman: Bool
        if case .queueForHuman = evalResult { wasQueuedForHuman = true } else { wasQueuedForHuman = false }
        #expect(wasQueuedForHuman)
    }

    @Test func flexibleSizePresetAndModelMatching() throws {
        #expect(MediaStudioToolBridge.parseImageSize("draft") == .draft)
        #expect(MediaStudioToolBridge.parseImageSize("512x512") == .draft)
        #expect(MediaStudioToolBridge.parseImageSize("1024x1024") == .square)
        #expect(MediaStudioToolBridge.parseImageSize("landscape") == .landscape)
        #expect(MediaStudioToolBridge.parseImageSize("hero") == .landscape)
        #expect(MediaStudioToolBridge.parseImageSize("16:9") == .wide)
        #expect(MediaStudioToolBridge.parseImageSize("portrait") == .portrait)
        #expect(MediaStudioToolBridge.parseImageSize(nil) == .square)

        #expect(MediaStudioToolBridge.parseVideoPreset("360p") == .draft)
        #expect(MediaStudioToolBridge.parseVideoPreset("480p") == .fast)
        #expect(MediaStudioToolBridge.parseVideoPreset("720p") == .standard)
        #expect(MediaStudioToolBridge.parseVideoPreset("hd") == .hd)
        #expect(MediaStudioToolBridge.parseVideoPreset(nil) == .fast)

        let zImage = makeDescriptor(name: "Z-Image-Turbo", modality: .image, family: .zImage, mfluxBase: "z-image-turbo")
        let qwen = makeDescriptor(name: "Qwen-Image-2.1-Turbo", modality: .image, family: .qwen, mfluxBase: "qwen-image-2.1-turbo")
        let remote5090 = makeDescriptor(
            name: "Remote GPU · RTX5090-Z-Image-Turbo",
            modality: .image,
            family: .zImage,
            engine: .remote,
            mfluxBase: nil,
            remoteID: "rtx5090-img"
        )
        let notReady = makeDescriptor(name: "FLUX.1-dev", modality: .image, family: .flux, status: .missing, mfluxBase: "dev")
        let all = [zImage, qwen, remote5090, notReady]

        // Default respects preferredID
        #expect(try MediaStudioToolBridge.resolveModel(query: nil, among: all, preferredID: qwen.id, modality: .image).get().id == qwen.id)
        #expect(try MediaStudioToolBridge.resolveModel(query: "auto", among: all, preferredID: qwen.id, modality: .image).get().id == qwen.id)
        // Explicit query matching
        #expect(try MediaStudioToolBridge.resolveModel(query: "z-image-turbo", among: all, preferredID: qwen.id, modality: .image).get().id == zImage.id)
        #expect(try MediaStudioToolBridge.resolveModel(query: "rtx5090", among: all, preferredID: zImage.id, modality: .image).get().id == remote5090.id)
        #expect(try MediaStudioToolBridge.resolveModel(query: "local", among: all, preferredID: remote5090.id, modality: .image).get().id == zImage.id)
        #expect(try MediaStudioToolBridge.resolveModel(query: "remote", among: all, preferredID: zImage.id, modality: .image).get().id == remote5090.id)

        // Unknown / missing model returns actionable failure listing available ready models
        let unknown = MediaStudioToolBridge.resolveModel(query: "dall-e-3", among: all, preferredID: nil, modality: .image)
        if case .failure(let err) = unknown {
            #expect(err.localizedDescription.contains("Z-Image-Turbo"))
            #expect(err.localizedDescription.contains("Qwen-Image-2.1-Turbo"))
        } else {
            Issue.record("Expected unknown model lookup to fail")
        }
    }

    @Test func systemPromptInformsTextOnlyLocalModelsOfReadyMediaStudioModels() {
        let zImage = makeDescriptor(name: "Z-Image-Turbo", modality: .image, family: .zImage)
        let ltxVideo = makeDescriptor(name: "LTX-Video 2B · 0.9.8 Distilled", modality: .video, family: .ltx, engine: .comfy, mfluxBase: nil)
        let summary = MediaStudioCapabilitySummary.from(
            models: [zImage, ltxVideo],
            selectedImageID: zImage.id,
            selectedVideoID: ltxVideo.id,
            hasScanned: true
        )

        let localEndpoint = LocalEndpointConfig(
            engineID: .strata,
            baseURL: URL(string: "http://127.0.0.1:8081/v1")!,
            dialect: .openAI,
            modelID: "Muse-Glimmer-1.5-30B-Abliterated-Q4_K_M"
        )
        let agentConfig = AgentLoopConfiguration(
            mode: .agent,
            workspaceURL: URL(filePath: "/tmp/demo-site"),
            routing: HybridRoutingConfig(primaryLocal: localEndpoint),
            mediaStudioCapabilities: summary
        )
        let prompt = LocalAgentLoopRunner.buildSystemPrompt(configuration: agentConfig, prompt: "Build a bakery landing page")
        #expect(prompt.contains("MAIA MEDIA STUDIO"))
        #expect(prompt.contains("text-only language model"))
        #expect(prompt.contains("generate_image"))
        #expect(prompt.contains("generate_video"))
        #expect(prompt.contains("Z-Image-Turbo [default]"))
        #expect(prompt.contains("LTX-Video 2B · 0.9.8 Distilled [default]"))

        // Ask mode also informs user/model truthfully instead of claiming images are impossible
        let askConfig = AgentLoopConfiguration(
            mode: .ask,
            workspaceURL: URL(filePath: "/tmp/demo-site"),
            routing: HybridRoutingConfig(primaryLocal: localEndpoint),
            mediaStudioCapabilities: summary
        )
        let askPrompt = LocalAgentLoopRunner.buildSystemPrompt(configuration: askConfig, prompt: "Can you make images?")
        #expect(askPrompt.contains("MAIA MEDIA STUDIO"))
        #expect(askPrompt.contains("Z-Image-Turbo"))
        #expect(askPrompt.contains("Agent mode"))

        // CLI transport gets CLI-accurate description
        let cliEndpoint = LocalEndpointConfig.claudeCLI(modelID: "claude-sonnet-4-6")
        let cliConfig = AgentLoopConfiguration(
            mode: .agent,
            workspaceURL: URL(filePath: "/tmp/demo-site"),
            routing: HybridRoutingConfig(primaryLocal: cliEndpoint),
            mediaStudioCapabilities: summary
        )
        let cliPrompt = LocalAgentLoopRunner.buildSystemPrompt(configuration: cliConfig, prompt: "Build a landing page")
        #expect(cliPrompt.contains("MAIA MEDIA STUDIO CAPABILITIES"))
        #expect(cliPrompt.contains("Z-Image-Turbo [default]"))
    }

    @Test func workspaceConfinementSwarmOwnershipAndPNGToJPEGConversion() async throws {
        let workspace = FileManager.default.temporaryDirectory.appending(path: "maia-media-ws-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: workspace) }
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)

        let sourcePNG = workspace.appending(path: ".source.png")
        try writeSolidPNG(to: sourcePNG, width: 512, height: 512)

        // PNG copy + JPEG transcoding + extensionless normalization
        let pngOut = try MediaStudioToolBridge.writeRenderedImage(
            from: sourcePNG,
            to: workspace.appending(path: "public/images/hero.png")
        )
        #expect(pngOut.formatLabel == "PNG")
        #expect(pngOut.byteCount > 100)
        #expect(FileManager.default.fileExists(atPath: pngOut.finalURL.path))

        let jpgOut = try MediaStudioToolBridge.writeRenderedImage(
            from: sourcePNG,
            to: workspace.appending(path: "public/images/banner.jpg")
        )
        #expect(jpgOut.formatLabel == "JPEG")
        let jpgBytes = try Data(contentsOf: jpgOut.finalURL)
        #expect(jpgBytes.prefix(2) == Data([0xFF, 0xD8])) // Valid JPEG SOI magic bytes

        let noExtOut = try MediaStudioToolBridge.writeRenderedImage(
            from: sourcePNG,
            to: workspace.appending(path: "public/images/poster")
        )
        #expect(noExtOut.finalURL.pathExtension == "png")

        let handler = MediaStudioToolHandler(
            listModels: { _ in MediaStudioCapabilitySummary(hasScanned: true) },
            generateImage: { req in
                MediaStudioToolResult(ok: true, message: "ok \(req.relativeOutputPath)", savedRelativePath: req.relativeOutputPath)
            },
            generateVideo: { req in
                MediaStudioToolResult(ok: true, message: "ok \(req.relativeOutputPath)", savedRelativePath: req.relativeOutputPath)
            }
        )

        // Path traversal rejected
        let escapeRes = await LocalAgentLoopRunner.executeTool(
            LocalToolCall(id: "t1", name: "generate_image", argumentsJSON: #"{"prompt":"Hero","path":"../../evil.png"}"#),
            workspaceURL: workspace,
            mediaToolHandler: handler
        )
        #expect(escapeRes.isError)
        #expect(escapeRes.output.contains("outside workspace"))

        // Swarm allowedWritePaths guardrail enforced
        let unownedRes = await LocalAgentLoopRunner.executeTool(
            LocalToolCall(id: "t2", name: "generate_image", argumentsJSON: #"{"prompt":"Hero","path":"src/hero.png"}"#),
            workspaceURL: workspace,
            allowedWritePaths: ["public/images"],
            mediaToolHandler: handler
        )
        #expect(unownedRes.isError)
        #expect(unownedRes.output.contains("Swarm file ownership"))

        let ownedRes = await LocalAgentLoopRunner.executeTool(
            LocalToolCall(id: "t3", name: "generate_image", argumentsJSON: #"{"prompt":"Hero","path":"public/images/hero2.png"}"#),
            workspaceURL: workspace,
            allowedWritePaths: ["public/images"],
            mediaToolHandler: handler
        )
        #expect(!ownedRes.isError)
    }

    @Test @MainActor func mediaJobQueueRenderForToolAvoidsCodeStudioSelfDeadlock() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "maia-media-deadlock-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }

        // Build a minimal ready Z-Image-Turbo fixture on disk
        let modelDir = root.appending(path: "images/Z-Image-Turbo")
        for part in ["transformer", "text_encoder", "vae"] {
            let f = modelDir.appending(path: "\(part)/weights.safetensors")
            try FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("weights".utf8).write(to: f)
        }
        let tok = modelDir.appending(path: "tokenizer/tokenizer.json")
        try FileManager.default.createDirectory(at: tok.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: tok)

        let toolCmd = "mflux-generate-z-image-turbo"
        let scanned = MediaModelScanner(roots: [root.appending(path: "images")], commands: [toolCmd], available: .max).scan()
        let model = try #require(scanned.first)
        var settings = MediaSettings()
        settings.prompt = "Warm minimalist ceramic mug on sunlit oak table"
        settings.size = .draft
        settings.seed = 42
        let request = try MediaRequest(model: model, settings: settings, commands: [toolCmd: URL(filePath: "/usr/bin/false")])

        // Simulate WorkspaceStudioStore state: Code Studio is running (`isStudioRunning == true`)
        // while yielding inside a `generate_image` tool call (`activeMediaToolCount == 1`).
        @MainActor final class MockStudioState {
            var isStudioRunning = true
            var activeMediaToolCount = 0
        }
        let studioState = MockStudioState()

        let coordinator = UnifiedMemoryCoordinator()
        let library = MediaLibrary(root: root.appending(path: "Library"))
        let queue = MediaJobQueue(
            library: library,
            coordinator: coordinator,
            activeLLM: {
                let yielding = studioState.activeMediaToolCount > 0
                return !yielding && studioState.isStudioRunning
            },
            available: { .max }
        ) { _, url, progress in
            progress(0.5)
            try writeSolidPNG(to: url, width: 512, height: 512)
        }

        // 1. When activeMediaToolCount == 0 and Code Studio is running, manual renders STILL wait!
        let manualJob = queue.enqueue(request)
        var sawWaitingForStudio = false
        for _ in 0..<80 {
            if queue.jobs.first(where: { $0.id == manualJob })?.message.contains("Code Studio") == true {
                sawWaitingForStudio = true
                break
            }
            try await Task.sleep(for: .milliseconds(15))
        }
        #expect(sawWaitingForStudio)
        queue.cancel(manualJob)

        // 2. When Code Studio yields inside `generate_image` (`activeMediaToolCount = 1`),
        // `renderForTool` completes cleanly without deadlocking AND saves to Library!
        studioState.activeMediaToolCount = 1
        let (asset, fileURL) = try await queue.renderForTool(request)
        studioState.activeMediaToolCount = 0
        studioState.isStudioRunning = false

        #expect(asset.modelName == "Z-Image-Turbo")
        #expect(FileManager.default.isReadableFile(atPath: fileURL.path))
        #expect(queue.assets.contains(where: { $0.id == asset.id }))
        #expect(!coordinator.rendering)
    }

    @Test func endToEndTextOnly30BModelLoopGeneratesWebsiteImageViaMediaStudio() async throws {
        let workspace = FileManager.default.temporaryDirectory.appending(path: "maia-30b-site-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: workspace) }
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)

        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.protocolClasses = [MockMediaAgentURLProtocol.self]
        let mockSession = URLSession(configuration: sessionConfig)
        let client = LocalDirectClient(session: mockSession)

        let turnCounter = OSAllocatedUnfairLock<Int>(initialState: 0)
        let capturedSystemPrompts = OSAllocatedUnfairLock<[String]>(initialState: [])

        MockMediaAgentURLProtocol.handler = { req in
            let bodyData: Data = {
                if let body = req.httpBody { return body }
                guard let stream = req.httpBodyStream else { return Data() }
                stream.open()
                defer { stream.close() }
                var data = Data()
                var buf = [UInt8](repeating: 0, count: 4096)
                while stream.hasBytesAvailable {
                    let read = stream.read(&buf, maxLength: buf.count)
                    if read <= 0 { break }
                    data.append(buf, count: read)
                }
                return data
            }()

            if let json = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any],
               let messages = json["messages"] as? [[String: Any]],
               let firstSys = messages.first(where: { ($0["role"] as? String) == "system" })?["content"] as? String {
                capturedSystemPrompts.withLock { $0.append(firstSys) }
            }

            let turn = turnCounter.withLock { c -> Int in
                c += 1
                return c
            }

            let sse: String
            switch turn {
            case 1:
                // 30B text-only model discovers Media Studio models first
                sse = """
                data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_list","type":"function","function":{"name":"list_media_models","arguments":"{\\"modality\\":\\"image\\"}"}}]},"finish_reason":null}]}

                data: {"choices":[{"delta":{},"finish_reason":"tool_calls"}]}

                data: [DONE]

                """
            case 2:
                // 30B text-only model generates a real local hero image directly into the website workspace
                sse = """
                data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_img","type":"function","function":{"name":"generate_image","arguments":"{\\"prompt\\":\\"Editorial sunrise photograph of an artisan espresso bar\\",\\"path\\":\\"public/images/hero.png\\",\\"size\\":\\"landscape\\"}"}}]},"finish_reason":null}]}

                data: {"choices":[{"delta":{},"finish_reason":"tool_calls"}]}

                data: [DONE]

                """
            case 3:
                // 30B model writes index.html referencing the generated image
                sse = """
                data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_html","type":"function","function":{"name":"write_file","arguments":"{\\"path\\":\\"index.html\\",\\"content\\":\\"<!doctype html><html><body><img src=\\\\\\"public/images/hero.png\\\\\\" alt=\\\\\\"Espresso Bar\\\\\\"></body></html>\\"}"}}]},"finish_reason":null}]}

                data: {"choices":[{"delta":{},"finish_reason":"tool_calls"}]}

                data: [DONE]

                """
            default:
                sse = """
                data: {"choices":[{"delta":{"content":"Built index.html with a locally generated Media Studio hero image at public/images/hero.png."},"finish_reason":"stop"}]}

                data: [DONE]

                """
            }

            let resp = HTTPURLResponse(
                url: req.url!,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "text/event-stream"]
            )!
            return (resp, Data(sse.utf8))
        }
        defer { MockMediaAgentURLProtocol.handler = nil }

        let zImage = makeDescriptor(name: "Z-Image-Turbo", modality: .image, family: .zImage)
        let summary = MediaStudioCapabilitySummary.from(
            models: [zImage],
            selectedImageID: zImage.id,
            selectedVideoID: nil,
            hasScanned: true
        )

        let imageRequests = OSAllocatedUnfairLock<[MediaStudioImageToolRequest]>(initialState: [])
        let handler = MediaStudioToolHandler(
            listModels: { _ in summary },
            generateImage: { req in
                imageRequests.withLock { $0.append(req) }
                do {
                    try writeSolidPNG(to: req.outputURL, width: 1152, height: 768)
                    return MediaStudioToolResult(
                        ok: true,
                        message: "Generated PNG image at \(req.relativeOutputPath) (1152x768, model: Z-Image-Turbo).",
                        savedRelativePath: req.relativeOutputPath,
                        assetID: UUID(),
                        modelName: "Z-Image-Turbo",
                        dimensions: "1152x768",
                        durationSeconds: 1.2,
                        byteCount: 4096
                    )
                } catch {
                    return MediaStudioToolResult(ok: false, message: "ERROR: \(error.localizedDescription)")
                }
            },
            generateVideo: { _ in
                MediaStudioToolResult(ok: false, message: "ERROR: No video model")
            }
        )

        let endpoint = LocalEndpointConfig(
            engineID: .strata,
            baseURL: URL(string: "http://127.0.0.1:8081/v1")!,
            dialect: .openAI,
            modelID: "Muse-Glimmer-1.5-30B-Abliterated-Q4_K_M"
        )
        let config = AgentLoopConfiguration(
            mode: .agent,
            workspaceURL: workspace,
            routing: HybridRoutingConfig(primaryLocal: endpoint),
            turnLimit: .fixed(8),
            approvalPolicy: .autoWorkspace,
            mediaStudioCapabilities: summary
        )

        let runner = LocalAgentLoopRunner(client: client)
        let stream = await runner.run(
            prompt: "Create a coffee roastery landing page with a real generated hero image.",
            history: [],
            configuration: config,
            mediaToolHandler: handler
        )

        var completedText = ""
        var completedToolNames: [String] = []
        for await event in stream {
            switch event {
            case .toolCompleted(_, let name, _, let isError):
                #expect(!isError)
                completedToolNames.append(name)
            case .completed(let finalText, _, _, _):
                completedText = finalText
            case .failed(let err):
                Issue.record("Agent loop failed unexpectedly: \(err)")
            default:
                break
            }
        }

        // Verify the 30B model was informed of Media Studio capabilities in its system prompt
        let firstSysPrompt = capturedSystemPrompts.withLock { $0.first ?? "" }
        #expect(firstSysPrompt.contains("MAIA MEDIA STUDIO"))
        #expect(firstSysPrompt.contains("Z-Image-Turbo [default]"))

        // Verify the full sequence of tools ran and produced real workspace files
        #expect(completedToolNames == ["list_media_models", "generate_image", "write_file"])
        #expect(completedText.contains("public/images/hero.png"))

        let generatedHeroURL = workspace.appending(path: "public/images/hero.png")
        #expect(FileManager.default.fileExists(atPath: generatedHeroURL.path))
        let pngHeader = try Data(contentsOf: generatedHeroURL).prefix(8)
        #expect(pngHeader == Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]))

        let html = try String(contentsOf: workspace.appending(path: "index.html"), encoding: .utf8)
        #expect(html.contains("public/images/hero.png"))

        let capturedReq = try #require(imageRequests.withLock { $0.first })
        #expect(capturedReq.size == .landscape)
        #expect(capturedReq.relativeOutputPath == "public/images/hero.png")
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["MAIACHAT_LIVE_30B_MEDIA_TEST"] == "1"))
    func live30BLocalModelGeneratesRealImageViaMediaStudio() async throws {
        let outDirEnv = ProcessInfo.processInfo.environment["MAIACHAT_LIVE_30B_OUTPUT_DIR"]
        let workspace = outDirEnv.map { URL(filePath: $0) }
            ?? FileManager.default.temporaryDirectory.appending(path: "maia-live-30b-media-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)

        let home = FileManager.default.homeDirectoryForCurrentUser
        let managedRoot = URL.applicationSupportDirectory.appending(path: "MaiaChat/Media/Engines")
        let engines = await LocalEngineScanner().scanMediaEngines(home: home, managedRoot: managedRoot)
        let commands = engines.reduce(into: [String: URL]()) { $0.merge($1.commands) { old, _ in old } }
        let discovered = MediaModelScanner(
            roots: MediaModelScanner.standardRoots(home: home),
            commands: Set(commands.keys),
            available: UnifiedMemoryCoordinator.budget(MacMemoryTelemetry.sample())
        ).scan()

        let readyImages = discovered.filter { $0.modality == .image && $0.status == .ready }
        #expect(!readyImages.isEmpty, "Expected at least one ready local Media Studio image model on this Mac")
        let preferredImage = readyImages.first(where: { $0.name.lowercased().contains("z-image-turbo") }) ?? readyImages[0]

        let summary = MediaStudioCapabilitySummary.from(
            models: discovered,
            selectedImageID: preferredImage.id,
            selectedVideoID: nil,
            hasScanned: true
        )

        let tempLibraryRoot = workspace.appending(path: ".media-library-test")
        let queue = await MainActor.run {
            MediaJobQueue(library: MediaLibrary(root: tempLibraryRoot), activeLLM: { false })
        }

        let handler = MediaStudioToolHandler(
            listModels: { _ in summary },
            generateImage: { req in
                do {
                    let resolved = try MediaStudioToolBridge.resolveModel(
                        query: req.modelQuery,
                        among: discovered,
                        preferredID: preferredImage.id,
                        modality: .image
                    ).get()
                    var opts = MediaSettings()
                    opts.prompt = req.prompt
                    opts.size = req.size
                    opts.steps = req.steps ?? ((resolved.mfluxBase?.contains("turbo") == true) ? 4 : 20)
                    if let fixed = resolved.fixedGuidance { opts.guidance = fixed }
                    let mediaReq = try MediaRequest(model: resolved, settings: opts, commands: commands)
                    let (asset, libURL) = try await queue.renderForTool(mediaReq)
                    let written = try MediaStudioToolBridge.writeRenderedImage(from: libURL, to: req.outputURL)
                    let (w, h) = mediaReq.settings.size.dimensions
                    return MediaStudioToolResult(
                        ok: true,
                        message: "Generated \(written.formatLabel) image at \(req.relativeOutputPath) (\(w)x\(h), \(written.byteCount) bytes, model: \(asset.modelName), time: \(String(format: "%.1fs", asset.duration))).",
                        savedRelativePath: req.relativeOutputPath,
                        assetID: asset.id,
                        modelName: asset.modelName,
                        dimensions: "\(w)x\(h)",
                        durationSeconds: asset.duration,
                        byteCount: written.byteCount
                    )
                } catch {
                    return MediaStudioToolResult(ok: false, message: "ERROR: \(error.localizedDescription)")
                }
            },
            generateVideo: { _ in
                MediaStudioToolResult(ok: false, message: "Video skipped in live image smoke test")
            }
        )

        let modelID = ProcessInfo.processInfo.environment["MAIACHAT_LIVE_30B_MODEL_ID"] ?? "Muse-Glimmer-1.5-30B-Abliterated-Q4_K_M"
        let baseURL = URL(string: ProcessInfo.processInfo.environment["MAIACHAT_LIVE_30B_URL"] ?? "http://127.0.0.1:8081/v1")!
        let endpoint = LocalEndpointConfig(
            engineID: .strata,
            baseURL: baseURL,
            dialect: .openAI,
            modelID: modelID
        )
        let config = AgentLoopConfiguration(
            mode: .agent,
            workspaceURL: workspace,
            routing: HybridRoutingConfig(primaryLocal: endpoint),
            turnLimit: .fixed(8),
            approvalPolicy: .autoWorkspace,
            temperature: 0.2,
            mediaStudioCapabilities: summary
        )

        let runner = LocalAgentLoopRunner()
        let stream = await runner.run(
            prompt: "Build a crisp, clean single-page coffee roastery website saved at index.html. Generate one real hero photograph for the website using Media Studio (size 'draft' for speed) saved to images/hero.png and embed it in index.html. Keep reasoning brief.",
            history: [],
            configuration: config,
            mediaToolHandler: handler
        )

        var toolsExecuted: [String] = []
        var imageOutputMsg = ""
        for await event in stream {
            switch event {
            case .toolCompleted(_, let name, let output, let isError):
                print("[LIVE-30B-TOOL] \(name) error=\(isError) -> \(output.prefix(260))")
                toolsExecuted.append(name)
                if name == "generate_image" && !isError {
                    imageOutputMsg = output
                }
            case .completed(let finalText, let iters, _, _):
                print("[LIVE-30B-DONE] iterations=\(iters) summary=\(finalText.prefix(300))")
            case .failed(let err):
                Issue.record("Live 30B agent run failed: \(err)")
            default:
                break
            }
        }

        #expect(toolsExecuted.contains("generate_image"), "Expected 30B local model to call generate_image, got: \(toolsExecuted)")
        #expect(!imageOutputMsg.isEmpty)
        let heroURL = workspace.appending(path: "images/hero.png")
        let htmlURL = workspace.appending(path: "index.html")
        #expect(FileManager.default.fileExists(atPath: heroURL.path), "Expected generated images/hero.png on disk")
        #expect(FileManager.default.fileExists(atPath: htmlURL.path), "Expected index.html on disk")
        let html = try String(contentsOf: htmlURL, encoding: .utf8)
        #expect(html.contains("images/hero.png"), "Expected index.html to reference images/hero.png")
    }
}

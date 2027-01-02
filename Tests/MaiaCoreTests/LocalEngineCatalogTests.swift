import Foundation
import Testing
@testable import MaiaCore

struct LocalEngineCatalogTests {
    @Test func shouldRegisterAll14EnginesWithUniqueManagedPorts() {
        let all = EngineDescriptor.all
        #expect(all.count == 14)
        #expect(Set(all.map(\.id)).count == 14)
        #expect(Set(all.map(\.managedPort)).count == 14)

        // Verify exact required managed ports
        #expect(EngineDescriptor.descriptor(for: .omlx).managedPort == 8000)
        #expect(EngineDescriptor.descriptor(for: .mlxServe).managedPort == 11234)
        #expect(EngineDescriptor.descriptor(for: .mlxServe).defaultPort == 11234)
        #expect(EngineDescriptor.descriptor(for: .splash).managedPort == 8001)
        #expect(EngineDescriptor.descriptor(for: .splash).defaultPort == 8000)
        #expect(EngineDescriptor.descriptor(for: .dankattn).managedPort == 8340)
        #expect(EngineDescriptor.descriptor(for: .sushi).managedPort == 12345)
        #expect(EngineDescriptor.descriptor(for: .strata).managedPort == 8081)
        #expect(EngineDescriptor.descriptor(for: .tensorfold).managedPort == 8082)
        #expect(EngineDescriptor.descriptor(for: .qwegn).managedPort == 8083)
        #expect(EngineDescriptor.descriptor(for: .unsloth).managedPort == 8888)
        #expect(EngineDescriptor.descriptor(for: .ollama).managedPort == 11434)
        #expect(EngineDescriptor.descriptor(for: .lmstudio).managedPort == 1234)
        #expect(EngineDescriptor.descriptor(for: .rapidMlx).managedPort == 8004)
        #expect(EngineDescriptor.descriptor(for: .magnitude).managedPort == 10100)
        #expect(EngineDescriptor.descriptor(for: .llamaCpp).managedPort == 8084)

        // Verify capability flags on flagship Apple Silicon engines
        let sushi = EngineDescriptor.descriptor(for: .sushi)
        #expect(sushi.capabilities.contains([.dflash2, .mtp, .loopedT2, .metal4, .parentPid, .claudeLaunch]))
        let dank = EngineDescriptor.descriptor(for: .dankattn)
        #expect(dank.capabilities.contains([.dflash2, .mtp, .burstEdit, .metal4, .anthropicAPI]))
        let splash = EngineDescriptor.descriptor(for: .splash)
        #expect(splash.capabilities.contains([.dflash2, .loopedT2, .anePrefill, .ssdKv]))
        #expect(EngineDescriptor.descriptor(forRawID: "vllm-mlx")?.id == .rapidMlx)
        #expect(EngineDescriptor.descriptor(forRawID: "mlxserve")?.id == .mlxServe)
        #expect(EngineDescriptor.descriptor(forRawID: "mlx-serve")?.id == .mlxServe)
        #expect(EngineDescriptor.descriptor(forRawID: "qwg")?.id == .qwegn)
    }

    @Test func shouldParseRealWorldEngineVersionOutputs() {
        #expect(LocalEngineScanner.parseVersion(from: "0.8.6rc1") == "0.8.6rc1")
        #expect(LocalEngineScanner.parseVersion(from: "Splash 1.7.7") == "1.7.7")
        #expect(LocalEngineScanner.parseVersion(from: "sushi 1.9.2\ngit de14c07") == "1.9.2")
        #expect(LocalEngineScanner.parseVersion(from: "strata 0.2.10 (build 0.1.56)") == "0.2.10")
        #expect(LocalEngineScanner.parseVersion(from: "dankattn v2026.12.06.1 (/repo)") == "2026.12.06.1")
        #expect(LocalEngineScanner.parseVersion(from: "tensorfold-native 1.1.3") == "1.1.3")
        #expect(LocalEngineScanner.parseVersion(from: "ollama version is 0.40.21") == "0.40.21")
        #expect(LocalEngineScanner.parseVersion(from: "unsloth 2026.12.4") == "2026.12.4")
        #expect(LocalEngineScanner.parseVersion(from: "rapid-mlx 1.1.3") == "1.1.3")
        #expect(LocalEngineScanner.parseVersion(from: "mlx-serve v26.12.4") == "26.12.4")
        #expect(LocalEngineScanner.parseVersion(from: "mlx-serve v26.12.4-botdev.1") == "26.12.4-botdev.1")
        #expect(LocalEngineScanner.parseVersion(from: "\u{001B}[38;5;214mversion: 1.1.1 (build 12977)\u{001B}[0m") == "1.1.1")
    }

    @Test func shouldDistinguishSharedDefaultPortsToPreventFalseAttribution() {
        let omlxHealth: [String: Any] = ["status": "healthy", "engine_pool": ["model_count": 7]]
        let omlxText = #"{"status":"healthy","engine_pool":{"model_count":7}}"#
        let procs = ["/Applications/oMLX.app/Contents/MacOS/oMLX"]

        #expect(LocalEngineScanner.matchesEngineIdentity(
            engineID: .omlx,
            healthJSON: omlxHealth,
            healthText: omlxText,
            runningProcesses: procs
        ))
        #expect(!LocalEngineScanner.matchesEngineIdentity(
            engineID: .splash,
            healthJSON: omlxHealth,
            healthText: omlxText,
            runningProcesses: procs
        ))
        #expect(!LocalEngineScanner.matchesEngineIdentity(
            engineID: .rapidMlx,
            healthJSON: omlxHealth,
            healthText: omlxText,
            runningProcesses: procs
        ))
    }

    @Test func shouldDiscoverModelsAndDeduplicateSymlinksAcrossInternalAndExternalStorage() throws {
        let tmp = FileManager.default.temporaryDirectory.appending(path: "maia-models-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let aiModels = tmp.appending(path: "AI-Models", directoryHint: .isDirectory)
        let external = tmp.appending(path: "M2HDD", directoryHint: .isDirectory)

        // Internal SSD MLX model
        let internalModel = aiModels.appending(path: "mlx/Qwen4-35B-A3B-oQ4e-mtp", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: internalModel, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: internalModel.appending(path: "config.json"))
        try Data(repeating: 0, count: 4096).write(to: internalModel.appending(path: "model.safetensors"))

        // External drive model + symlink into AI-Models/mlx/
        let extModel = external.appending(path: "oMLX/models/Inkling-2-Mini-Derisked-MLX-oQ4e", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: extModel, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: extModel.appending(path: "config.json"))
        try Data(repeating: 1, count: 2048).write(to: extModel.appending(path: "model.safetensors"))

        let symlink = aiModels.appending(path: "mlx/Inkling-2-Mini-Derisked-MLX-oQ4e")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: extModel)

        // Internal Sushi STQ model
        let sushiModel = aiModels.appending(path: "sushi/beamster/Qwen4-35B-A3B-Sushi-STQ-4bpw", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: sushiModel, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: sushiModel.appending(path: "config.json"))

        // Internal GGUF file + mmproj (mmproj should be ignored)
        let ggufDir = aiModels.appending(path: "gguf/AtomicChat", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: ggufDir, withIntermediateDirectories: true)
        try Data(repeating: 2, count: 1024).write(to: ggufDir.appending(path: "Qwen4-35B-Q4_K_M.gguf"))
        try Data(repeating: 3, count: 512).write(to: ggufDir.appending(path: "mmproj-F16.gguf"))

        let found = LocalEngineScanner.discoverDiskModels(
            aiModelsDirectory: aiModels,
            externalModelsDirectory: external,
            includeExternalVolumes: true
        )

        // Symlinked Inkling-2-Mini should appear ONCE (not twice!) and be tagged as External Drive!
        let inklingMatches = found.filter { $0.name.contains("Inkling-2-Mini") }
        #expect(inklingMatches.count == 1)
        #expect(inklingMatches.first?.storageLocation == .externalM2HDD)
        #expect(inklingMatches.first?.quantization == "oQ4e")

        let qwenMlx = found.first { $0.name == "Qwen4-35B-A3B-oQ4e-mtp" }
        #expect(qwenMlx?.storageLocation == .internalSSD)
        #expect(qwenMlx?.format == .mlx)
        #expect(qwenMlx?.quantization == "oQ4e")

        let sushi = found.first { $0.name == "Qwen4-35B-A3B-Sushi-STQ-4bpw" }
        #expect(sushi?.format == .stq)
        #expect(sushi?.compatibleEngines == [.sushi])
        #expect(sushi?.quantization == "4bpw")

        let gguf = found.first { $0.name == "Qwen4-35B-Q4_K_M" }
        #expect(gguf?.format == .gguf)
        #expect(gguf?.quantization == "Q4_K_M")
        #expect(found.allSatisfy { !$0.name.lowercased().hasPrefix("mmproj") })
    }

    @Test func shouldReadOMLXAPIKeyFromSettingsJSON() throws {
        let tmpHome = FileManager.default.temporaryDirectory.appending(path: "maia-home-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpHome) }
        let omlxDir = tmpHome.appending(path: ".omlx", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: omlxDir, withIntermediateDirectories: true)
        let settings = #"{"server":{"port":8000},"auth":{"api_key":"secret-local-key","skip_api_key_verification":false}}"#
        try Data(settings.utf8).write(to: omlxDir.appending(path: "settings.json"))

        let info = LocalEngineScanner.readOMLXAuthInfo(homeDirectory: tmpHome)
        #expect(info?.apiKey == "secret-local-key")
        #expect(info?.requiresAuth == true)
        #expect(info?.configuredPort == 8000)

        let headers = LocalEngineScanner.authHeaders(for: .omlx, homeDirectory: tmpHome)
        #expect(headers["Authorization"] == "Bearer secret-local-key")
        #expect(headers["x-api-key"] == "secret-local-key")
    }

    @Test func shouldBuildNonCollidingEngineStartCommandsAndCLIBridgeEnv() throws {
        let model = LocalModelEntry(
            id: "Qwen4-35B-A3B-oQ4e-mtp",
            name: "Qwen4-35B-A3B-oQ4e-mtp",
            path: "/Users/testuser/AI-Models/mlx/Qwen4-35B-A3B-oQ4e-mtp",
            sizeBytes: 33_000_000_000,
            format: .mlx,
            storageLocation: .internalSSD,
            compatibleEngines: [.omlx, .splash, .sushi]
        )
        let opts = AccelerationOptions(
            dflash2: true,
            draftModelPath: "/Users/testuser/AI-Models/mlx/RadixArk-Qwen4-35B-A3B-Dflash2",
            mtp: true,
            burstEdit: true,
            loopedT2: true,
            loopAdapterPath: "/tmp/loop-adapter",
            contextLength: 131_072,
            anePrefill: true,
            kvQuant: .q4,
            exclusiveGPUSlot: true
        )

        let splashCmd = try LocalEngineController.buildStartCommand(
            for: .descriptor(for: .splash),
            binaryPath: "/opt/homebrew/bin/splash",
            model: model,
            options: opts,
            hostPID: 4242
        )
        #expect(splashCmd.port == 8001)
        #expect(splashCmd.arguments.contains("--port"))
        #expect(splashCmd.arguments.contains("8001"))
        #expect(splashCmd.arguments.contains("--draft-model"))
        #expect(splashCmd.arguments.contains("--loop-adapter"))

        let sushiCmd = try LocalEngineController.buildStartCommand(
            for: .descriptor(for: .sushi),
            binaryPath: "/opt/homebrew/bin/sushi",
            model: model,
            options: opts,
            hostPID: 4242
        )
        #expect(sushiCmd.port == 12345)
        #expect(sushiCmd.arguments.contains("--mtp"))
        #expect(sushiCmd.arguments.contains("--loop"))
        #expect(sushiCmd.arguments.contains("--drafter"))
        #expect(sushiCmd.arguments.contains("--parent-pid"))
        #expect(sushiCmd.arguments.contains("4242"))

        let qwgCmd = try LocalEngineController.buildStartCommand(
            for: .descriptor(for: .qwegn),
            binaryPath: "/Users/testuser/.local/bin/qwg",
            model: model,
            options: opts,
            hostPID: 4242
        )
        #expect(qwgCmd.port == 8083)
        #expect(qwgCmd.arguments.contains("--kv-mode"))
        #expect(qwgCmd.arguments.contains("q4"))
        #expect(qwgCmd.arguments.contains("--mtp-backend"))
        #expect(qwgCmd.arguments.contains("dflash2"))
        #expect(qwgCmd.arguments.contains("--parent-pid"))

        let status = EngineStatus(
            descriptor: .descriptor(for: .omlx),
            isInstalled: true,
            installedVersion: "0.8.6rc1",
            state: .running,
            activePort: 8000
        )
        let cliCfg = LocalEngineController.buildExternalCLIConfiguration(
            .claude,
            workspace: URL(fileURLWithPath: "/tmp/my-repo"),
            engine: status,
            modelID: "Qwen4-35B-A3B-oQ4e-mtp",
            apiKey: "omlx-test-key"
        )
        #expect(cliCfg.environment["ANTHROPIC_BASE_URL"] == "http://127.0.0.1:8000")
        #expect(cliCfg.environment["ANTHROPIC_AUTH_TOKEN"] == "omlx-test-key")
        #expect(cliCfg.environment["ANTHROPIC_MODEL"] == "Qwen4-35B-A3B-oQ4e-mtp")
        #expect(cliCfg.environment["OPENAI_BASE_URL"] == "http://127.0.0.1:8000/v1")
        #expect(cliCfg.shellCommand.contains("cd /tmp/my-repo"))
    }

    @Test func shouldSampleRealMacMemoryTelemetryViaDarwinAndMetal() {
        let snap = MacMemoryTelemetry.sample()
        #expect(snap.totalMemoryBytes > 0)
        #expect(snap.cpuCoreCount > 0)
        #expect(!snap.chipName.isEmpty)
        #expect(snap.utilizationFraction >= 0.0 && snap.utilizationFraction <= 1.0)
        #expect(snap.compactBadgeText.contains("GB"))
        #expect(snap.detailedSummary.contains("UMA"))
    }

    @Test func shouldClassifyAllAppleSiliconEnginesAsLocalInModelCatalog() {
        let m1 = ModelCatalog.Model(id: "omlx/Qwen4-35B-A3B-oQ4e-mtp", name: "Qwen4", provider: "omlx")
        let m2 = ModelCatalog.Model(id: "sushi/Qwen4-STQ", name: "Qwen4 STQ", provider: "sushi")
        let m3 = ModelCatalog.Model(id: "dankattn/qwen4-35b", name: "Qwen4 Metal4", provider: "dankattn")
        let m4 = ModelCatalog.Model(id: "mlx-serve/DeepSeek-V4.1-Flash-1214-MLX-256GB", name: "DeepSeek V4.1 Flash", provider: "mlx-serve")
        #expect(m1.isLocal && m1.providerDisplayName == "oMLX (Local)")
        #expect(m2.isLocal && m2.providerDisplayName == "Sushi (Local)")
        #expect(m3.isLocal && m3.providerDisplayName == "DankAttn (Local)")
        #expect(m4.isLocal && m4.providerDisplayName == "MLX-Serve (Local)")
    }

    @Test func shouldProvideRepoURLInstallCommandAndBestSpeedPresetsForAll13Engines() {
        for engine in EngineDescriptor.all {
            #expect(engine.repoURL != nil, "Missing repoURL for \(engine.id.rawValue)")
            #expect(engine.installCommand?.isEmpty == false, "Missing installCommand for \(engine.id.rawValue)")
        }

        let qwenModel = LocalModelEntry(
            id: "Qwen4-35B-A3B-oQ4e-mtp",
            name: "Qwen4-35B-A3B-oQ4e-mtp",
            path: "/Users/testuser/AI-Models/mlx/Qwen4-35B-A3B-oQ4e-mtp",
            sizeBytes: 33_000_000_000,
            format: .mlx,
            storageLocation: .internalSSD,
            compatibleEngines: [.omlx, .splash, .sushi]
        )
        let qwenDraft = LocalModelEntry(
            id: "RadixArk-Qwen4-35B-A3B-Dflash2",
            name: "RadixArk-Qwen4-35B-A3B-Dflash2",
            path: "/Users/testuser/AI-Models/mlx/RadixArk-Qwen4-35B-A3B-Dflash2",
            sizeBytes: 754_000_000,
            format: .mlx,
            storageLocation: .externalM2HDD,
            compatibleEngines: [.omlx, .splash],
            isDraftModel: true
        )
        let inklingModel = LocalModelEntry(
            id: "Inkling-2-Mini-BF16-mtp",
            name: "Inkling-2-Mini-BF16-mtp",
            path: "/Users/testuser/AI-Models/mlx/Inkling-2-Mini-BF16-mtp",
            sizeBytes: 19_000_000_000,
            format: .mlx,
            storageLocation: .internalSSD,
            compatibleEngines: [.splash, .sushi, .omlx]
        )

        // oMLX with matching draft: DFlash2 enabled, MTP disabled (mutually exclusive in oMLX), Burst Edit enabled
        let omlxWithDraft = EngineDescriptor.descriptor(for: .omlx).bestSpeedOptions(for: qwenModel, availableModels: [qwenModel, qwenDraft])
        #expect(omlxWithDraft.dflash2 == true)
        #expect(omlxWithDraft.mtp == false)
        #expect(omlxWithDraft.draftModelPath == qwenDraft.path)
        #expect(omlxWithDraft.burstEdit == true)

        // oMLX without draft: MTP enabled
        let omlxNoDraft = EngineDescriptor.descriptor(for: .omlx).bestSpeedOptions(for: qwenModel)
        #expect(omlxNoDraft.dflash2 == false)
        #expect(omlxNoDraft.mtp == true)

        // Splash with Inkling looped model enables Looped T=2 + ANE prefill
        let splashLooped = EngineDescriptor.descriptor(for: .splash).bestSpeedOptions(for: inklingModel)
        #expect(splashLooped.loopedT2 == true)
        #expect(splashLooped.anePrefill == true)

        // Rapid-MLX selects TurboQuant KV
        let rapidOpts = EngineDescriptor.descriptor(for: .rapidMlx).bestSpeedOptions(for: qwenModel)
        #expect(rapidOpts.kvQuant == .turboQuant)

        // Qwegn selects Q4 KV
        let qwgOpts = EngineDescriptor.descriptor(for: .qwegn).bestSpeedOptions(for: qwenModel)
        #expect(qwgOpts.kvQuant == .q4)

        // MLX-Serve prefers DeepSeek-V4.1 models with DSpark + FP16 (kv-quant off) & non-colliding port 11234
        let dsModel = LocalModelEntry(
            id: "DeepSeek-V4.1-Flash-1214-MLX-256GB",
            name: "DeepSeek-V4.1-Flash-1214-MLX-256GB",
            path: "/Users/testuser/AI-Models/mlx/DeepSeek-V4.1-Flash-1214-MLX-256GB",
            sizeBytes: 419_000_000_000,
            format: .mlx,
            storageLocation: .internalSSD,
            compatibleEngines: LocalEngineScanner.compatibleEngines(for: .mlx, name: "DeepSeek-V4.1-Flash-1214-MLX-256GB"),
            contextLength: 1_048_576
        )
        #expect(dsModel.preferredEngineID == .mlxServe)
        let mlxServeOpts = EngineDescriptor.descriptor(for: .mlxServe).bestSpeedOptions(for: dsModel)
        #expect(mlxServeOpts.mtp == true)
        #expect(mlxServeOpts.kvQuant == .fp16)
        let mlxServeDSCmd = try? LocalEngineController.buildStartCommand(
            for: .descriptor(for: .mlxServe),
            binaryPath: "/opt/homebrew/bin/mlx-serve",
            model: dsModel,
            options: mlxServeOpts
        )
        #expect(mlxServeDSCmd?.port == 11234)
        #expect(mlxServeDSCmd?.arguments.contains("--dspark") == true)
        #expect(mlxServeDSCmd?.arguments.contains("--kv-quant") == true)
        #expect(mlxServeDSCmd?.arguments.contains("off") == true)
        #expect(mlxServeDSCmd?.arguments.contains("--ctx-size") == true)
        #expect(mlxServeDSCmd?.arguments.contains("262144") == true)
        #expect(mlxServeDSCmd?.arguments.contains("--prefill-chunk") == true)
        let mlxServeDirCmd = try? LocalEngineController.buildStartCommand(
            for: .descriptor(for: .mlxServe),
            binaryPath: "/opt/homebrew/bin/mlx-serve",
            model: nil
        )
        #expect(mlxServeDirCmd?.arguments.contains("--model-dir") == true)
    }

    @Test func shouldStreamRunInstallCommandOutput() async {
        let controller = LocalEngineController()
        let custom = EngineDescriptor(
            id: .splash,
            displayName: "Splash",
            tagline: "test",
            binaryCandidates: [],
            defaultPort: 8000,
            managedPort: 8001,
            apiDialect: .openAI,
            healthPath: "/health",
            modelsPath: "/v1/models",
            capabilities: [],
            updateSource: .manual(websiteURL: URL(string: "https://example.com")!),
            updateCommand: "echo update-ok",
            websiteURL: URL(string: "https://example.com")!,
            repoURL: URL(string: "https://github.com/incoai/splash")!,
            installCommand: "echo INSTALL_OK_MARKER"
        )
        var lines: [String] = []
        for await line in await controller.runInstall(for: custom) {
            lines.append(line)
        }
        #expect(lines.contains("INSTALL_OK_MARKER"))
        #expect(lines.last?.contains("exit 0") == true)
    }

    @Test func shouldEmitVerifiedFlagsForAll5FixedEnginesAndOMLXSettingsAndClaudeEnv() throws {
        let mtpModel = LocalModelEntry(
            id: "org/Qwen4-35B-A3B-oQ4e-mtp",
            name: "Qwen4-35B-A3B-oQ4e-mtp",
            path: "/Users/testuser/AI-Models/mlx/Qwen4-35B-A3B-oQ4e-mtp",
            sizeBytes: 33_000_000_000,
            format: .mlx,
            storageLocation: .internalSSD,
            compatibleEngines: [.omlx, .splash, .sushi, .qwegn]
        )
        let plainModel = LocalModelEntry(
            id: "Llama-3.3-70B-Instruct",
            name: "Llama-3.3-70B-Instruct",
            path: "/Users/testuser/AI-Models/mlx/Llama-3.3-70B-Instruct",
            sizeBytes: 40_000_000_000,
            format: .mlx,
            storageLocation: .internalSSD,
            compatibleEngines: [.sushi, .splash]
        )
        let mlxDraft = LocalModelEntry(
            id: "RadixArk-Qwen4-35B-A3B-Dflash2",
            name: "RadixArk-Qwen4-35B-A3B-Dflash2",
            path: "/Users/testuser/AI-Models/mlx/RadixArk-Qwen4-35B-A3B-Dflash2",
            sizeBytes: 754_000_000,
            format: .mlx,
            storageLocation: .externalM2HDD,
            compatibleEngines: [.omlx, .splash, .sushi, .rapidMlx, .tensorfold, .qwegn, .lmstudio],
            isDraftModel: true
        )

        // P1-1: Splash includes --model and --model-dir and --max-context
        let splashCmd = try LocalEngineController.buildStartCommand(
            for: .descriptor(for: .splash),
            binaryPath: "/opt/homebrew/bin/splash",
            model: mtpModel,
            options: AccelerationOptions(contextLength: 65_536)
        )
        #expect(splashCmd.arguments.contains("--model"))
        #expect(splashCmd.arguments.contains(mtpModel.path))
        #expect(splashCmd.arguments.contains("--model-dir"))
        #expect(splashCmd.arguments.contains("--max-context"))
        #expect(splashCmd.arguments.contains("65536"))

        // P1-1: Strata uses --model-path for local filesystem paths
        let strataCmd = try LocalEngineController.buildStartCommand(
            for: .descriptor(for: .strata),
            binaryPath: "/Users/testuser/.local/bin/strata",
            model: mtpModel,
            options: AccelerationOptions(dflash2: true, mtp: false)
        )
        #expect(strataCmd.arguments.contains("--model-path"))
        #expect(!strataCmd.arguments.contains("--model"))
        #expect(strataCmd.arguments.contains("--drafting"))
        #expect(strataCmd.arguments.contains("dflash2"))

        // P1-1: Magnitude takes NO --port flag
        let magCmd = try LocalEngineController.buildStartCommand(
            for: .descriptor(for: .magnitude),
            binaryPath: "/Users/testuser/.local/bin/magnitude",
            model: nil
        )
        #expect(magCmd.arguments == ["serve"])

        // P1-1: Qwegn uses f16 (not fp16)
        let qwgCmd = try LocalEngineController.buildStartCommand(
            for: .descriptor(for: .qwegn),
            binaryPath: "/Users/testuser/.local/bin/qwg",
            model: mtpModel,
            options: AccelerationOptions(kvQuant: .fp16)
        )
        #expect(qwgCmd.arguments.contains("f16"))
        #expect(!qwgCmd.arguments.contains("fp16"))

        // P1-1: Sushi omits --mtp for non-MTP models
        let sushiPlainCmd = try LocalEngineController.buildStartCommand(
            for: .descriptor(for: .sushi),
            binaryPath: "/opt/homebrew/bin/sushi",
            model: plainModel,
            options: AccelerationOptions(mtp: true)
        )
        #expect(!sushiPlainCmd.arguments.contains("--mtp"))

        // P1-2: rapid-mlx uses Homebrew Core, magnitude uses `update check` / `update install`
        #expect(EngineDescriptor.descriptor(for: .rapidMlx).installCommand == "brew install rapid-mlx")
        #expect(EngineDescriptor.descriptor(for: .magnitude).updateCommand == "magnitude update install")

        // P1-3: oMLX path segment encodes `/` as `%2F` and maps settings cleanly
        #expect(LocalEngineController.encodePathSegment("org/Qwen4-35B") == "org%2FQwen4-35B")
        let omlxPayload = LocalEngineController.buildOMLXSettingsPayload(options: AccelerationOptions(
            dflash2: true,
            draftModelPath: mlxDraft.path,
            mtp: true,
            contextLength: 131_072,
            anePrefill: true,
            kvQuant: .q4
        ))
        #expect(omlxPayload["dflash_enabled"] as? Bool == true)
        #expect(omlxPayload["dflash_draft_model"] as? String == mlxDraft.path)
        #expect(omlxPayload["mtp_enabled"] as? Bool == false)
        #expect(omlxPayload["turboquant_kv_enabled"] as? Bool == true)
        #expect(omlxPayload["turboquant_kv_bits"] as? Int == 4)

        // P1-5: Chat-capable filter excludes embedding & audio models
        #expect(!LocalModelEntry.isChatCapableModelID("text-embedding-nomic-embed-text-v1.5"))
        #expect(!LocalModelEntry.isChatCapableModelID("faster-whisper-medium.en"))
        #expect(LocalModelEntry.isChatCapableModelID("Qwen4-35B-A3B-oQ4e-mtp"))

        // P1-6: MLX draft pack is NOT paired with non-MLX DankAttn or llama.cpp
        let dankOpts = EngineDescriptor.descriptor(for: .dankattn).bestSpeedOptions(for: mtpModel, availableModels: [mtpModel, mlxDraft])
        #expect(dankOpts.draftModelPath == nil)
        #expect(dankOpts.dflash2 == false)

        // P1-7: Codex binary search includes ~/.local/node/bin & Claude env sets anti-noise vars
        #expect(ExternalCodingCLI.codex.binaryCandidates.contains("~/.local/node/bin/codex"))
        #expect(ExternalCodingCLI.codex.binaryCandidates.contains("~/.bun/bin/codex"))
        let liveStatus = EngineStatus(descriptor: .descriptor(for: .omlx), isInstalled: true, state: .running, activePort: 8000)
        let claudeCfg = LocalEngineController.buildExternalCLIConfiguration(
            .claude,
            workspace: URL(fileURLWithPath: "/tmp/demo"),
            engine: liveStatus,
            modelID: "Qwen4-35B-A3B-oQ4e-mtp",
            apiKey: "k"
        )
        #expect(claudeCfg.environment["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"] == "1")
        #expect(claudeCfg.environment["CLAUDE_CODE_MAX_CONTEXT_TOKENS"] == "131072")
        #expect(claudeCfg.environment["ANTHROPIC_MODEL"] == "Qwen4-35B-A3B-oQ4e-mtp")
        #expect(claudeCfg.environment["ANTHROPIC_DEFAULT_SONNET_MODEL"] == "Qwen4-35B-A3B-oQ4e-mtp")
        #expect(claudeCfg.environment["ANTHROPIC_DEFAULT_HAIKU_MODEL"] == "Qwen4-35B-A3B-oQ4e-mtp")
        #expect(claudeCfg.environment["ANTHROPIC_DEFAULT_OPUS_MODEL"] == "Qwen4-35B-A3B-oQ4e-mtp")
        #expect(claudeCfg.environment["ANTHROPIC_API_KEY"] == nil)
        #expect(!claudeCfg.shellCommand.contains("--model"))

        // preferredChatModelID strictly prefers loaded chat-capable over available, skipping embed/audio/draft
        let mixedEngine = EngineStatus(
            descriptor: .descriptor(for: .omlx),
            isInstalled: true,
            state: .running,
            activePort: 8000,
            loadedModelIDs: ["text-embedding-nomic-embed-text-v1.5", "RadixArk-Qwen4-Dflash2", "Qwen4-35B-Loaded"],
            availableModelIDs: ["Qwen4-35B-Unloaded"]
        )
        #expect(LocalEngineController.preferredChatModelID(for: mixedEngine) == "Qwen4-35B-Loaded")

        let unloadedOnlyEngine = EngineStatus(
            descriptor: .descriptor(for: .omlx),
            isInstalled: true,
            state: .running,
            activePort: 8000,
            loadedModelIDs: ["faster-whisper-medium.en"],
            availableModelIDs: ["bge-reranker-large", "Inkling-2-Mini-BF16-mtp"]
        )
        #expect(LocalEngineController.preferredChatModelID(for: unloadedOnlyEngine) == "Inkling-2-Mini-BF16-mtp")

        // P0-5 + paired-openai-compatible runtime fallback + ProviderAccount.isActiveRecord / isDisconnected
        let pairedProfiles = [
            "omlx", "mlx-serve", "ollama", "mlx-lm", "unsloth-studio", "splash", "strata",
            "dankattn", "sushi", "tensorfold", "qwegn", "rapid-mlx", "magnitude",
            "llama-cpp", "custom-openai",
        ]
        for profile in pairedProfiles {
            let json = Data(#"{"id":"\#(profile)","name":"\#(profile)","description":"","modes":["local_runtime"],"available":true}"#.utf8)
            let def = try JSONDecoder().decode(ProviderDefinition.self, from: json)
            #expect(def.runtimeModelId == "paired-local-runtime/\(profile)/status")
        }

        let futurePairedJSON = Data(#"{"id":"future-mlx","name":"Future MLX","description":"","modes":["local_runtime"],"available":true,"runtime":"paired-openai-compatible","profile":"future-mlx"}"#.utf8)
        let futurePaired = try JSONDecoder().decode(ProviderDefinition.self, from: futurePairedJSON)
        #expect(futurePaired.runtimeModelId == "paired-local-runtime/future-mlx/status")

        let connectedAcct = try JSONDecoder().decode(
            ProviderAccount.self,
            from: Data(#"{"id":"a1","provider":"claude","connectionType":"local_runtime","status":"connected"}"#.utf8)
        )
        let disconnectedAcct = try JSONDecoder().decode(
            ProviderAccount.self,
            from: Data(#"{"id":"a2","provider":"claude","connectionType":"local_runtime","status":"disconnected"}"#.utf8)
        )
        let revokedAcct = try JSONDecoder().decode(
            ProviderAccount.self,
            from: Data(#"{"id":"a3","provider":"codex","connectionType":"oauth","status":"revoked"}"#.utf8)
        )
        #expect(connectedAcct.isConnected && !connectedAcct.isDisconnected && connectedAcct.isActiveRecord)
        #expect(!disconnectedAcct.isConnected && disconnectedAcct.isDisconnected && !disconnectedAcct.isActiveRecord)
        #expect(!revokedAcct.isConnected && revokedAcct.isDisconnected && !revokedAcct.isActiveRecord)

        // P1-10: APIClient brackets IPv6 hosts in Origin header
        #expect(APIClient.originHeader(for: URL(string: "http://[::1]:3099")!) == "http://[::1]:3099")
        #expect(APIClient.originHeader(for: URL(string: "https://maiachat.com")!) == "https://maiachat.com")
    }

    @Test func shouldSkipExternalVolumesByDefaultWithoutDereferencingSymlinks() throws {
        let tmp = FileManager.default.temporaryDirectory.appending(path: "maia-tcc-safe-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let aiModels = tmp.appending(path: "AI-Models", directoryHint: .isDirectory)
        let external = tmp.appending(path: "M2HDD", directoryHint: .isDirectory)

        // Internal SSD model
        let internalModel = aiModels.appending(path: "mlx/Qwen4-35B-A3B-oQ4e-mtp", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: internalModel, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: internalModel.appending(path: "config.json"))
        try Data(repeating: 0, count: 4096).write(to: internalModel.appending(path: "model.safetensors"))

        // Dangling symlink pointing to an unmounted /Volumes/... path (proves pure readlink with zero dereference!)
        let volumesSymlink = aiModels.appending(path: "mlx/RadixArk-Qwen4-35B-A3B-Dflash2")
        try FileManager.default.createSymbolicLink(
            atPath: volumesSymlink.path,
            withDestinationPath: "/Volumes/UnmountedTCCVolume/LLM Models/Splash/RadixArk-Qwen4-35B-A3B-Dflash2"
        )

        // Non-symlinked model residing only on external drive
        let extOnlyModel = external.appending(path: "DankAttn/qwen4-35b", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: extOnlyModel, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: extOnlyModel.appending(path: "pack.json"))

        // Default call (`includeExternalVolumes: false`) must skip external drive and NEVER dereference `/Volumes/` symlink
        let defaultScan = LocalEngineScanner.discoverDiskModels(
            aiModelsDirectory: aiModels,
            externalModelsDirectory: external
        )
        let qwen = defaultScan.first { $0.name == "Qwen4-35B-A3B-oQ4e-mtp" }
        #expect(qwen?.storageLocation == .internalSSD)
        #expect((qwen?.sizeBytes ?? 0) >= 4096)

        let deferredExternal = defaultScan.first { $0.name == "RadixArk-Qwen4-35B-A3B-Dflash2" }
        #expect(deferredExternal?.storageLocation == .externalM2HDD)
        #expect(deferredExternal?.sizeBytes == 0)
        #expect(deferredExternal?.isDraftModel == true)

        // External-only DankAttn model must NOT be scanned until includeExternalVolumes == true
        #expect(!defaultScan.contains { $0.name == "qwen4-35b" })

        // Explicit external scan includes DankAttn model cleanly
        let fullScan = LocalEngineScanner.discoverDiskModels(
            aiModelsDirectory: aiModels,
            externalModelsDirectory: external,
            includeExternalVolumes: true
        )
        #expect(fullScan.contains { $0.name == "qwen4-35b" && $0.storageLocation == .externalM2HDD })
    }

    @Test func shouldDetectConfigJSONContextLengthAndDefaultToMaxAvailableContext() throws {
        let tmpRoot = FileManager.default.temporaryDirectory.appending(path: "maia-ctx-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpRoot) }
        let aiModels = tmpRoot.appending(path: "AI-Models", directoryHint: .isDirectory)
        let external = tmpRoot.appending(path: "External", directoryHint: .isDirectory)

        // 1. Qwen4-35B-A3B with top-level max_position_embeddings = 1_048_576 (1M)
        let qwenDir = aiModels.appending(path: "mlx/Qwen4-35B-A3B-oQ6e-mtp", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: qwenDir, withIntermediateDirectories: true)
        try Data(#"{"model_type":"qwen3_5_moe","max_position_embeddings":1048576}"#.utf8)
            .write(to: qwenDir.appending(path: "config.json"))

        // 2. Multimodal model with nested text_config.max_position_embeddings = 262_144
        let vlmDir = aiModels.appending(path: "mlx/Qwen4-VL-35B", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: vlmDir, withIntermediateDirectories: true)
        try Data(#"{"model_type":"qwen_vl","text_config":{"max_position_embeddings":262144}}"#.utf8)
            .write(to: vlmDir.appending(path: "config.json"))

        // 3. Model using max_seq_len = 131_072
        let seqDir = aiModels.appending(path: "mlx/Custom-Seq-128K", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: seqDir, withIntermediateDirectories: true)
        try Data(#"{"max_seq_len":131072}"#.utf8)
            .write(to: seqDir.appending(path: "config.json"))

        let scanned = LocalEngineScanner.discoverDiskModels(
            aiModelsDirectory: aiModels,
            externalModelsDirectory: external
        )
        let qwen = try #require(scanned.first { $0.name == "Qwen4-35B-A3B-oQ6e-mtp" })
        let vlm = try #require(scanned.first { $0.name == "Qwen4-VL-35B" })
        let seq = try #require(scanned.first { $0.name == "Custom-Seq-128K" })

        #expect(qwen.contextLength == 1_048_576)
        #expect(vlm.contextLength == 262_144)
        #expect(seq.contextLength == 131_072)
        #expect(LocalModelEntry.formatContextLength(1_048_576) == "1M")
        #expect(LocalModelEntry.formatContextLength(262_144) == "256K")

        // All default presets & engine bestSpeedOptions default to 0 (Max available)
        #expect(AccelerationOptions().contextLength == 0)
        #expect(AccelerationOptions.balanced.contextLength == 0)
        #expect(AccelerationOptions.maxSpeed.contextLength == 0)
        #expect(AccelerationOptions.maxContext.contextLength == 0)
        #expect(AccelerationOptions.loopedReasoning.contextLength == 0)
        for desc in EngineDescriptor.all {
            #expect(desc.bestSpeedOptions(for: qwen, availableModels: scanned).contextLength == 0)
        }

        // Max available resolution: model's config.json max when known, 262_144 fallback when unknown, or explicit override
        let unknownModel = LocalModelEntry(
            id: "unknown-gguf",
            name: "unknown.gguf",
            path: "/tmp/unknown.gguf",
            sizeBytes: 1024,
            format: .gguf,
            storageLocation: .internalSSD,
            compatibleEngines: [.llamaCpp, .splash],
            contextLength: nil
        )
        let autoOpts = AccelerationOptions.balanced
        #expect(autoOpts.resolvedContextLength(for: qwen, engine: .omlx) == 1_048_576)
        #expect(autoOpts.resolvedContextLength(for: unknownModel, engine: .llamaCpp) == 262_144)
        #expect(AccelerationOptions(contextLength: 65_536).resolvedContextLength(for: qwen, engine: .omlx) == 65_536)

        // Controller CLI/API wiring: passes discovered 1M when known, omits flag when 0 & unknown
        let splashKnown = try LocalEngineController.buildStartCommand(
            for: .descriptor(for: .splash),
            binaryPath: "/opt/homebrew/bin/splash",
            model: qwen,
            options: autoOpts
        )
        #expect(splashKnown.arguments.contains("--max-context"))
        #expect(splashKnown.arguments.contains("1048576"))

        let splashUnknown = try LocalEngineController.buildStartCommand(
            for: .descriptor(for: .splash),
            binaryPath: "/opt/homebrew/bin/splash",
            model: unknownModel,
            options: autoOpts
        )
        #expect(!splashUnknown.arguments.contains("--max-context"))

        let llamaUnknown = try LocalEngineController.buildStartCommand(
            for: .descriptor(for: .llamaCpp),
            binaryPath: "/opt/homebrew/bin/llama-server",
            model: unknownModel,
            options: autoOpts
        )
        #expect(!llamaUnknown.arguments.contains("-c"))

        let omlxKnown = LocalEngineController.buildOMLXSettingsPayload(options: autoOpts, model: qwen)
        #expect(omlxKnown["max_context_window"] as? Int == 1_048_576)

        let omlxUnknown = LocalEngineController.buildOMLXSettingsPayload(options: autoOpts, model: unknownModel)
        #expect(omlxUnknown["max_context_window"] == nil)
    }

    @Test func shouldCollapseSplitGGUFShardsAndPassJinjaAndMMProjToLlamaServer() throws {
        let tmp = FileManager.default.temporaryDirectory.appending(path: "maia-split-gguf-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let aiModels = tmp.appending(path: "AI-Models", directoryHint: .isDirectory)
        let hyDir = aiModels.appending(path: "gguf/Xylolabs/Hy4.1-flash-GGUF", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: hyDir, withIntermediateDirectories: true)

        let iq2Part1 = hyDir.appending(path: "Hy4.1-flash-IQ2_M-00001-of-00002.gguf")
        let iq2Part2 = hyDir.appending(path: "Hy4.1-flash-IQ2_M-00002-of-00002.gguf")
        let mmproj = hyDir.appending(path: "mmproj-Hy4.1-flash-Q8_0.gguf")
        try Data(repeating: 1, count: 4096).write(to: iq2Part1)
        try Data(repeating: 2, count: 2048).write(to: iq2Part2)
        try Data(repeating: 3, count: 1024).write(to: mmproj)

        let external = tmp.appending(path: "External", directoryHint: .isDirectory)
        let found = LocalEngineScanner.discoverDiskModels(
            aiModelsDirectory: aiModels,
            externalModelsDirectory: external,
            includeExternalVolumes: false
        )
        #expect(found.count == 1)
        let entry = try #require(found.first)
        #expect(entry.name == "Hy4.1-flash-IQ2_M")
        #expect(entry.path.hasSuffix("/Hy4.1-flash-IQ2_M-00001-of-00002.gguf"))
        #expect(entry.sizeBytes == 6144)
        #expect(entry.quantization == "IQ2_M")
        let preferredEngine = entry.preferredEngineID
        #expect(preferredEngine == EngineID.llamaCpp)

        let llamaDesc = EngineDescriptor.descriptor(for: .llamaCpp)
        #expect(llamaDesc.binaryCandidates.first == "~/.local/bin/llama-server")
        let bestOpts = llamaDesc.bestSpeedOptions(for: entry)
        #expect(bestOpts.contextLength == 65_536)
        let bestKV = bestOpts.kvQuant
        #expect(bestKV == KVQuantization.auto)

        let cmd = try LocalEngineController.buildStartCommand(
            for: llamaDesc,
            binaryPath: "/Users/testuser/.local/bin/llama-server",
            model: entry,
            options: bestOpts
        )
        let hasJinja = cmd.arguments.contains("--jinja")
        let hasAlias = cmd.arguments.contains("--alias")
        let hasModelAlias = cmd.arguments.contains("Hy4.1-flash-IQ2_M")
        let hasMMProjFlag = cmd.arguments.contains("--mmproj")
        let hasMMProjPath = cmd.arguments.contains(where: { $0.hasSuffix("/mmproj-Hy4.1-flash-Q8_0.gguf") })
        let hasCtxFlag = cmd.arguments.contains("-c")
        let hasCtx64k = cmd.arguments.contains("65536")
        let hasFlashAttn = cmd.arguments.contains("-fa")
        let hasSingleSlot = cmd.arguments.contains("-np")
        let hasBatch2048 = cmd.arguments.contains("-ub") && cmd.arguments.contains("2048")
        #expect(hasJinja)
        #expect(hasAlias)
        #expect(hasModelAlias)
        #expect(hasMMProjFlag)
        #expect(hasMMProjPath)
        #expect(hasCtxFlag)
        #expect(hasCtx64k)
        #expect(hasFlashAttn)
        #expect(hasSingleSlot)
        #expect(hasBatch2048)
    }

    @Test func shouldSkipCompanionPLEEngramShardsAndPassPLEFlagToLlamaServer() throws {
        // Verify strict token matching so ordinary words like "Simple" or "Example" never false-positive.
        #expect(LocalEngineScanner.isPLEOrEngramShard(filename: "Hy4.1-flash-Engram-BF16.gguf"))
        #expect(LocalEngineScanner.isPLEOrEngramShard(filename: "DeepSeek-V4.1-Flash-Engram-IQ4_NL.gguf"))
        #expect(LocalEngineScanner.isPLEOrEngramShard(filename: "Qwen4-35B-A3B-PLE-Q8_0.gguf"))
        #expect(!LocalEngineScanner.isPLEOrEngramShard(filename: "Hy4.1-flash-GSQ-RCO-Q3_K_S.gguf"))
        #expect(!LocalEngineScanner.isPLEOrEngramShard(filename: "Simple-Example-Q4_K_M.gguf"))

        let tmp = FileManager.default.temporaryDirectory.appending(path: "maia-ple-gguf-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let aiModels = tmp.appending(path: "AI-Models", directoryHint: .isDirectory)
        let hyDir = aiModels.appending(path: "gguf/ISTA-DASLab/Hy4.1-flash-GSQ-RCO-GGUF", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: hyDir, withIntermediateDirectories: true)

        let mainGGUF = hyDir.appending(path: "Hy4.1-flash-GSQ-RCO-Q3_K_S.gguf")
        let engramBF16 = hyDir.appending(path: "Hy4.1-flash-Engram-BF16.gguf")
        let engramIQ4 = hyDir.appending(path: "Hy4.1-flash-Engram-IQ4_NL.gguf")
        let mmprojBF16 = hyDir.appending(path: "mmproj-Hy4.1-flash-BF16.gguf")
        let dflyDraft = hyDir.appending(path: "dfly-Hy4.1-flash-Q8_0.gguf")
        try Data(repeating: 1, count: 4096).write(to: mainGGUF)
        try Data(repeating: 2, count: 8192).write(to: engramBF16)
        try Data(repeating: 3, count: 2048).write(to: engramIQ4)
        try Data(repeating: 4, count: 1024).write(to: mmprojBF16)
        try Data(repeating: 5, count: 512).write(to: dflyDraft)

        // Also place an unrelated model directly under gguf/ alongside an Engram file to confirm no cross-family bleed.
        let flatGGUFDir = aiModels.appending(path: "gguf", directoryHint: .isDirectory)
        let unrelatedModel = flatGGUFDir.appending(path: "Muse-Glimmer-1.5-30B-Q4_K_M.gguf")
        let flatEngram = flatGGUFDir.appending(path: "Hy4.1-flash-Engram-BF16.gguf")
        try Data(repeating: 6, count: 2048).write(to: unrelatedModel)
        try Data(repeating: 7, count: 4096).write(to: flatEngram)

        let external = tmp.appending(path: "External", directoryHint: .isDirectory)
        let found = LocalEngineScanner.discoverDiskModels(
            aiModelsDirectory: aiModels,
            externalModelsDirectory: external,
            includeExternalVolumes: false
        )

        // Engram and mmproj files must never appear as standalone models.
        #expect(!found.contains(where: { $0.name.lowercased().contains("engram") }))
        #expect(!found.contains(where: { $0.name.lowercased().contains("mmproj") }))

        let draft = try #require(found.first(where: { $0.name == "dfly-Hy4.1-flash-Q8_0" }))
        #expect(draft.isDraftModel)
        #expect(!draft.isChatCapable)

        let hyModel = try #require(found.first(where: { $0.name == "Hy4.1-flash-GSQ-RCO-Q3_K_S" }))
        #expect(hyModel.isChatCapable)
        #expect(hyModel.sizeBytes == 4096) // active GPU weights only; SSD-mmap'd Engram excluded from UMA weight size
        #expect(hyModel.quantization == "Q3_K_S")
        #expect(hyModel.preferredEngineID == .llamaCpp)

        let llamaDesc = EngineDescriptor.descriptor(for: .llamaCpp)
        let bestOpts = llamaDesc.bestSpeedOptions(for: hyModel)
        let cmd = try LocalEngineController.buildStartCommand(
            for: llamaDesc,
            binaryPath: "/Users/testuser/.local/bin/llama-server",
            model: hyModel,
            options: bestOpts
        )
        let pleIndex = try #require(cmd.arguments.firstIndex(of: "--ple"))
        #expect(cmd.arguments[pleIndex + 1].hasSuffix("/Hy4.1-flash-Engram-BF16.gguf")) // prefers BF16 over IQ4_NL
        #expect(cmd.arguments.contains("--mmproj"))
        #expect(cmd.arguments.contains(where: { $0.hasSuffix("/mmproj-Hy4.1-flash-BF16.gguf") }))

        // Explicit external SSD override must take precedence over the sibling shard.
        var customOpts = bestOpts
        customOpts.pleShardPath = "/Volumes/M2 HDD/LLM Models/Hy4.1-flash-Engram-BF16.gguf"
        let overrideCmd = try LocalEngineController.buildStartCommand(
            for: llamaDesc,
            binaryPath: "/Users/testuser/.local/bin/llama-server",
            model: hyModel,
            options: customOpts
        )
        let overridePleIndex = try #require(overrideCmd.arguments.firstIndex(of: "--ple"))
        #expect(overrideCmd.arguments[overridePleIndex + 1] == "/Volumes/M2 HDD/LLM Models/Hy4.1-flash-Engram-BF16.gguf")

        // Unrelated model in flat gguf/ root must NOT inherit Hy4.1's Engram shard.
        let museModel = try #require(found.first(where: { $0.name == "Muse-Glimmer-1.5-30B-Q4_K_M" }))
        let museCmd = try LocalEngineController.buildStartCommand(
            for: llamaDesc,
            binaryPath: "/Users/testuser/.local/bin/llama-server",
            model: museModel,
            options: llamaDesc.bestSpeedOptions(for: museModel)
        )
        #expect(!museCmd.arguments.contains("--ple"))
        #expect(!museCmd.arguments.contains("-ot"))

        // PLE launch command pins the 51B n-gram table to CPU mmap so Metal GPU memory stays free.
        let otIndex = try #require(cmd.arguments.firstIndex(of: "-ot"))
        #expect(cmd.arguments[otIndex + 1] == "per_layer_token_embd.weight=CPU")
    }

    @Test func agnesPLEModelLaunchAndReasoningEffortNormalizationAndLoadedOnlyRouting() throws {
        // 1. Agnes 3.1 Pro split-shard + PLE-Q8_0 + mmproj-F16 command uses 128K ctx, F16/auto KV, and CPU PLE offload.
        let tmp = FileManager.default.temporaryDirectory.appending(path: "maia-agnes-gguf-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let aiModels = tmp.appending(path: "AI-Models", directoryHint: .isDirectory)
        let agnesDir = aiModels.appending(path: "gguf/NikolaTuring/Agnes-3.1-Pro-MI50-GGUF", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: agnesDir, withIntermediateDirectories: true)

        try Data(repeating: 1, count: 4096).write(to: agnesDir.appending(path: "Agnes-3.1-Pro-MI50-96G-IQ4_XS-00001-of-00002.gguf"))
        try Data(repeating: 2, count: 4096).write(to: agnesDir.appending(path: "Agnes-3.1-Pro-MI50-96G-IQ4_XS-00002-of-00002.gguf"))
        try Data(repeating: 3, count: 8192).write(to: agnesDir.appending(path: "Agnes-3.1-Pro-PLE-Q8_0.gguf"))
        try Data(repeating: 4, count: 1024).write(to: agnesDir.appending(path: "mmproj-Agnes-3.1-Pro-F16.gguf"))

        let found = LocalEngineScanner.discoverDiskModels(
            aiModelsDirectory: aiModels,
            externalModelsDirectory: tmp.appending(path: "External"),
            includeExternalVolumes: false
        )
        #expect(found.count == 1)
        let agnes = try #require(found.first)
        #expect(agnes.name == "Agnes-3.1-Pro-MI50-96G-IQ4_XS")
        #expect(agnes.sizeBytes == 8192)

        let llamaDesc = EngineDescriptor.descriptor(for: .llamaCpp)
        let opts = llamaDesc.bestSpeedOptions(for: agnes)
        #expect(opts.contextLength == 131_072)
        #expect(opts.kvQuant == .auto)

        let cmd = try LocalEngineController.buildStartCommand(
            for: llamaDesc,
            binaryPath: "/Users/testuser/.local/bin/llama-server",
            model: agnes,
            options: opts
        )
        let ctxIdx = try #require(cmd.arguments.firstIndex(of: "-c"))
        #expect(cmd.arguments[ctxIdx + 1] == "131072")
        let pleIdx = try #require(cmd.arguments.firstIndex(of: "--ple"))
        #expect(cmd.arguments[pleIdx + 1].hasSuffix("/Agnes-3.1-Pro-PLE-Q8_0.gguf"))
        let otIdx = try #require(cmd.arguments.firstIndex(of: "-ot"))
        #expect(cmd.arguments[otIdx + 1] == "per_layer_token_embd.weight=CPU")
        #expect(cmd.arguments.contains("--mmproj"))

        // 2. Agnes reasoning_effort normalization prevents HTTP 400 ("high" -> "xhigh") + generic 400 parser.
        #expect(LocalDirectClient.normalizedLocalReasoningEffort(.high, forModelID: "Agnes-3.1-Pro-MI50-IQ4_XS") == "xhigh")
        #expect(LocalDirectClient.normalizedLocalReasoningEffort(.max, forModelID: "Agnes-3.1-Pro-MI50-IQ4_XS") == "xhigh")
        #expect(LocalDirectClient.normalizedLocalReasoningEffort(.medium, forModelID: "Agnes-3.1-Pro-MI50-IQ4_XS") == "medium")
        #expect(LocalDirectClient.normalizedLocalReasoningEffort(.low, forModelID: "Agnes-3.1-Pro-MI50-IQ4_XS") == "low")
        #expect(LocalDirectClient.normalizedLocalReasoningEffort(.high, forModelID: "Qwen4-35B-A3B") == "high")

        let ep = LocalEndpointConfig(
            engineID: .llamaCpp,
            baseURL: URL(string: "http://127.0.0.1:8080/v1")!,
            dialect: .openAI,
            modelID: "Agnes-3.1-Pro-MI50-IQ4_XS",
            thinkingEffort: .high
        )
        let req = try LocalDirectClient.buildURLRequest(
            endpoint: ep,
            messages: [LocalChatMessage(role: .user, content: "hi")]
        )
        let bodyData = try #require(req.httpBody)
        let rawObj = try JSONSerialization.jsonObject(with: bodyData)
        let json = try #require(rawObj as? [String: Any])
        #expect(json["reasoning_effort"] as? String == "xhigh")

        let errMsg = #"{"error":{"code":400,"message":"reasoning_effort \"high\" is not supported by the chat template, supported levels: low, medium, xhigh"}}"#
        #expect(LocalDirectClient.supportedReasoningEffortFallback(fromErrorMessage: errMsg, requested: "high") == "xhigh")
        let errLimited = #"reasoning_effort "high" is not supported by the chat template, supported levels: low, medium"#
        #expect(LocalDirectClient.supportedReasoningEffortFallback(fromErrorMessage: errLimited, requested: "high") == "medium")

        // 3. Background local routing must NEVER pick an unloaded model on an idle daemon like oMLX.
        let idleOMLX = EngineStatus(
            descriptor: .descriptor(for: .omlx),
            isInstalled: true,
            state: .running,
            activePort: 8000,
            loadedModelIDs: [],
            availableModelIDs: ["DeepSeek-V4.1-Flash-1214-oQ2h-177GB-Abliterated-MLX", "Nanbeige4.3-3B-oQ8e"]
        )
        let liveLlama = EngineStatus(
            descriptor: .descriptor(for: .llamaCpp),
            isInstalled: true,
            state: .running,
            activePort: 8080,
            loadedModelIDs: ["Agnes-3.1-Pro-MI50-IQ4_XS"],
            loadedModelMemoryBytes: ["Agnes-3.1-Pro-MI50-IQ4_XS": 138_000_000_000],
            availableModelIDs: ["Agnes-3.1-Pro-MI50-IQ4_XS"]
        )
        #expect(LocalEngineController.loadedChatModelID(for: idleOMLX) == nil)
        #expect(LocalEngineController.loadedChatModelID(for: liveLlama) == "Agnes-3.1-Pro-MI50-IQ4_XS")
        let routes = LocalEngineController.preferredLoadedLocalRoutes(from: [idleOMLX, liveLlama])
        #expect(routes.count == 1)
        #expect(routes.first?.engine.id == .llamaCpp)
        #expect(routes.first?.modelID == "Agnes-3.1-Pro-MI50-IQ4_XS")

        // 4. External single-model process verification matches exact server binaries and rejects unrelated processes.
        #expect(LocalEngineController.processMatchesEngine(comm: "/Users/alexstudio/.local/bin/llama-server", args: "llama-server -m agnes.gguf", engineID: .llamaCpp))
        #expect(!LocalEngineController.processMatchesEngine(comm: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", args: "Google Chrome", engineID: .llamaCpp))
        #expect(!LocalEngineController.processMatchesEngine(comm: "python3", args: "python3 -m http.server 8080", engineID: .llamaCpp))
        #expect(!LocalEngineController.processMatchesEngine(comm: "omlx-server", args: "omlx-server", engineID: .omlx))
    }

    @Test func rawGGUFExcludesOllamaAndCatalogEnginesRejectUninstalledModels() throws {
        // Raw .gguf files must prefer llama.cpp and never claim Ollama or mlx-serve can load them directly.
        let ggufEngines = LocalEngineScanner.compatibleEngines(for: .gguf, name: "Agnes-3.1-Pro-MI50-96G-IQ4_XS")
        #expect(ggufEngines.first == .llamaCpp)
        #expect(!ggufEngines.contains(.ollama))
        #expect(!ggufEngines.contains(.mlxServe))

        // Empty Ollama daemon must reject raw GGUF model IDs upfront instead of sending a doomed HTTP 404 request.
        let emptyOllama = EngineStatus(
            descriptor: .descriptor(for: .ollama),
            isInstalled: true,
            state: .running,
            activePort: 11434,
            loadedModelIDs: [],
            availableModelIDs: []
        )
        #expect(throws: LocalDirectClientError.self) {
            _ = try DesktopInferenceService.localEndpoint(
                engine: emptyOllama,
                id: .ollama,
                modelID: "Agnes-3.1-Pro-MI50-96G-IQ4_XS",
                fallback: "default",
                preferAnthropic: false,
                thinking: .medium
            )
        }

        // Populated Ollama daemon rejects unknown models and accepts installed tags (including `:latest` shorthand).
        let populatedOllama = EngineStatus(
            descriptor: .descriptor(for: .ollama),
            isInstalled: true,
            state: .running,
            activePort: 11434,
            loadedModelIDs: [],
            availableModelIDs: ["llama3.3:latest", "qwen3:32b"]
        )
        #expect(throws: LocalDirectClientError.self) {
            _ = try DesktopInferenceService.localEndpoint(
                engine: populatedOllama,
                id: .ollama,
                modelID: "Agnes-3.1-Pro-MI50-96G-IQ4_XS",
                fallback: "llama3.3:latest",
                preferAnthropic: false,
                thinking: .medium
            )
        }
        let resolvedShorthand = try DesktopInferenceService.localEndpoint(
            engine: populatedOllama,
            id: .ollama,
            modelID: "llama3.3",
            fallback: "llama3.3:latest",
            preferAnthropic: false,
            thinking: .medium
        )
        #expect(resolvedShorthand.modelID == "llama3.3")
    }
}

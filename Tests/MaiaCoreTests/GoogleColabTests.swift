import Foundation
import Testing
@testable import MaiaCore

struct GoogleColabTests {
    // MARK: - Usage & ToS Paid-Balance Enforcement

    @Test func parsesColabUsageStrippingUpdateBannersAndChecksPaidBalance() throws {
        let raw = """
        [colab] A new version of Colab CLI is available: 0.8.1 (current: 0.8.0)
        [colab] Run 'colab update' to update.
        Current balance: 1842.50 compute units
        Usage rate: 10.05/hr
        Active assignments: 1
        """
        let info = try #require(ColabUsageInfo.parse(raw))
        #expect(info.currentBalance == 1842.50)
        #expect(info.usageRatePerHour == 10.05)
        #expect(info.activeAssignments == 1)
        #expect(info.meetsPaidToSRequirement == true)
        #expect(info.estimatedHours(for: .g4) > 180.0)
        #expect(info.estimatedHours(for: .l4) > 900.0)

        let zeroRaw = """
        Current balance: 0.00 compute units
        Usage rate: 0.00/hr
        Active assignments: 0
        """
        let zeroInfo = try #require(ColabUsageInfo.parse(zeroRaw))
        #expect(zeroInfo.meetsPaidToSRequirement == false)
        #expect(zeroInfo.estimatedHours(for: .g4) == 0.0)
    }

    @Test func parsesColabVersionAndUpdateBanner() {
        let raw = """
        Version: 0.8.0

        [colab] A new version of Colab CLI is available: 0.8.1 (current: 0.8.0)
        """
        let parsed = ColabCLIStatus.parseVersion(raw)
        #expect(parsed.current == "0.8.0")
        #expect(parsed.latest == "0.8.1")

        let status = ColabCLIStatus(executablePath: "/usr/local/bin/colab", version: parsed.current, latestVersion: parsed.latest)
        #expect(status.isInstalled == true)
        #expect(status.hasUpdateAvailable == true)
    }

    @Test func parsesColabSessionsTableAndDeduplicates() {
        let raw = """
        [colab] A new version of Colab CLI is available: 0.8.1
        ╭──────────────────┬───────────┬────────╮
        │ Name             │ Hardware  │ Status │
        ├──────────────────┼───────────┼────────┤
        │ maiachat-gpu     │ G4        │ IDLE   │
        │ research_l4      │ L4        │ BUSY   │
        │ maiachat-gpu     │ G4        │ IDLE   │
        ╰──────────────────┴───────────┴────────╯
        """
        let sessions = ColabSessionRecord.parseList(raw)
        #expect(sessions.count == 2)
        #expect(sessions[0].name == "maiachat-gpu")
        #expect(sessions[0].accelerator == "G4")
        #expect(sessions[1].name == "research_l4")
        #expect(sessions[1].accelerator == "L4")
    }

    // MARK: - Accelerator CLI Flags, Fallback & Model Hardware Fit

    @Test func buildsAcceleratorCLIArgumentsAndFallbackOrder() {
        #expect(ColabAccelerator.g4.cliArguments(highMem: true) == ["--gpu", "G4"])
        #expect(ColabAccelerator.t4.cliArguments(highMem: true) == ["--gpu", "T4", "--high-mem"])
        #expect(ColabAccelerator.a100.cliArguments(highMem: true) == ["--gpu", "A100", "--high-mem"])
        #expect(ColabAccelerator.v6e1.cliArguments(highMem: true) == ["--tpu", "V6E1"])
        #expect(ColabAccelerator.cpu.cliArguments(highMem: true) == ["--high-mem"])
        #expect(ColabAccelerator.cpu.cliArguments(highMem: false) == [])

        let fallback = ColabAccelerator.fallbackOrder(startingWith: .g4)
        #expect(fallback == [.g4, .h100, .a100, .l4, .t4])
        #expect(ColabAccelerator.fallbackOrder(startingWith: .l4) == [.l4, .t4])
        #expect(ColabAccelerator.fallbackOrder(startingWith: .cpu) == [.cpu])
    }

    @Test func matchesCuratedModelsToColabGPUVRAM() {
        let recG4 = ColabModelCatalog.recommendedDefault(for: .chat, accelerator: .g4)
        #expect(recG4.fits(.g4))
        #expect(recG4.minimumVRAMGB >= 60)

        let recT4 = ColabModelCatalog.recommendedDefault(for: .chat, accelerator: .t4)
        #expect(recT4.fits(.t4))
        #expect(recT4.minimumVRAMGB <= 16)

        let imgT4 = ColabModelCatalog.recommendedDefault(for: .image, accelerator: .t4)
        #expect(imgT4.fits(.t4))

        let vidL4 = ColabModelCatalog.recommendedDefault(for: .video, accelerator: .l4)
        #expect(vidL4.fits(.l4))
    }

    // MARK: - Input Validation & Injection Resistance

    @Test func rejectsUnsafeHuggingFaceRepoIDsAndSessionNames() {
        #expect(ColabValidation.isValidHuggingFaceRepoID("Qwen/Qwen3-32B") == true)
        #expect(ColabValidation.isValidHuggingFaceRepoID("black-forest-labs/FLUX.1-schnell") == true)
        #expect(ColabValidation.isValidHuggingFaceRepoID("Wan-AI/Wan2.1-T2V-1.3B-Diffusers") == true)

        #expect(ColabValidation.isValidHuggingFaceRepoID("Qwen/Qwen3; rm -rf /") == false)
        #expect(ColabValidation.isValidHuggingFaceRepoID("../etc/passwd") == false)
        #expect(ColabValidation.isValidHuggingFaceRepoID("-flag/model") == false)
        #expect(ColabValidation.isValidHuggingFaceRepoID("just-a-name") == false)
        #expect(ColabValidation.isValidHuggingFaceRepoID("org/model/extra") == false)

        #expect(ColabValidation.isValidSessionName("maiachat-gpu") == true)
        #expect(ColabValidation.isValidSessionName("gpu_01") == true)
        #expect(ColabValidation.isValidSessionName("123bad") == false)
        #expect(ColabValidation.isValidSessionName("bad;name") == false)

        #expect(ColabValidation.sanitizedDriveFolder("../../etc") == "etc")
        #expect(ColabValidation.sanitizedDriveFolder("   ") == "MaiaChat-Models")
        #expect(ColabValidation.sanitizedDriveFolder("My_Models-2026") == "My_Models-2026")
    }

    @Test func validatesConfigurationBeforeStart() throws {
        var cfg = ColabRuntimeConfiguration()
        try cfg.validateForStart()

        cfg.chatModelRepoID = "bad repo; whoami"
        #expect(throws: ColabError.self) {
            try cfg.validateForStart()
        }
    }

    // MARK: - Idle Watchdog & 5-Minute Countdown State Machine

    @Test func idleWatchdogTriggers5MinCountdownAndAutoDisconnectsIfUnanswered() {
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        var dog = ColabIdleWatchdog(idleTimeoutMinutes: 15, warningDurationSeconds: 300, now: t0)
        dog.startMonitoring(at: t0)

        // While remote/local work is active past 20 minutes, never warn.
        let activeTick = dog.tick(
            now: t0.addingTimeInterval(20 * 60),
            hasActiveLocalOrRemoteWork: true,
            advisorEnabled: false
        )
        #expect(activeTick == .none)
        #expect(dog.phase == .monitoring)

        // Advance 15 minutes after the last active tick -> enters 5-minute (300s) warning!
        let warnStart = t0.addingTimeInterval(35 * 60)
        let warnTick = dog.tick(now: warnStart, hasActiveLocalOrRemoteWork: false, advisorEnabled: false)
        #expect(warnTick == .enteredWarning(remainingSeconds: 300))
        #expect(dog.remainingWarningSeconds(at: warnStart) == 300)
        #expect(ColabIdleWatchdog.formatCountdown(seconds: 300) == "5:00")
        #expect(ColabIdleWatchdog.formatCountdown(seconds: 299) == "4:59")
        #expect(ColabIdleWatchdog.formatCountdown(seconds: 5) == "0:05")

        // Mid-countdown tick at 120s elapsed -> 180s left.
        let midTick = dog.tick(now: warnStart.addingTimeInterval(120), hasActiveLocalOrRemoteWork: false, advisorEnabled: false)
        #expect(midTick == .warningTick(remainingSeconds: 180))

        // Countdown hits 0 -> returns shouldAutoDisconnect so Colab VM stops.
        let expireTick = dog.tick(now: warnStart.addingTimeInterval(300), hasActiveLocalOrRemoteWork: false, advisorEnabled: false)
        if case .shouldAutoDisconnect(let reason) = expireTick {
            #expect(reason.contains("Auto-disconnected"))
        } else {
            Issue.record("Expected shouldAutoDisconnect, got \(expireTick)")
        }
    }

    @Test func idleWatchdogContinueAndSnoozeCancelWarningAndResetClock() {
        let t0 = Date(timeIntervalSince1970: 2_000_000)
        var dog = ColabIdleWatchdog(idleTimeoutMinutes: 10, warningDurationSeconds: 300, now: t0)
        dog.startMonitoring(at: t0)

        let warnTime = t0.addingTimeInterval(10 * 60)
        #expect(dog.tick(now: warnTime, hasActiveLocalOrRemoteWork: false, advisorEnabled: false) == .enteredWarning(remainingSeconds: 300))

        // User clicks Continue Session -> warning dismissed and clock resets.
        dog.continueSession(at: warnTime.addingTimeInterval(30))
        #expect(dog.phase == .monitoring)
        #expect(dog.remainingWarningSeconds(at: warnTime.addingTimeInterval(31)) == nil)
        #expect(dog.tick(now: warnTime.addingTimeInterval(5 * 60), hasActiveLocalOrRemoteWork: false, advisorEnabled: false) == .none)

        // Trigger warning again, then click +30 min snooze.
        let warnTime2 = warnTime.addingTimeInterval(30 + 10 * 60)
        #expect(dog.tick(now: warnTime2, hasActiveLocalOrRemoteWork: false, advisorEnabled: false) == .enteredWarning(remainingSeconds: 300))
        dog.snooze(minutes: 30, at: warnTime2.addingTimeInterval(10))
        #expect(dog.phase == .monitoring)
        #expect(dog.tick(now: warnTime2.addingTimeInterval(25 * 60), hasActiveLocalOrRemoteWork: false, advisorEnabled: false) == .none)
    }

    @Test func localSmallModelAdvisorRequestsCheckAndAppliesActiveGracePeriod() throws {
        let t0 = Date(timeIntervalSince1970: 3_000_000)
        var dog = ColabIdleWatchdog(idleTimeoutMinutes: 15, warningDurationSeconds: 300, now: t0)
        dog.startMonitoring(at: t0)

        // 20 seconds before threshold -> asks local small model advisor first.
        let checkTime = t0.addingTimeInterval(15 * 60 - 20)
        #expect(dog.tick(now: checkTime, hasActiveLocalOrRemoteWork: false, advisorEnabled: true) == .requestLocalAdvisorCheck)

        let verdict = try #require(
            ColabIdleWatchdog.parseAdvisorResponse(
                "```json\n{\"decision\":\"active\",\"reason\":\"User is drafting a prompt in Code Studio\"}\n```",
                modelLabel: "oMLX · Qwen3-4B",
                now: checkTime
            )
        )
        #expect(verdict.decision == .active)
        #expect(verdict.reason.contains("Code Studio"))
        dog.applyAdvisorVerdict(verdict, at: checkTime)

        // Grace period suppresses warning at original 15-minute mark.
        #expect(dog.tick(now: t0.addingTimeInterval(15 * 60 + 5), hasActiveLocalOrRemoteWork: false, advisorEnabled: true) == .none)

        // After 5-minute grace expires with still no activity -> warning triggers cleanly.
        let afterGrace = checkTime.addingTimeInterval(5 * 60 + 1)
        #expect(dog.tick(now: afterGrace, hasActiveLocalOrRemoteWork: false, advisorEnabled: true) == .enteredWarning(remainingSeconds: 300))
    }

    // MARK: - Worker Script Security & Media Descriptor Coexistence

    @Test func workerScriptEnforcesLoopbackOnlyAndConstantTimeBearerAuth() {
        let script = ColabWorkerScript.source
        #expect(script.contains(#"HOST = "127.0.0.1""#))
        #expect(!script.contains("0.0.0.0"))
        #expect(script.contains("hmac.compare_digest"))
        #expect(script.contains("/v1/chat/completions"))
        #expect(script.contains("/v1/images/generations"))
        #expect(script.contains("/v1/videos"))
        #expect(script.contains("/v1/colab/models/load"))
        #expect(script.contains("/v1/colab/drive/sync"))
        #expect(script.contains("/v1/colab/exec"))
        #expect(script.contains("HF_HUB_ENABLE_HF_TRANSFER"))
    }

    @Test func colabRemoteMediaModelsCarryDistinctColabIdentity() throws {
        let cfg = try RemoteGPUConfiguration(endpoint: "http://127.0.0.1:18940/v1", enabled: true)
        let img = RemoteGPUModel(id: "black-forest-labs/FLUX.1-schnell", capabilities: [.images], ready: true)
        let descriptors = img.mediaModels(on: cfg, labelPrefix: "Google Colab (G4) · ")
        #expect(descriptors.count == 1)
        #expect(descriptors[0].name == "Google Colab (G4) · black-forest-labs/FLUX.1-schnell")
        #expect(descriptors[0].format == "Colab GPU")
        #expect(descriptors[0].remoteID == "black-forest-labs/FLUX.1-schnell")
        #expect(descriptors[0].url.host == cfg.credentialID)
    }

    @MainActor
    @Test func mediaJobQueueIsolatesColabClientFromLANRemoteClient() throws {
        let tmp = FileManager.default.temporaryDirectory.appending(path: "colab-queue-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let queue = MediaJobQueue(library: MediaLibrary(root: tmp), activeLLM: { false })

        let lanCfg = try RemoteGPUConfiguration(endpoint: "http://127.0.0.1:18941/v1", enabled: true)
        let colabCfg = try RemoteGPUConfiguration(endpoint: "http://127.0.0.1:18942/v1", enabled: true)
        #expect(lanCfg.credentialID != colabCfg.credentialID)

        let lanClient = try RemoteGPUClient(configuration: lanCfg, token: "lan_token")
        let colabClient = try RemoteGPUClient(configuration: colabCfg, token: "colab_token")
        queue.remoteClient = lanClient
        queue.colabClient = colabClient

        // Clearing colabClient leaves remoteClient intact and distinct.
        queue.colabClient = nil
        #expect(queue.remoteClient === lanClient)
        #expect(queue.colabClient == nil)
    }
}

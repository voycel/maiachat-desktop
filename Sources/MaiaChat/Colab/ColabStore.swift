import AppKit
import Foundation
import MaiaCore
import Observation
import UserNotifications

/// Main-actor observable state & lifecycle coordinator for Google Colab GPU runtimes inside MaiaChat Desktop.
///
/// Responsibilities:
/// - Persists user Colab configuration (`ColabRuntimeConfiguration`) and optional Keychain Hugging Face token.
/// - Probes `google-colab-cli`, live Compute Unit balance/burn rate (`colab usage`), and active Colab sessions.
/// - Enforces Google Colab ToS paid-balance requirement + strictly loopback `127.0.0.1` SSH tunneling.
/// - Exposes active Colab chat models to Code Studio (`StudioRouteTarget.googleColab`) and active Colab image/video
///   models to Media Studio (`MediaStudioStore` + `MediaJobQueue.colabClient` + Code Studio media tools).
/// - Runs the scheduled idle-protection watchdog (with optional small local Apple Silicon model advisor and
///   5-minute live on-screen countdown banner before automatic `colab stop`).
@Observable @MainActor
final class ColabStore {
    private static let configDefaultsKey = "com.maiachat.mac.colabConfig.v1"
    private static let hfTokenFlagKey = "com.maiachat.mac.colabHasHFToken"

    let controller = ColabRuntimeController()

    var config: ColabRuntimeConfiguration {
        didSet { persistConfig() }
    }

    private(set) var cliStatus = ColabCLIStatus()
    private(set) var usage: ColabUsageInfo?
    private(set) var remoteSessions: [ColabSessionRecord] = []
    private(set) var activeConnection: ColabActiveConnection?
    private(set) var workerStatus: ColabWorkerStatus?
    private(set) var discoveredModels: [RemoteGPUModel] = []
    private(set) var downloadJobs: [ColabModelDownloadJob] = []

    private(set) var isChecking = false
    private(set) var isInstallingCLI = false
    private(set) var isStarting = false
    private(set) var isStopping = false
    private(set) var isSyncingDrive = false
    private(set) var isRunningPython = false
    private(set) var startProgressMessage: String?
    private(set) var lastPythonResult: ColabPythonExecutionResult?
    var error: String?
    var notice: String?

    // MARK: - Idle Watchdog & 5-Minute Warning State

    private(set) var watchdog: ColabIdleWatchdog
    private(set) var warningRemainingSeconds: Int = 0
    private(set) var idleElapsedMinutes: Int = 0
    private(set) var lastAdvisorCheckInProgress = false

    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private var watchdogTask: Task<Void, Never>?
    @ObservationIgnored private var startTask: Task<Void, Never>?
    @ObservationIgnored private var directClient = LocalDirectClient()
    @ObservationIgnored private var remoteClient: RemoteGPUClient?
    @ObservationIgnored private var lastUsagePollAt: Date = .distantPast
    @ObservationIgnored private var lastWorkerPollAt: Date = .distantPast

    init() {
        let loaded: ColabRuntimeConfiguration
        if let data = UserDefaults.standard.data(forKey: Self.configDefaultsKey),
           let decoded = try? JSONDecoder().decode(ColabRuntimeConfiguration.self, from: data) {
            loaded = decoded.normalized()
        } else {
            loaded = ColabRuntimeConfiguration()
        }
        self.config = loaded
        self.watchdog = ColabIdleWatchdog(
            idleTimeoutMinutes: loaded.idleTimeoutMinutes,
            warningDurationSeconds: loaded.warningCountdownSeconds
        )
    }

    func configure(app: AppModel) {
        self.app = app
        app.mediaStore.queue.onColabActivity = { [weak self] detail in
            self?.recordActivity(detail)
        }
        Task { [weak self] in
            await self?.refreshStatus(silent: true)
        }
    }

    // MARK: - Derived State

    var isConnected: Bool { activeConnection != nil }

    var isShowingIdleWarning: Bool {
        if case .warning = watchdog.phase { return true }
        return false
    }

    var warningTotalSeconds: Int {
        max(30, Int(watchdog.warningDurationSeconds))
    }

    var warningProgressFraction: Double {
        guard warningTotalSeconds > 0 else { return 0 }
        return min(1.0, max(0.0, Double(warningRemainingSeconds) / Double(warningTotalSeconds)))
    }

    var formattedCountdown: String {
        ColabIdleWatchdog.formatCountdown(seconds: warningRemainingSeconds)
    }

    var chatModels: [RemoteGPUModel] {
        discoveredModels.filter { $0.capabilities.contains(.chat) }
    }

    var mediaModels: [MediaModelDescriptor] {
        guard let remoteClient, let conn = activeConnection else { return [] }
        let prefix = "Google Colab (\(conn.accelerator.rawValue)) · "
        let detail = "Runs on your personal Google Colab \(conn.accelerator.displayName) via 127.0.0.1 SSH tunnel."
        return discoveredModels.flatMap {
            $0.mediaModels(on: remoteClient.configuration, labelPrefix: prefix, detail: detail)
        }
    }

    var liveBurnRatePerHour: Double {
        if let usage, usage.usageRatePerHour > 0 {
            return usage.usageRatePerHour
        }
        return activeConnection?.accelerator.estimatedCURatePerHour ?? config.accelerator.estimatedCURatePerHour
    }

    var hasHuggingFaceToken: Bool {
        access(keyPath: \.hasHuggingFaceToken)
        return UserDefaults.standard.bool(forKey: Self.hfTokenFlagKey)
    }

    private func hfKeyStore() -> OpenRouterKeyStore {
        let service = ProcessInfo.processInfo.environment["MAIACHAT_KEYCHAIN_SERVICE"] ?? "com.maiachat.mac"
        return OpenRouterKeyStore(service: service + ".colab-hf", account: "huggingface-token")
    }

    func saveHuggingFaceToken(_ token: String) {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            try hfKeyStore().replaceVerifiedToken(trimmed)
            withMutation(keyPath: \.hasHuggingFaceToken) {
                UserDefaults.standard.set(true, forKey: Self.hfTokenFlagKey)
            }
            notice = "Hugging Face token saved to macOS Keychain"
            error = nil
        } catch {
            self.error = "Could not save Hugging Face token to Keychain."
        }
    }

    func forgetHuggingFaceToken() {
        do {
            try hfKeyStore().removeVerifiedToken()
            withMutation(keyPath: \.hasHuggingFaceToken) {
                UserDefaults.standard.removeObject(forKey: Self.hfTokenFlagKey)
            }
            notice = "Hugging Face token removed from Keychain"
        } catch {
            self.error = "Could not remove Hugging Face token from Keychain."
        }
    }

    // MARK: - Persistence & Watchdog Sync

    private func persistConfig() {
        let normalized = config.normalized()
        if let data = try? JSONEncoder().encode(normalized) {
            UserDefaults.standard.set(data, forKey: Self.configDefaultsKey)
        }
        watchdog.idleTimeoutSeconds = TimeInterval(normalized.idleTimeoutMinutes * 60)
        watchdog.warningDurationSeconds = TimeInterval(normalized.warningCountdownSeconds)
    }

    /// Creates a `LocalEndpointConfig` for Code Studio / Chat streaming against the active Colab worker.
    func localEndpointConfig(forModelID modelID: String, displayName: String) throws -> LocalEndpointConfig {
        guard let conn = activeConnection else {
            throw LocalDirectClientError.invalidEndpoint(
                "Google Colab runtime is not running. Start it in Google Colab Studio or the Colab tab first."
            )
        }
        recordActivity("Chat request to \(displayName)")
        return LocalEndpointConfig(
            engineID: nil,
            baseURL: conn.baseURL,
            dialect: .openAI,
            apiKey: conn.bearerToken,
            modelID: modelID,
            label: "Colab (\(conn.accelerator.rawValue)) · \(displayName)"
        )
    }

    // MARK: - CLI Inspection, Install & Google Sign-In

    func refreshStatus(silent: Bool = false) async {
        guard !isChecking else { return }
        isChecking = true
        if !silent { error = nil }
        defer { isChecking = false }

        cliStatus = await controller.inspectCLIStatus()
        guard cliStatus.isInstalled else {
            usage = nil
            remoteSessions = []
            return
        }

        do {
            let fetchedUsage = try await controller.fetchUsage()
            usage = fetchedUsage
            lastUsagePollAt = Date()
            if !silent { error = nil }
        } catch let colabErr as ColabError {
            if !silent {
                error = colabErr.localizedDescription
            }
        } catch {
            if !silent {
                self.error = error.localizedDescription
            }
        }

        if let sessions = try? await controller.fetchSessions() {
            remoteSessions = sessions
        }

        if let conn = activeConnection {
            await pollWorkerAndModels(connection: conn)
        }
    }

    func installOrUpdateCLI() {
        guard !isInstallingCLI else { return }
        isInstallingCLI = true
        error = nil
        notice = "Installing Google Colab CLI…"
        Task { [weak self] in
            guard let self else { return }
            defer { self.isInstallingCLI = false }
            do {
                _ = try await self.controller.installOrUpdateCLI()
                self.notice = "Google Colab CLI installed"
                await self.refreshStatus(silent: false)
            } catch {
                self.error = error.localizedDescription
                self.notice = nil
            }
        }
    }

    /// Launches Terminal with Google's official `colab` OAuth login so Google credentials stay strictly
    /// in Google's own CLI + OS Keychain (never handled or uploaded by MaiaChat).
    func launchOfficialGoogleSignIn() {
        guard let colabPath = cliStatus.executablePath ?? ColabRuntimeController.resolveColabCLIExecutable() else {
            error = ColabError.cliNotInstalled.localizedDescription
            return
        }
        let escaped = colabPath.replacingOccurrences(of: "'", with: "'\\''")
        let appleScript = "tell application \"Terminal\"\nactivate\ndo script \"'\(escaped)' usage\"\nend tell"
        if let runner = NSAppleScript(source: appleScript) {
            var errDict: NSDictionary?
            runner.executeAndReturnError(&errDict)
            if errDict != nil {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString("\(colabPath) usage", forType: .string)
                notice = "Copied sign-in command to clipboard — paste in Terminal, then click Refresh"
            } else {
                notice = "Complete Google sign-in in Terminal, then click Refresh"
            }
        }
    }

    func openColabBillingPage() {
        if let url = URL(string: "https://colab.research.google.com/signup") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Start / Stop Runtime

    func startRuntime() {
        guard !isStarting, !isStopping else { return }
        error = nil
        notice = nil
        isStarting = true
        startProgressMessage = "Preparing Google Colab runtime…"

        let currentConfig = config.normalized()
        let hfToken = hasHuggingFaceToken ? hfKeyStore().load(allowInteraction: false) : nil

        startTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.isStarting = false
                self.startProgressMessage = nil
                self.startTask = nil
            }
            do {
                let conn = try await self.controller.startRuntime(
                    config: currentConfig,
                    huggingFaceToken: hfToken,
                    onProgress: { [weak self] msg in
                        Task { @MainActor [weak self] in
                            self?.startProgressMessage = msg
                        }
                    }
                )
                try Task.checkCancellation()
                self.activeConnection = conn
                self.attachRemoteMediaClient(for: conn)
                await self.pollWorkerAndModels(connection: conn)
                self.usage = try? await self.controller.fetchUsage()
                self.remoteSessions = (try? await self.controller.fetchSessions()) ?? []

                self.watchdog.idleTimeoutSeconds = TimeInterval(currentConfig.idleTimeoutMinutes * 60)
                self.watchdog.warningDurationSeconds = TimeInterval(currentConfig.warningCountdownSeconds)
                self.watchdog.startMonitoring(reason: "Connected to Colab \(conn.accelerator.displayName)")
                self.warningRemainingSeconds = 0
                self.startWatchdogLoop()

                self.notice = "Google Colab \(conn.accelerator.displayName) connected on 127.0.0.1:\(conn.localPort)"
            } catch is CancellationError {
                self.notice = "Colab startup cancelled"
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    func cancelStart() {
        startTask?.cancel()
        startTask = nil
        isStarting = false
        startProgressMessage = nil
        Task { await controller.stopTunnelOnly() }
    }

    func stopRuntime(reason: String? = nil) {
        guard !isStopping else { return }
        startTask?.cancel()
        startTask = nil
        isStarting = false
        isStopping = true
        watchdogTask?.cancel()
        watchdogTask = nil

        let targetSession = activeConnection?.sessionName ?? config.sessionName
        detachRemoteMediaClient()
        activeConnection = nil
        workerStatus = nil
        discoveredModels = []
        downloadJobs = []
        warningRemainingSeconds = 0
        if reason == nil {
            watchdog.stopMonitoring()
        }

        Task { [weak self] in
            guard let self else { return }
            defer { self.isStopping = false }
            do {
                try await self.controller.stopRuntime(sessionName: targetSession)
                self.usage = try? await self.controller.fetchUsage()
                self.remoteSessions = (try? await self.controller.fetchSessions()) ?? []
                self.notice = reason ?? "Google Colab runtime stopped — Compute Unit billing halted"
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    func stopRemoteSessionByName(_ name: String) {
        Task { [weak self] in
            guard let self else { return }
            if self.activeConnection?.sessionName == name {
                self.stopRuntime()
                return
            }
            do {
                try await self.controller.stopRuntime(sessionName: name)
                self.remoteSessions = (try? await self.controller.fetchSessions()) ?? []
                self.usage = try? await self.controller.fetchUsage()
                self.notice = "Stopped Colab session \(name)"
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    /// Called by `AppDelegate.applicationWillTerminate` to prevent leaked Colab VMs on quit.
    func stopOnAppTermination() {
        watchdogTask?.cancel()
        watchdogTask = nil
        let name = activeConnection?.sessionName
        let keepRunning = config.keepRunningOnAppQuit
        detachRemoteMediaClient()
        activeConnection = nil

        let sem = DispatchSemaphore(value: 0)
        let ctrl = controller
        Task.detached {
            await ctrl.stopSyncOnTermination(sessionName: name, keepRemoteRunning: keepRunning)
            sem.signal()
        }
        _ = sem.wait(timeout: .now() + 2.5)
    }

    // MARK: - Running VM Operations (Load Models, Drive Sync, Execute Python)

    func downloadAndLoadModel(repoID: String, modality: ColabModelModality, saveToDrive: Bool) {
        guard let conn = activeConnection else {
            error = "Start a Google Colab runtime first."
            return
        }
        recordActivity("Loading \(repoID) on Colab")
        error = nil
        Task { [weak self] in
            guard let self else { return }
            do {
                let job = try await self.controller.loadModel(
                    connection: conn,
                    repoID: repoID,
                    modality: modality,
                    saveToDrive: saveToDrive
                )
                self.upsertDownloadJob(job)
                self.notice = "Downloading \(repoID) on Colab GPU…"
                await self.trackDownloadJob(connection: conn, jobID: job.id)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    func syncCacheToGoogleDrive() {
        guard let conn = activeConnection, !isSyncingDrive else { return }
        isSyncingDrive = true
        recordActivity("Syncing Colab model cache to Google Drive")
        error = nil
        Task { [weak self] in
            guard let self else { return }
            defer { self.isSyncingDrive = false }
            do {
                let ok = try await self.controller.syncModelsToDrive(connection: conn)
                if ok {
                    self.notice = "Model cache synced to Google Drive"
                    await self.pollWorkerAndModels(connection: conn)
                } else {
                    self.error = "Google Drive is not mounted on this runtime. Switch storage mode to Google Drive Cache and reconnect."
                }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    func runPythonSnippet(_ code: String) {
        guard let conn = activeConnection, !isRunningPython else { return }
        isRunningPython = true
        recordActivity("Running Python on Colab GPU")
        error = nil
        Task { [weak self] in
            guard let self else { return }
            defer { self.isRunningPython = false }
            do {
                let result = try await self.controller.executePython(connection: conn, code: code)
                self.lastPythonResult = result
                self.recordActivity("Finished Python execution on Colab GPU")
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func upsertDownloadJob(_ job: ColabModelDownloadJob) {
        if let idx = downloadJobs.firstIndex(where: { $0.id == job.id }) {
            downloadJobs[idx] = job
        } else {
            downloadJobs.insert(job, at: 0)
        }
    }

    private func trackDownloadJob(connection: ColabActiveConnection, jobID: String) async {
        for _ in 0..<360 {
            guard activeConnection?.sessionName == connection.sessionName else { return }
            try? await Task.sleep(for: .seconds(2))
            guard let updated = try? await controller.pollDownloadJob(connection: connection, jobID: jobID) else {
                continue
            }
            upsertDownloadJob(updated)
            recordActivity("Downloading \(updated.repoID)")
            if !updated.isActive {
                await pollWorkerAndModels(connection: connection)
                if updated.status == "completed" {
                    notice = "Loaded on Colab: \(updated.repoID)"
                } else if updated.status == "failed" {
                    error = updated.message
                }
                return
            }
        }
    }

    // MARK: - Media Studio & RemoteGPUClient Bridge

    private func attachRemoteMediaClient(for conn: ColabActiveConnection) {
        detachRemoteMediaClient()
        guard let cfg = try? RemoteGPUConfiguration(endpoint: conn.v1BaseURL.absoluteString, enabled: true),
              let client = try? RemoteGPUClient(configuration: cfg, token: conn.bearerToken) else {
            return
        }
        remoteClient = client
        app?.mediaStore.queue.colabClient = client
        app?.mediaStore.colabMedia = mediaModels
    }

    private func detachRemoteMediaClient() {
        remoteClient?.disconnect()
        remoteClient = nil
        app?.mediaStore.queue.colabClient = nil
        app?.mediaStore.colabMedia = []
    }

    private func pollWorkerAndModels(connection: ColabActiveConnection) async {
        lastWorkerPollAt = Date()
        if let status = try? await controller.fetchWorkerStatus(connection: connection) {
            workerStatus = status
        }
        if let remoteClient, let models = try? await remoteClient.discover() {
            discoveredModels = models
            app?.mediaStore.colabMedia = mediaModels
        }
    }

    // MARK: - Idle Watchdog & Local Small-Model Activity Advisor

    func recordActivity(_ description: String) {
        guard activeConnection != nil else { return }
        watchdog.recordActivity(description: description)
        warningRemainingSeconds = 0
    }

    func continueSessionFromWarning() {
        watchdog.continueSession()
        warningRemainingSeconds = 0
        notice = "Colab session continued — idle timer reset"
    }

    func snoozeSessionFromWarning(minutes: Int = 30) {
        watchdog.snooze(minutes: minutes)
        warningRemainingSeconds = 0
        notice = "Colab idle protection snoozed for \(minutes) minutes"
    }

    private func startWatchdogLoop() {
        watchdogTask?.cancel()
        watchdogTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, let conn = self.activeConnection else { return }
                let now = Date()

                // Refresh worker telemetry every 15s and CU balance every 60s.
                if now.timeIntervalSince(self.lastWorkerPollAt) >= 15 {
                    await self.pollWorkerAndModels(connection: conn)
                }
                if now.timeIntervalSince(self.lastUsagePollAt) >= 60 {
                    if let updatedUsage = try? await self.controller.fetchUsage() {
                        self.usage = updatedUsage
                        self.lastUsagePollAt = now
                    }
                }

                let activeStudioColabRun: Bool = {
                    guard let app = self.app else { return false }
                    if !app.studioStore.isRunning { return false }
                    if case .googleColab = app.studioStore.primaryRoute { return true }
                    return false
                }()
                let activeMediaColabJob: Bool = {
                    guard let app = self.app, let cid = self.remoteClient?.configuration.credentialID else { return false }
                    return app.mediaStore.queue.jobs.contains { job in
                        (job.state == .running || job.state == .queued)
                            && job.request.engine == .remote
                            && job.request.model.url.host == cid
                    }
                }()
                let activeDownload = self.downloadJobs.contains(where: \.isActive)
                let remoteBusy = self.workerStatus?.isBusy == true
                let hasActiveWork = activeStudioColabRun || activeMediaColabJob || activeDownload || remoteBusy

                let action = self.watchdog.tick(
                    now: now,
                    hasActiveLocalOrRemoteWork: hasActiveWork,
                    advisorEnabled: self.config.useLocalAIIdleAdvisor
                )
                self.idleElapsedMinutes = Int(self.watchdog.idleSeconds(at: now) / 60)

                switch action {
                case .none:
                    self.warningRemainingSeconds = 0
                case .requestLocalAdvisorCheck:
                    await self.runLocalSmallModelAdvisorCheck()
                case .enteredWarning(let remaining):
                    self.warningRemainingSeconds = remaining
                    self.postIdleWarningNotification(remainingSeconds: remaining)
                case .warningTick(let remaining):
                    self.warningRemainingSeconds = remaining
                case .shouldAutoDisconnect(let reason):
                    self.warningRemainingSeconds = 0
                    self.postAutoDisconnectedNotification(reason: reason)
                    self.stopRuntime(reason: reason)
                    return
                }

                let sleepDuration: Duration = self.isShowingIdleWarning ? .seconds(1) : .seconds(5)
                try? await Task.sleep(for: sleepDuration)
            }
        }
    }

    /// Optional Layer-3 check: asks any live local Apple Silicon model (oMLX/Ollama/LM Studio/llama.cpp)
    /// whether the user appears mid-workflow before triggering the 5-minute countdown.
    private func runLocalSmallModelAdvisorCheck() async {
        guard !lastAdvisorCheckInProgress,
              let app,
              let liveLocal = app.engineStore.liveEngines.first else {
            return
        }
        lastAdvisorCheckInProgress = true
        defer { lastAdvisorCheckInProgress = false }

        let modelID = app.engineStore.defaultModelID(for: liveLocal)
        let endpoint = LocalEndpointConfig(
            engine: liveLocal,
            modelID: modelID,
            preferAnthropicDialect: false,
            thinkingEffort: .off
        )
        let prompt = ColabIdleWatchdog.buildAdvisorPrompt(
            idleMinutes: Int(watchdog.idleSeconds(at: Date()) / 60),
            lastActivity: watchdog.lastActivityDescription,
            gpuName: workerStatus?.gpuName ?? activeConnection?.accelerator.displayName ?? config.accelerator.displayName,
            burnRatePerHour: liveBurnRatePerHour,
            studioHasDraftText: !app.studioStore.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            studioIsRunning: app.studioStore.isRunning,
            remoteBusy: workerStatus?.isBusy == true
        )

        var reply = ""
        do {
            let stream = await directClient.streamChat(
                endpoint: endpoint,
                messages: [LocalChatMessage(role: .user, content: prompt)],
                tools: [],
                temperature: 0.0,
                maxTokens: 96,
                systemPrompt: "Return valid compact JSON only."
            )
            for try await event in stream {
                if case .textDelta(let delta) = event {
                    reply += delta
                }
            }
            let label = "\(liveLocal.descriptor.displayName) · \(modelID)"
            if let verdict = ColabIdleWatchdog.parseAdvisorResponse(reply, modelLabel: label) {
                watchdog.applyAdvisorVerdict(verdict)
            }
        } catch {
            // Deterministic idle watchdog proceeds cleanly if the local engine is busy or unavailable.
        }
    }

    private func postIdleWarningNotification(remainingSeconds: Int) {
        guard Bundle.main.bundleIdentifier != nil, app?.recordingMode != true else { return }
        let content = UNMutableNotificationContent()
        content.title = "Google Colab Session Idle"
        content.body = "Auto-disconnecting in \(ColabIdleWatchdog.formatCountdown(seconds: remainingSeconds)) to save Compute Units (~\(String(format: "%.1f", liveBurnRatePerHour)) CU/hr). Open MaiaChat to continue."
        content.sound = .default
        let req = UNNotificationRequest(identifier: "maiachat.colab.idle.warning", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }

    private func postAutoDisconnectedNotification(reason: String) {
        guard Bundle.main.bundleIdentifier != nil, app?.recordingMode != true else { return }
        let content = UNMutableNotificationContent()
        content.title = "Google Colab Auto-Disconnected"
        content.body = reason
        content.sound = .default
        let req = UNNotificationRequest(identifier: "maiachat.colab.idle.stopped", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }

    #if DEBUG
    /// Populates a synthetic connected + 4:59 idle warning state for DEBUG visual QA tours only.
    func applyDebugTourPreviewState(showWarning: Bool) {
        let now = Date()
        usage = ColabUsageInfo(currentBalance: 1842.5, usageRatePerHour: 10.05, activeAssignments: 1, fetchedAt: now)
        activeConnection = ColabActiveConnection(
            sessionName: "maiachat-gpu",
            accelerator: .g4,
            localPort: 18940,
            bearerToken: "debug-preview-token",
            startedAt: now.addingTimeInterval(-1200),
            storageMode: .googleDriveCache
        )
        workerStatus = ColabWorkerStatus(
            ok: true,
            gpuName: "NVIDIA RTX PRO 6000 Blackwell",
            vramUsedMB: 28672,
            vramTotalMB: 98304,
            activeRequests: 0,
            activeVideoJobs: 0,
            activeDownloadJobs: 0,
            loadedChatModel: "Qwen/Qwen3-32B",
            loadedImageModel: "black-forest-labs/FLUX.1-schnell",
            loadedVideoModel: "Lightricks/LTX-Video",
            driveMounted: true,
            driveModelsDir: "/content/drive/MyDrive/MaiaChat-Models",
            cachedModels: ["Qwen/Qwen3-32B", "black-forest-labs/FLUX.1-schnell"],
            uptimeSeconds: 1200
        )
        let modelsJSON = Data("""
        {"data":[
          {"id":"Qwen/Qwen3-32B","capabilities":["chat"],"status":"ready"},
          {"id":"black-forest-labs/FLUX.1-schnell","capabilities":["images"],"status":"ready"},
          {"id":"Lightricks/LTX-Video","capabilities":["videos"],"status":"ready"}
        ]}
        """.utf8)
        discoveredModels = (try? RemoteGPUModel.parse(modelsJSON)) ?? []
        if showWarning {
            var previewDog = ColabIdleWatchdog(idleTimeoutMinutes: 15, warningDurationSeconds: 300, now: now.addingTimeInterval(-16 * 60))
            previewDog.startMonitoring(at: now.addingTimeInterval(-16 * 60), reason: "Chat request to Qwen/Qwen3-32B")
            previewDog.applyAdvisorVerdict(
                ColabIdleAdvisorVerdict(
                    decision: .idle,
                    reason: "No prompt or render activity for 15 minutes",
                    modelLabel: "oMLX · Qwen3-4B",
                    evaluatedAt: now
                ),
                at: now
            )
            _ = previewDog.tick(now: now, hasActiveLocalOrRemoteWork: false, advisorEnabled: true)
            watchdog = previewDog
            warningRemainingSeconds = 299
        }
    }
    #endif
}

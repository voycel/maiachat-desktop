import AppKit
import Foundation
import MaiaCore
import Observation

/// Observable macOS coordinator for native NVIDIA NOCA computer control:
/// 1-click isolated installation (`~/.maiachat/tools/noca`), local loopback controller lifecycle
/// (`127.0.0.1:18800/18801/18802`), macOS Accessibility/Screen Recording permission inspection,
/// direct desktop observation, and `noca-agent` autonomous task execution with approval gates.
@Observable @MainActor
final class NOCAStore {
    private static let configDefaultsKey = "com.maiachat.mac.noca.config.v1"
    private static let tasksDefaultsKey = "com.maiachat.mac.noca.tasks.v1"

    var config: NOCAConfig {
        didSet { persistConfig() }
    }
    var taskDraft = ""
    var approvalReplyDraft = ""

    private(set) var clusterStatus: NOCAClusterStatus
    private(set) var isRefreshing = false
    private(set) var isInstalling = false
    private(set) var installLogLines: [String] = []
    private(set) var isStartingControllers = false
    private(set) var isInspectingDesktop = false
    private(set) var observedWindows: [NOCAWindowRoot] = []
    private(set) var lastAccessibilitySnapshot: NOCAAccessibilitySnapshot?
    private(set) var lastScreenshot: NOCAScreenshotResult?

    private(set) var tasks: [NOCATaskRecord] = []
    var selectedTaskID: String?
    private(set) var isRunningTask = false

    var notice: String?
    var error: String?

    @ObservationIgnored private weak var boundApp: AppModel?
    @ObservationIgnored private let bridge: NOCABridge
    @ObservationIgnored private let runner: NOCAAgentRunner
    @ObservationIgnored private var activeTaskHandle: Task<Void, Never>?

    init(bridge: NOCABridge = .shared) {
        self.bridge = bridge
        self.runner = NOCAAgentRunner(bridge: bridge)
        self.config = Self.loadPersistedConfig()
        let initialTasks = Self.loadPersistedTasks()
        self.tasks = initialTasks
        self.selectedTaskID = initialTasks.first?.id
        self.clusterStatus = NOCAClusterStatus(
            controllersInstalled: bridge.isControllersInstalled,
            agentInstalled: bridge.isAgentInstalled,
            uvAvailable: DexterBridge.detectUVExecutable() != nil,
            opensslAvailable: NOCACertificateAndTokenManager.detectOpenSSLExecutable() != nil,
            chromeAvailable: NOCABridge.detectChromiumBrowserExecutable() != nil,
            services: [
                NOCAServiceHealth(
                    service: .computer,
                    healthy: false,
                    host: NOCAConfig.defaultHost,
                    port: NOCAConfig.defaultComputerPort,
                    detail: "Stopped"
                ),
                NOCAServiceHealth(
                    service: .browser,
                    healthy: false,
                    host: NOCAConfig.defaultHost,
                    port: NOCAConfig.defaultBrowserPort,
                    detail: "Stopped"
                ),
            ],
            permissions: MacKeyboardBridge.permissionStatus()
        )
    }

    func configure(app: AppModel) {
        self.boundApp = app
    }

    var selectedTask: NOCATaskRecord? {
        if let selectedTaskID, let found = tasks.first(where: { $0.id == selectedTaskID }) {
            return found
        }
        return tasks.first
    }

    private static func isNOCAHTTPCompatible(_ target: StudioRouteTarget) -> Bool {
        switch target {
        case .claudeCLISubscription, .codexCLISubscription, .geminiAPICLI:
            return false
        case .localEngine, .googleColab, .standaloneOpenRouter, .maiaCloudSubscription, .maiaCloudProvider:
            return true
        }
    }

    var primaryRouteTarget: StudioRouteTarget? {
        if let explicit = routeTarget(from: config.defaultRoute) {
            return explicit
        }
        let studioCandidates: [StudioRouteTarget?] = [
            boundApp?.studioStore.primaryRoute,
            boundApp?.studioStore.orchestratorRoute,
        ]
        if let compatibleStudio = studioCandidates.compactMap({ $0 }).first(where: Self.isNOCAHTTPCompatible) {
            return compatibleStudio
        }
        if let loaded = boundApp?.engineStore.liveEnginesWithLoadedChatModels.first {
            return .localEngine(
                engineID: loaded.engine.id,
                modelID: loaded.modelID
            )
        }
        if let firstLive = boundApp?.engineStore.liveEngines.first {
            return .localEngine(
                engineID: firstLive.id,
                modelID: boundApp?.engineStore.defaultModelID(for: firstLive) ?? "default"
            )
        }
        return nil
    }

    var primaryRouteRequiresHTTPNotice: Bool {
        guard let target = primaryRouteTarget else { return false }
        return !Self.isNOCAHTTPCompatible(target)
    }

    var plannerRouteTarget: StudioRouteTarget? {
        routeTarget(from: config.plannerRoute)
    }

    var visionRouteTarget: StudioRouteTarget? {
        routeTarget(from: config.visionRoute)
    }

    func setRoute(_ target: StudioRouteTarget?, for role: NOCAModelRole) {
        let ref: NOCAModelRouteRef? = target.map {
            let c = $0.persistedComponents
            return NOCAModelRouteRef(endpointID: c.endpointID, provider: c.provider, modelID: c.modelID, label: c.label)
        }
        switch role {
        case .default: config.defaultRoute = ref
        case .planner: config.plannerRoute = ref
        case .computerUse: config.computerRoute = ref
        case .browserUse: config.browserRoute = ref
        case .vision: config.visionRoute = ref
        case .terminalUse: break
        }
    }

    // MARK: - Status, Install & Controller Lifecycle

    func refreshStatus() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        let snap = await bridge.clusterStatus(config: config)
        clusterStatus = snap
        boundApp?.studioStore.refreshOptionalToolStatuses()
        await rehydrateSelectedTaskFromStore()
    }

    /// Re-syncs the currently selected task from `noca-agent result` + `events` so pending approvals,
    /// final conclusions, and event details stay accurate across restarts or upgrades.
    func rehydrateSelectedTaskFromStore() async {
        guard !isRunningTask, let taskID = selectedTask?.id else { return }
        guard let inspected = await runner.inspectTask(taskID: taskID),
              let idx = tasks.firstIndex(where: { $0.id == taskID })
        else {
            return
        }
        tasks[idx].status = inspected.status
        tasks[idx].pendingApproval = inspected.pendingApproval
        if let ans = inspected.finalAnswer, !ans.isEmpty {
            tasks[idx].finalAnswer = ans
        }
        if let err = inspected.errorMessage, !err.isEmpty {
            tasks[idx].errorMessage = err
        }
        if !inspected.events.isEmpty {
            // Preserve the initial task_started synthetic header (seq 0) + fresh parsed real events
            let header = tasks[idx].events.filter { $0.sequence == 0 }
            tasks[idx].events = header + inspected.events
        }
        tasks[idx].updatedAt = Date()
        persistTasks()
    }

    func installRuntime() async {
        guard !isInstalling, let app = boundApp else { return }
        isInstalling = true
        error = nil
        installLogLines = ["Installing NVIDIA NOCA into ~/.maiachat/tools/noca"]
        defer { isInstalling = false }

        let stream = await app.engineStore.controller.installOptionalTool(.nocaComputerUse)
        var lastLine = ""
        for await line in stream {
            lastLine = line
            installLogLines.append(line)
            if installLogLines.count > 120 {
                installLogLines.removeFirst(installLogLines.count - 120)
            }
        }
        await refreshStatus()
        if clusterStatus.isFullyInstalled {
            notice = "NVIDIA NOCA installed cleanly"
        } else if !lastLine.isEmpty {
            error = lastLine
        }
    }

    func startControllers() async {
        guard !isStartingControllers else { return }
        isStartingControllers = true
        error = nil
        defer { isStartingControllers = false }

        let results = await bridge.startServices(config: config)
        await refreshStatus()

        let failures = results.filter { !$0.healthy }
        if failures.isEmpty {
            notice = "Started NOCA controllers on 127.0.0.1:\(config.computerPort)"
        } else {
            error = failures.map(\.detail).joined(separator: " | ")
        }
    }

    func stopControllers() async {
        await bridge.stopAllServices()
        await refreshStatus()
        notice = "Stopped NOCA local controllers"
    }

    func handlePanicStop() {
        runner.stopAllRunningTasksSynchronously()
        activeTaskHandle?.cancel()
        activeTaskHandle = nil
        isRunningTask = false
        for idx in tasks.indices where !tasks[idx].status.isTerminal {
            tasks[idx].status = .stopped
            tasks[idx].errorMessage = "Halted by Panic-Stop (⌃⌥⎋)"
            tasks[idx].pendingApproval = nil
            tasks[idx].updatedAt = Date()
        }
        persistTasks()
        Task {
            await bridge.stopAllServices()
            await refreshStatus()
        }
    }

    func stopAllOnTermination() {
        runner.stopAllRunningTasksSynchronously()
        bridge.stopAllServicesSynchronously()
    }

    // MARK: - Direct Desktop Inspection (Read-Only)

    func inspectDesktop(captureScreenshot: Bool = true) async {
        guard !isInspectingDesktop else { return }
        isInspectingDesktop = true
        error = nil
        defer { isInspectingDesktop = false }

        if !clusterStatus.isComputerRunning {
            await startControllers()
        }
        guard clusterStatus.isComputerRunning else {
            return
        }

        let winRes = await bridge.listWindows(config: config)
        if winRes.ok {
            observedWindows = winRes.windows
        } else {
            error = winRes.message
        }

        let axSnap = await bridge.observeAccessibility(rootID: nil, config: config)
        lastAccessibilitySnapshot = axSnap

        if captureScreenshot {
            let shot = await bridge.captureScreenshot(rootID: nil, config: config)
            lastScreenshot = shot
        }

        notice = "Observed \(observedWindows.count) window(s) and \(axSnap.nodeCount) accessibility node(s)"
    }

    // MARK: - Autonomous Task Execution (`noca-agent`)

    func runTaskFromDraft() {
        let query = taskDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        taskDraft = ""
        startTask(query: query)
    }

    func startTask(query: String) {
        guard !isRunningTask else {
            notice = "A NOCA task is already running"
            return
        }
        if ComputerUseSafetyGuard.shared.isPanicked {
            error = "Panic-Stop is active. Reset Panic-Stop before starting a desktop task."
            return
        }
        guard let app = boundApp else { return }
        error = nil

        let handle = Task { [weak self] in
            guard let self else { return }
            await self.executeNewTask(query: query, app: app)
        }
        activeTaskHandle = handle
    }

    func respondToPendingApproval(taskID: String, approve: Bool, answer: String? = nil) {
        guard !isRunningTask,
              let app = boundApp,
              let idx = tasks.firstIndex(where: { $0.id == taskID }),
              let pending = tasks[idx].pendingApproval else {
            return
        }
        error = nil
        tasks[idx].pendingApproval = nil
        tasks[idx].status = .running
        tasks[idx].updatedAt = Date()
        persistTasks()

        let replyText = answer?.trimmingCharacters(in: .whitespacesAndNewlines)
        approvalReplyDraft = ""

        let handle = Task { [weak self] in
            guard let self else { return }
            await self.resumeAfterApproval(
                taskID: taskID,
                requestID: pending.requestID,
                approve: approve,
                answer: replyText,
                app: app
            )
        }
        activeTaskHandle = handle
    }

    func stopActiveTask() {
        guard let task = selectedTask, !task.status.isTerminal else {
            activeTaskHandle?.cancel()
            activeTaskHandle = nil
            isRunningTask = false
            return
        }
        let targetID = task.id
        activeTaskHandle?.cancel()
        activeTaskHandle = nil
        isRunningTask = false
        Task {
            await runner.stopTask(taskID: targetID)
            if let idx = tasks.firstIndex(where: { $0.id == targetID }) {
                tasks[idx].status = .stopped
                tasks[idx].pendingApproval = nil
                tasks[idx].updatedAt = Date()
                persistTasks()
            }
            notice = "Stopped NOCA task \(targetID)"
        }
    }

    func clearCompletedTasks() {
        tasks.removeAll { $0.status.isTerminal }
        selectedTaskID = tasks.first?.id
        persistTasks()
    }

    func openSystemSettings(_ urlString: String) {
        if let url = URL(string: urlString) {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Private Execution Helpers

    private func executeNewTask(query: String, app: AppModel) async {
        isRunningTask = true
        defer {
            isRunningTask = false
            activeTaskHandle = nil
        }

        if !clusterStatus.isFullyInstalled {
            error = "Install NVIDIA NOCA first before running autonomous desktop tasks."
            return
        }

        if !clusterStatus.isComputerRunning {
            await startControllers()
            guard clusterStatus.isComputerRunning else {
                return
            }
        }

        guard let resolved = await resolveRoleEndpoints(app: app) else {
            return
        }

        let taskID = "noca-\(Int(Date().timeIntervalSince1970))-\(String(UUID().uuidString.prefix(6)).lowercased())"
        let record = NOCATaskRecord(
            id: taskID,
            query: query,
            mode: config.executionMode,
            status: .running,
            autoApproveTools: config.autoApproveTools,
            modelLabel: resolved.displayLabel,
            events: [
                NOCATaskEvent(
                    sequence: 0,
                    kind: "task_started",
                    title: "Task started",
                    detail: "Model: \(resolved.displayLabel) · Mode: \(config.executionMode.displayName) · Approvals: \(config.autoApproveTools ? "Auto-approve" : "Ask before actions")"
                ),
            ]
        )
        tasks.insert(record, at: 0)
        selectedTaskID = taskID
        persistTasks()

        let outcome = await runner.runTask(
            taskID: taskID,
            query: query,
            config: config,
            defaultEndpoint: resolved.defaultEndpoint,
            roleOverrides: resolved.overrides,
            safetyGuard: .shared
        ) { [weak self] newEvents, liveStatus, pending in
            Task { @MainActor [weak self] in
                self?.mergeTaskUpdate(taskID: taskID, events: newEvents, status: liveStatus, pending: pending)
            }
        }

        finalizeTask(taskID: taskID, outcome: outcome)
        await rehydrateSelectedTaskFromStore()
    }

    private func resumeAfterApproval(
        taskID: String,
        requestID: String,
        approve: Bool,
        answer: String?,
        app: AppModel
    ) async {
        isRunningTask = true
        defer {
            isRunningTask = false
            activeTaskHandle = nil
        }

        guard let resolved = await resolveRoleEndpoints(app: app) else {
            return
        }

        let outcome = await runner.respondAndResume(
            taskID: taskID,
            requestID: requestID,
            approve: approve,
            answer: answer,
            config: config,
            defaultEndpoint: resolved.defaultEndpoint,
            roleOverrides: resolved.overrides,
            safetyGuard: .shared
        ) { [weak self] newEvents, liveStatus, pending in
            Task { @MainActor [weak self] in
                self?.mergeTaskUpdate(taskID: taskID, events: newEvents, status: liveStatus, pending: pending)
            }
        }

        finalizeTask(taskID: taskID, outcome: outcome)
        await rehydrateSelectedTaskFromStore()
    }

    private func resolveRoleEndpoints(
        app: AppModel
    ) async -> (defaultEndpoint: NOCARoleEndpoint, overrides: [NOCARoleEndpoint], displayLabel: String)? {
        guard let primaryTarget = primaryRouteTarget else {
            error = "Choose a Local Engine, OpenRouter, or MaiaChat Cloud model before running a NOCA task."
            return nil
        }

        do {
            let primaryLocal = try await app.studioStore.resolveEndpoint(for: primaryTarget, app: app)
            guard let defaultRole = NOCAAgentConfigBuilder.makeRoleEndpoint(role: .default, from: primaryLocal) else {
                error = "NOCA requires an OpenAI-compatible HTTP endpoint (Local Engine, OpenRouter, or MaiaChat Cloud API). Direct CLI subscriptions like Claude/Codex CLI can control your Mac via Code Studio's computer_* tools instead."
                return nil
            }

            var overrides: [NOCARoleEndpoint] = []
            let optionalPairs: [(NOCAModelRole, StudioRouteTarget?)] = [
                (.planner, plannerRouteTarget),
                (.computerUse, routeTarget(from: config.computerRoute)),
                (.browserUse, routeTarget(from: config.browserRoute)),
                (.vision, visionRouteTarget),
            ]
            for (role, maybeTarget) in optionalPairs {
                if let t = maybeTarget,
                   let ep = try? await app.studioStore.resolveEndpoint(for: t, app: app),
                   let mapped = NOCAAgentConfigBuilder.makeRoleEndpoint(role: role, from: ep) {
                    overrides.append(mapped)
                }
            }

            return (defaultRole, overrides, primaryTarget.shortLabel)
        } catch {
            self.error = "Could not resolve model endpoint: \(error.localizedDescription)"
            return nil
        }
    }

    private func mergeTaskUpdate(
        taskID: String,
        events: [NOCATaskEvent],
        status: NOCATaskStatus?,
        pending: NOCAPendingApproval?
    ) {
        guard let idx = tasks.firstIndex(where: { $0.id == taskID }) else { return }
        if !events.isEmpty {
            let existingIDs = Set(tasks[idx].events.map(\.id))
            for ev in events where !existingIDs.contains(ev.id) {
                tasks[idx].events.append(ev)
            }
        }
        if let status {
            tasks[idx].status = status
        }
        if let pending {
            tasks[idx].pendingApproval = pending
        }
        tasks[idx].updatedAt = Date()
        persistTasks()
    }

    private func finalizeTask(
        taskID: String,
        outcome: (status: NOCATaskStatus, finalAnswer: String?, errorMessage: String?)
    ) {
        guard let idx = tasks.firstIndex(where: { $0.id == taskID }) else { return }
        tasks[idx].status = outcome.status
        if let ans = outcome.finalAnswer, !ans.isEmpty {
            tasks[idx].finalAnswer = ans
        }
        if let err = outcome.errorMessage, !err.isEmpty {
            tasks[idx].errorMessage = err
            self.error = err
        }
        tasks[idx].updatedAt = Date()
        persistTasks()
    }

    private func routeTarget(from ref: NOCAModelRouteRef?) -> StudioRouteTarget? {
        guard let ref else { return nil }
        return StudioRouteTarget.fromPersisted(
            endpointID: ref.endpointID,
            provider: ref.provider,
            modelID: ref.modelID,
            label: ref.label
        )
    }

    private func persistConfig() {
        if let data = try? JSONEncoder().encode(config) {
            UserDefaults.standard.set(data, forKey: Self.configDefaultsKey)
        }
    }

    private static func loadPersistedConfig() -> NOCAConfig {
        guard let data = UserDefaults.standard.data(forKey: configDefaultsKey),
              let decoded = try? JSONDecoder().decode(NOCAConfig.self, from: data) else {
            return NOCAConfig()
        }
        return decoded
    }

    private func persistTasks() {
        let capped = Array(tasks.prefix(30))
        if let data = try? JSONEncoder().encode(capped) {
            UserDefaults.standard.set(data, forKey: Self.tasksDefaultsKey)
        }
    }

    private static func loadPersistedTasks() -> [NOCATaskRecord] {
        guard let data = UserDefaults.standard.data(forKey: tasksDefaultsKey),
              let decoded = try? JSONDecoder().decode([NOCATaskRecord].self, from: data) else {
            return []
        }
        return decoded
    }
}

import AppKit
import AVFoundation
import MaiaCore
import Observation
import SwiftUI

extension AppAppearance {
    var title: String {
        switch self {
        case .system: "System"
        case .dark: "Dark"
        case .light: "Light"
        }
    }

    var iconName: String {
        switch self {
        case .system: "circle.lefthalf.filled"
        case .dark: "moon.fill"
        case .light: "sun.max.fill"
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .dark: NSAppearance(named: .darkAqua)
        case .light: NSAppearance(named: .aqua)
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .dark: .dark
        case .light: .light
        }
    }
}

/// Everything the windows share: local Apple Silicon engine & coding studio state,
/// plus optional MaiaChat Cloud account, agents, rooms, chats, models, API keys,
/// subscriptions, local Mac bridge, harnesses, routines and activity.
@Observable @MainActor
final class AppModel {
    private static let localModeKey = "com.maiachat.mac.localStudioMode"

    private(set) var api: APIClient
    private(set) var signedIn: Bool
    /// Standalone Local Studio Mode allows using Local Engines & Code Studio with zero cloud auth.
    private(set) var localMode: Bool
    var appearance: AppAppearance {
        get { studioStore.presentation.display.mode }
        set { studioStore.presentation.display.mode = newValue }
    }
    /// Pending Google OAuth PKCE verifier so system-browser `maiachat://` fallback callbacks can finish sign-in.
    var pendingGooglePKCEVerifier: String?
    /// Opens the Sign In sheet on MainWindow from Local Studio when the user wants to connect MaiaChat Cloud.
    var presentingSignIn = false
    /// Opens the Sign In sheet directly on SettingsView so it never appears behind the Settings window.
    var presentingSettingsSignIn = false
    /// Broadcast / YouTube Clean Mode (⌘⇧B): masks personal paths/emails/key hints and boosts HUD legibility.
    var broadcastCleanMode: Bool {
        get { studioStore.presentation.broadcastCleanMode }
        set { studioStore.presentation.broadcastCleanMode = newValue }
    }
    var recordingMode: Bool {
        get { studioStore.presentation.recordingMode }
        set {
            studioStore.presentation.recordingMode = newValue
            updateDockBadge()
        }
    }
    private(set) var me: Me?
    private(set) var bots: [Bot] = []
    private(set) var rooms: [Room] = []
    private(set) var presets: [Preset] = []
    private(set) var teams: [TeamTemplate] = []
    private(set) var conversations: [Conversation] = []
    private(set) var catalog = ModelCatalog()
    private(set) var apiKeys: [APIKeyRecord] = []
    private(set) var externalAPIKeys: [ExternalAPIKeyRecord] = []
    private(set) var cloudWallet: CloudWalletSummary?
    private(set) var cloudGatewayModels: [CloudGatewayModel] = []
    private(set) var openRouterModels: [OpenRouterModel] = []
    private(set) var hasStandaloneOpenRouterKey = false
    private(set) var openRouterKeyNeedsUnlock = false
    private(set) var providerConnections = ProviderConnectionsPage()
    private(set) var providerUsage: ProviderUsagePage?
    private(set) var pairedDevices: [PairedDevice] = []
    private(set) var deviceStepUp: DeviceStepUpState?
    private(set) var harnessCatalog = HarnessCatalogPage()
    private(set) var director = DirectorState()
    private(set) var notifications: [AppNotification] = []
    private(set) var approvals: [Approval] = []
    private(set) var routines: [Routine] = []
    private(set) var offline = false
    private(set) var lastConnectionError: String?
    private(set) var recentModels: [String]
    /// An approval opened from a notification or the Activity list, shown as a sheet.
    var reviewing: Approval?
    /// A short message shown at the bottom of the main window.
    var message: String?
    /// Where a notification click, Dock, or Local Studio action asked the main window to go.
    var pendingSelection: SidebarItem?
    /// Which tab Settings should display when opened.
    var selectedSettingsTab: SettingsTab = .account
    /// The chat behind the menu-bar and ⌥Space quick ask.
    private(set) var quickAsk: ChatModel
    /// Manages the local Device Bridge & 13-engine detection on this Mac.
    let bridge = MacBridgeManager()
    /// Manages all 13 Apple Silicon local engines, model library, UMA telemetry, and updater.
    let engineStore = LocalEngineStore()
    /// Manages the 3-pane Code Studio, local agent loops, git diffs, and embedded terminal.
    let studioStore = WorkspaceStudioStore()
    /// Manages Archon — the top-level autonomous command orchestrator across all concurrent coding threads.
    let archonStore = ArchonStore()
    /// Manages native macOS Computer Control powered by NVIDIA NOCA (`127.0.0.1:18800/18801`).
    let nocaStore = NOCAStore()
    /// Manages paid Google Colab GPU runtimes, loopback SSH tunnel, model caching, and idle protection.
    let colabStore = ColabStore()
    /// Manages portable plugins (`~/.maiachat/plugins/` & workspace `.maiachat/plugins/`).
    let pluginManager = PluginManager()
    private(set) var installedPlugins: [InstalledPlugin] = []
    @ObservationIgnored lazy var mediaStore = MediaStudioStore(engines: engineStore, studio: studioStore)

    @ObservationIgnored lazy var localAPI: LocalAPIServer? = {
        let file = URL.applicationSupportDirectory.appending(path: "MaiaChat/LocalAPI/keys.json")
        guard let keys = try? LocalAPIKeys(file: file) else { return nil }
        let inference = StudioAPIInference(engines: engineStore, media: mediaStore, studio: studioStore) { [weak self] in
            guard let self, self.hasStandaloneOpenRouterKey else { return [] }
            return self.openRouterModels
        }
        return LocalAPIServer(keys: keys, inference: inference)
    }()

    @ObservationIgnored var openWindow: OpenWindowAction?
    @ObservationIgnored var openSettingsAction: (() -> Void)?
    @ObservationIgnored let notifier = Notifier()
    @ObservationIgnored let hotKey = HotKey()
    @ObservationIgnored private let speech = AVSpeechSynthesizer()
    @ObservationIgnored private var chats: [String: ChatModel] = [:]
    @ObservationIgnored private var pollTask: Task<Void, Never>?

    init() {
        let localOnlyOverride = Self.isLocalOnlyLaunch
        let api = Self.makeClient(server: Self.savedServer, skipSessionRestore: localOnlyOverride)
        self.api = api
        signedIn = localOnlyOverride ? false : api.signedIn
        localMode = localOnlyOverride || UserDefaults.standard.bool(forKey: Self.localModeKey)
        if localOnlyOverride {
            hasStandaloneOpenRouterKey = false
            openRouterKeyNeedsUnlock = false
        } else {
            switch OpenRouterKeyStore().loadDetailed(allowInteraction: false) {
            case .found:
                hasStandaloneOpenRouterKey = true
                openRouterKeyNeedsUnlock = false
            case .interactionRequired:
                hasStandaloneOpenRouterKey = false
                openRouterKeyNeedsUnlock = true
            case .notFound:
                hasStandaloneOpenRouterKey = false
                openRouterKeyNeedsUnlock = false
            }
        }
        recentModels = UserDefaults.standard.stringArray(forKey: "recentModels") ?? []
        quickAsk = ChatModel(api: api, conversationId: nil, agent: .maia, model: nil)
        quickAsk.app = self
        api.onSessionLost = { [weak self] in self?.signedOut(resetServer: false) }

        applyAppearance()
        engineStore.startBackgroundMonitoring()
        archonStore.configure(app: self)
        nocaStore.configure(app: self)
        colabStore.configure(app: self)
        applyLaunchDestinationOverrides()
        Task { [weak self] in
            guard let self else { return }
            await self.studioStore.loadRecentWorkspaces()
            self.reloadPlugins()
            await self.bridge.scan(autoStartIfPaired: self.signedIn)
        }
        if signedIn { start() }
    }

    static var isLocalOnlyLaunch: Bool {
        ProcessInfo.processInfo.environment["MAIACHAT_LOCAL_ONLY"] == "1"
            || CommandLine.arguments.contains("--local-studio")
    }

    private func applyLaunchDestinationOverrides() {
        let args = CommandLine.arguments
        if args.contains("--open-archon") {
            pendingSelection = .archon
        }
        if args.contains("--open-computer-use") || args.contains("--open-noca") {
            pendingSelection = .computerUse
        }
        if args.contains("--open-colab") {
            pendingSelection = .googleColab
        }
        if let tabArg = args.first(where: { $0.hasPrefix("--archon-tab=") }) {
            let value = String(tabArg.dropFirst("--archon-tab=".count)).lowercased()
            switch value {
            case "receipts", "logs": archonStore.activeTabRawValue = "Receipts"
            case "policies", "learnings": archonStore.activeTabRawValue = "Policies"
            case "sessions": archonStore.activeTabRawValue = "Sessions"
            default: archonStore.activeTabRawValue = "Command"
            }
            pendingSelection = .archon
        }
        if args.contains("--archon-settings") {
            pendingSelection = .archon
            archonStore.presentingSettings = true
        }
    }

    func toggleBroadcastCleanMode() {
        broadcastCleanMode.toggle()
    }

    func applyAppearance() {
        NSApp?.appearance = appearance.nsAppearance
    }

    func toggleDarkMode() {
        let dark = NSApp?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        studioStore.presentation.display.toggleDarkMode(systemIsDark: dark)
    }

    func redactedDiagnostic(_ text: String) -> String {
        studioStore.presentation.privacy.diagnostic(text)
    }

    func redactedPath(_ path: String) -> String {
        guard broadcastCleanMode else { return path }
        let repoName = URL(fileURLWithPath: path).lastPathComponent
        if !repoName.isEmpty {
            return "~/Workspace/\(repoName)"
        }
        return "~/Workspace"
    }

    func redactedEmail(_ email: String?) -> String {
        guard let email, !email.isEmpty else { return "Your account" }
        return broadcastCleanMode ? "Private account" : email
    }

    // MARK: Derived state

    var isWorkspaceOpen: Bool { signedIn || localMode }
    var advanced: Bool { me?.advanced == true }
    /// Maia is the plain chat, unless the user hired the "chief" preset as a bot.
    var maiaBot: Bot? { bots.first(where: \.isMaia) }
    var agents: [Bot] { bots.filter { !$0.isMaia } }
    var unread: Int { notifications.count { !$0.read } }
    var server: String { api.baseURL.absoluteString }
    var isCustomServer: Bool { api.baseURL != Self.defaultServer }

    func enterLocalStudio(destination: SidebarItem = .localEngines) {
        localMode = true
        UserDefaults.standard.set(true, forKey: Self.localModeKey)
        presentingSignIn = false
        pendingSelection = destination
        engineStore.startBackgroundMonitoring()
    }

    func openInCodeStudio(engineID: EngineID, modelID: String?) {
        studioStore.selectEngineAndModel(engineID: engineID, modelID: modelID)
        pendingSelection = .codeStudio
    }

    func openSettings(tab: SettingsTab = .account) {
        selectedSettingsTab = tab
        if let openSettingsAction {
            openSettingsAction()
        } else {
            NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
        }
        NSApp.activate()
    }

    func approval(for conversationId: String?) -> Approval? {
        approvals.first { $0.conversationId != nil && $0.conversationId == conversationId }
    }

    func status(of bot: Bot?) -> AgentAvatar.Status {
        let conversationId = bot?.conversationId
        if approval(for: conversationId) != nil { return .needsYou }
        if let conversationId, chats["conv:\(conversationId)"]?.streaming == true { return .working }
        return .idle
    }

    /// Normal: the recommended model and the last few used. Advanced: every usable model.
    var pickerModels: [ModelCatalog.Model] { catalog.picker(advanced: advanced, recent: recentModels) }

    func defaultModel(for bot: Bot? = nil) -> String? {
        let usable = Set(catalog.usable.map(\.id))
        if let id = bot?.modelId, usable.contains(id) { return id }
        return recentModels.first(where: usable.contains) ?? catalog.defaultModel?.id
    }

    func rememberModel(_ id: String) {
        recentModels = Array(([id] + recentModels.filter { $0 != id }).prefix(5))
        UserDefaults.standard.set(recentModels, forKey: "recentModels")
    }

    // MARK: Chats

    /// One model per conversation, shared by every window that shows it.
    func chat(for item: SidebarItem, draft: UUID) -> ChatModel? {
        switch item {
        case .archon, .plugins, .localEngines, .googleColab, .codeStudio, .mediaStudio, .computerUse, .session, .project, .cloudProject, .harnesses, .routines, .activity:
            nil
        case .maia: maiaBot.map(chat(bot:)) ?? chat(for: .newChat, draft: draft)
        case .newChat: chat(key: "draft:\(draft)", conversationId: nil, agent: .maia, model: defaultModel())
        case .agent(let id): bots.first { $0.id == id }.map(chat(bot:))
        case .room(let conversationId): rooms.first { $0.conversationId == conversationId }.map(chat(room:))
            ?? chat(conversationId: conversationId)
        case .chat(let id): chat(conversationId: id)
        }
    }

    func chat(for route: ChatRoute) -> ChatModel? {
        if let botId = route.botId { return bots.first { $0.id == botId }.map(chat(bot:)) }
        return route.conversationId.map(chat(conversationId:))
    }

    func chat(bot: Bot) -> ChatModel {
        chat(key: "conv:\(bot.conversationId)", conversationId: bot.conversationId,
             agent: AgentRef(name: bot.name, emoji: bot.profile?.emoji, color: bot.profile?.color, botId: bot.id),
             model: defaultModel(for: bot))
    }

    func chat(room: Room) -> ChatModel {
        let leadBot = bots.first { $0.id == room.room?.leadAgentId }
        return chat(key: "conv:\(room.conversationId)", conversationId: room.conversationId,
                    agent: AgentRef(name: room.name, emoji: room.emoji, color: room.color, botId: leadBot?.id, isRoom: true),
                    model: defaultModel(for: leadBot))
    }

    func chat(conversationId: String) -> ChatModel {
        if let bot = bots.first(where: { $0.conversationId == conversationId }) { return chat(bot: bot) }
        if let room = rooms.first(where: { $0.conversationId == conversationId }) { return chat(room: room) }
        return chat(key: "conv:\(conversationId)", conversationId: conversationId, agent: .maia, model: defaultModel())
    }

    private func chat(key: String, conversationId: String?, agent: AgentRef, model: String?) -> ChatModel {
        if let open = chats[key] { return open }
        let chat = ChatModel(api: api, conversationId: conversationId, agent: agent, model: model)
        chat.app = self
        chats[key] = chat
        return chat
    }

    /// A draft became a real conversation: later lookups by id must find the same model.
    func conversationCreated(_ id: String, by chat: ChatModel) {
        chats["conv:\(id)"] = chat
        Task { await loadConversations() }
    }

    func chatFinished() {
        Task {
            await loadConversations()
            await loadBots()
        }
    }

    /// Brings a main window forward on `item`, opening one if they were all closed.
    func show(_ item: SidebarItem) {
        pendingSelection = item
        NSApp.activate()
        let open = NSApp.windows.contains { $0.isVisible && $0.identifier?.rawValue.hasPrefix("main") == true }
        if !open { openWindow?(id: "main") }
    }

    /// The floating Quick Ask window, from ⌥Space, the Dock or the Services menu.
    func showQuickAsk() {
        NSApp.activate()
        openWindow?(id: "quick-ask")
    }

    func preset(for bot: Bot) -> Preset? {
        presets.first { $0.key == bot.profile?.presetKey }
    }

    func newQuickAsk() {
        quickAsk = ChatModel(api: api, conversationId: nil, agent: .maia, model: defaultModel())
        quickAsk.app = self
    }

    func search(_ query: String) async throws -> [SearchHit] {
        let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(.init(charactersIn: "&+=#"))) ?? query
        let page: SearchHit.Page = try await api.get("/api/conversations/search?q=\(encoded)&limit=30")
        return page.results
    }

    func readAloud(_ text: String) {
        if speech.isSpeaking {
            speech.stopSpeaking(at: .immediate)
            return
        }
        speech.speak(AVSpeechUtterance(string: text))
    }

    // MARK: Loading

    func refresh() async {
        guard signedIn else { return }
        lastConnectionError = nil
        do {
            me = try await api.get("/api/native/v1/me", cache: true)
        } catch let error as APIError where error.status == 404 {
            me = nil
        } catch {
            lastConnectionError = error.localizedDescription
            message = "Can't reach \(api.serverLabel): \(error.localizedDescription)"
        }
        await loadModels(refresh: false)
        await loadCloudCredits()
        await loadBots()
        await loadConversations()
        await loadRoutines()
        await loadActivity()
        await studioStore.refreshCloudTasks(api: api)
        offline = api.offline
        if quickAsk.model == nil { quickAsk.model = defaultModel() }
    }

    func loadModels(refresh: Bool = false) async {
        let path = refresh ? "/api/models?refresh=true" : "/api/models"
        if let models: ModelCatalog = try? await api.get(path, cache: !refresh) {
            catalog = models
        }
    }

    func loadCloudCredits() async {
        guard signedIn else {
            cloudWallet = nil
            cloudGatewayModels = []
            return
        }
        let cachedGatewayKey = MaiaStudioKeyStore().load()
        async let walletTask = try? api.fetchCloudWallet()
        async let catalogTask = try? api.fetchCloudGatewayModels(apiKey: cachedGatewayKey)
        let (wallet, models) = await (walletTask, catalogTask)
        if let wallet {
            cloudWallet = wallet
        }
        if let models {
            cloudGatewayModels = models.filter(\.isChatCapable)
        }
    }

    func cloudTopUpURL(amountUSD: Int = 10) -> URL {
        CloudWalletSummary.topUpURL(baseURL: api.baseURL, amountUSD: amountUSD)
    }

    func selectCloudBurstModel(modelID: String, displayName: String) {
        studioStore.primaryRoute = .maiaCloudProvider(
            providerKey: "maiachat-cloud",
            providerName: "MaiaChat Cloud",
            modelID: modelID,
            displayName: displayName
        )
        pendingSelection = .codeStudio
    }

    func reloadPlugins() {
        installedPlugins = pluginManager.listInstalledPlugins(workspaceURL: studioStore.workspaceURL)
    }

    var activePluginCapabilities: PluginCapabilitySummary {
        pluginManager.activeCapabilities(workspaceURL: studioStore.workspaceURL)
    }

    func loadBots() async {
        guard let page: Bot.Page = try? await api.get("/api/bots", cache: true) else { return }
        bots = page.bots
        rooms = page.rooms ?? []
        presets = page.presets ?? []
        teams = page.teams ?? []
    }

    func loadConversations() async {
        guard let page: Conversation.Page = try? await api.get("/api/conversations?limit=50&offset=0", cache: true) else { return }
        conversations = page.conversations
    }

    func loadRoutines() async {
        guard let page: Routine.Page = try? await api.get("/api/scheduled-tasks", cache: true) else { return }
        routines = page.tasks
    }

    func loadActivity() async {
        if let page: AppNotification.Page = try? await api.get("/api/notifications", cache: true) { notifications = page.notifications }
        if let page: Approval.Page = try? await api.get("/api/command-approvals?status=pending") { approvals = page.approvals }
        updateDockBadge()
    }

    private func updateDockBadge() {
        NSApp.dockTile.badgeLabel = recordingMode || approvals.isEmpty ? nil : "\(approvals.count)"
    }

    func loadAPIKeys() async {
        if let page: APIKeyRecord.Page = try? await api.get("/api/api-keys") {
            apiKeys = page.apiKeys
        }
        if let usage: ProviderUsagePage = try? await api.get("/api/provider-usage") {
            providerUsage = usage
        }
        await loadExternalAPIKeys()
    }

    func loadExternalAPIKeys() async {
        guard signedIn else { return }
        if let keys = try? await api.listExternalAPIKeys() {
            // Mirror Web ExternalApiKeysCard: exclude MCP-only keys (`mcp:*` scopes) from general API keys list.
            externalAPIKeys = keys.filter { key in
                !key.scopes.contains { $0.hasPrefix("mcp:") }
            }
        }
    }

    func createExternalAPIKey(name: String, scopes: [String]? = nil) async throws -> CreatedExternalAPIKey {
        let created = try await api.createExternalAPIKey(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            scopes: scopes ?? ExternalAPIKeyRecord.defaultInferenceScopes
        )
        await loadExternalAPIKeys()
        return created
    }

    func revokeExternalAPIKey(_ key: ExternalAPIKeyRecord) async throws {
        try await api.revokeExternalAPIKey(id: key.id)
        await loadExternalAPIKeys()
    }

    /// Returns a cached `maia_sk_...` Code Studio key from Keychain, or mints a scoped `"MaiaChat Code Studio"`
    /// key when signed in so Cloud Providers & Cloud Subscriptions execute with full OpenAI tool calling.
    func ensureStudioExternalAPIKey() async -> String? {
        let store = MaiaStudioKeyStore()
        if let cached = store.load(allowInteraction: false), cached.hasPrefix("maia_sk_") {
            return cached
        }
        guard signedIn else { return nil }
        do {
            let created = try await createExternalAPIKey(
                name: "MaiaChat Code Studio",
                scopes: ExternalAPIKeyRecord.defaultInferenceScopes
            )
            try? store.save(created.key)
            return created.key
        } catch {
            return nil
        }
    }

    func refreshStandaloneOpenRouterKeyStatus() {
        switch OpenRouterKeyStore().loadDetailed(allowInteraction: false) {
        case .found:
            hasStandaloneOpenRouterKey = true
            openRouterKeyNeedsUnlock = false
        case .interactionRequired:
            hasStandaloneOpenRouterKey = false
            openRouterKeyNeedsUnlock = true
        case .notFound:
            hasStandaloneOpenRouterKey = false
            openRouterKeyNeedsUnlock = false
        }
    }

    @discardableResult
    func unlockStandaloneOpenRouterKey() -> Bool {
        switch OpenRouterKeyStore().loadDetailed(allowInteraction: true) {
        case .found:
            hasStandaloneOpenRouterKey = true
            openRouterKeyNeedsUnlock = false
            Task { await loadOpenRouterModels(force: true) }
            return true
        case .interactionRequired:
            hasStandaloneOpenRouterKey = false
            openRouterKeyNeedsUnlock = true
            return false
        case .notFound:
            hasStandaloneOpenRouterKey = false
            openRouterKeyNeedsUnlock = false
            return false
        }
    }

    func loadStandaloneOpenRouterKey() -> String? {
        OpenRouterKeyStore().load(allowInteraction: false)
    }

    func saveStandaloneOpenRouterKey(_ key: String) throws {
        try OpenRouterKeyStore().save(key)
        refreshStandaloneOpenRouterKeyStatus()
    }

    func clearStandaloneOpenRouterKey() {
        OpenRouterKeyStore().clear()
        refreshStandaloneOpenRouterKeyStatus()
    }

    func loadOpenRouterModels(force: Bool = false) async {
        if !force && !openRouterModels.isEmpty { return }
        let key = OpenRouterKeyStore().load()
        if let fetched = try? await studioStore.directClient.fetchOpenRouterModels(apiKey: key) {
            openRouterModels = fetched
        }
    }

    func loadProviderConnections() async {
        if let page: ProviderConnectionsPage = try? await api.get("/api/provider-connections") {
            providerConnections = page
        }
    }

    func loadDeviceAccess() async {
        let model = defaultModel() ?? "lmstudio-link/status"
        let encoded = model.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? model
        if let response: DeviceAccessResponse = try? await api.get("/api/device-access?modelId=\(encoded)") {
            pairedDevices = response.devices
            deviceStepUp = response.stepUp
        }
    }

    func loadHarnessesAndDirector() async {
        if let catalog: HarnessCatalogPage = try? await api.get("/api/coding-sessions/harnesses") {
            harnessCatalog = catalog
        }
        if let envelope: DirectorState.Envelope = try? await api.get("/api/director") {
            director = envelope.director
        }
    }

    private func start() {
        Task {
            await refresh()
            await bridge.scan(autoStartIfPaired: true)
        }
        pollTask?.cancel()
        pollTask = Task { await poll() }
    }

    /// While the app runs, new routine results and approvals become macOS notifications.
    private func poll() async {
        await notifier.requestPermission()
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(60))
            guard !Task.isCancelled, signedIn else { return }
            await loadActivity()
            await loadRoutines()
            if !studioStore.cloudProjects.isEmpty || studioStore.executionTarget == .maiaCloud || !studioStore.cloudTasks.isEmpty {
                await studioStore.refreshCloudTasks(api: api)
            }
            notifier.post(notifications: notifications, approvals: approvals, silent: recordingMode)
        }
    }

    // MARK: Agents & Rooms

    func hire(_ preset: Preset) async throws -> Bot {
        let envelope: Bot.Envelope = try await api.send("POST", "/api/bots", body: [
            "name": preset.name,
            "presetKey": preset.key,
        ])
        await loadBots()
        return bots.first { $0.id == envelope.bot.id } ?? envelope.bot
    }

    func createAgent(
        name: String, emoji: String, color: String, role: String,
        tagline: String, personality: String, modelId: String?, mode: String,
        tools: [String], memory: Bool
    ) async throws -> Bot {
        var body: [String: Any] = [
            "name": name.trimmingCharacters(in: .whitespacesAndNewlines),
            "emoji": emoji.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "🤖" : emoji,
            "color": color,
            "role": role,
            "tagline": tagline.trimmingCharacters(in: .whitespacesAndNewlines),
            "personality": personality.trimmingCharacters(in: .whitespacesAndNewlines),
            "mode": mode,
            "tools": tools,
            "memory": memory,
        ]
        if let modelId, !modelId.isEmpty { body["modelId"] = modelId }
        let envelope: Bot.Envelope = try await api.send("POST", "/api/bots", body: body)
        await loadBots()
        return bots.first { $0.id == envelope.bot.id } ?? envelope.bot
    }

    func updateAgent(
        _ bot: Bot, name: String, emoji: String, color: String, role: String,
        tagline: String, personality: String, modelId: String?, mode: String,
        tools: [String], memory: Bool, pinned: Bool
    ) async throws -> Bot {
        var body: [String: Any] = [
            "name": name.trimmingCharacters(in: .whitespacesAndNewlines),
            "emoji": emoji.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "🤖" : emoji,
            "color": color,
            "role": role,
            "tagline": tagline.trimmingCharacters(in: .whitespacesAndNewlines),
            "personality": personality.trimmingCharacters(in: .whitespacesAndNewlines),
            "mode": mode,
            "tools": tools,
            "memory": memory,
            "pinned": pinned,
        ]
        if let modelId, !modelId.isEmpty { body["modelId"] = modelId }
        let envelope: Bot.Envelope = try await api.send("PATCH", "/api/bots/\(bot.id)", body: body)
        chats.removeValue(forKey: "conv:\(bot.conversationId)")
        await loadBots()
        return bots.first { $0.id == envelope.bot.id } ?? envelope.bot
    }

    func togglePinAgent(_ bot: Bot) async {
        do {
            try await api.sendRaw("PATCH", "/api/bots/\(bot.id)", body: ["pinned": !bot.isPinned])
            await loadBots()
        } catch {
            message = "Couldn't update \(bot.name): \(error.localizedDescription)"
        }
    }

    func deleteAgent(_ bot: Bot) async {
        do {
            try await api.delete("/api/bots/\(bot.id)")
            chats.removeValue(forKey: "conv:\(bot.conversationId)")
            await loadBots()
            message = "Removed \(bot.name)."
        } catch {
            message = "Couldn't remove \(bot.name): \(error.localizedDescription)"
        }
    }

    func createRoom(name: String, emoji: String, color: String, memberIds: [String], leadId: String?, routing: String) async throws -> String {
        struct CreatedRoom: Decodable { let conversationId: String }
        var body: [String: Any] = [
            "name": name.trimmingCharacters(in: .whitespacesAndNewlines),
            "emoji": emoji.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "💬" : emoji,
            "color": color,
            "memberAgentIds": memberIds,
            "routing": routing,
        ]
        if let leadId, !leadId.isEmpty { body["leadAgentId"] = leadId }
        let created: CreatedRoom = try await api.send("POST", "/api/bots/rooms", body: body)
        await loadBots()
        return created.conversationId
    }

    func deleteRoom(_ room: Room) async {
        do {
            try await api.delete("/api/bots/rooms/\(room.conversationId)")
            chats.removeValue(forKey: "conv:\(room.conversationId)")
            await loadBots()
            message = "Deleted room \(room.name)."
        } catch {
            message = "Couldn't delete \(room.name): \(error.localizedDescription)"
        }
    }

    // MARK: Chats Management

    func renameConversation(_ conversation: Conversation, title: String) async {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            try await api.sendRaw("PATCH", "/api/conversations/\(conversation.id)", body: ["title": trimmed])
            await loadConversations()
        } catch {
            message = "Couldn't rename chat: \(error.localizedDescription)"
        }
    }

    func togglePinConversation(_ conversation: Conversation) async {
        do {
            try await api.sendRaw("PATCH", "/api/conversations/\(conversation.id)", body: ["isFavorite": !conversation.pinned])
            await loadConversations()
        } catch {
            message = "Couldn't update chat: \(error.localizedDescription)"
        }
    }

    var plainConversations: [Conversation] {
        let owned = Set(bots.map(\.conversationId) + rooms.map(\.conversationId))
        return conversations.filter { !owned.contains($0.id) }
    }

    func deleteConversation(_ conversation: Conversation) async {
        do {
            try await performConversationDelete(conversation)
            await loadConversations()
            message = "Deleted chat."
        } catch {
            message = "Couldn't delete chat: \(error.localizedDescription)"
        }
    }

    func deleteAllPlainConversations() async {
        let targets = plainConversations
        guard !targets.isEmpty else { return }
        var deleted = 0
        var failed = 0
        for conversation in targets {
            do {
                try await performConversationDelete(conversation)
                deleted += 1
            } catch {
                failed += 1
            }
        }
        await loadConversations()
        if failed == 0 {
            message = deleted == 1 ? "Cleared 1 chat." : "Cleared \(deleted) chats."
        } else if deleted > 0 {
            message = "Cleared \(deleted) chats (\(failed) failed)."
        } else {
            message = "Couldn't clear chats."
        }
    }

    private func performConversationDelete(_ conversation: Conversation) async throws {
        try await api.delete("/api/conversations/\(conversation.id)")
        chats.removeValue(forKey: "conv:\(conversation.id)")
    }

    // MARK: API Keys, Subscriptions & Local Mac Bridge

    func validateAPIKey(provider: String, apiKey: String) async throws -> APIKeyRecord.ValidationReply {
        try await api.send("POST", "/api/api-keys/validate", body: ["provider": provider, "apiKey": apiKey])
    }

    func saveAPIKey(provider: String, apiKey: String, label: String?) async throws {
        var body: [String: Any] = ["provider": provider, "apiKey": apiKey, "mode": "replace"]
        if let label, !label.trimmingCharacters(in: .whitespaces).isEmpty {
            body["label"] = label.trimmingCharacters(in: .whitespaces)
        }
        try await api.sendRaw("POST", "/api/api-keys", body: body)
        await loadAPIKeys()
        await loadModels(refresh: true)
    }

    func deleteAPIKey(_ key: APIKeyRecord) async throws {
        let encoded = key.id.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? key.id
        try await api.delete("/api/api-keys?id=\(encoded)")
        await loadAPIKeys()
        await loadModels(refresh: true)
    }

    func runProviderRuntime(provider: ProviderDefinition, operation: String) async throws -> ProviderRuntimeResponse {
        var body: [String: Any] = [
            "provider": provider.id,
            "operation": operation,
            "modelId": provider.runtimeModelId,
        ]
        if let profile = provider.profile { body["profile"] = profile }
        let reply: ProviderRuntimeResponse = try await api.send("POST", "/api/provider-connections/runtime", body: body)
        await loadProviderConnections()
        await loadModels(refresh: true)
        return reply
    }

    func disconnectProviderAccount(_ account: ProviderAccount) async throws {
        try await api.delete("/api/provider-connections", body: ["id": account.id])
        await loadProviderConnections()
        await loadModels(refresh: true)
    }

    func unlockDeviceControl(password: String?) async throws {
        var body: [String: Any] = [:]
        if let password, !password.isEmpty { body["password"] = password }
        try await api.sendRaw("POST", "/api/device-access/step-up", body: body)
        await loadDeviceAccess()
    }

    func createDevicePairingCode(allowAdmin: Bool = false) async throws -> DevicePairingCode {
        try await api.send("POST", "/api/device-access/pairing", body: ["allowAdmin": allowAdmin])
    }

    func downloadBridgeScript() async throws -> Data {
        guard let data = try await api.bytes("/api/device-access/bridge/download"), !data.isEmpty else {
            throw APIError(status: 503, message: "Device Bridge download wasn't available from the server.")
        }
        return data
    }

    /// Canonical backend paired-local-runtime status modelId for any Apple Silicon engine.
    static func canonicalPairedRuntimeStatusModelID(for engineID: EngineID) -> String {
        switch engineID {
        case .lmstudio:
            return "lmstudio-link/status"
        case .unsloth:
            return "paired-local-runtime/unsloth-studio/status"
        default:
            return "paired-local-runtime/\(engineID.rawValue)/status"
        }
    }

    /// Updates the user's shared Device Access policy in ONE `GET` + ONE `PATCH` (staying well within
    /// the 30/min rate limit and avoiding 31x revision churn) using canonical paired-runtime IDs.
    func enableDeviceAccessForLocalModels(deviceId: String, scopes: [String]) async throws {
        let liveEngine = engineStore.liveEngines.first
        let canonicalModelID = liveEngine.map { Self.canonicalPairedRuntimeStatusModelID(for: $0.id) } ?? "lmstudio-link/status"
        let encoded = canonicalModelID.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? canonicalModelID
        let current: DeviceAccessResponse = try await api.get("/api/device-access?modelId=\(encoded)")
        let body: [String: Any] = [
            "modelId": canonicalModelID,
            "enabled": true,
            "deviceId": deviceId,
            "scopes": scopes,
            "destructivePolicy": scopes.contains("shell") ? "ask" : "block",
            "revision": current.policy.revision,
        ]
        _ = try await api.sendRaw("PATCH", "/api/device-access", body: body)
        await loadDeviceAccess()
    }

    func revokePairedDevice(_ device: PairedDevice) async throws {
        try await api.delete("/api/device-access/devices/\(device.id)")
        await loadDeviceAccess()
    }

    // MARK: Harnesses & Director

    func createHarnessSession(harness: String, workspace: String, model: String?) async throws {
        var body: [String: Any] = [
            "action": "create",
            "requestId": "mac_\(UUID().uuidString.replacing("-", with: "").prefix(16))",
            "harness": harness,
            "workspace": workspace,
        ]
        if let model, !model.isEmpty { body["model"] = model }
        try await api.sendRaw("POST", "/api/coding-sessions/harnesses", body: body)
        await loadHarnessesAndDirector()
    }

    func promptHarnessSession(_ sessionId: String, text: String) async throws {
        try await api.sendRaw("POST", "/api/coding-sessions/harnesses", body: [
            "action": "prompt",
            "sessionId": sessionId,
            "requestId": "mac_\(UUID().uuidString.replacing("-", with: "").prefix(16))",
            "text": text,
        ])
        await loadHarnessesAndDirector()
    }

    func harnessAction(_ action: String, sessionId: String? = nil) async throws {
        var body: [String: Any] = ["action": action]
        if let sessionId { body["sessionId"] = sessionId }
        try await api.sendRaw("POST", "/api/coding-sessions/harnesses", body: body)
        await loadHarnessesAndDirector()
    }

    func updateDirector(enabled: Bool, intervalMinutes: Int) async throws {
        let envelope: DirectorState.Envelope = try await api.send("PUT", "/api/director", body: [
            "enabled": enabled,
            "intervalMinutes": intervalMinutes,
        ])
        director = envelope.director
    }

    func runDirectorNow() async throws -> String {
        let data = try await api.sendRaw("POST", "/api/director", body: [:])
        await loadHarnessesAndDirector()
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let reason = json["reason"] as? String { return reason }
            if let action = json["action"] as? String { return "Director finished: \(action)" }
        }
        return "Director check completed."
    }

    // MARK: Routines & Approvals

    func setEnabled(_ routine: Routine, _ enabled: Bool) async {
        do {
            try await api.sendRaw("PATCH", "/api/scheduled-tasks/\(routine.id)", body: ["isEnabled": enabled])
        } catch {
            message = "Couldn't change \(routine.name): \(error.localizedDescription)"
        }
        await loadRoutines()
    }

    func runNow(_ routine: Routine) async -> String {
        defer { Task { await loadRoutines() } }
        do {
            try await api.sendRaw("POST", "/api/scheduled-tasks/\(routine.id)", body: [:])
            return "\(routine.name) ran."
        } catch {
            return "\(routine.name) failed: \(error.localizedDescription)"
        }
    }

    func createRoutine(name: String, prompt: String, cron: String, modelId: String?) async throws {
        var body: [String: Any] = [
            "name": name, "prompt": prompt, "cron": cron, "timezone": TimeZone.current.identifier,
            "executionMode": "model", "isEnabled": true,
        ]
        if let modelId { body["modelId"] = modelId }
        try await api.sendRaw("POST", "/api/scheduled-tasks", body: body)
        await loadRoutines()
    }

    func updateRoutine(_ routine: Routine, name: String, prompt: String, cron: String, modelId: String?) async throws {
        var body: [String: Any] = [
            "name": name, "prompt": prompt, "cron": cron, "timezone": TimeZone.current.identifier,
        ]
        if let modelId { body["modelId"] = modelId }
        try await api.sendRaw("PATCH", "/api/scheduled-tasks/\(routine.id)", body: body)
        await loadRoutines()
    }

    func deleteRoutine(_ routine: Routine) async {
        do {
            try await api.delete("/api/scheduled-tasks/\(routine.id)")
            await loadRoutines()
            message = "Deleted routine \(routine.name)."
        } catch {
            message = "Couldn't delete \(routine.name): \(error.localizedDescription)"
        }
    }

    func decide(_ approval: Approval, approve: Bool) async {
        do {
            let decision: ApprovalDecision = try await api.send(
                "PATCH", "/api/command-approvals/\(approval.id)", body: ["action": approve ? "approve" : "deny"])
            message = decision.notice(approve: approve)
        } catch {
            message = "Couldn't send your answer: \(error.localizedDescription)"
        }
        await loadActivity()
    }

    /// The Deny button on an approval notification.
    func deny(approvalId: String) async {
        await loadActivity()
        if let approval = approvals.first(where: { $0.id == approvalId }) { await decide(approval, approve: false) }
    }

    func review(approvalId: String) async {
        await loadActivity()
        if let approval = approvals.first(where: { $0.id == approvalId }) {
            reviewing = approval
        } else {
            message = "That approval was already answered."
        }
    }

    func markRead(_ notification: AppNotification? = nil) async {
        let body: [String: Any] = notification.map { ["id": $0.id] } ?? ["markAllRead": true]
        do {
            try await api.sendRaw("PATCH", "/api/notifications", body: body)
        } catch {
            message = "Couldn't mark as read: \(error.localizedDescription)"
        }
        await loadActivity()
    }

    func setAdvanced(_ advanced: Bool) async {
        do {
            try await api.sendRaw("PATCH", "/api/user/preferences", body: ["experience": advanced ? "advanced" : "normal"])
            me = try await api.get("/api/native/v1/me", cache: true)
        } catch {
            message = "Couldn't change the experience: \(error.localizedDescription)"
        }
    }

    // MARK: Session

    func signIn(email: String, password: String, server: String) async throws {
        try switchServer(server)
        try await api.signIn(email: email, password: password)
        signedInNow()
    }

    func signInWithGoogle(code: String, verifier: String) async throws {
        try await api.exchangeGoogleCode(code, verifier: verifier)
        pendingGooglePKCEVerifier = nil
        signedInNow()
    }

    /// Exchanges a `maiachat://auth?code=...` callback delivered via system browser fallback.
    func handleAuthCallbackURL(_ url: URL) async {
        guard url.scheme?.lowercased() == "maiachat" else { return }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if let err = items.first(where: { $0.name == "error" })?.value, !err.isEmpty {
            pendingGooglePKCEVerifier = nil
            message = "Google sign-in failed: \(err)"
            bringMainWindowForward()
            return
        }
        guard let code = items.first(where: { $0.name == "code" })?.value, !code.isEmpty else { return }
        guard let verifier = pendingGooglePKCEVerifier, !verifier.isEmpty else {
            message = "Google sign-in session expired — try signing in again"
            bringMainWindowForward()
            return
        }
        pendingGooglePKCEVerifier = nil
        do {
            try await signInWithGoogle(code: code, verifier: verifier)
            bringMainWindowForward()
        } catch {
            message = "Google sign-in failed: \((error as? APIError)?.message ?? error.localizedDescription)"
            bringMainWindowForward()
        }
    }

    func bringMainWindowForward() {
        presentingSignIn = false
        presentingSettingsSignIn = false
        NSApp.activate()
        if let mainWindow = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }) {
            mainWindow.makeKeyAndOrderFront(nil)
        } else {
            openWindow?(id: "main")
        }
    }

    /// Google sign-in starts here, so the server field applies to it too.
    func googleStartURL(challenge: String, server: String) throws -> URL? {
        try switchServer(server)
        return api.googleStartURL(challenge: challenge)
    }

    func signOut(resetServer: Bool = true) async {
        await api.signOut()
        signedOut(resetServer: resetServer)
    }

    /// Resets a stale custom/localhost server back to https://maiachat.com and returns to Sign In.
    func resetToDefaultServer() {
        api.forget()
        UserDefaults.standard.removeObject(forKey: "server")
        api = Self.makeClient(server: Self.defaultServer)
        api.onSessionLost = { [weak self] in self?.signedOut(resetServer: false) }
        signedOut(resetServer: false)
    }

    private func signedInNow() {
        signedIn = true
        presentingSignIn = false
        presentingSettingsSignIn = false
        offline = false
        lastConnectionError = nil
        start()
    }

    private func signedOut(resetServer: Bool) {
        pollTask?.cancel()
        bridge.stop()
        signedIn = false
        offline = false
        lastConnectionError = nil
        me = nil
        bots = []
        rooms = []
        presets = []
        teams = []
        conversations = []
        catalog = ModelCatalog()
        apiKeys = []
        externalAPIKeys = []
        cloudWallet = nil
        cloudGatewayModels = []
        providerConnections = ProviderConnectionsPage()
        providerUsage = nil
        pairedDevices = []
        deviceStepUp = nil
        harnessCatalog = HarnessCatalogPage()
        routines = []
        notifications = []
        approvals = []
        chats = [:]
        studioStore.clearCloudRuntimeState()
        pendingGooglePKCEVerifier = nil
        MaiaStudioKeyStore().clear()
        if resetServer && api.baseURL != Self.defaultServer {
            UserDefaults.standard.removeObject(forKey: "server")
            api = Self.makeClient(server: Self.defaultServer)
            api.onSessionLost = { [weak self] in self?.signedOut(resetServer: false) }
        }
        newQuickAsk()
        NSApp.dockTile.badgeLabel = nil
    }

    private func switchServer(_ server: String) throws {
        guard let url = APIClient.serverURL(from: server) else {
            throw APIError(status: 0, message: "Enter a server address like https://maiachat.com. Plain http works only for localhost.")
        }
        guard url != api.baseURL else { return }
        api.forget()
        MaiaStudioKeyStore().clear()
        if url == Self.defaultServer {
            UserDefaults.standard.removeObject(forKey: "server")
        } else {
            UserDefaults.standard.set(url.absoluteString, forKey: "server")
        }
        api = Self.makeClient(server: url)
        api.onSessionLost = { [weak self] in self?.signedOut(resetServer: false) }
        chats = [:]
        newQuickAsk()
    }

    private static var savedServer: URL {
        UserDefaults.standard.string(forKey: "server").flatMap { URL(string: $0) } ?? defaultServer
    }

    static let defaultServer = URL(string: "https://maiachat.com") ?? URL(filePath: "/")

    private static func makeClient(server: URL, skipSessionRestore: Bool = false) -> APIClient {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        let store = skipSessionRestore ? nil : KeychainStore(service: KeychainStore.defaultService)
        return APIClient(baseURL: server, store: store,
                         userAgent: "MaiaChat-mac/\(version)", cacheDirectory: caches.appending(path: "com.maiachat.mac"))
    }
}

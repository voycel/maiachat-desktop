#if DEBUG
import AppKit
import MaiaCore
import SwiftUI

/// Debug builds only. With `MAIACHAT_TOUR_DIR` set, the app walks its main journeys and saves each
/// full window as a PNG (`cacheDisplay` requires neither Screen Recording nor Accessibility access).
///
/// Modes:
/// - **Local Studio Tour** (when `MAIACHAT_TOUR_MODE=local`, `MAIACHAT_LOCAL_ONLY=1`, or `MAIACHAT_TOUR_EMAIL` is unset):
///   Captures crisp 1440×900 PNGs of Local Engines (Dark & Light), ModelLoaderSheet, Code Studio
///   (using `MAIACHAT_TOUR_WORKSPACE` if set), Settings (API Keys & This Mac), and Broadcast Clean Mode.
/// - **Cloud Account Tour** (when `MAIACHAT_TOUR_EMAIL` + `MAIACHAT_TOUR_PASSWORD` are set):
///   Walks Cloud Sign-In, Maia Chat, Attachments, Quick Ask, Routines, Activity, Computer, and Settings.
@MainActor
enum Tour {
    private static var dir = URL(filePath: "/tmp")
    private static var prefix = ""

    static func startIfRequested(_ app: AppModel) {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["MAIACHAT_TOUR_DIR"], !path.isEmpty else { return }
        dir = URL(filePath: path)
        prefix = env["MAIACHAT_TOUR_PREFIX"] ?? ""
        Task {
            if env["MAIACHAT_TOUR_MODE"] == "colab" {
                await runColabTour(app)
                log("colab tour finished")
                NSApp.terminate(nil)
                return
            }
            let forceLocal = env["MAIACHAT_TOUR_MODE"] == "local"
                || env["MAIACHAT_LOCAL_ONLY"] == "1"
                || (env["MAIACHAT_TOUR_EMAIL"] == nil && !app.signedIn)
            if forceLocal {
                await runLocalStudioTour(app, env: env)
            } else {
                await runCloudTour(app, env: env)
            }
            log("tour finished")
            NSApp.terminate(nil)
        }
    }

    private static func runColabTour(_ app: AppModel) async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let savedAppearance = app.studioStore.presentation
        defer { app.studioStore.presentation = savedAppearance }

        app.appearance = .dark
        if !app.isWorkspaceOpen {
            app.enterLocalStudio(destination: .googleColab)
        } else {
            app.show(.googleColab)
        }
        await pause(1.2)
        if let win = main() {
            win.setContentSize(NSSize(width: 1440, height: 900))
            win.center()
            win.makeKeyAndOrderFront(nil)
        }
        await pause(1.2)
        shot(main(), "01_colab_studio_dark")

        // Preview connected G4 runtime + 5-minute idle countdown banner overlay
        app.colabStore.applyDebugTourPreviewState(showWarning: true)
        await pause(1.0)
        shot(main(), "02_colab_connected_warning_dark")

        // Route picker opened on Colab tab
        let pickerWin = await hosted(
            StudioRoutePickerPopover(
                title: "Select Model",
                selection: .googleColab(modelID: "Qwen/Qwen3-32B", displayName: "Qwen/Qwen3-32B"),
                onSelect: { _ in },
                onOpenHuggingFaceDownloader: {},
                dismiss: {}
            ).environment(app),
            "Route Picker",
            width: 470,
            height: 480
        )
        shot(pickerWin, "03_colab_route_picker_dark")
        pickerWin.close()

        // Light theme check
        app.appearance = .light
        await pause(1.0)
        shot(main(), "04_colab_connected_light")

        // Settings window on Google Colab tab
        app.appearance = .dark
        app.selectedSettingsTab = .googleColab
        let settingsWin = await hosted(SettingsView().environment(app), "Settings", width: 960, height: 660)
        shot(settingsWin, "05_settings_colab_tab")
        settingsWin.close()

        // Code Studio with narrow right dock + inline Terminal window + Chat mode + Computer Use scope menu + Sidebar
        app.show(.codeStudio)
        app.studioStore.rightInspectorVisible = true
        app.studioStore.rightInspectorWidth = 280
        app.studioStore.inspectorTab = .terminal
        await pause(1.2)
        shot(main(), "06_code_studio_terminal_narrow_dock")

        // Plugins tab with Open-Source Community Repositories
        app.show(.plugins)
        await pause(0.8)
        shot(main(), "07_plugins_community_repos")

        // Media Studio Hugging Face Model Downloader Sheet (Images + Uncensored/Standard)
        let mediaDlWin = await hosted(
            MediaModelDownloaderSheet(initialModality: .image, store: app.mediaStore).environment(app),
            "Download Media Models",
            width: 760,
            height: 640
        )
        shot(mediaDlWin, "08_media_downloader_sheet")
        mediaDlWin.close()
    }

    private static func runLocalStudioTour(_ app: AppModel, env: [String: String]) async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let savedAppearance = app.studioStore.presentation
        // Isolate tour workspace bookmarks so automated QA folders (e.g. qa_demo_app) never pollute UserDefaults.standard.
        app.studioStore.useIsolatedWorkspaceManager(defaultsSuiteName: "com.maiachat.mac.tour")
        app.appearance = .dark
        await pause(1.5)

        if !app.isWorkspaceOpen {
            app.enterLocalStudio(destination: .localEngines)
        } else {
            app.show(.localEngines)
        }
        await pause(1.0)
        if let win = main() {
            win.setContentSize(NSSize(width: 1440, height: 900))
            win.center()
            win.makeKeyAndOrderFront(nil)
        }

        // Wait for progressive local engine + internal SSD model scan to complete cleanly.
        _ = await until(20) { app.engineStore.lastScanDate != nil && !app.engineStore.isScanning }
        await pause(1.5)
        log("local scan done: \(app.engineStore.liveCount) live, \(app.engineStore.installedCount) installed, \(app.engineStore.models.count) models")
        shot(main(), "01_local_engines_dark")

        // ModelLoaderSheet with first chat-capable model with real disk size (showing UMA Fit Badge + acceleration presets)
        let sampleModel = app.engineStore.models.first(where: { $0.isChatCapable && !$0.isDraftModel && $0.sizeBytes > 0 })
            ?? app.engineStore.models.first(where: { $0.isChatCapable && !$0.isDraftModel })
            ?? app.engineStore.models.first
        let sampleEngineID = sampleModel?.preferredEngineID ?? app.engineStore.liveEngines.first?.id ?? .omlx
        let loaderWindow = await hosted(
            ModelLoaderSheet(initialModel: sampleModel, initialEngineID: sampleEngineID).environment(app),
            "Load Model",
            width: 580,
            height: 660
        )
        shot(loaderWindow, "02_model_loader_sheet")
        loaderWindow.close()

        // Code Studio (dark) with optional scratch git workspace
        app.show(.codeStudio)
        await pause(1.0)
        await app.studioStore.bootstrap(engineStore: app.engineStore)
        if let workspacePath = env["MAIACHAT_TOUR_WORKSPACE"], !workspacePath.isEmpty {
            let url = URL(fileURLWithPath: workspacePath, isDirectory: true)
            await app.studioStore.openWorkspace(url)
            await app.studioStore.refreshWorkspace()
            app.studioStore.inspectorTab = .diff
        }
        await pause(1.5)
        shot(main(), "03_code_studio_dark")

        // Broadcast Clean Mode (⌘⇧B) verification in Code Studio
        app.broadcastCleanMode = true
        await pause(1.0)
        shot(main(), "06_broadcast_clean_mode")
        app.broadcastCleanMode = false

        // New Project Sheet with MaiaChat Cloud selected (07_new_project_cloud_sheet.png)
        let newProjectCloudWindow = await hosted(
            NewProjectSheet(
                initialTarget: .maiaCloud,
                initialProjectName: "Overnight API Refactor",
                initialGitRepoURL: "https://github.com/maiachat/demo-api"
            )
            .environment(app),
            "New Project",
            width: 540,
            height: 550
        )
        shot(newProjectCloudWindow, "07_new_project_cloud_sheet")
        newProjectCloudWindow.close()

        // Code Studio in MaiaChat Cloud mode (08_code_studio_cloud_mode.png) using isolated tour defaults
        let tourCloudProject = await app.studioStore.createCloudProject(
            name: "Overnight API Refactor",
            gitRepoURL: "https://github.com/maiachat/demo-api"
        )
        await app.studioStore.openCloudProject(
            tourCloudProject,
            api: app.signedIn ? app.api : nil,
            catalog: app.catalog
        )
        app.studioStore.notice = nil
        app.studioStore.inspectorTab = .computer
        app.show(.cloudProject(tourCloudProject.id))
        await pause(1.5)
        shot(main(), "08_code_studio_cloud_mode")

        // Settings -> API Keys (showing Standalone OpenRouter Keychain + MaiaChat External API Keys)
        app.selectedSettingsTab = .apiKeys
        let settingsWindow = await hosted(SettingsView().environment(app), "Settings", width: 700, height: 600)
        shot(settingsWindow, "04_settings_api_keys")
        settingsWindow.close()

        // Local Engines in Light Mode
        app.show(.localEngines)
        app.appearance = .light
        await pause(1.5)
        shot(main(), "05_local_engines_light")
        app.studioStore.presentation = savedAppearance
        UserDefaults(suiteName: "com.maiachat.mac.tour")?.removePersistentDomain(forName: "com.maiachat.mac.tour")
        let tourSessionsURL = await app.studioStore.sessionStore.fileURL
        try? FileManager.default.removeItem(at: tourSessionsURL)
    }

    private static func runCloudTour(_ app: AppModel, env: [String: String]) async {
        await pause(3)
        main()?.setContentSize(NSSize(width: 1180, height: 760))
        await pause(1)
        if !app.signedIn {
            shot(main(), "01-sign-in")
            guard let email = env["MAIACHAT_TOUR_EMAIL"], let password = env["MAIACHAT_TOUR_PASSWORD"] else { return log("no account given") }
            do {
                try await app.signIn(email: email, password: password, server: env["MAIACHAT_TOUR_SERVER"] ?? app.server)
            } catch {
                return log("sign-in failed: \(error)")
            }
        }
        await app.refresh()
        await pause(3)
        log("signed in as \(app.me?.user.email ?? "?"), \(app.bots.count) agents, \(app.conversations.count) chats, \(app.catalog.usable.count) usable models, hotkey registered: \(app.hotKey.isRegistered)")
        shot(main(), "02-maia")

        guard let chat = app.maiaBot.map(app.chat(bot:)) ?? app.chat(for: .newChat, draft: UUID()) else { return }
        if let model = env["MAIACHAT_TOUR_MODEL"] {
            chat.model = model
            app.quickAsk.model = model
        }
        log("Maia agent: \(app.maiaBot != nil), model: \(chat.model ?? "none")")
        await send(chat, "In two short bullet points, what can you help me with today?")
        if app.maiaBot == nil, let id = chat.conversationId { app.show(.chat(id)) }
        await pause(2)
        shot(main(), "03-chat-reply")

        if let image = env["MAIACHAT_TOUR_IMAGE"] {
            chat.attach([URL(filePath: image)])
            _ = await until(30) { !chat.uploading }
            shot(main(), "04-chat-attachment")
            await send(chat, "What is in this picture? One sentence.")
            shot(main(), "05-chat-image-reply")
        }
        await keyboardCheck(chat)

        if let id = chat.conversationId {
            app.openWindow?(id: "chat", value: ChatRoute(conversationId: id))
            await pause(3)
            shot(window("chat"), "06-chat-window")
            window("chat")?.close()
        }

        app.showQuickAsk()
        await pause(2)
        await send(app.quickAsk, "Reply with one sentence: a good name for a houseplant?")
        shot(window("quick-ask"), "07-quick-ask")
        window("quick-ask")?.close()

        app.show(.routines)
        await app.loadRoutines()
        await pause(2)
        shot(main(), "08-routines")
        let routineWin = await hosted(NewRoutineSheet().environment(app), "New Routine", width: 520, height: 470)
        shot(routineWin, "09-new-routine")
        routineWin.close()

        app.show(.activity)
        await app.loadActivity()
        await pause(2)
        shot(main(), "10-activity")
        let hireWin = await hosted(HireAgentSheet(selection: .constant(nil)).environment(app), "Hire an Agent", width: 520, height: 560)
        shot(hireWin, "11-hire-agent")
        hireWin.close()

        if let computerId = app.me?.maiaComputerId {
            app.openWindow?(id: "computer", value: ComputerRoute(computerId: computerId, name: "Maia"))
            await pause(5)
            shot(window("computer"), "12-computer")
            window("computer")?.close()
        } else {
            log("no computer on this account")
        }

        let settingsWin = await hosted(SettingsView().environment(app), "Settings", width: 700, height: 600)
        shot(settingsWin, "13-settings")
        settingsWin.close()

        app.show(.maia)
        let original = app.studioStore.presentation
        defer { app.studioStore.presentation = original }
        app.appearance = .light
        await pause(2)
        shot(main(), "14-maia-light")
        log("windows: \(NSApp.windows.compactMap(\.identifier?.rawValue))")
    }

    private static func send(_ chat: ChatModel, _ text: String) async {
        let before = chat.messages.count
        chat.draft = text
        chat.send()
        _ = await until(20) { chat.messages.count > before }
        let finished = await until(180) { !chat.streaming }
        await pause(1)
        let reply = chat.lastReply
        let text = (reply?.text ?? "").split(whereSeparator: \.isNewline).joined(separator: " / ")
        log("reply finished: \(finished), error: \(reply?.error ?? "none"), text: \(text.prefix(120))")
    }

    private static func main() -> NSWindow? { window("main") }

    private static func window(_ id: String) -> NSWindow? {
        NSApp.windows.first { $0.isVisible && $0.identifier?.rawValue.hasPrefix(id) == true }
    }

    private static func hosted(_ view: some View, _ title: String, width: CGFloat = 520, height: CGFloat) async -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: view.tint(Theme.accent)))
        window.title = title
        window.setContentSize(NSSize(width: width, height: height))
        window.center()
        window.makeKeyAndOrderFront(nil)
        await pause(1.5)
        return window
    }

    private static func keyboardCheck(_ chat: ChatModel) async {
        guard let window = main() else { return log("no main window for the keyboard check") }
        window.makeKeyAndOrderFront(nil)
        await pause(1)
        guard let field = window.firstResponder as? NSTextView else {
            return log("composer isn't focused: first responder is \(String(describing: window.firstResponder))")
        }
        let startDictation = Selector(("startDictation:"))
        let dictation = NSApp.mainMenu?.items.flatMap { $0.submenu?.items ?? [] }.first { $0.action == startDictation }
        log("Start Dictation in the menu: \(dictation != nil), has a target: \(NSApp.target(forAction: startDictation, to: nil, from: dictation) != nil)")
        let before = chat.messages.count
        field.insertText("Reply with the word ready.", replacementRange: field.selectedRange())
        press(.shift, in: window)
        await pause(0.5)
        field.insertText("Nothing else.", replacementRange: field.selectedRange())
        await pause(0.5)
        log("Shift-Return adds a line: \(chat.draft.contains("\n")), sent early: \(chat.messages.count > before)")
        _ = await until(180) { !chat.streaming }
        press([], in: window)
        await pause(1)
        log("Return sends: \(chat.messages.count > before && chat.draft.isEmpty)")
        _ = await until(180) { !chat.streaming }
    }

    private static func press(_ flags: NSEvent.ModifierFlags, in window: NSWindow) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                         windowNumber: window.windowNumber, context: nil, characters: "\r",
                                         charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)
            if let event { NSApp.postEvent(event, atStart: false) }
        }
    }

    private static func shot(_ window: NSWindow?, _ name: String) {
        guard let window, let view = window.contentView?.superview ?? window.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return log("no window for \(name)") }
        view.cacheDisplay(in: view.bounds, to: rep)
        do {
            try rep.representation(using: .png, properties: [:])?.write(to: dir.appending(path: "\(prefix)\(name).png"))
            log("saved \(name)")
        } catch {
            log("couldn't save \(name): \(error)")
        }
    }

    private static func until(_ seconds: Double, _ done: () -> Bool) async -> Bool {
        let end = Date.now.addingTimeInterval(seconds)
        while !done() {
            if Date.now > end { return false }
            await pause(0.25)
        }
        return true
    }

    private static func pause(_ seconds: Double) async {
        try? await Task.sleep(for: .milliseconds(Int(seconds * 1000)))
    }

    private static func log(_ line: String) {
        FileHandle.standardError.write(Data("[tour] \(line)\n".utf8))
    }
}
#endif

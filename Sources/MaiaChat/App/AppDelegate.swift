import AppKit
import UserNotifications

/// The parts of a Mac app SwiftUI scenes don't cover: Dock drops, the Services menu,
/// notification clicks and the global hot key.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    let app = AppModel()

    func applicationDidFinishLaunching(_ notification: Notification) {
        PanelPresenter.recordLaunchBundleFingerprint()
        app.applyAppearance()
        if app.mediaStore.queue.jobs.contains(where: { $0.state == .queued }) { app.mediaStore.scan() }
        NSApp.servicesProvider = self
        if Bundle.main.bundleIdentifier != nil { UNUserNotificationCenter.current().delegate = self }
        if UserDefaults.standard.object(forKey: "quickAskHotKey") as? Bool ?? true {
            app.hotKey.register { [app] in app.showQuickAsk() }
        }
        app.hotKey.registerPanicStop { [app] in
            app.studioStore.triggerComputerUsePanicStop(reason: "Global Panic-Stop hotkey (⌃⌥⎋)")
            app.nocaStore.handlePanicStop()
        }
        #if DEBUG
        Tour.startIfRequested(app)
        #endif
    }

    /// Handles `maiachat://` auth callbacks FIRST, then forwards dropped/opened files to Quick Ask.
    func application(_ application: NSApplication, open urls: [URL]) {
        let authURLs = urls.filter { $0.scheme?.lowercased() == "maiachat" }
        let attachmentURLs = urls.filter { $0.scheme?.lowercased() != "maiachat" }

        for authURL in authURLs {
            Task { await app.handleAuthCallbackURL(authURL) }
        }
        if !attachmentURLs.isEmpty {
            app.quickAsk.attach(attachmentURLs)
            app.showQuickAsk()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { app.show(.maia) }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let queue = app.mediaStore.queue
        guard queue.jobs.contains(where: { $0.state == .running || $0.state == .queued }) else { return .terminateNow }
        app.localAPI?.stop()
        queue.stop()
        Task {
            await queue.finishStopping()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        app.localAPI?.stop()
        app.mediaStore.queue.stop()
        app.nocaStore.stopAllOnTermination()
        app.colabStore.stopOnAppTermination()
        app.bridge.stop()
        let controller = app.engineStore.controller
        let semaphore = DispatchSemaphore(value: 0)
        Task.detached {
            await controller.stopAllManagedEngines()
            semaphore.signal()
        }
        _ = semaphore.wait(timeout: .now() + 2.0)
    }

    /// Services ▸ Ask MaiaChat: the selected text, or files from Finder, become a Quick Ask.
    @objc func askMaiaChat(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL], !urls.isEmpty, urls.allSatisfy(\.isFileURL) {
            app.quickAsk.attach(urls)
        } else if let text = pasteboard.string(forType: .string) {
            app.quickAsk.draft = text
        }
        app.showQuickAsk()
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification)
        async -> UNNotificationPresentationOptions {
        await app.recordingMode ? [] : [.banner, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        let approvalId = info["approvalId"] as? String
        let chatId = info["chatId"] as? String
        let deny = response.actionIdentifier == Notifier.denyAction
        await MainActor.run {
            if let approvalId {
                Task {
                    if deny { await app.deny(approvalId: approvalId) } else { await app.review(approvalId: approvalId) }
                }
                if !deny { app.show(.activity) }
            } else if let chatId {
                app.show(.chat(chatId))
            } else {
                app.show(.activity)
            }
        }
    }
}

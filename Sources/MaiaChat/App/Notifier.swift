import Foundation
import MaiaCore
import UserNotifications

/// Turns new routine results and approval requests into macOS notifications, once each.
@MainActor
final class Notifier {
    nonisolated static let approvalCategory = "approval"
    nonisolated static let denyAction = "deny"

    private let defaults = UserDefaults.standard
    private let key = "notifiedIds"
    /// UNUserNotificationCenter crashes outside an .app bundle (for example under `swift run`).
    private var available: Bool { Bundle.main.bundleIdentifier != nil }

    func requestPermission() async {
        guard available else { return }
        let center = UNUserNotificationCenter.current()
        // Approve isn't offered here: approving runs a command, so it needs the full card in the app.
        let deny = UNNotificationAction(identifier: Self.denyAction, title: "Deny", options: [.destructive])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.approvalCategory, actions: [deny], intentIdentifiers: []),
        ])
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
    }

    func post(notifications: [AppNotification], approvals: [Approval], silent: Bool) {
        guard available else { return }
        let fresh = notifications.filter { !$0.read }.map { ($0.id, $0) }
        let firstRun = defaults.stringArray(forKey: key) == nil
        // Oldest first, so trimming to 300 forgets the oldest ids, not random ones.
        var seen = defaults.stringArray(forKey: key) ?? []
        // The first run only remembers what is already there, so signing in doesn't flood the screen.
        if !firstRun && !silent {
            for (id, item) in fresh where !seen.contains(id) {
                let content = UNMutableNotificationContent()
                content.title = item.title ?? "MaiaChat"
                content.body = item.body ?? ""
                content.sound = .default
                if let chatId = item.chatId { content.userInfo = ["chatId": chatId] }
                deliver(id, content)
            }
            for approval in approvals where !seen.contains(approval.id) {
                let content = UNMutableNotificationContent()
                content.title = "Maia needs your approval"
                content.body = String(approval.fullCommand.prefix(200))
                content.sound = .default
                content.categoryIdentifier = Self.approvalCategory
                content.userInfo = ["approvalId": approval.id]
                deliver(approval.id, content)
            }
        }
        for id in fresh.map(\.0) + approvals.map(\.id) where !seen.contains(id) { seen.append(id) }
        defaults.set(Array(seen.suffix(300)), forKey: key)
    }

    private func deliver(_ id: String, _ content: UNMutableNotificationContent) {
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }
}

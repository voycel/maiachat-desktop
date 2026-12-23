import MaiaCore
import SwiftUI

/// One update: an unread dot, its title, the first lines of the result and when it arrived.
struct NotificationRow: View {
    @Environment(AppModel.self) private var app
    let notification: AppNotification

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Circle()
                .fill(notification.read || app.recordingMode ? .clear : Theme.accent)
                .frame(width: 8, height: 8)
                .padding(.top, 6)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(app.redactedDiagnostic(notification.title ?? "Update")).font(.headline)
                    Spacer()
                    Text(RelativeDate.past(notification.createdAt)).font(.callout).foregroundStyle(.secondary)
                }
                if let body = notification.body {
                    Text(app.redactedDiagnostic(body)).foregroundStyle(Theme.textSecondary).lineLimit(3)
                }
            }
        }
        .padding(.vertical, 4)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityHint(notification.chatId == nil ? "" : "Opens the chat")
        .accessibilityValue(notification.read ? "" : "Unread")
    }
}

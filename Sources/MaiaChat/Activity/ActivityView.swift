import MaiaCore
import SwiftUI

/// What needs the user (command approvals) and what happened while they were away (routine results, updates).
struct ActivityView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        List {
            if !app.approvals.isEmpty {
                Section("Needs you") {
                    ForEach(app.approvals) { approval in
                        HStack(spacing: 12) {
                            Image(systemName: "hand.raised.fill").foregroundStyle(Theme.needsYou).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Wants to run a command").font(.headline)
                                Text(app.redactedDiagnostic(approval.commandPreview ?? approval.fullCommand))
                                    .font(.system(.callout, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            Spacer()
                            Button("Deny") { Task { await app.decide(approval, approve: false) } }
                            Button("Review…") { app.reviewing = approval }
                                .buttonStyle(.borderedProminent)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            Section("Updates") {
                ForEach(app.notifications) { notification in
                    Button { open(notification) } label: { NotificationRow(notification: notification) }
                        .buttonStyle(.plain)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.windowBackground)
        .overlay {
            if app.approvals.isEmpty && app.notifications.isEmpty {
                ContentUnavailableView("All caught up", systemImage: "bell",
                                       description: Text("Routine results and agent updates show up here."))
            }
        }
        .navigationTitle("Activity")
        .toolbar {
            if app.unread > 0 {
                Button("Mark All Read", systemImage: "checkmark.circle") { Task { await app.markRead() } }
            }
        }
        .task { await app.loadActivity() }
    }

    private func open(_ notification: AppNotification) {
        Task {
            if !notification.read { await app.markRead(notification) }
            if let chatId = notification.chatId { app.show(.chat(chatId)) }
        }
    }
}

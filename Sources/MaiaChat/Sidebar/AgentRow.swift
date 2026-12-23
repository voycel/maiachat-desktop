import SwiftUI

/// An agent in the sidebar: avatar with its status ring, name, optional pin indicator, and latest line.
struct AgentRow: View {
    @Environment(AppModel.self) private var app
    let name: String
    let emoji: String?
    let color: String?
    let preview: String
    let status: AgentAvatar.Status
    let unread: Int
    var pinned: Bool = false

    var body: some View {
        HStack(spacing: 10) {
            AgentAvatar(emoji: emoji, color: color, status: status, size: 30)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(name)
                        .font(app.studioStore.uiFont(13, weight: .medium))
                        .lineLimit(1)
                    if pinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.textMuted)
                    }
                }
                Text(statusText ?? preview)
                    .font(app.studioStore.uiFont(12))
                    .foregroundStyle(statusText == nil ? Theme.textSecondary : statusColor)
                    .lineLimit(1)
            }
        }
        .badge(app.recordingMode ? 0 : unread)
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private var statusText: String? {
        switch status {
        case .working: "Working…"
        case .needsYou: "Needs you"
        case .blocked: "Blocked"
        case .idle, .done: nil
        }
    }

    private var statusColor: Color {
        status == .needsYou ? Theme.needsYou : status == .blocked ? Theme.danger : Theme.working
    }
}

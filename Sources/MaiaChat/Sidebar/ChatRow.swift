import SwiftUI

/// A plain conversation in the sidebar or search results.
struct ChatRow: View {
    let title: String?
    let detail: String
    var pinned: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(title.flatMap { $0.isEmpty ? nil : $0 } ?? "Untitled chat")
                    .font(.system(size: 13, weight: .regular))
                    .lineLimit(1)
                if pinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.textMuted)
                }
            }
            if !detail.isEmpty {
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 2)
    }
}

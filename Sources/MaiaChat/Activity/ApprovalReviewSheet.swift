import MaiaCore
import SwiftUI

/// An approval opened from Activity or a notification: the full command before deciding.
struct ApprovalReviewSheet: View {
    let approval: Approval
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .trailing, spacing: 12) {
            ApprovalCard(approval: approval) { approve in
                Task { await app.decide(approval, approve: approve) }
                dismiss()
            }
            if let conversationId = approval.conversationId {
                Button("Open the Chat") {
                    app.show(.chat(conversationId))
                    dismiss()
                }
                .buttonStyle(.link)
            }
            Button("Decide Later") { dismiss() }.keyboardShortcut(.cancelAction)
        }
        .padding(20)
        .frame(width: 520)
    }
}

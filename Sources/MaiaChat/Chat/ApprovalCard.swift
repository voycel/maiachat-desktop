import MaiaCore
import SwiftUI

/// A command the agent wants to run, shown in full before the user decides.
struct ApprovalCard: View {
    @Environment(AppModel.self) private var app
    let approval: Approval
    let decide: (Bool) -> Void

    var body: some View {
        let command = app.redactedDiagnostic(approval.fullCommand)
        let directory = approval.cwd.map { app.redactedPath($0) }
        let masked = command != approval.fullCommand || directory != approval.cwd
        VStack(alignment: .leading, spacing: 10) {
            Label("Maia wants to run a command", systemImage: "hand.raised.fill")
                .font(.headline)
                .foregroundStyle(Theme.needsYou)
            ScrollView {
                Text(command)
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 140)
            .padding(10)
            .background(Theme.codeBackground, in: .rect(cornerRadius: Theme.chipRadius))
            if let directory { Text("In \(directory)").font(.callout).foregroundStyle(Theme.textSecondary) }
            if let reason = approval.riskReason { Text(app.redactedDiagnostic(reason)).font(.callout) }
            if masked {
                Text("Stop sharing and turn off privacy masking to review the full command and location before approving.")
                    .font(.callout)
                    .foregroundStyle(Theme.working)
            }
            HStack {
                Spacer()
                Button("Deny", role: .destructive) { decide(false) }
                Button("Approve and Run") { decide(true) }
                    .buttonStyle(.borderedProminent)
                    .disabled(masked)
            }
        }
        .padding(14)
        .background(Theme.needsYou.opacity(0.08), in: .rect(cornerRadius: Theme.controlRadius))
        .overlay { RoundedRectangle(cornerRadius: Theme.controlRadius).stroke(Theme.needsYou.opacity(0.5)) }
    }
}

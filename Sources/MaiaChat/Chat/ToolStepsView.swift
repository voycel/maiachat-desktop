import MaiaCore
import SwiftUI

/// What the agent did for a reply: one line per tool, open while it works and folded after.
struct ToolStepsView: View {
    let tools: [ToolStep]
    let working: Bool
    @ViewState private var expanded = false

    var body: some View {
        if working {
            rows
        } else {
            DisclosureGroup(isExpanded: $expanded) {
                rows
            } label: {
                Text(tools.count == 1 ? "Used 1 tool" : "Used \(tools.count) tools")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(tools) { tool in
                HStack(spacing: 8) {
                    switch tool.status {
                    case .running: ProgressView().controlSize(.small)
                    case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.done)
                    case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
                    }
                    Text(ChatStream.toolLabel(tool.name)).font(.callout)
                    if !tool.summary.isEmpty {
                        Text(tool.summary).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(10)
        .background(.quinary, in: .rect(cornerRadius: Theme.chipRadius))
    }
}

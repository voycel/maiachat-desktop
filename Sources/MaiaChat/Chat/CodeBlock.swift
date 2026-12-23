import AppKit
import MaiaCore
import SwiftUI

/// A fenced code block with live theme-aware syntax highlighting, active monospace font, line count, and Copy button.
struct CodeBlock: View {
    @Environment(AppModel.self) private var app

    let language: String?
    let code: String
    @ViewState private var copied = false

    private var store: WorkspaceStudioStore { app.studioStore }
    private var palette: StudioThemePalette { store.activePalette }

    private var lineCount: Int {
        code.split(separator: "\n", omittingEmptySubsequences: false).count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(language?.isEmpty == false ? language! : "Code")
                    .font(store.uiFont(11, weight: .medium))
                    .foregroundStyle(palette.textSecondary)
                Text("\(lineCount) \(lineCount == 1 ? "line" : "lines")")
                    .font(store.uiMonospacedFont(10))
                    .monospacedDigit()
                    .foregroundStyle(palette.textMuted)
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code, forType: .string)
                    copied = true
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(store.uiFont(11, weight: .medium))
                        .foregroundStyle(copied ? palette.done : palette.textSecondary)
                }
                .buttonStyle(.borderless)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(palette.cardBackground)

            Divider().overlay(palette.hairline)

            ScrollView(.horizontal) {
                Text(StudioSyntaxRenderer.render(code, language: language, palette: palette))
                    .font(store.codeFont())
                    .lineSpacing(3)
                    .padding(12)
                    .textSelection(.enabled)
            }
            .background(palette.codeBackground)
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.controlRadius))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.controlRadius)
                .strokeBorder(palette.hairline, lineWidth: 1)
        )
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }
}

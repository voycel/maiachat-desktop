import AppKit
import MaiaCore
import SwiftUI

/// Compatibility wrapper delegating to `MaiaCore.StudioSyntaxHighlighter` + `StudioSyntaxRenderer`
/// using the active `StudioThemePalette`.
enum SyntaxHighlighter {
    static func highlight(
        _ code: String,
        language: String?,
        palette: StudioThemePalette = .resolve(theme: .system, accent: .default)
    ) -> AttributedString {
        StudioSyntaxRenderer.render(code, language: language, palette: palette)
    }

    static func inferLanguage(fromPath path: String?) -> String? {
        StudioSyntaxHighlighter.inferLanguage(fromPath: path)
    }
}

/// Syntax-highlighted, scrollable source code viewer driven live by the active `StudioThemePalette`,
/// `codeFontFamily`, `codeFontSize`, and `uiFontScale`.
struct SyntaxCodeView: View {
    @Environment(AppModel.self) private var app

    let code: String
    let language: String?
    var showLineNumbers: Bool = true
    var title: String? = nil
    var maxHeight: CGFloat? = nil

    @ViewState private var copied = false

    private var store: WorkspaceStudioStore { app.studioStore }
    private var palette: StudioThemePalette { store.activePalette }

    private var lines: [String] {
        code.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider().overlay(palette.hairline)
            codeBody
        }
        .background(palette.codeBackground, in: RoundedRectangle(cornerRadius: Theme.controlRadius))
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

    private var header: some View {
        HStack(spacing: 8) {
            Text(title ?? (language?.isEmpty == false ? language! : "Code"))
                .font(store.uiFont(12, weight: .medium))
                .foregroundStyle(palette.textSecondary)
                .lineLimit(1)
            Text("\(lines.count) \(lines.count == 1 ? "line" : "lines")")
                .font(store.uiMonospacedFont(11))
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
        .padding(.vertical, 8)
        .background(palette.cardBackground)
    }

    @ViewBuilder
    private var codeBody: some View {
        let highlighted = StudioSyntaxRenderer.render(code, language: language, palette: palette)
        let content = ScrollView([.horizontal, .vertical]) {
            HStack(alignment: .top, spacing: 12) {
                if showLineNumbers {
                    Text((1...max(1, lines.count)).map(String.init).joined(separator: "\n"))
                        .font(store.codeFont(sizeDelta: -0.5))
                        .monospacedDigit()
                        .foregroundStyle(palette.textMuted.opacity(0.75))
                        .multilineTextAlignment(.trailing)
                        .lineSpacing(3)
                        .fixedSize(horizontal: true, vertical: false)
                        .accessibilityHidden(true)
                }
                Text(highlighted)
                    .font(store.codeFont())
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }

        if let maxHeight {
            content.frame(maxHeight: maxHeight)
        } else {
            content
        }
    }
}

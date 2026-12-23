import MaiaCore
import SwiftUI

/// A reply's markdown as native text: headings, lists, quotes, code blocks with Copy, and tables,
/// scaled live with `WorkspaceStudioStore.uiFontScale` and themed with `activePalette`.
struct MarkdownView: View {
    @Environment(AppModel.self) private var app
    let text: String

    private var store: WorkspaceStudioStore { app.studioStore }
    private var palette: StudioThemePalette { store.activePalette }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(Markdown.blocks(text).enumerated()), id: \.offset) { _, block in
                view(for: block)
            }
        }
        .font(store.uiFont(13.5))
        .foregroundStyle(palette.textPrimary)
        .textSelection(.enabled)
        .environment(\.openURL, OpenURLAction { Markdown.isSafeLink($0) ? .systemAction : .discarded })
    }

    @ViewBuilder private func view(for block: MarkdownBlock) -> some View {
        switch block {
        case .heading(let level, let text):
            let size: CGFloat = level == 1 ? 18 : (level == 2 ? 15.5 : 14)
            Text(Self.inline(text))
                .font(store.uiFont(size, weight: .semibold))
                .foregroundStyle(palette.textPrimary)
                .accessibilityAddTraits(.isHeader)
        case .paragraph(let text):
            Text(Self.inline(text))
                .font(store.uiFont(13.5))
                .foregroundStyle(palette.textPrimary)
        case .bullet(let text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("•").foregroundStyle(palette.textMuted)
                Text(Self.inline(text))
                    .font(store.uiFont(13.5))
                    .foregroundStyle(palette.textPrimary)
            }
        case .numbered(let marker, let text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(marker).foregroundStyle(palette.textMuted).monospacedDigit()
                Text(Self.inline(text))
                    .font(store.uiFont(13.5))
                    .foregroundStyle(palette.textPrimary)
            }
        case .quote(let text):
            Text(Self.inline(text))
                .font(store.uiFont(13))
                .foregroundStyle(palette.textSecondary)
                .padding(.leading, 12)
                .overlay(alignment: .leading) { Rectangle().fill(palette.hairlineStrong).frame(width: 3) }
        case .code(let language, let code):
            CodeBlock(language: language, code: code)
        case .table(let rows):
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                            Text(Self.inline(cell))
                                .font(store.uiFont(12.5, weight: index == 0 ? .semibold : .regular))
                                .foregroundStyle(palette.textPrimary)
                        }
                    }
                    if index == 0 { Divider().overlay(palette.hairline) }
                }
            }
            .padding(10)
            .overlay { RoundedRectangle(cornerRadius: Theme.chipRadius).stroke(palette.hairline) }
        case .rule:
            Divider().overlay(palette.hairline)
        }
    }

    /// Bold, italics, links and code spans inside a block.
    static func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}

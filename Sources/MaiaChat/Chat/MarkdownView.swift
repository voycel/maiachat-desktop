import MaiaCore
import SwiftUI

/// A reply's markdown as native selectable text: contiguous prose blocks (headings, paragraphs,
/// bullets, numbered items, quotes, rules) render inside a SINGLE `Text(AttributedString)` so
/// users can drag-select smoothly across multiple paragraphs, headings, and lists. Code blocks
/// render with syntax highlighting, Copy, and Save-as-file; tables render in native Grids.
struct MarkdownView: View {
    @Environment(AppModel.self) private var app
    let text: String

    private var store: WorkspaceStudioStore { app.studioStore }
    private var palette: StudioThemePalette { store.activePalette }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(Markdown.groupedSegments(text).enumerated()), id: \.offset) { _, segment in
                view(for: segment)
            }
        }
        .font(store.uiFont(13.5))
        .foregroundStyle(palette.textPrimary)
        .textSelection(.enabled)
        .environment(\.openURL, OpenURLAction { Markdown.isSafeLink($0) ? .systemAction : .discarded })
    }

    @ViewBuilder private func view(for segment: MarkdownSegment) -> some View {
        switch segment {
        case .prose(let blocks):
            Text(buildUnifiedProse(from: blocks))
                .lineSpacing(3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)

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
        }
    }

    /// Combines consecutive prose blocks into a single styled `AttributedString` so macOS mouse
    /// drag selection spans smoothly across headings, paragraphs, lists, and blockquotes.
    private func buildUnifiedProse(from blocks: [MarkdownBlock]) -> AttributedString {
        var combined = AttributedString()
        for (idx, block) in blocks.enumerated() {
            if idx > 0 {
                let prevIsList = isListBlock(blocks[idx - 1])
                let currIsList = isListBlock(block)
                let separator = (prevIsList && currIsList) ? "\n" : "\n\n"
                combined.append(AttributedString(separator))
            }

            switch block {
            case .heading(let level, let text):
                let size: CGFloat = level == 1 ? 18 : (level == 2 ? 15.5 : 14)
                var part = Self.inline(text)
                part.font = store.uiFont(size, weight: .semibold)
                part.foregroundColor = palette.textPrimary
                combined.append(part)

            case .paragraph(let text):
                var part = Self.inline(text)
                part.font = store.uiFont(13.5)
                part.foregroundColor = palette.textPrimary
                combined.append(part)

            case .bullet(let text):
                var marker = AttributedString("• ")
                marker.font = store.uiFont(13.5, weight: .medium)
                marker.foregroundColor = palette.textMuted
                var part = Self.inline(text)
                part.font = store.uiFont(13.5)
                part.foregroundColor = palette.textPrimary
                combined.append(marker)
                combined.append(part)

            case .numbered(let number, let text):
                var marker = AttributedString("\(number). ")
                marker.font = store.uiFont(13.5, weight: .medium)
                marker.foregroundColor = palette.textMuted
                var part = Self.inline(text)
                part.font = store.uiFont(13.5)
                part.foregroundColor = palette.textPrimary
                combined.append(marker)
                combined.append(part)

            case .quote(let text):
                var bar = AttributedString("┃ ")
                bar.font = store.uiFont(13, weight: .semibold)
                bar.foregroundColor = palette.hairlineStrong
                var part = Self.inline(text)
                part.font = store.uiFont(13)
                part.foregroundColor = palette.textSecondary
                combined.append(bar)
                combined.append(part)

            case .rule:
                var rule = AttributedString("────────────")
                rule.font = store.uiFont(11)
                rule.foregroundColor = palette.hairlineStrong
                combined.append(rule)

            case .code, .table:
                break
            }
        }
        return combined
    }

    private func isListBlock(_ block: MarkdownBlock) -> Bool {
        switch block {
        case .bullet, .numbered: true
        default: false
        }
    }

    /// Bold, italics, links and code spans inside a block.
    static func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}

import AppKit
import MaiaCore
import SwiftUI

/// Unified syntax-colored git diff inspector with staged/unstaged toggle, line numbers,
/// per-file language syntax highlighting, live theme palette tints, and active monospace font.
struct GitDiffView: View {
    @Environment(AppModel.self) private var app

    let diffText: String
    let summary: GitDiffSummary
    let pathFilter: String?
    @Binding var staged: Bool
    var onRefresh: () -> Void
    var onClearPathFilter: (() -> Void)? = nil

    @ViewState private var copied = false

    private var store: WorkspaceStudioStore { app.studioStore }
    private var palette: StudioThemePalette { store.activePalette }

    private struct DiffLine: Identifiable {
        let id: Int
        let kind: StudioDiffLineKind
        let oldNumber: Int?
        let newNumber: Int?
        let text: String
        let language: String?
    }

    private var parsedLines: [DiffLine] {
        guard !diffText.isEmpty else { return [] }
        var result: [DiffLine] = []
        var oldLine = 0
        var newLine = 0
        var currentLanguage: String? = StudioSyntaxHighlighter.inferLanguage(fromPath: pathFilter)

        for (idx, raw) in diffText.components(separatedBy: .newlines).enumerated() {
            if let headerPath = StudioSyntaxHighlighter.extractDiffHeaderPath(from: raw) {
                currentLanguage = StudioSyntaxHighlighter.inferLanguage(fromPath: headerPath)
            }
            let kind = StudioSyntaxHighlighter.classifyDiffLine(raw)
            switch kind {
            case .fileHeader:
                result.append(DiffLine(id: idx, kind: .fileHeader, oldNumber: nil, newNumber: nil, text: raw, language: currentLanguage))
            case .hunkHeader:
                let (o, n) = parseHunkStart(raw)
                oldLine = o
                newLine = n
                result.append(DiffLine(id: idx, kind: .hunkHeader, oldNumber: nil, newNumber: nil, text: raw, language: currentLanguage))
            case .addition:
                result.append(DiffLine(id: idx, kind: .addition, oldNumber: nil, newNumber: newLine, text: raw, language: currentLanguage))
                newLine += 1
            case .deletion:
                result.append(DiffLine(id: idx, kind: .deletion, oldNumber: oldLine, newNumber: nil, text: raw, language: currentLanguage))
                oldLine += 1
            case .context:
                let o = oldLine > 0 ? oldLine : nil
                let n = newLine > 0 ? newLine : nil
                if oldLine > 0 { oldLine += 1 }
                if newLine > 0 { newLine += 1 }
                result.append(DiffLine(id: idx, kind: .context, oldNumber: o, newNumber: n, text: raw, language: currentLanguage))
            }
        }
        return result
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().overlay(palette.hairline)
            if diffText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                emptyState
            } else {
                ScrollView([.vertical, .horizontal]) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(parsedLines) { line in
                            diffRow(line)
                        }
                    }
                    .padding(.vertical, 8)
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(minWidth: 380, alignment: .leading)
                }
                .background(palette.codeBackground)
            }
        }
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            Picker("", selection: $staged) {
                Text("Unstaged").tag(false)
                Text("Staged").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 156)

            if let pathFilter, !pathFilter.isEmpty {
                HStack(spacing: 4) {
                    Text(URL(fileURLWithPath: pathFilter).lastPathComponent)
                        .font(store.uiMonospacedFont(11))
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)
                    if let onClearPathFilter {
                        Button {
                            onClearPathFilter()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .semibold))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(palette.textMuted)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(palette.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.tagRadius))
            }

            Spacer()

            if summary.filesChanged > 0 || summary.insertions > 0 || summary.deletions > 0 {
                HStack(spacing: 6) {
                    Text("+\(summary.insertions)")
                        .foregroundStyle(palette.diffAddedInk)
                    Text("-\(summary.deletions)")
                        .foregroundStyle(palette.diffRemovedInk)
                }
                .font(store.uiMonospacedFont(11, weight: .medium))
                .monospacedDigit()
            }

            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(diffText, forType: .string)
                copied = true
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 12))
                    .foregroundStyle(copied ? palette.done : palette.textSecondary)
            }
            .buttonStyle(.borderless)
            .disabled(diffText.isEmpty)
            .help("Copy diff")

            Button(action: onRefresh) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.textSecondary)
            }
            .buttonStyle(.borderless)
            .help("Refresh git diff")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(palette.cardBackground)
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Spacer()
            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 22))
                .foregroundStyle(palette.textMuted)
            Text(staged ? "No staged changes" : "Working tree clean")
                .font(store.uiFont(13, weight: .medium))
                .foregroundStyle(palette.textSecondary)
            Text("Edits made by the agent or in your editor appear here automatically")
                .font(store.uiFont(12))
                .foregroundStyle(palette.textMuted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 260)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.codeBackground)
    }

    private func diffRow(_ line: DiffLine) -> some View {
        HStack(spacing: 0) {
            if line.kind == .fileHeader || line.kind == .hunkHeader {
                Text(line.text)
                    .font(store.codeFont(sizeDelta: -1, weight: line.kind == .fileHeader ? .semibold : .medium))
                    .foregroundStyle(line.kind == .fileHeader ? palette.textPrimary : palette.diffHunkInk)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            } else {
                Text(line.oldNumber.map(String.init) ?? "")
                    .frame(width: 36, alignment: .trailing)
                    .foregroundStyle(palette.textMuted.opacity(0.65))
                Text(line.newNumber.map(String.init) ?? "")
                    .frame(width: 36, alignment: .trailing)
                    .foregroundStyle(palette.textMuted.opacity(0.65))
                    .padding(.trailing, 8)
                Text(StudioSyntaxRenderer.renderDiffLine(line.text, language: line.language, palette: palette))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .textSelection(.enabled)
                    .padding(.trailing, 14)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .font(store.codeFont(sizeDelta: -0.5))
        .monospacedDigit()
        .padding(.vertical, 1)
        .background(rowBackground(for: line.kind))
    }

    private func rowBackground(for kind: StudioDiffLineKind) -> Color {
        switch kind {
        case .addition: palette.diffAddedBackground
        case .deletion: palette.diffRemovedBackground
        case .hunkHeader: palette.diffHunkBackground
        case .fileHeader: palette.diffHeaderBackground
        case .context: .clear
        }
    }

    private func parseHunkStart(_ header: String) -> (Int, Int) {
        let parts = header.split(separator: " ")
        var oldStart = 1
        var newStart = 1
        for part in parts {
            if part.hasPrefix("-") {
                let digits = part.dropFirst().split(separator: ",").first
                if let d = digits, let n = Int(d) { oldStart = n }
            } else if part.hasPrefix("+") {
                let digits = part.dropFirst().split(separator: ",").first
                if let d = digits, let n = Int(d) { newStart = n }
            }
        }
        return (oldStart, newStart)
    }
}

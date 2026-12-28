import AppKit
import MaiaCore
import SwiftUI

/// A fenced code block with live theme-aware syntax highlighting, automatic language/extension
/// detection (HTML, Python, Swift, JS, JSON, Shell, etc.), active monospace font, line count,
/// 1-click Copy, and Save as File.
struct CodeBlock: View {
    @Environment(AppModel.self) private var app

    let language: String?
    let code: String
    @ViewState private var copied = false
    @ViewState private var savedFilename: String?

    private var store: WorkspaceStudioStore { app.studioStore }
    private var palette: StudioThemePalette { store.activePalette }

    private var detectedType: CodeFileType {
        CodeFileTypeDetector.detect(language: language, code: code)
    }

    private var lineCount: Int {
        code.split(separator: "\n", omittingEmptySubsequences: false).count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(detectedType.displayName)
                    .font(store.uiFont(11, weight: .medium))
                    .foregroundStyle(palette.textSecondary)
                Text(".\(detectedType.fileExtension)")
                    .font(store.uiMonospacedFont(10))
                    .foregroundStyle(palette.textMuted)
                Text("· \(lineCount) \(lineCount == 1 ? "line" : "lines")")
                    .font(store.uiMonospacedFont(10))
                    .monospacedDigit()
                    .foregroundStyle(palette.textMuted)
                Spacer()
                Button {
                    let info = detectedType
                    if let url = ExportFileSaver.saveText(
                        code,
                        suggestedFilename: info.suggestedFilename,
                        fileExtension: info.fileExtension,
                        panelTitle: "Save \(info.displayName) File"
                    ) {
                        savedFilename = url.lastPathComponent
                        store.notice = "Saved \(url.lastPathComponent)"
                    }
                } label: {
                    Label(
                        savedFilename != nil ? "Saved" : "Save .\(detectedType.fileExtension)",
                        systemImage: savedFilename != nil ? "checkmark" : "square.and.arrow.down"
                    )
                    .font(store.uiFont(11, weight: .medium))
                    .foregroundStyle(savedFilename != nil ? palette.done : palette.textSecondary)
                }
                .buttonStyle(.borderless)
                .help("Save this \(detectedType.displayName) snippet as a .\(detectedType.fileExtension) file")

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
                .help("Copy code to clipboard")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(palette.cardBackground)

            Divider().overlay(palette.hairline)

            ScrollView(.horizontal) {
                Text(StudioSyntaxRenderer.render(code, language: detectedType.syntaxLanguage ?? language, palette: palette))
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
        .task(id: savedFilename) {
            guard savedFilename != nil else { return }
            try? await Task.sleep(for: .seconds(2.5))
            savedFilename = nil
        }
    }
}

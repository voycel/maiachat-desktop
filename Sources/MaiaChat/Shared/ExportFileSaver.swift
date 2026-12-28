import AppKit
import Foundation
import MaiaCore
import UniformTypeIdentifiers

/// Native macOS `NSSavePanel` helpers for exporting full chats, single messages, and generated code files.
@MainActor
enum ExportFileSaver {
    /// Saves arbitrary text/code using a suggested filename and detected extension (e.g. `index.html`, `script.py`).
    @discardableResult
    static func saveText(
        _ content: String,
        suggestedFilename: String,
        fileExtension: String,
        panelTitle: String = "Save File",
        prompt: String = "Save"
    ) -> URL? {
        let panel = NSSavePanel()
        panel.title = panelTitle
        panel.prompt = prompt
        panel.nameFieldStringValue = suggestedFilename
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        if let utType = UTType(filenameExtension: fileExtension) {
            panel.allowedContentTypes = [utType, .plainText]
        } else {
            panel.allowedContentTypes = [.plainText]
        }
        panel.allowsOtherFileTypes = true

        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        do {
            try content.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }

    /// Saves a chat transcript or message with a clean Markdown (`.md`) / Plain Text (`.txt`) format selector.
    @discardableResult
    static func saveMarkdownOrText(
        _ content: String,
        suggestedTitle: String,
        fallbackBaseName: String = "maiachat-export",
        panelTitle: String = "Export as Markdown"
    ) -> URL? {
        let panel = NSSavePanel()
        panel.title = panelTitle
        panel.prompt = "Save"
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.allowsOtherFileTypes = true

        let base = ChatTranscriptExporter.sanitizedBaseName(suggestedTitle, fallback: fallbackBaseName)
        let mdType = UTType(filenameExtension: "md") ?? .plainText
        panel.allowedContentTypes = [mdType, .plainText]
        panel.nameFieldStringValue = "\(base).md"

        // Compact format selector in the Save panel accessory view so user can choose .md or .txt directly.
        let accessory = NSStackView()
        accessory.orientation = .horizontal
        accessory.alignment = .centerY
        accessory.spacing = 8
        accessory.edgeInsets = NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 10)

        let label = NSTextField(labelWithString: "Format:")
        label.font = NSFont.systemFont(ofSize: 12)
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.addItems(withTitles: ["Markdown (.md)", "Plain Text (.txt)"])

        let handler = SaveFormatPopupHandler(panel: panel, mdType: mdType)
        popup.target = handler
        popup.action = #selector(SaveFormatPopupHandler.formatChanged(_:))
        objc_setAssociatedObject(panel, &SaveFormatPopupHandler.assocKey, handler, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)

        accessory.addArrangedSubview(label)
        accessory.addArrangedSubview(popup)
        accessory.frame = NSRect(x: 0, y: 0, width: 260, height: 34)
        panel.accessoryView = accessory

        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        do {
            try content.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }
}

@MainActor
private final class SaveFormatPopupHandler: NSObject {
    nonisolated(unsafe) static var assocKey: UInt8 = 0
    weak var panel: NSSavePanel?
    let mdType: UTType

    init(panel: NSSavePanel, mdType: UTType) {
        self.panel = panel
        self.mdType = mdType
    }

    @objc func formatChanged(_ sender: NSPopUpButton) {
        guard let panel else { return }
        let isPlainText = sender.indexOfSelectedItem == 1
        let targetExt = isPlainText ? "txt" : "md"
        panel.allowedContentTypes = isPlainText ? [.plainText, mdType] : [mdType, .plainText]
        let current = panel.nameFieldStringValue
        let ns = current as NSString
        let stem = ns.deletingPathExtension.isEmpty ? "maiachat-export" : ns.deletingPathExtension
        panel.nameFieldStringValue = "\(stem).\(targetExt)"
    }
}

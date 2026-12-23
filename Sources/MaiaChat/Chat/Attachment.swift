import AppKit
import MaiaCore

/// An image already uploaded and waiting in the composer.
struct Attachment: Identifiable {
    let id = UUID()
    let image: ChatRequest.Image
    let preview: NSImage
}

import AppKit
import SwiftUI

/// Under a reply that used a computer: its latest screenshot and a Watch button.
struct ComputerCard: View {
    let preview: ComputerPreview
    @Environment(AppModel.self) private var app
    @Environment(\.openWindow) private var openWindow
    @ViewState private var screenshot: NSImage?

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let screenshot {
                    Image(nsImage: screenshot).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: "desktopcomputer").font(.title2).foregroundStyle(.secondary)
                }
            }
            .frame(width: 96, height: 60)
            .clipShape(.rect(cornerRadius: Theme.chipRadius))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(preview.name)'s computer").font(.headline)
                Text(preview.steps == 1 ? "1 step" : "\(preview.steps) steps").foregroundStyle(.secondary)
            }
            Spacer()
            Button("Watch") { openWindow(id: "computer", value: ComputerRoute(computerId: preview.computerId, name: preview.name)) }
        }
        .padding(10)
        .overlay { RoundedRectangle(cornerRadius: Theme.controlRadius).stroke(.separator) }
        .task(id: preview.screenshotId) {
            guard let id = preview.screenshotId, let data = try? await app.api.bytes("/api/computer-screenshots/\(id)") else { return }
            screenshot = NSImage(data: data)
        }
    }
}

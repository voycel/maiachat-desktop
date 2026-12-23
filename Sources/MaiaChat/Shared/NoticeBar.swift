import SwiftUI

/// A short message at the bottom of a window that goes away after a few seconds.
struct NoticeBar: View {
    @Environment(AppModel.self) private var app
    @Binding var text: String?

    var body: some View {
        if let text, !app.broadcastCleanMode {
            HStack(spacing: 12) {
                Text(text)
                    .lineLimit(3)
                Button("Dismiss", systemImage: "xmark") { self.text = nil }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.regularMaterial, in: .rect(cornerRadius: Theme.controlRadius))
            .shadow(radius: 6, y: 2)
            .padding()
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .task(id: text) {
                try? await Task.sleep(for: .seconds(5))
                if !Task.isCancelled { self.text = nil }
            }
            .accessibilityAddTraits(.updatesFrequently)
        }
    }
}

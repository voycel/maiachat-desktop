import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The message box: attachments, text, and Send or Stop. Return sends, Shift-Return adds a line.
struct Composer: View {
    @Bindable var chat: ChatModel
    var placeholder = "Message"
    @ViewState private var importing = false
    @ViewState private var targeted = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !chat.attachments.isEmpty || chat.uploading {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(chat.attachments) { attachment in
                            Image(nsImage: attachment.preview)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                                .frame(width: 56, height: 56)
                                .clipShape(.rect(cornerRadius: Theme.chipRadius))
                                .overlay(alignment: .topTrailing) {
                                    Button("Remove", systemImage: "xmark.circle.fill") { chat.remove(attachment) }
                                        .labelStyle(.iconOnly)
                                        .buttonStyle(.borderless)
                                        .padding(2)
                                }
                                .accessibilityLabel("Attached image")
                        }
                        if chat.uploading { ProgressView().controlSize(.small).accessibilityLabel("Uploading") }
                    }
                }
            }
            HStack(alignment: .bottom, spacing: 10) {
                Button("Attach Files", systemImage: "paperclip") { importing = true }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .font(.title3)
                    .help("Attach images or text files, or drop them here")
                TextField(placeholder, text: $chat.draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(1...8)
                    .focused($focused)
                    .focusEffectDisabled() // the composer's own border already shows where typing goes
                    .onKeyPress(.return, phases: .down) { press in
                        // A multi-line field submits on Shift-Return too; chat apps use it for a new line.
                        // The binding doesn't reach the field while it's being edited, so insert at the caret as Option-Return does.
                        guard press.modifiers.contains(.shift),
                              let editor = NSApp.currentEvent?.window?.firstResponder else { return .ignored }
                        return editor.tryToPerform(#selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)), with: nil) ? .handled : .ignored
                    }
                    .onSubmit(chat.send)
                if chat.streaming {
                    Button("Stop", systemImage: "stop.circle.fill", action: chat.stop)
                        .keyboardShortcut(".", modifiers: .command)
                        .help("Stop (⌘.)")
                } else {
                    Button("Send", systemImage: "arrow.up.circle.fill", action: chat.send)
                        .keyboardShortcut(.return, modifiers: .command)
                        .disabled(chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && chat.attachments.isEmpty
                                  || chat.uploading)
                        .help("Send (Return or ⌘Return)")
                }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .font(.title2)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        // Circular corners: one line is shorter than twice the radius, and continuous corners then draw stray marks at the ends.
        .background(Theme.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.composerRadius, style: .circular))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.composerRadius, style: .circular)
                .stroke(targeted ? Theme.accent : Theme.hairlineStrong, lineWidth: targeted ? 2 : 1)
        }
        .dropDestination(for: URL.self) { urls, _ in
            chat.attach(urls)
            return true
        } isTargeted: { targeted = $0 }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.image, .text, .sourceCode, .json], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): chat.attach(urls)
            case .failure(let error): chat.notice = "Couldn't open the file: \(error.localizedDescription)"
            }
        }
        .onAppear { focused = true }
    }
}

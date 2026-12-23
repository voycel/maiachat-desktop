import SwiftUI

/// File ▸ New Chat (⇧⌘N) in the key main window.
/// Written out by hand: `@Entry` needs the SwiftUIMacros plugin, which Command Line Tools don't ship.
struct NewChatKey: FocusedValueKey {
    typealias Value = () -> Void
}

extension FocusedValues {
    var newChat: (() -> Void)? {
        get { self[NewChatKey.self] }
        set { self[NewChatKey.self] = newValue }
    }
}

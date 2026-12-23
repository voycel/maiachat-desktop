import SwiftUI

/// SwiftUI's `State` property wrapper, used as `@ViewState private var …`.
/// The macOS 27 SDK makes `@State` a macro whose plugin ships only with Xcode, so a Command Line Tools
/// build can't expand it; a typealias resolves to the property wrapper itself. Swap back to `@State`
/// once the app builds with Xcode.
typealias ViewState = SwiftUI.State

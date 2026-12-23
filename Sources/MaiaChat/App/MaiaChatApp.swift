import MaiaCore
import SwiftUI

/// Every window, sheet and popover inherits the same semantic colours and type scale.
private struct AppearanceSceneRoot<Content: View>: View {
    @Environment(AppModel.self) private var app
    @ViewBuilder let content: () -> Content

    var body: some View {
        let palette = app.studioStore.activePalette
        content()
            .font(app.studioStore.uiFont(13))
            .foregroundStyle(palette.textPrimary)
            .background(palette.windowBackground)
            .tint(palette.accent)
            .environment(\.studioPalette, palette)
            .preferredColorScheme(app.appearance.colorScheme)
    }
}

@main
struct MaiaChatApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @FocusedValue(\.newChat) private var newChat

    var body: some Scene {
        WindowGroup("MaiaChat", id: "main") {
            AppearanceSceneRoot {
                MainWindow()
            }
            .environment(delegate.app)
        }
        .commands {
            CommandGroup(after: .newItem) {
                Button("New Chat") { newChat?() }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                    .disabled(newChat == nil)
                Button("Quick Ask") { delegate.app.showQuickAsk() }
                    .keyboardShortcut(.space, modifiers: .option)
                Divider()
                Button("Refresh Account & Models") { Task { await delegate.app.refresh() } }
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(!delegate.app.signedIn)
                Button("API Keys & Models…") { delegate.app.openSettings(tab: .apiKeys) }
                Button("Subscriptions…") { delegate.app.openSettings(tab: .subscriptions) }
                Button("This Mac (Local Bridge)…") { delegate.app.openSettings(tab: .bridge) }
                Divider()
                Button(delegate.app.broadcastCleanMode ? "Exit Broadcast Clean Mode" : "Broadcast Clean Mode") {
                    delegate.app.toggleBroadcastCleanMode()
                }
                .keyboardShortcut("b", modifiers: [.command, .shift])
                .disabled(delegate.app.recordingMode)
                Button(delegate.app.recordingMode ? "Exit Recording Mode" : "Recording Mode") {
                    delegate.app.recordingMode.toggle()
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
            }

            CommandGroup(after: .toolbar) {
                Button("Appearance & Typography…") {
                    delegate.app.openSettings(tab: .appearance)
                }
                Menu("Appearance") {
                    ForEach(AppAppearance.allCases) { option in
                        Button {
                            delegate.app.appearance = option
                        } label: {
                            HStack {
                                if delegate.app.appearance == option {
                                    Image(systemName: "checkmark")
                                }
                                Text(option.title)
                            }
                        }
                    }
                    Divider()
                    ForEach(StudioThemePreset.allCases.filter { $0 != .system }) { preset in
                        Button {
                            delegate.app.studioStore.themePreset = preset
                        } label: {
                            HStack {
                                if delegate.app.studioStore.themePreset == preset {
                                    Image(systemName: "checkmark")
                                }
                                Text(preset.displayName)
                            }
                        }
                    }
                }
                Button("Toggle Dark Mode") {
                    delegate.app.toggleDarkMode()
                }
                .keyboardShortcut("d", modifiers: [.command, .shift])
                Divider()
                Button("Increase Font Size") {
                    delegate.app.studioStore.zoomIn()
                }
                .keyboardShortcut("+", modifiers: .command)
                Button("Decrease Font Size") {
                    delegate.app.studioStore.zoomOut()
                }
                .keyboardShortcut("-", modifiers: .command)
                Button("Reset Font Size") {
                    delegate.app.studioStore.resetZoom()
                }
                .keyboardShortcut("0", modifiers: .command)
            }
        }

        WindowGroup("Chat", id: "chat", for: ChatRoute.self) { $route in
            AppearanceSceneRoot {
                Group {
                    if let route, let chat = delegate.app.chat(for: route) {
                        NavigationStack { ChatView(chat: chat) }
                    } else {
                        ContentUnavailableView("This chat isn't available", systemImage: "bubble.left.and.exclamationmark.bubble.right")
                    }
                }
                .frame(minWidth: 520, minHeight: 480)
            }
            .environment(delegate.app)
        }

        WindowGroup("Computer", id: "computer", for: ComputerRoute.self) { $route in
            AppearanceSceneRoot {
                Group {
                    if let route { ComputerView(route: route) }
                }
            }
            .environment(delegate.app)
        }

        Window("Quick Ask", id: "quick-ask") {
            AppearanceSceneRoot {
                QuickAskView()
            }
            .environment(delegate.app)
        }
        .windowLevel(.floating)
        .windowResizability(.contentSize)
        .defaultPosition(.top)

        MenuBarExtra("MaiaChat", systemImage: "bubble.left.and.text.bubble.right") {
            AppearanceSceneRoot {
                QuickAskView()
            }
            .environment(delegate.app)
        }
        .menuBarExtraStyle(.window)

        Settings {
            AppearanceSceneRoot {
                SettingsView()
            }
            .environment(delegate.app)
        }
    }
}

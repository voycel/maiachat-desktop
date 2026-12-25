/// What the main window's sidebar can show in the detail pane.
enum SidebarItem: Hashable, Codable {
    case archon
    case plugins
    case localEngines
    case googleColab
    case codeStudio
    case mediaStudio
    case computerUse
    case session(String)
    case project(String)
    case cloudProject(String)
    case maia
    /// A fresh chat with Maia that becomes `.chat` once it is sent.
    case newChat
    case agent(String)
    case room(String)
    case chat(String)
    case harnesses
    case routines
    case activity
}

/// Which tab to focus when opening Settings programmatically.
enum SettingsTab: String, Hashable, CaseIterable, Identifiable {
    case account = "Account"
    case appearance = "Appearance"
    case plugins = "Plugins"
    case apiKeys = "API Keys"
    case googleColab = "Google Colab"
    case remoteGPU = "Remote GPU"
    case localAPI = "Local API Server"
    case subscriptions = "Subscriptions"
    case bridge = "This Mac"
    case quickAsk = "Quick Ask"

    var id: String { rawValue }
}

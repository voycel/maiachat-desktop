import MaiaCore
import SwiftUI

/// MaiaChat ▸ Settings: Account, API Keys (OpenRouter, MaiaChat Keys, Cloud Providers),
/// Subscriptions, Local Mac Device Bridge, and Quick Ask hotkey.
/// Uses a custom Studio Graphite tab bar so both Dark and Light Mode render with crisp contrast on macOS 27.
struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @AppStorage("quickAskHotKey") private var hotKeyEnabled = true
    @ViewState private var advanced = false

    private static let tabs: [(tab: SettingsTab, label: String, icon: String)] = [
        (.account, "Account", "person.circle"),
        (.appearance, "Appearance", "paintbrush"),
        (.plugins, "Plugins", "puzzlepiece.extension"),
        (.apiKeys, "API Keys", "key.fill"),
        (.googleColab, "Colab", "cloud.bolt"),
        (.localAPI, "Local API", "network"),
        (.remoteGPU, "Remote GPU", "server.rack"),
        (.subscriptions, "Subscriptions", "cable.connector"),
        (.bridge, "This Mac", "desktopcomputer"),
        (.quickAsk, "Quick Ask", "bolt.fill"),
    ]

    var body: some View {
        @Bindable var app = app
        let palette = app.studioStore.activePalette
        VStack(spacing: 0) {
            tabBar
            Divider().overlay(palette.hairline)
            Group {
                switch app.selectedSettingsTab {
                case .account:
                    accountTab
                case .appearance:
                    AppearanceSettingsTab()
                case .plugins:
                    PluginsSettingsTab()
                case .apiKeys:
                    APIKeysSettingsTab()
                case .googleColab:
                    GoogleColabStudioView()
                case .localAPI:
                    if let server = app.localAPI {
                        LocalAPISettingsTab(server: server)
                    } else {
                        ContentUnavailableView("Local keys unavailable", systemImage: "lock",
                                               description: Text("Check Application Support permissions and restart MaiaChat."))
                    }
                case .remoteGPU:
                    RemoteGPUSettingsTab(store: app.mediaStore.remote)
                case .subscriptions:
                    SubscriptionsSettingsTab()
                case .bridge:
                    LocalBridgeSettingsTab()
                case .quickAsk:
                    quickAskTab
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(palette.windowBackground)
        .frame(width: 960, height: 660)
        .sheet(isPresented: $app.presentingSettingsSignIn) {
            SignInView(isSheet: true)
                .environment(app)
        }
        .onAppear { advanced = app.advanced }
        .onChange(of: app.advanced) { _, value in advanced = value }
        .onChange(of: advanced) { _, value in
            guard value != app.advanced else { return }
            Task { await app.setAdvanced(value) }
        }
        .onChange(of: hotKeyEnabled) { _, enabled in
            if enabled { app.hotKey.register { app.showQuickAsk() } } else { app.hotKey.unregister() }
        }
    }

    private var tabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Theme.space1) {
                ForEach(Self.tabs, id: \.tab) { item in
                    let selected = app.selectedSettingsTab == item.tab
                    Button {
                        app.selectedSettingsTab = item.tab
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: item.icon)
                                .font(.system(size: 12, weight: .medium))
                            Text(item.label)
                                .font(.system(size: 12.5, weight: selected ? .medium : .regular))
                                .lineLimit(1)
                        }
                        .foregroundStyle(selected ? Theme.textPrimary : Theme.textSecondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 7)
                        .background(
                            selected ? Theme.accentSubtle : Color.clear,
                            in: RoundedRectangle(cornerRadius: Theme.chipRadius)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.chipRadius)
                                .strokeBorder(selected ? Theme.accent.opacity(0.45) : Color.clear, lineWidth: 1)
                        )
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain).fixedSize()
                }
            }
            .padding(.horizontal, Theme.space4)
            .padding(.vertical, 10)
        }
        .background(Theme.cardBackground)
    }

    private var accountTab: some View {
        @Bindable var app = app
        return Form {
            Section("Account") {
                if app.signedIn {
                    LabeledContent(
                        "Signed in as",
                        value: app.redactedEmail(app.me?.user.email ?? app.me?.user.name)
                    )
                    LabeledContent("Usable models", value: "\(app.catalog.usable.count) ready (\(app.catalog.models.count) total)")
                    Toggle("Advanced experience", isOn: $advanced)
                        .disabled(app.me == nil)
                    Text("Advanced shows every model, developer tools, and full agent controls. Normal keeps things simple.")
                        .font(.callout)
                        .foregroundStyle(Theme.textSecondary)
                    HStack {
                        Button("Refresh Account & Models") { Task { await app.refresh() } }
                        Spacer()
                        Button("Sign Out", role: .destructive) { Task { await app.signOut(resetServer: true) } }
                    }
                } else {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Running in Local Studio mode")
                            Text("Sign in to connect MaiaChat Cloud agents, routines, API keys, and cloud computers")
                                .font(.callout)
                                .foregroundStyle(Theme.textSecondary)
                        }
                        Spacer()
                        Button("Sign in to Cloud…") {
                            app.presentingSettingsSignIn = true
                        }
                        .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))
                    }
                }
            }

            if app.signedIn {
                Section("MaiaChat Cloud Credits") {
                    if let wallet = app.cloudWallet {
                        LabeledContent("Plan", value: "\(wallet.planDisplayName) (\(wallet.planStatus))")
                        LabeledContent("Available balance", value: wallet.formattedBalance)
                        LabeledContent(
                            "Zero-refusal ZDR models",
                            value: wallet.uncensoredUnlocked ? "Unlocked" : (wallet.uncensoredPaidEligible ? "Confirm 18+ policy on web" : "Requires $10+ credit top-up")
                        )
                    } else {
                        Text("Loading credit balance…")
                            .font(.callout)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    HStack(spacing: Theme.space2) {
                        Button("Top up $10 Credits") {
                            NSWorkspace.shared.open(app.cloudTopUpURL(amountUSD: 10))
                        }
                        .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))
                        Button("Manage Billing & Keys") {
                            if let url = URL(string: "/settings/billing", relativeTo: app.api.baseURL)?.absoluteURL {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        Spacer()
                        Button("Refresh Balance") {
                            Task { await app.loadCloudCredits() }
                        }
                        .controlSize(.small)
                    }
                }
            }

            Section("Appearance") {
                Picker("Theme", selection: $app.appearance) {
                    ForEach(AppAppearance.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                Text("Applies immediately across Main Window, Code Studio, Quick Ask, and Settings (⌘⇧D to toggle Dark Mode)")
                    .font(.callout)
                    .foregroundStyle(Theme.textSecondary)
            }

            Section("Presentation") {
                Toggle("Broadcast Clean Mode (⌘⇧B)", isOn: $app.broadcastCleanMode)
                    .disabled(app.recordingMode)
                Text("Masks home directory paths, emails, and key hints while boosting live telemetry legibility for 4K screen recording")
                    .font(.callout)
                    .foregroundStyle(Theme.textSecondary)
            }

            Section("Server") {
                LabeledContent("Address", value: app.server)
                if app.offline {
                    Label("Currently offline — cannot reach \(app.api.serverLabel)", systemImage: "wifi.slash")
                        .foregroundStyle(Theme.danger)
                }
                if app.isCustomServer {
                    Button("Switch Back to https://maiachat.com") {
                        app.resetToDefaultServer()
                    }
                    .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))
                } else {
                    Text("Change the server on the sign-in screen if you self-host MaiaChat")
                        .font(.callout)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(Theme.windowBackground)
    }

    private var quickAskTab: some View {
        Form {
            Section("Quick Ask") {
                Text("Quick Ask opens a lightweight floating Maia panel over any app so you can ask questions, drop screenshots or files, and get instant answers without switching windows.")
                    .font(.callout)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack {
                    Button {
                        app.showQuickAsk()
                    } label: {
                        Label("Open Quick Ask Now", systemImage: "bolt.fill")
                    }
                    .buttonStyle(StudioPrimaryButtonStyle(controlSize: .regular))
                    Spacer()
                }

                Toggle("Open Quick Ask with ⌥Space", isOn: $hotKeyEnabled)
                if hotKeyEnabled && !app.hotKey.isRegistered {
                    Text("Another app is using ⌥Space, so the shortcut isn't active")
                        .font(.callout)
                        .foregroundStyle(Theme.danger)
                }
                Text("Also available from the menu bar, Services › Ask MaiaChat, or by dropping files on the Dock icon")
                    .font(.callout)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(Theme.windowBackground)
    }
}

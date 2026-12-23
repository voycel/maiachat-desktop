import AppKit
import MaiaCore
import SwiftUI

/// Manage subscription connections (GitHub Copilot OAuth, Codex CLI, Claude Code, Grok, Kimi, Qwen,
/// OpenCode, MiniMax, LM Studio / LM Link, MLX-LM, oMLX, Unsloth Studio) in sync with This Mac.
struct SubscriptionsSettingsTab: View {
    @Environment(AppModel.self) private var app
    @ViewState private var busyId: String?
    @ViewState private var startingBridge = false
    @ViewState private var feedback: String?
    @ViewState private var error: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.space4) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Subscription & local runtime connections")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Theme.textPrimary)
                        Text("Use your existing subscriptions (Copilot, Codex, Claude Code, LM Studio, oMLX) without uploading tokens")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                    Button {
                        Task {
                            await app.engineStore.rescan()
                            await app.bridge.scan()
                            if app.signedIn {
                                await app.loadProviderConnections()
                                await app.loadDeviceAccess()
                            }
                        }
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                // Live Device Bridge Status Banner whenever bridge is not running
                if !app.bridge.running {
                    deviceBridgeStatusBanner
                }

                if let feedback {
                    Label(feedback, systemImage: "checkmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.done)
                }
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.danger)
                }

                if app.providerConnections.providers.isEmpty {
                    VStack(spacing: Theme.space2) {
                        Image(systemName: "cable.connector")
                            .font(.system(size: 22))
                            .foregroundStyle(Theme.textMuted)
                        Text("No subscription providers loaded")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Theme.textPrimary)
                        Text("Sign in to MaiaChat Cloud and refresh to manage account subscription connections")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textSecondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(Theme.space6)
                    .studioCard()
                } else {
                    ForEach(app.providerConnections.providers) { provider in
                        providerCard(provider)
                    }
                }
            }
            .padding(Theme.space4)
        }
        .background(Theme.windowBackground)
        .task {
            await app.bridge.scan(autoStartIfPaired: false)
            if app.signedIn {
                await app.loadProviderConnections()
                await app.loadDeviceAccess()
            }
        }
    }

    private var deviceBridgeStatusBanner: some View {
        let isPaired = app.bridge.config != nil
        return HStack(spacing: Theme.space3) {
            StatusDot(color: Theme.working, size: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(isPaired ? "Device Bridge is stopped" : "This Mac is not paired yet")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                Text(isPaired
                     ? "Start the Device Bridge so MaiaChat Cloud can reach your local engines and subscription CLIs"
                     : "Pair this Mac once to expose local engines and subscription CLIs to MaiaChat Cloud")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer(minLength: 8)
            if isPaired {
                Button(startingBridge ? "Starting…" : "Start Bridge") {
                    startBridgeAndRefresh()
                }
                .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))
                .disabled(startingBridge || app.bridge.nodePath == nil)
            } else {
                Button("Pair & Start Bridge…") {
                    app.selectedSettingsTab = .bridge
                }
                .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))
            }
        }
        .padding(Theme.space3)
        .background(Theme.working.opacity(0.11), in: RoundedRectangle(cornerRadius: Theme.controlRadius))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.controlRadius)
                .strokeBorder(Theme.working.opacity(0.32), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func providerCard(_ provider: ProviderDefinition) -> some View {
        let matching = app.providerConnections.accounts.filter {
            $0.provider == provider.id && $0.isActiveRecord
        }
        let connected = matching.first(where: \.isConnected) ?? matching.first
        let liveLocalEngine = mappedLocalEngineStatus(for: provider)
        let detectedLocalCLI = mappedDetectedCLI(for: provider)

        VStack(alignment: .leading, spacing: Theme.space2) {
            HStack(spacing: Theme.space2) {
                Text(provider.name)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)

                if let connected {
                    StudioTag(
                        text: connected.isConnected ? "Connected" : "Needs verification",
                        foreground: connected.isConnected ? Theme.done : Theme.working,
                        background: connected.isConnected ? Theme.done.opacity(0.14) : Theme.working.opacity(0.16),
                        border: (connected.isConnected ? Theme.done : Theme.working).opacity(0.35)
                    )
                } else if !provider.available {
                    StudioTag(text: "Unavailable")
                }

                if let liveLocalEngine, liveLocalEngine.isLive {
                    StudioTag(
                        text: "Live locally on :\(String(liveLocalEngine.effectivePort))",
                        foreground: Theme.done,
                        background: Theme.done.opacity(0.12),
                        border: Theme.done.opacity(0.32),
                        monospaced: true
                    )
                } else if let detectedLocalCLI {
                    StudioTag(
                        text: "\(detectedLocalCLI.name) ready on Mac",
                        foreground: Theme.done,
                        background: Theme.done.opacity(0.12),
                        border: Theme.done.opacity(0.3)
                    )
                }

                Spacer()

                if let connected {
                    Button("Disconnect", role: .destructive) { disconnect(connected) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(busyId != nil)
                }
            }

            Text(provider.description)
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)

            if let note = provider.policyNote, !note.isEmpty {
                Text(note)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textMuted)
            }

            if let lastErr = connected?.metadata?.lastVerificationError, !lastErr.isEmpty {
                Text("Last check failed: \(lastErr)")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.danger)
            }

            if provider.available {
                HStack(spacing: Theme.space2) {
                    if provider.supportsOAuth && provider.id == "copilot" {
                        Button("Connect GitHub Copilot (Web OAuth) ↗") {
                            if let url = URL(string: "\(app.server)/api/provider-connections/github-copilot/oauth") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    if provider.supportsLocalRuntime {
                        Button(busyId == "\(provider.id):status"
                               ? "Checking…"
                               : (connected != nil ? "Refresh Status" : "Connect Local Runtime")) {
                            run(provider, operation: "status")
                        }
                        .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))
                        .disabled(busyId != nil)

                        if provider.supportsSmokeTest && connected != nil {
                            Button(busyId == "\(provider.id):test" ? "Testing…" : "Test") {
                                run(provider, operation: "test")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(busyId != nil)
                        }
                    }
                }
                .padding(.top, 2)
            }
        }
        .studioCard(padding: Theme.space4, cornerRadius: Theme.cardRadius)
    }

    private func mappedLocalEngineStatus(for provider: ProviderDefinition) -> EngineStatus? {
        if provider.id == "lmstudio-link" {
            return app.engineStore.status(for: .lmstudio)
        }
        if let desc = EngineDescriptor.descriptor(forRawID: provider.id) {
            return app.engineStore.status(for: desc.id)
        }
        if let profile = provider.profile, let desc = EngineDescriptor.descriptor(forRawID: profile) {
            return app.engineStore.status(for: desc.id)
        }
        return nil
    }

    private func mappedDetectedCLI(for provider: ProviderDefinition) -> MacBridgeManager.LocalRuntimeStatus? {
        app.bridge.installedCLIs.first { $0.id == provider.id && $0.detected }
    }

    private func startBridgeAndRefresh() {
        startingBridge = true
        feedback = nil
        error = nil
        app.bridge.start()
        Task {
            try? await Task.sleep(for: .milliseconds(700))
            if app.signedIn {
                await app.loadDeviceAccess()
                await app.loadProviderConnections()
                await app.loadModels(refresh: true)
            }
            if app.bridge.running {
                feedback = "Device Bridge started and provider connections refreshed"
            } else if let err = app.bridge.error {
                error = err
            }
            startingBridge = false
        }
    }

    private func run(_ provider: ProviderDefinition, operation: String) {
        busyId = "\(provider.id):\(operation)"
        feedback = nil
        error = nil
        Task {
            do {
                let reply = try await app.runProviderRuntime(provider: provider, operation: operation)
                if reply.status == "awaiting_approval" {
                    feedback = "Check Activity to approve the \(provider.name) runtime command"
                } else {
                    feedback = "\(provider.name) \(operation) succeeded and models were refreshed"
                }
            } catch {
                self.error = error.localizedDescription
            }
            busyId = nil
        }
    }

    private func disconnect(_ account: ProviderAccount) {
        busyId = account.id
        feedback = nil
        error = nil
        Task {
            do {
                try await app.disconnectProviderAccount(account)
                feedback = "Disconnected \(account.displayName ?? account.provider)"
            } catch {
                self.error = error.localizedDescription
            }
            busyId = nil
        }
    }
}

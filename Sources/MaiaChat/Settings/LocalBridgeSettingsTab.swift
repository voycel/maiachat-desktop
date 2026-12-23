import MaiaCore
import SwiftUI

/// Native control panel for pairing this Mac with MaiaChat so all 13 local Apple Silicon engines
/// and local subscription CLIs (Claude Code, Codex, OpenCode, Antigravity, Copilot, etc.) work inside MaiaChat.
struct LocalBridgeSettingsTab: View {
    @Environment(AppModel.self) private var app
    @ViewState private var scopePreset = MacBridgeManager.ScopePreset.modelsOnly
    @ViewState private var unlockPassword = ""
    @ViewState private var pairing = false
    @ViewState private var error: String?
    @ViewState private var feedback: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.space4) {
                detectedCard
                bridgeCard
                if !app.pairedDevices.isEmpty {
                    pairedDevicesCard
                }
            }
            .padding(Theme.space4)
        }
        .background(Theme.windowBackground)
        .task {
            await app.bridge.scan(autoStartIfPaired: app.signedIn)
            if app.signedIn { await app.loadDeviceAccess() }
        }
    }

    private var detectedCard: some View {
        VStack(alignment: .leading, spacing: Theme.space3) {
            HStack {
                Text("Detected on this Mac")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                Button("Rescan") { Task { await app.bridge.scan() } }
                    .controlSize(.small)
            }

            HStack(spacing: Theme.space3) {
                HStack(spacing: 6) {
                    StatusDot(color: app.bridge.nodePath != nil ? Theme.done : Theme.danger)
                    Text(app.bridge.nodePath != nil ? "Node.js ready" : "Node.js missing")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                }
                HStack(spacing: 6) {
                    StatusDot(color: app.bridge.liveLocalEngines.isEmpty ? Theme.textMuted : Theme.done)
                    Text("\(app.bridge.liveLocalEngines.count) of 13 engines live (\(app.bridge.totalLiveLocalModels) models)")
                        .font(.system(size: 12))
                        .monospacedDigit()
                        .foregroundStyle(Theme.textSecondary)
                }
            }

            if !app.bridge.liveLocalEngines.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 165), spacing: 8)], alignment: .leading, spacing: 8) {
                    ForEach(app.bridge.liveLocalEngines) { engine in
                        HStack(spacing: 6) {
                            StatusDot(color: Theme.done, size: 6)
                            Text(engine.descriptor.displayName)
                                .font(.system(size: 12, weight: .medium))
                                .lineLimit(1)
                            Spacer()
                            Text(":\(String(engine.effectivePort))")
                                .font(.system(size: 11, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(Theme.textMuted)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Theme.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
                    }
                }
            }

            let foundCLIs = app.bridge.installedCLIs.filter(\.detected)
            if !foundCLIs.isEmpty {
                Text("Detected CLIs: \(foundCLIs.map(\.name).joined(separator: ", "))")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
            } else {
                Text("No local subscription CLIs detected in PATH")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textMuted)
            }
        }
        .studioCard()
    }

    private var bridgeCard: some View {
        VStack(alignment: .leading, spacing: Theme.space3) {
            Text("MaiaChat Device Bridge")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.textPrimary)

            if let config = app.bridge.config {
                HStack {
                    StatusDot(color: app.bridge.running ? Theme.done : Theme.textMuted, size: 8)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(app.bridge.running ? "Bridge running" : "Paired (bridge stopped)")
                            .font(.system(size: 13, weight: .medium))
                        Text("Server: \(config.effectiveServer ?? app.server)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Theme.textMuted)
                    }
                    Spacer()
                    if app.bridge.running {
                        Button("Stop bridge") { app.bridge.stop() }
                    } else {
                        Button("Start bridge") {
                            app.bridge.start()
                            Task {
                                try? await Task.sleep(for: .milliseconds(700))
                                if app.signedIn {
                                    await app.loadDeviceAccess()
                                    await app.loadProviderConnections()
                                    await app.loadModels(refresh: true)
                                }
                            }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            } else {
                Text("Pair this Mac to expose your 14 local Apple Silicon engines and coding CLIs to \(app.api.serverLabel).")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
            }

            Picker("Permission scope", selection: $scopePreset) {
                ForEach(MacBridgeManager.ScopePreset.allCases) { preset in
                    Text(preset.rawValue).tag(preset)
                }
            }

            if app.deviceStepUp?.unlocked != true && app.deviceStepUp?.passwordAvailable == true {
                SecureField("Account password (required to unlock pairing)", text: $unlockPassword)
                    .textFieldStyle(.roundedBorder)
            }

            HStack(spacing: Theme.space2) {
                Button(pairing ? "Pairing…" : (app.bridge.config == nil ? "Pair this Mac & start bridge" : "Re-pair this Mac")) {
                    pairMac()
                }
                .buttonStyle(.borderedProminent)
                .disabled(pairing || app.bridge.busy || app.bridge.nodePath == nil || !app.signedIn)

                if let device = app.pairedDevices.first(where: { $0.id == app.bridge.config?.deviceId }) {
                    Button("Enable all local engines") {
                        Task {
                            error = nil
                            feedback = nil
                            do {
                                let scopes = scopePreset == .codingTools ? ["apps", "files", "shell"] : ["apps"]
                                try await app.enableDeviceAccessForLocalModels(deviceId: device.id, scopes: scopes)
                                feedback = "Enabled local engine & subscription access for \(device.name)"
                            } catch {
                                self.error = (error as? APIError)?.message ?? error.localizedDescription
                            }
                        }
                    }
                }
            }

            if let status = app.bridge.statusMessage ?? feedback {
                Text(app.redactedDiagnostic(status)).font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
            }
            if let err = app.bridge.error ?? error {
                Label(app.redactedDiagnostic(err), systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.danger)
            }

            if !app.broadcastCleanMode, !app.bridge.logs.isEmpty {
                DisclosureGroup("Bridge output (\(app.bridge.logs.count) lines)") {
                    ScrollView {
                        Text(app.bridge.logs.suffix(25).joined(separator: "\n"))
                            .font(.system(size: 11, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .frame(height: 110)
                    .padding(8)
                    .background(Theme.codeBackground, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
                }
                .font(.system(size: 12))
            }
        }
        .studioCard()
    }

    private var pairedDevicesCard: some View {
        VStack(alignment: .leading, spacing: Theme.space2) {
            Text("Paired computers on account")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.textPrimary)
            ForEach(app.pairedDevices) { device in
                HStack {
                    StatusDot(color: device.isOnline ? Theme.done : Theme.textMuted, size: 6)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(device.name).font(.system(size: 13, weight: .medium))
                        Text([device.platform, device.agentVersion.map { "v\($0)" }, device.isOnline ? "Online" : "Offline"]
                            .compactMap { $0 }.joined(separator: " · "))
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.textMuted)
                    }
                    Spacer()
                    Button("Revoke", role: .destructive) {
                        Task { try? await app.revokePairedDevice(device) }
                    }
                    .controlSize(.small)
                }
                .padding(.vertical, 4)
            }
        }
        .studioCard()
    }

    private func pairMac() {
        pairing = true
        error = nil
        feedback = nil
        Task {
            do {
                if app.deviceStepUp?.unlocked != true {
                    try await app.unlockDeviceControl(password: unlockPassword.isEmpty ? nil : unlockPassword)
                    unlockPassword = ""
                }
                let pairingCode = try await app.createDevicePairingCode(allowAdmin: false)
                let scriptBytes = try await app.downloadBridgeScript()
                let ok = await app.bridge.pairAndStart(
                    server: app.server,
                    code: pairingCode.code,
                    scriptBytes: scriptBytes,
                    preset: scopePreset
                )
                if ok {
                    await app.loadDeviceAccess()
                    if let id = app.bridge.config?.deviceId {
                        let scopes = scopePreset == .codingTools ? ["apps", "files", "shell"] : ["apps"]
                        try await app.enableDeviceAccessForLocalModels(deviceId: id, scopes: scopes)
                    }
                    await app.loadProviderConnections()
                    await app.loadModels(refresh: true)
                    feedback = "This Mac is paired and connected across all detected local engines"
                }
            } catch {
                self.error = (error as? APIError)?.message ?? error.localizedDescription
            }
            pairing = false
        }
    }
}

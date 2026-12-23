import AppKit
import MaiaCore
import SwiftUI

/// Manage:
/// 1. Standalone OpenRouter Key (Login Keychain, works offline/Local Studio Mode in Code Studio),
/// 2. MaiaChat External API Keys (Generate / Copy once / Revoke via `/api/external-api-keys` + ready-to-copy Claude Code & OpenAI/Codex snippets),
/// 3. Cloud Account Provider API Keys (OpenRouter, Ollama Cloud, OpenAI, Anthropic, Google, xAI, MiniMax, Perplexity, Deepgram).
struct APIKeysSettingsTab: View {
    @Environment(AppModel.self) private var app
    // Standalone OpenRouter (Keychain)
    @ViewState private var localOpenRouterInput = ""
    @ViewState private var localOpenRouterNotice: String?

    // MaiaChat Personal / External API Keys
    @ViewState private var newMaiaKeyName = ""
    @ViewState private var createdMaiaKey: CreatedExternalAPIKey?
    @ViewState private var disclosure = APIKeyDisclosure()
    @ViewState private var confirmingReveal = false
    @ViewState private var externalKeyBusy = false
    @ViewState private var externalKeyError: String?
    @ViewState private var copiedTag: String?

    // Provider API Keys (Cloud Account)
    @ViewState private var selectedProvider = "openrouter"
    @ViewState private var apiKeyInput = ""
    @ViewState private var labelInput = ""
    @ViewState private var busy = false
    @ViewState private var feedback: String?
    @ViewState private var error: String?

    private var currentProvider: APIKeyProvider {
        APIKeyProvider.entry(for: selectedProvider) ?? APIKeyProvider.all[0]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.space4) {
                if app.broadcastCleanMode {
                    Label("Privacy is on. Key hints are masked. Copy a new key without showing it on screen.", systemImage: "eye.slash")
                        .font(app.studioStore.uiFont(12, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                }
                standaloneOpenRouterCard
                maiaChatAPIKeysCard
                if app.signedIn {
                    providerAPIKeyAddCard
                    savedProviderKeysCard
                    providerUsageCard
                }
            }
            .padding(Theme.space4)
        }
        .background(Theme.windowBackground)
        .task {
            app.refreshStandaloneOpenRouterKeyStatus()
            if app.signedIn {
                await app.loadAPIKeys()
            }
        }
        .onChange(of: app.studioStore.presentation.privacy) { hideKey() }
        .onChange(of: createdMaiaKey?.id) { hideKey() }
        .onDisappear { hideKey() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            hideKey()
        }
        .task(id: copiedTag) {
            guard copiedTag != nil else { return }
            try? await Task.sleep(for: .seconds(2))
            copiedTag = nil
        }
    }

    // MARK: - 1. Standalone OpenRouter Key (Local Studio)

    private var standaloneOpenRouterCard: some View {
        VStack(alignment: .leading, spacing: Theme.space3) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Standalone OpenRouter key (Code Studio)")
                        .font(app.studioStore.uiFont(14, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                    Text("Stored locally in macOS Keychain. Enables OpenRouter models and Hybrid Local + OpenRouter loops even without signing in.")
                        .font(app.studioStore.uiFont(12))
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                if app.hasStandaloneOpenRouterKey {
                    StudioTag(
                        text: "Saved in Keychain",
                        foreground: Theme.done,
                        background: Theme.done.opacity(0.12),
                        border: Theme.done.opacity(0.3)
                    )
                    .fixedSize()
                } else if app.openRouterKeyNeedsUnlock {
                    StudioTag(
                        text: "Keychain locked",
                        foreground: Theme.working,
                        background: Theme.working.opacity(0.14),
                        border: Theme.working.opacity(0.35)
                    )
                    .fixedSize()
                } else {
                    StudioTag(
                        text: "Not set",
                        foreground: Theme.textMuted,
                        background: Theme.raisedBackground
                    )
                    .fixedSize()
                }
            }

            if app.openRouterKeyNeedsUnlock {
                HStack(spacing: Theme.space2) {
                    Text("Key exists in Login Keychain but needs permission after app rebuild")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textSecondary)
                    Spacer(minLength: 4)
                    Button("Unlock Key") {
                        if app.unlockStandaloneOpenRouterKey() {
                            localOpenRouterNotice = "Unlocked OpenRouter key from Keychain"
                        } else {
                            localOpenRouterNotice = "Keychain unlock was cancelled — approve access or paste a new key below"
                        }
                    }
                    .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))
                    .fixedSize()
                }
                .padding(10)
                .background(Theme.working.opacity(0.10), in: RoundedRectangle(cornerRadius: Theme.chipRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.chipRadius)
                        .strokeBorder(Theme.working.opacity(0.32), lineWidth: 1)
                )
            }

            HStack(spacing: Theme.space2) {
                SecureField("sk-or-v1-…", text: $localOpenRouterInput)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))

                Button("Save") {
                    do {
                        try app.saveStandaloneOpenRouterKey(localOpenRouterInput)
                        localOpenRouterInput = ""
                        localOpenRouterNotice = "Saved OpenRouter key to Keychain"
                        Task { await app.loadOpenRouterModels(force: true) }
                    } catch {
                        localOpenRouterNotice = error.localizedDescription
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(localOpenRouterInput.trimmingCharacters(in: .whitespacesAndNewlines).count < 8)

                if app.hasStandaloneOpenRouterKey || app.openRouterKeyNeedsUnlock {
                    Button("Clear", role: .destructive) {
                        app.clearStandaloneOpenRouterKey()
                        localOpenRouterNotice = "Removed standalone OpenRouter key"
                    }
                    .buttonStyle(.bordered)
                }
            }

            if let localOpenRouterNotice {
                Text(localOpenRouterNotice)
                    .font(app.studioStore.uiFont(12))
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .studioCard()
    }

    // MARK: - 2. MaiaChat External API Keys (Claude Code & OpenAI/Codex)

    private var maiaChatAPIKeysCard: some View {
        VStack(alignment: .leading, spacing: Theme.space3) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("MaiaChat API keys (Claude Code & external apps)")
                        .font(app.studioStore.uiFont(14, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                    Text("Generate a MaiaChat personal key to connect Claude Code, Codex, OpenCode, or any Anthropic/OpenAI client directly to your MaiaChat models.")
                        .font(app.studioStore.uiFont(12))
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                if app.signedIn {
                    StudioTag(text: app.externalAPIKeys.count == 1 ? "1 key" : "\(app.externalAPIKeys.count) keys", monospaced: true)
                }
            }

            if !app.signedIn {
                HStack(spacing: Theme.space2) {
                    Text("Sign in to MaiaChat Cloud to generate personal API keys")
                        .font(app.studioStore.uiFont(12))
                        .foregroundStyle(Theme.textSecondary)
                    Spacer()
                    Button("Sign in") { app.presentingSettingsSignIn = true }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                }
            } else {
                HStack(spacing: Theme.space2) {
                    PrivateTextField(title: "Key label (e.g. Claude Code on M5 Ultra)", text: $newMaiaKeyName)
                        .textFieldStyle(.roundedBorder)
                    Button(externalKeyBusy ? "Generating…" : "Generate Key") {
                        generateExternalKey()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(externalKeyBusy || newMaiaKeyName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if let externalKeyError {
                    Label(app.broadcastCleanMode ? "Key request failed" : externalKeyError, systemImage: "exclamationmark.triangle.fill")
                        .font(app.studioStore.uiFont(12))
                        .foregroundStyle(Theme.danger)
                }

                // One-time display banner for newly generated key + Claude Code & OpenAI snippets
                if let created = createdMaiaKey {
                    createdKeyRevealBox(created)
                }

                if app.externalAPIKeys.isEmpty {
                    Text("No MaiaChat API keys created yet")
                        .font(app.studioStore.uiFont(12))
                        .foregroundStyle(Theme.textMuted)
                } else {
                    VStack(spacing: 0) {
                        ForEach(app.externalAPIKeys) { key in
                            let expired = isExpired(key.expiresAt)
                            let active = key.isActive && !expired
                            HStack(spacing: Theme.space2) {
                                StatusDot(color: active ? Theme.done : Theme.textMuted, size: 6)
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(app.broadcastCleanMode ? "Personal key" : key.name)
                                            .font(.system(size: 13, weight: .medium))
                                            .foregroundStyle(active ? Theme.textPrimary : Theme.textMuted)
                                        Text(app.broadcastCleanMode ? "maia_sk_••••" : key.maskedKey)
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(Theme.textMuted)
                                        if !key.isActive {
                                            StudioTag(
                                                text: "Revoked",
                                                foreground: Theme.textMuted,
                                                background: Theme.raisedBackground
                                            )
                                        } else if expired {
                                            StudioTag(
                                                text: "Expired",
                                                foreground: Theme.working,
                                                background: Theme.working.opacity(0.14)
                                            )
                                        }
                                    }
                                    HStack(spacing: 6) {
                                        Text(key.scopes.joined(separator: " · "))
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(Theme.textMuted)
                                            .lineLimit(1)
                                        if let exp = formattedShortDate(key.expiresAt) {
                                            Text("· Expires \(exp)")
                                                .font(.system(size: 11))
                                                .foregroundStyle(expired ? Theme.working : Theme.textMuted)
                                        }
                                    }
                                }
                                Spacer()
                                if key.isActive {
                                    Button("Revoke", role: .destructive) {
                                        revokeExternalKey(key)
                                    }
                                    .controlSize(.small)
                                    .disabled(externalKeyBusy)
                                }
                            }
                            .padding(.vertical, 6)
                            if key.id != app.externalAPIKeys.last?.id {
                                Divider().overlay(Theme.hairline)
                            }
                        }
                    }
                }
            }
        }
        .studioCard()
    }

    private func createdKeyRevealBox(_ created: CreatedExternalAPIKey) -> some View {
        let privacy = app.studioStore.presentation.privacy
        let revealed = privacy != .recording && disclosure.isRevealed(id: created.id, privacy: privacy)

        return VStack(alignment: .leading, spacing: Theme.space3) {
            HStack {
                Text("Save your new key before dismissing")
                    .font(app.studioStore.uiFont(13, weight: .semibold))
                Spacer()
                Button("Dismiss") {
                    hideKey()
                    createdMaiaKey = nil
                }
                .buttonStyle(.borderless)
            }

            HStack(spacing: Theme.space2) {
                if revealed {
                    Text(verbatim: created.key)
                        .font(app.studioStore.codeFont())
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Label("Key hidden", systemImage: "lock.fill")
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                Button(revealed ? "Hide" : "Reveal…") {
                    if revealed { hideKey() } else { confirmingReveal = true }
                }
                .disabled(privacy == .recording)
                .alert("Reveal your key on screen?", isPresented: $confirmingReveal) {
                    Button("Cancel", role: .cancel) {}
                        .keyboardShortcut(.defaultAction)
                    Button("Reveal Key", role: .destructive) {
                        disclosure.confirm(id: created.id, privacy: privacy)
                    }
                } message: {
                    Text("Anyone watching or recording your screen can read this key and both setup snippets. Stop screen sharing or recording first. Copy Key keeps it hidden.")
                }
                Button(copiedTag == "raw" ? "Copied" : "Copy Key") {
                    copyText(created.key, tag: "raw")
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(Theme.space3)
            .background(Theme.codeBackground, in: RoundedRectangle(cornerRadius: Theme.chipRadius))

            if privacy.masksPersonalInfo {
                Label(privacy == .recording ? "Recording Mode · Key hidden" : revealed ? "Key visible on camera. Hide it before continuing." : "Revealing this key will show it on camera.",
                      systemImage: "exclamationmark.triangle")
                    .font(app.studioStore.uiFont(12, weight: .medium))
                    .foregroundStyle(Theme.working)
            }

            snippetBlock(title: "Claude Code (Anthropic Messages API)", tag: "claude", revealed: revealed) {
                created.claudeCodeSnippet(serverBaseURL: app.api.baseURL)
            }
            snippetBlock(title: "Codex / OpenCode / OpenAI SDK", tag: "openai", revealed: revealed) {
                created.openAIClientSnippet(serverBaseURL: app.api.baseURL)
            }
        }
        .padding(Theme.space3)
        .background(Theme.done.opacity(0.06), in: RoundedRectangle(cornerRadius: Theme.controlRadius))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.controlRadius)
                .strokeBorder(Theme.done.opacity(0.3), lineWidth: 1)
        )
    }

    private func hideKey() {
        confirmingReveal = false
        disclosure.hide()
    }

    private func snippetBlock(title: String, tag: String, revealed: Bool, snippet: @escaping () -> String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                Button(copiedTag == tag ? "Copied" : "Copy snippet") {
                    copyText(snippet(), tag: tag)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
            if revealed {
                Text(verbatim: snippet())
                    .font(app.studioStore.codeFont(sizeDelta: -1))
                    .textSelection(.enabled)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.codeBackground, in: RoundedRectangle(cornerRadius: Theme.tagRadius))
            }
        }
    }

    // MARK: - 3. Cloud Account Provider Keys

    private var providerAPIKeyAddCard: some View {
        VStack(alignment: .leading, spacing: Theme.space3) {
            Text("Add or update cloud provider key")
                .font(app.studioStore.uiFont(14, weight: .medium))
                .foregroundStyle(Theme.textPrimary)

            Picker("Provider", selection: $selectedProvider) {
                ForEach(APIKeyProvider.all) { provider in
                    Text(provider.name).tag(provider.id)
                }
            }
            Text(currentProvider.subtitle)
                .font(app.studioStore.uiFont(12))
                .foregroundStyle(Theme.textSecondary)

            SecureField("API key", text: $apiKeyInput, prompt: Text(currentProvider.placeholder))
                .textFieldStyle(.roundedBorder)

            PrivateTextField(title: "Optional label (e.g. Work)", text: $labelInput)
                .textFieldStyle(.roundedBorder)

            HStack(spacing: Theme.space2) {
                Button("Test key") { testKey() }
                    .disabled(busy || apiKeyInput.trimmingCharacters(in: .whitespaces).count < 6)
                Button(busy ? "Saving…" : "Save key") { saveKey() }
                    .buttonStyle(.borderedProminent)
                    .disabled(busy || apiKeyInput.trimmingCharacters(in: .whitespaces).count < 10)
                Spacer()
                if let url = URL(string: currentProvider.docsURL) {
                    Link("Get \(currentProvider.name) key", destination: url)
                        .font(app.studioStore.uiFont(12))
                }
            }

            if let feedback {
                Label(feedback, systemImage: "checkmark.circle.fill")
                    .font(app.studioStore.uiFont(12))
                    .foregroundStyle(Theme.done)
            }
            if let error {
                Label(app.broadcastCleanMode ? "Provider key request failed" : error, systemImage: "exclamationmark.triangle.fill")
                    .font(app.studioStore.uiFont(12))
                    .foregroundStyle(Theme.danger)
            }
        }
        .studioCard()
    }

    private var savedProviderKeysCard: some View {
        VStack(alignment: .leading, spacing: Theme.space2) {
            HStack {
                Text("Saved account provider keys")
                    .font(app.studioStore.uiFont(14, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                StudioTag(text: "\(app.apiKeys.count)", monospaced: true)
                Spacer()
            }

            if app.apiKeys.isEmpty {
                Text("No provider keys saved on your MaiaChat account yet")
                    .font(app.studioStore.uiFont(12))
                    .foregroundStyle(Theme.textSecondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(app.apiKeys) { record in
                        keyRow(record)
                        if record.id != app.apiKeys.last?.id { Divider().overlay(Theme.hairline) }
                    }
                }
            }
        }
        .studioCard()
    }

    @ViewBuilder
    private var providerUsageCard: some View {
        if let meters = app.providerUsage?.meters, !meters.isEmpty {
            VStack(alignment: .leading, spacing: Theme.space2) {
                Text("Provider health & quota")
                    .font(app.studioStore.uiFont(14, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                ForEach(meters) { meter in
                    HStack {
                        Text(APIKeyProvider.entry(for: meter.provider)?.name ?? meter.provider)
                            .font(.system(size: 13, weight: .medium))
                        Spacer()
                        if let usage = meter.totalUsage {
                            Text("\(usage) calls")
                                .font(.system(size: 12, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(Theme.textSecondary)
                        }
                        if let status = meter.status {
                            StudioTag(
                                text: status.capitalized,
                                foreground: status == "healthy" ? Theme.done : Theme.working,
                                background: status == "healthy" ? Theme.done.opacity(0.14) : Theme.working.opacity(0.14)
                            )
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            .studioCard()
        }
    }

    @ViewBuilder
    private func keyRow(_ record: APIKeyRecord) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(APIKeyProvider.entry(for: record.provider)?.name ?? record.provider)
                        .font(.system(size: 13, weight: .medium))
                    if !app.broadcastCleanMode, let label = record.label, !label.isEmpty {
                        Text("· \(label)").foregroundStyle(Theme.textSecondary)
                    }
                    if let hint = record.keyHint {
                        Text(app.studioStore.presentation.privacy.keyHint(hint))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Theme.textMuted)
                    }
                }
                if let lastError = record.lastError, !lastError.isEmpty {
                    Text(app.broadcastCleanMode ? "Provider error" : lastError).font(.system(size: 11)).foregroundStyle(Theme.danger).lineLimit(2)
                } else {
                    Text(record.active ? "Active\(record.usageCount.map { " · \($0) uses" } ?? "")" : "Inactive")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textMuted)
                }
            }
            Spacer()
            Button("Remove", role: .destructive) { deleteKey(record) }
                .controlSize(.small)
                .disabled(busy)
        }
        .padding(.vertical, 6)
    }

    // MARK: - Actions

    private func copyText(_ text: String, tag: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copiedTag = tag
    }

    private func isExpired(_ iso: String?) -> Bool {
        guard let date = parseISO8601(iso) else { return false }
        return date < Date()
    }

    private func formattedShortDate(_ iso: String?) -> String? {
        guard let date = parseISO8601(iso) else { return nil }
        return date.formatted(date: .abbreviated, time: .omitted)
    }

    private func parseISO8601(_ iso: String?) -> Date? {
        guard let iso, !iso.isEmpty else { return nil }
        let withFrac = ISO8601DateFormatter()
        withFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = withFrac.date(from: iso) { return d }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: iso)
    }

    private func generateExternalKey() {
        let name = newMaiaKeyName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        externalKeyBusy = true
        externalKeyError = nil
        Task {
            do {
                let created = try await app.createExternalAPIKey(name: name)
                createdMaiaKey = created
                newMaiaKeyName = ""
            } catch {
                externalKeyError = (error as? APIError)?.message ?? error.localizedDescription
            }
            externalKeyBusy = false
        }
    }

    private func revokeExternalKey(_ key: ExternalAPIKeyRecord) {
        externalKeyBusy = true
        externalKeyError = nil
        Task {
            do {
                try await app.revokeExternalAPIKey(key)
                if createdMaiaKey?.id == key.id { createdMaiaKey = nil }
            } catch {
                externalKeyError = (error as? APIError)?.message ?? error.localizedDescription
            }
            externalKeyBusy = false
        }
    }

    private func testKey() {
        let key = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        busy = true
        feedback = nil
        error = nil
        Task {
            do {
                let reply = try await app.validateAPIKey(provider: selectedProvider, apiKey: key)
                if reply.valid == true {
                    feedback = "\(currentProvider.name) key verified."
                } else {
                    error = reply.error ?? reply.message ?? "Key validation failed."
                }
            } catch {
                self.error = error.localizedDescription
            }
            busy = false
        }
    }

    private func saveKey() {
        let key = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        busy = true
        feedback = nil
        error = nil
        Task {
            do {
                try await app.saveAPIKey(provider: selectedProvider, apiKey: key, label: labelInput)
                apiKeyInput = ""
                labelInput = ""
                feedback = "Saved \(currentProvider.name) key and refreshed your model list."
            } catch {
                self.error = error.localizedDescription
            }
            busy = false
        }
    }

    private func deleteKey(_ record: APIKeyRecord) {
        busy = true
        feedback = nil
        error = nil
        Task {
            do {
                try await app.deleteAPIKey(record)
                feedback = "Removed key and refreshed models."
            } catch {
                self.error = error.localizedDescription
            }
            busy = false
        }
    }
}

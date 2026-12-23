import MaiaCore
import SwiftUI

struct RemoteGPUEntry: View {
    @Environment(AppModel.self) private var app
    let store: RemoteGPUStore
    @ViewState private var chat = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "network").foregroundStyle(Theme.textSecondary)
            Text("Remote GPU").font(app.studioStore.uiFont(14, weight: .medium))
            Text(store.client == nil ? "Disconnected" : "\(store.models.count) models")
                .foregroundStyle(Theme.textSecondary)
            Spacer()
            if !store.chatModels.isEmpty { Button("Chat") { chat = true } }
            Button("Remote GPU Settings…") { app.openSettings(tab: .remoteGPU) }
        }.studioCard()
        .sheet(isPresented: $chat) { RemoteGPUChat(store: store) }
    }
}

struct RemoteGPUSettingsTab: View {
    @Environment(AppModel.self) private var app
    @Bindable var store: RemoteGPUStore
    @ViewState private var token = ""
    @ViewState private var remember = true
    @ViewState private var chat = false
    private var clean: Bool { app.broadcastCleanMode }
    private var connected: Bool { store.client != nil }
    private var canConnect: Bool { !clean && store.enabled && !store.endpoint.isEmpty }
    private var studio: WorkspaceStudioStore { app.studioStore }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        StatusDot(color: connected ? Theme.done : Theme.textMuted, size: 8)
                        Text("Standalone PC GPU inference").font(studio.uiFont(16, weight: .semibold))
                        Spacer()
                        Toggle("Enable Remote GPU", isOn: $store.enabled).toggleStyle(.switch)
                            .onChange(of: store.enabled) {
                                if !store.enabled { store.disconnect(); store.allowHTTP = false; token = "" }
                            }
                    }
                    Text("Connect to a Windows or Linux GPU server for chat, images or video. Only requests you send to a remote model leave this Mac. Device Bridge stays separate.")
                        .foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
                    Divider()
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 12) {
                        GridRow {
                            Text("Server URL")
                            PrivateTextField(title: "https://gpu.example.com/v1", text: $store.endpoint)
                                .onChange(of: store.endpoint) { token = ""; store.failure = nil }
                        }
                        GridRow {
                            Text("Bearer token")
                            SecureField(connected ? "Token hidden" : store.hasToken ? "Saved in Keychain" : "Enter a server token", text: $token)
                                .accessibilityLabel("Bearer token")
                        }
                        GridRow {
                            Color.clear.frame(width: 1, height: 1)
                            HStack {
                                Toggle("Save token in Keychain", isOn: $remember)
                                if store.hasToken { Button("Forget token") { store.forgetToken() } }
                                else if !store.endpoint.isEmpty && !connected { Button("Clear address") { store.clearAddress() } }
                            }
                        }
                    }.textFieldStyle(.roundedBorder).controlSize(.large)
                        .disabled(!store.enabled || connected || store.testing || clean)
                    Toggle("Allow unencrypted HTTP on a trusted private LAN", isOn: $store.allowHTTP)
                        .disabled(!store.enabled || connected || store.testing || clean)
                    if store.allowHTTP {
                        Label("Anyone on the network could read your token and prompts. Only use a private IPv4 address on a network you control.", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(Theme.working).fixedSize(horizontal: false, vertical: true)
                    } else {
                        Label("HTTPS required outside this Mac. Use a certificate trusted by macOS.", systemImage: "lock")
                            .foregroundStyle(Theme.textSecondary)
                    }
                    if clean {
                        Label("Recording privacy · Address and token hidden", systemImage: "eye.slash").foregroundStyle(Theme.working)
                    }
                    HStack {
                        if connected {
                            Label("Connected · \(store.models.count) models", systemImage: "checkmark.circle").foregroundStyle(Theme.done)
                        } else if store.testing {
                            ProgressView().controlSize(.small)
                            Text("Checking models…")
                        } else {
                            Text("Connect each session to use remote models.").foregroundStyle(Theme.textSecondary)
                        }
                        Spacer()
                        if connected || store.testing {
                            Button(store.testing ? "Cancel" : "Disconnect") { store.disconnect() }
                        } else {
                            Button("Test & Connect") {
                                store.connect(token: token, remember: remember)
                                token = ""
                            }.buttonStyle(StudioPrimaryButtonStyle())
                                .disabled(!canConnect).opacity(canConnect ? 1 : 0.5)
                        }
                    }
                    if let failure = store.failure { Text(failure).foregroundStyle(Theme.danger) }
                }.studioCard()
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Remote models").font(studio.uiFont(15, weight: .semibold))
                        Spacer()
                        if !store.chatModels.isEmpty { Button("Open chat") { chat = true } }
                    }
                    if store.models.isEmpty {
                        Text(connected ? "No compatible models returned. Check the server’s model permissions." :
                                "Test the connection to list models. Compatible image and video models appear in Media Studio.")
                            .foregroundStyle(Theme.textSecondary)
                    }
                    ForEach(Array(store.models.enumerated()), id: \.element.id) { i, model in
                        HStack {
                            Text(clean ? "Remote model \(i + 1)" : model.id).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text(model.capabilities.map { $0.rawValue.capitalized }.sorted().joined(separator: ", "))
                                .foregroundStyle(Theme.textSecondary)
                            Text(model.ready ? "Ready" : "Unavailable").foregroundStyle(model.ready ? Theme.done : Theme.working)
                        }
                    }
                }.studioCard()
            }.font(studio.uiFont(13)).padding(20)
        }
        .background(Theme.windowBackground)
        .sheet(isPresented: $chat) { RemoteGPUChat(store: store) }
        .onDisappear { token = "" }
        .onChange(of: clean) { token = "" }
    }
}

/// An inference-only chat. No tools, local context, attachments or saved transcripts.
private struct RemoteGPUChat: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let store: RemoteGPUStore
    @ViewState private var selection = ""
    @ViewState private var draft = ""
    @ViewState private var history = [RemoteGPUClient.Message]()
    @ViewState private var pending: Task<Void, Never>?
    @ViewState private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Remote GPU chat").font(.headline)
                Spacer()
                Button("Done") { dismiss() }
            }
            if app.broadcastCleanMode {
                Label("Remote conversation hidden while sharing", systemImage: "eye.slash")
            } else {
                Picker("Model", selection: $selection) {
                    ForEach(store.chatModels) { Text($0.id).tag($0.id) }
                }.disabled(pending != nil).onChange(of: selection) { history = []; failure = nil }
                ScrollViewReader { reader in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(history) { turn in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(turn.user ? "You" : "Remote GPU").foregroundStyle(Theme.textSecondary)
                                    Text(verbatim: turn.text).textSelection(.enabled)
                                }.id(turn.id)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.onChange(of: history.count) { reader.scrollTo(history.last?.id, anchor: .bottom) }
                }
                if let failure { Text(failure).foregroundStyle(Theme.danger) }
                HStack {
                    TextField("Message the remote model", text: $draft, axis: .vertical).lineLimit(1...5)
                    if pending != nil {
                        ProgressView().controlSize(.small)
                        Button("Stop") { pending?.cancel() }
                    } else {
                        Button("Send", action: send).keyboardShortcut(.return, modifiers: .command)
                            .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.client == nil)
                    }
                }
                Text("Messages go to the selected GPU server. Closing this window clears the conversation on this Mac.")
                    .foregroundStyle(Theme.textSecondary)
            }
        }.padding(20).frame(width: 580, height: 440).background(Theme.windowBackground)
            .onAppear { selection = store.chatModels.first?.id ?? "" }
            .onDisappear { pending?.cancel() }
            .onChange(of: store.client == nil) { if store.client == nil { dismiss() } }
    }

    private func send() {
        guard let client = store.client, let model = store.chatModels.first(where: { $0.id == selection }) else { return }
        let input = draft
        history.append(.init(text: input, user: true))
        draft = ""
        failure = nil
        pending = Task {
            defer { pending = nil }
            do {
                let reply = try await client.chat(model: model, messages: history)
                try Task.checkCancellation()
                history.append(reply)
            } catch {
                history.removeLast()
                if draft.isEmpty { draft = input }
                if !Task.isCancelled { failure = (error as? MediaFailure)?.errorDescription ?? "Remote chat unavailable." }
            }
        }
    }
}

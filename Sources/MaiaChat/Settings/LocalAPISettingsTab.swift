import AppKit
import MaiaCore
import Security
import SwiftUI

struct LocalAPISettingsTab: View {
    @Environment(AppModel.self) private var app
    let server: LocalAPIServer
    @AppStorage("localAPIPort") private var port = String(LocalAPIBinding.defaultPort)
    @ViewState private var lan = false
    @ViewState private var address = ""
    @ViewState private var identities: [SecIdentity] = []
    @ViewState private var selectedIdentity = -1
    @ViewState private var failure: String?
    @ViewState private var creating = false
    @ViewState private var created: (id: UUID, secret: String)?
    @ViewState private var disclosure = APIKeyDisclosure()
    @ViewState private var confirming = false
    @ViewState private var copied = ""
    @ViewState private var client = LocalAPIClient.curl

    private var studio: WorkspaceStudioStore { app.studioStore }
    private var privacy: PresentationPrivacy { studio.presentation.privacy }
    private var enabled: Bool { server.binding != nil }
    private var baseURL: String {
        server.binding?.baseURL ?? (lan ? "https://<private-host>/v1" : "http://127.0.0.1:\(Int(port) ?? LocalAPIBinding.defaultPort)/v1")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                connection
                if let message = failure ?? server.failure {
                    Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.danger)
                }
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Local keys").font(studio.uiFont(15, weight: .semibold))
                        Spacer()
                        if !creating && created == nil {
                            Button("Create Key…") { creating = true }
                                .buttonStyle(StudioPrimaryButtonStyle())
                        }
                    }
                    if creating {
                        LocalKeyForm { creating = false } save: { label, scopes, expires, rpm, models, cap in
                            created = try server.keys.create(label: label, scopes: scopes, expires: expires,
                                                             rpm: rpm, models: models, cloudCapMicros: cap)
                            creating = false
                            if cap != nil { Task { await app.loadOpenRouterModels() } }
                        }
                    } else if let created {
                        newKey(created.id, created.secret)
                    } else if server.keys.records.isEmpty {
                        Text("Create a separate key for each app. Cloud access is off by default.")
                            .foregroundStyle(Theme.textSecondary)
                    } else {
                        ForEach(Array(server.keys.records.enumerated()), id: \.element.id) { index, key in
                            keyRow(key, index: index)
                        }
                    }
                }
                .studioCard()
                if !creating {
                    if created != nil { snippets }
                    requests
                    if created == nil { snippets }
                }
            }
            .font(studio.uiFont(13))
            .foregroundStyle(Theme.textPrimary)
            .padding(20)
        }
        .background(Theme.windowBackground)
        .onAppear {
            if let binding = server.binding { lan = binding.lan; address = binding.lan ? binding.host : "" }
        }
        .onChange(of: privacy) { hide() }
        .onDisappear { hide(); created = nil }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in hide() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { _ in
            hide()
            created = nil
        }
        .task(id: copied) {
            guard !copied.isEmpty else { return }
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { copied = "" }
        }
    }

    private var connection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                StatusDot(color: server.listening ? Theme.done : Theme.textMuted, size: 8)
                Text(server.listening ? "Listening" : enabled ? "Starting…" : "Server off")
                    .font(studio.uiFont(16, weight: .semibold))
                Text(lan && privacy.masksPersonalInfo ? "Private LAN · TLS" : baseURL)
                    .font(studio.uiMonospacedFont(13))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                Spacer()
                Toggle("Local API Server", isOn: Binding(get: { enabled }, set: { toggle($0) }))
                    .labelsHidden().toggleStyle(.switch)
                    .accessibilityLabel("Local API Server")
            }
            Divider()
            HStack(spacing: 12) {
                Text("Port")
                TextField("Port", text: Binding(get: { port }, set: { value in
                    if value.utf8.count <= 5 && value.utf8.allSatisfy({ (48...57).contains($0) }) { port = value }
                }))
                    .frame(width: 76).disabled(enabled).accessibilityLabel("Server port")
                Toggle("Allow LAN access", isOn: $lan).disabled(enabled)
                    .onChange(of: lan) {
                        if lan && !enabled { loadIdentities() }
                        failure = nil
                    }
                Spacer()
                Text(lan ? "TLS required" : "This Mac only · Stops when MaiaChat quits")
                    .font(studio.uiFont(12)).foregroundStyle(Theme.textSecondary)
            }
            if lan {
                Label("Other devices on this network can connect. Use a trusted network and a certificate valid for this Mac’s LAN address.",
                      systemImage: "exclamationmark.triangle")
                    .fixedSize(horizontal: false, vertical: true).foregroundStyle(Theme.working)
                HStack {
                    PrivateTextField(title: "LAN IPv4 address", text: $address).frame(width: 168)
                    Picker("TLS identity", selection: $selectedIdentity) {
                        Text("Select from Keychain").tag(-1)
                        ForEach(identities.indices, id: \.self) { i in
                            Text(privacy.masksPersonalInfo ? "Identity \(i + 1)" : identityName(i)).tag(i)
                        }
                    }
                    Button("Refresh") { loadIdentities() }
                }
                .disabled(enabled)
            }
        }
        .studioCard()
    }

    private func loadIdentities() {
        var result: CFTypeRef?
        let query: [CFString: Any] = [kSecClass: kSecClassIdentity, kSecMatchLimit: kSecMatchLimitAll, kSecReturnRef: true]
        SecItemCopyMatching(query as CFDictionary, &result)
        identities = result as? [SecIdentity] ?? []
        selectedIdentity = -1
    }

    private func identityName(_ i: Int) -> String {
        var certificate: SecCertificate?
        SecIdentityCopyCertificate(identities[i], &certificate)
        return certificate.flatMap { SecCertificateCopySubjectSummary($0) as String? } ?? "Identity \(i + 1)"
    }

    private func toggle(_ on: Bool) {
        failure = nil
        guard on else { server.stop(); return }
        do {
            let identity = identities.indices.contains(selectedIdentity) ? identities[selectedIdentity] : nil
            let binding = try LocalAPIBinding(port: Int(port) ?? 0, lanAddress: lan ? address : nil, identity: identity)
            try server.start(binding)
            app.mediaStore.scan()
            Task {
                await app.engineStore.rescan()
                if server.keys.records.contains(where: { !$0.revoked && $0.cloudCapMicros != nil }),
                   app.hasStandaloneOpenRouterKey { await app.loadOpenRouterModels() }
            }
        } catch {
            failure = (error as? LocalAPIError)?.message ?? "Could not start the server. Check the address and port."
        }
    }

    private func keyRow(_ key: LocalAPIKey, index: Int) -> some View {
        let expired = key.expires.map { $0 <= Date() } ?? false
        let scopes = key.scopes.map(\.rawValue).sorted().joined(separator: ", ")
        let expiry = key.expires.map { "Expires " + $0.formatted(date: .abbreviated, time: .shortened) } ?? "Never expires"
        return HStack(spacing: 12) {
            Text(privacy.masksPersonalInfo ? "Key \(index + 1)" : key.label)
                .font(studio.uiFont(13, weight: .medium)).lineLimit(1).frame(width: 140, alignment: .leading)
            VStack(alignment: .leading, spacing: 4) {
                Text("\(scopes)  ·  \(key.rpm) req/min  ·  \(key.models.map { "\($0.count) selected" } ?? "All models")")
                Text("\(expiry)  ·  " + (key.cloudCapMicros.map {
                    String(format: "Cloud $%.4f of $%.2f", Double(key.spentMicros) / 1e6, Double($0) / 1e6)
                } ?? "Local only"))
                .font(studio.uiFont(12)).foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            if key.revoked || expired {
                Text(key.revoked ? "Revoked" : "Expired").foregroundStyle(Theme.textMuted)
            } else {
                Button("Revoke", role: .destructive) {
                    do { try server.revoke(key.id) } catch { failure = error.localizedDescription }
                }
                .help("Immediately disable this key and stop its active requests")
            }
        }
    }

    private func newKey(_ id: UUID, _ secret: String) -> some View {
        let revealed = privacy != .recording && disclosure.isRevealed(id: id.uuidString, privacy: privacy)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                if revealed {
                    Text(verbatim: secret).font(studio.uiMonospacedFont(12)).textSelection(.enabled)
                } else {
                    Label("Key hidden", systemImage: "lock.fill").foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                Button(revealed ? "Hide" : "Reveal…") {
                    if revealed { hide() } else { confirming = true }
                }
                .disabled(privacy == .recording)
                .alert("Reveal this key on screen?", isPresented: $confirming) {
                    Button("Cancel", role: .cancel) {}.keyboardShortcut(.defaultAction)
                    Button("Reveal Key", role: .destructive) { disclosure.confirm(id: id.uuidString, privacy: privacy) }
                } message: { Text("Anyone watching or recording can read the key. Copy Key keeps it hidden.") }
                Button(copied == "key" ? "Copied" : "Copy Key") { copy(secret, as: "key") }
                    .buttonStyle(StudioPrimaryButtonStyle())
                Button("Done") { hide(); created = nil }
            }
            if privacy.masksPersonalInfo {
                Label(privacy == .recording ? "Recording Mode · Copy Key keeps the key hidden." : revealed ? "Key visible on camera. Hide it before continuing." : "On camera · Copy Key keeps the key hidden. Reveal shows it on screen.",
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.working).font(studio.uiFont(13, weight: .medium))
            }
            Text("Save this key before clicking Done. Clipboard copies clear after 60 seconds.").foregroundStyle(Theme.textSecondary)
        }
    }

    private func hide() {
        confirming = false
        disclosure.hide()
    }

    private var requests: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Recent requests").font(studio.uiFont(15, weight: .semibold))
            if server.recent.isEmpty {
                Text("Requests appear here while MaiaChat is open. Prompts and credentials stay out of the log.")
                    .foregroundStyle(Theme.textSecondary)
            } else {
                ForEach(server.recent.prefix(12)) { item in
                    HStack(spacing: 12) {
                        Text(item.method).frame(width: 56, alignment: .leading)
                        Text(item.path)
                        Spacer()
                        Text(privacy.masksPersonalInfo && item.keyLabel != "—" ? "Private key" : item.keyLabel)
                            .foregroundStyle(Theme.textSecondary).lineLimit(1).frame(width: 132, alignment: .leading)
                        Text("\(item.status)").foregroundStyle((200..<300).contains(item.status) ? Theme.done : Theme.working)
                        Text(item.milliseconds == 0 ? "<1 ms" : "\(item.milliseconds) ms").frame(width: 92, alignment: .trailing)
                    }
                    .font(studio.uiMonospacedFont(12))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioCard()
    }

    private var snippets: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Client setup").font(studio.uiFont(15, weight: .semibold))
                Spacer()
                Picker("Client", selection: $client) {
                    ForEach(LocalAPIClient.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden().pickerStyle(.segmented).frame(width: 240)
                Button(copied == "snippet" ? "Copied" : "Copy snippet") {
                    copy(client.snippet(base: baseURL), as: "snippet")
                }.disabled(server.binding == nil && lan)
            }
            Text(verbatim: client.snippet(base: privacy.masksPersonalInfo && lan ? "https://<private-host>/v1" : baseURL))
                .font(studio.uiMonospacedFont(12)).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                .background(Theme.codeBackground, in: RoundedRectangle(cornerRadius: 8))
            Text("Set MAIA_API_KEY in your environment. Snippets never include the secret.")
                .font(studio.uiFont(12)).foregroundStyle(Theme.textSecondary)
        }
        .studioCard()
    }

    private func copy(_ value: String, as tag: String) {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(value, forType: .string)
        if tag == "key" {
            board.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
            board.setData(Data(), forType: .init("org.nspasteboard.TransientType"))
            let version = board.changeCount
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(60))
                if board.changeCount == version { board.clearContents() }
            }
        }
        copied = tag
    }
}

private enum LocalAPIClient: String, CaseIterable {
    case curl, python = "Python", node = "Node"
    func snippet(base: String) -> String {
        switch self {
        case .curl:
            "curl \"\(base)/models\" \\\n  -H \"Authorization: Bearer $MAIA_API_KEY\""
        case .python:
            """
            import os
            from openai import OpenAI
            client = OpenAI(base_url="\(base)", api_key=os.environ["MAIA_API_KEY"])
            print(client.models.list())
            """
        case .node:
            """
            import OpenAI from "openai";
            const client = new OpenAI({ baseURL: "\(base)", apiKey: process.env.MAIA_API_KEY });
            console.log(await client.models.list());
            """
        }
    }
}

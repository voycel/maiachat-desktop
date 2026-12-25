import MaiaCore
import SwiftUI

struct MediaEnginesView: View {
    @Environment(AppModel.self) private var app
    @Bindable var store: MediaStudioStore
    @ViewState private var pending: MediaEngineCatalog.Release?
    private var clean: Bool { app.broadcastCleanMode }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    title("Generation engines")
                    DriveModelButton(store: store)
                    Button {
                        store.downloaderModality = .image
                        store.showModelDownloader = true
                    } label: {
                        Label("Download from Hugging Face…", systemImage: "square.and.arrow.down")
                    }
                    .controlSize(.regular)
                    Spacer()
                    Button(store.checking ? "Checking…" : "Check for updates") { store.checkUpdates() }
                        .disabled(store.checking)
                }
                RemoteGPUEntry(store: store.remote)
                if !store.registrations.isEmpty {
                    title("Selected from drive")
                    ForEach(store.registrations) { entry in
                        HStack {
                            Label(entry.displayPath(app.studioStore.presentation.privacy), systemImage: "externaldrive")
                                .lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Button("Forget") { store.forget(entry) }.disabled(clean || store.busy || store.scanning)
                                .help("Remove this registration only. Files stay on disk. Standard folders are still scanned.")
                        }
                    }
                }
                if store.catalog == nil {
                    Text("Catalogue verification failed. Install and update are disabled.").foregroundStyle(Theme.danger)
                }
                ForEach(store.installations) { installation in
                    engineRow(installation)
                }
                if let message = store.status { Text(message).foregroundStyle(Theme.done) }
                Text("Managed builds use signed version pins and SHA-256 checks. Python engines require uv and Python 3.13. Existing installations stay in place.")
                    .foregroundStyle(Theme.textSecondary)
                Divider()
                title("Discovered models")
                if store.models.isEmpty { Text("No local media models found").foregroundStyle(Theme.textSecondary) }
                ForEach(store.models) { model in
                    MediaModelRow(model: model, store: store)
                        .padding(14)
                        .frame(maxWidth: 680, alignment: .leading)
                        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.hairline))
                }
                Divider()
                HStack {
                    title("Model folders")
                    Spacer()
                    Button("Add folder…") { store.addFolder() }.disabled(clean)
                }
                ForEach(Array(store.standard.enumerated()), id: \.offset) { i, url in
                    HStack {
                        folder(url.path, label: ["Images", "Video", "Hugging Face", "Hugging Face cache"][i])
                        if i < 2 && !FileManager.default.fileExists(atPath: url.path) && !clean {
                            Button("Create") {
                                do {
                                    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                                    store.scan()
                                } catch { store.error = "Could not create this folder. Check permissions." }
                            }
                        }
                    }
                }
                ForEach(Array(store.extra.enumerated()), id: \.element) { i, path in
                    HStack {
                        folder(path, label: "Custom folder \(i + 1)")
                        Button("Remove") { store.extra.removeAll { $0 == path }; store.saveFolders() }.disabled(clean)
                    }
                }
                Divider()
                title("External drives")
                Text("Only selected drives and folders are scanned. Large drives can take longer.").foregroundStyle(Theme.textSecondary)
                if store.drives.isEmpty { Text("No mounted external drives").foregroundStyle(Theme.textSecondary) }
                ForEach(Array(store.drives.enumerated()), id: \.element) { i, drive in
                    Toggle(clean ? "External drive \(i + 1)" : drive.path, isOn: Binding(
                        get: { store.enabled.contains(drive.path) },
                        set: { on in
                            store.enabled.removeAll { $0 == drive.path }
                            if on { store.enabled.append(drive.path) }
                            store.saveFolders()
                        })).disabled(clean)
                }
            }.padding(24).frame(maxWidth: 1000, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading)
        }
        .confirmationDialog("Install verified engine?", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }), titleVisibility: .visible, presenting: pending) { pin in
            Button("Install \(pin.engine.rawValue) \(pin.version)") { store.install(pin) }
        } message: { _ in Text("Download the pinned build and dependencies into a separate environment on this Mac. Model weights are excluded.") }
    }

    private func title(_ text: String) -> some View { Text(text).font(app.studioStore.uiFont(16, weight: .semibold)) }

    private func folder(_ path: String, label: String) -> some View {
        Label(clean ? "\(label) · Path hidden" : path, systemImage: "folder")
            .lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func engineRow(_ item: MediaInstallation) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.id.rawValue).font(app.studioStore.uiFont(14, weight: .medium))
                let version = item.version ?? "Version unknown"
                let summary = item.installed ? "\(item.managed ? "Managed" : "Installed") · \(version)" : "Not installed"
                Text(summary + (store.upstream[item.id].map { "    Upstream · " + $0 } ?? ""))
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            if store.installing == item.id {
                ProgressView().controlSize(.small)
                Text("Installing…")
            } else if let pin = store.catalog?.current(item.id) {
                if let version = item.version, let previous = store.catalog?.rollback(item.id, from: version) {
                    Button("Roll back to \(previous.version)") { pending = previous }
                }
                if item.version?.hasPrefix("commit ") == true {
                    if pin.version.hasSuffix(String((item.version ?? "").dropFirst(7))) {
                        Text("Pinned build").foregroundStyle(Theme.textSecondary)
                    } else {
                        Button("Install \(pin.version)") { pending = pin }
                    }
                } else if item.version == nil || EngineUpdateChecker.isNewerMediaVersion(pin.version, than: item.version ?? "") {
                    Button("\(item.installed ? "Update" : "Install") \(pin.version)") { pending = pin }
                } else {
                    Text("Current pinned version").foregroundStyle(Theme.textSecondary)
                }
            }
        }
        .disabled(store.installing != nil || store.busy)
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: 8))
    }
}

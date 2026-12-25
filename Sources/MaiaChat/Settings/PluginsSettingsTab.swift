import AppKit
import MaiaCore
import SwiftUI

/// Settings › Plugins: manage portable `~/.maiachat/plugins/` & workspace plugins,
/// browse the 5 official starter plugins, install from a local folder or GitHub URL,
/// and review explicit permission/MCP/hook trust prompts before enabling.
struct PluginsSettingsTab: View {
    @Environment(AppModel.self) private var app
    @ViewState private var githubURL = ""
    @ViewState private var installScope: PluginScope = .global
    @ViewState private var busy = false
    @ViewState private var statusBanner: String?
    @ViewState private var errorBanner: String?
    @ViewState private var pendingTrustPreview: StagedPluginPreview?

    private var installedIDs: Set<String> {
        Set(app.installedPlugins.map(\.manifest.id))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.space4) {
                headerRow

                if let errorBanner {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(Theme.danger)
                        Text(errorBanner)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textPrimary)
                        Spacer()
                        Button("Dismiss") { self.errorBanner = nil }
                            .buttonStyle(.borderless)
                            .font(.system(size: 11.5))
                    }
                    .padding(10)
                    .background(Theme.danger.opacity(0.12), in: RoundedRectangle(cornerRadius: Theme.chipRadius))
                }

                if let statusBanner {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Theme.done)
                        Text(statusBanner)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textPrimary)
                        Spacer()
                        Button("Dismiss") { self.statusBanner = nil }
                            .buttonStyle(.borderless)
                            .font(.system(size: 11.5))
                    }
                    .padding(10)
                    .background(Theme.done.opacity(0.12), in: RoundedRectangle(cornerRadius: Theme.chipRadius))
                }

                installControlsCard
                installedPluginsCard
                starterCatalogCard
            }
            .padding(Theme.space4)
        }
        .background(Theme.windowBackground)
        .onAppear {
            app.reloadPlugins()
        }
        .sheet(item: $pendingTrustPreview) { preview in
            PluginTrustPromptSheet(
                preview: preview,
                scope: installScope,
                hasWorkspace: app.studioStore.workspaceURL != nil,
                onConfirm: { scope, approval in
                    commitPreviewInstall(preview: preview, scope: scope, approval: approval)
                },
                onCancel: {
                    if preview.isTemporaryStage {
                        try? FileManager.default.removeItem(at: preview.stagedDirectoryURL)
                    }
                    pendingTrustPreview = nil
                }
            )
        }
    }

    private var headerRow: some View {
        HStack(alignment: .top, spacing: Theme.space3) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Portable Plugins")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                Text("Install portable plugin.json packages with SKILL.md progressive disclosure, MCP servers, slash commands, and hooks.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            Button {
                app.reloadPlugins()
            } label: {
                Label("Rescan", systemImage: "arrow.clockwise")
                    .font(.system(size: 12))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    private var installControlsCard: some View {
        VStack(alignment: .leading, spacing: Theme.space3) {
            HStack {
                Text("Install from GitHub or Local Folder")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                Picker("Scope", selection: $installScope) {
                    Text("Global").tag(PluginScope.global)
                    if app.studioStore.workspaceURL != nil {
                        Text("Workspace").tag(PluginScope.workspace)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: app.studioStore.workspaceURL != nil ? 180 : 90)
            }

            HStack(spacing: Theme.space2) {
                TextField("https://github.com/owner/plugin-repo", text: $githubURL)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))
                    .disabled(busy)
                Button("Preview & Install") {
                    previewGitHubInstall()
                }
                .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))
                .disabled(busy || githubURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Button("Local Folder…") {
                    chooseLocalPluginFolder()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(busy)
            }

            Text("Plugins are inspected read-only first. You review declared permissions, MCP commands, and hooks before anything is enabled.")
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.textMuted)
        }
        .padding(Theme.space3)
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.cardRadius))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius).strokeBorder(Theme.hairline))
    }

    private var installedPluginsCard: some View {
        VStack(alignment: .leading, spacing: Theme.space3) {
            HStack {
                Text("Installed Plugins (\(app.installedPlugins.count))")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                Text("~/.maiachat/plugins/")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.textMuted)
            }

            if app.installedPlugins.isEmpty {
                Text("No plugins installed yet. Install any starter plugin below to add slash commands like /review-pr and /security-scan.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.vertical, 6)
            } else {
                VStack(spacing: 0) {
                    ForEach(app.installedPlugins) { plugin in
                        installedRow(plugin)
                        if plugin.id != app.installedPlugins.last?.id {
                            Divider().overlay(Theme.hairline)
                        }
                    }
                }
            }
        }
        .padding(Theme.space3)
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.cardRadius))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius).strokeBorder(Theme.hairline))
    }

    private func installedRow(_ plugin: InstalledPlugin) -> some View {
        HStack(alignment: .top, spacing: Theme.space3) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(plugin.manifest.name)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                    Text("v\(plugin.manifest.version)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Theme.textMuted)
                    StudioTag(
                        text: plugin.scope == .workspace ? "Workspace" : "Global",
                        foreground: Theme.textSecondary,
                        background: Theme.raisedBackground
                    )
                    if !plugin.trusted {
                        StudioTag(
                            text: "Review needed",
                            foreground: Theme.working,
                            background: Theme.working.opacity(0.14)
                        )
                    }
                }
                Text(plugin.manifest.description)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)

                HStack(spacing: 10) {
                    if !plugin.skills.isEmpty {
                        Label("\(plugin.skills.count) skill\(plugin.skills.count == 1 ? "" : "s")", systemImage: "book")
                    }
                    if !plugin.commands.isEmpty {
                        Label(plugin.commands.map(\.trigger).joined(separator: ", "), systemImage: "command")
                    }
                    if !plugin.mcpServers.isEmpty {
                        Label("\(plugin.mcpServers.count) MCP", systemImage: "network")
                    }
                    if !plugin.hooks.isEmpty {
                        Label("\(plugin.hooks.count) hook\(plugin.hooks.count == 1 ? "" : "s")", systemImage: "bolt")
                    }
                }
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Theme.textMuted)
            }

            Spacer()

            HStack(spacing: 8) {
                Toggle("", isOn: Binding(
                    get: { plugin.enabled },
                    set: { next in togglePlugin(plugin, enabled: next) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)

                if plugin.isGitRepo {
                    Button {
                        updateGitPlugin(plugin)
                    } label: {
                        Image(systemName: "arrow.triangle.2.circlepath")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Update plugin via git pull --ff-only")
                }

                Button(role: .destructive) {
                    uninstallPlugin(plugin)
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Uninstall plugin")
            }
        }
        .padding(.vertical, 8)
    }

    private var starterCatalogCard: some View {
        VStack(alignment: .leading, spacing: Theme.space3) {
            HStack {
                Text("Official Starter Plugins (Apache 2.0)")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                Text("Works 100% offline")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.textMuted)
            }

            VStack(spacing: 0) {
                ForEach(StarterPluginsCatalog.all) { starter in
                    let alreadyInstalled = installedIDs.contains(starter.id)
                    HStack(alignment: .center, spacing: Theme.space3) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(starter.manifest.name)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(Theme.textPrimary)
                                Text(starter.manifest.id)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(Theme.textMuted)
                            }
                            Text(starter.manifest.description)
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.textSecondary)
                        }
                        Spacer()
                        if alreadyInstalled {
                            StudioTag(
                                text: "Installed",
                                foreground: Theme.done,
                                background: Theme.done.opacity(0.14)
                            )
                        } else {
                            Button("Review & Install") {
                                do {
                                    pendingTrustPreview = try app.pluginManager.previewStarterPlugin(starter)
                                    errorBanner = nil
                                } catch {
                                    errorBanner = error.localizedDescription
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                    .padding(.vertical, 8)
                    if starter.id != StarterPluginsCatalog.all.last?.id {
                        Divider().overlay(Theme.hairline)
                    }
                }
            }
        }
        .padding(Theme.space3)
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.cardRadius))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius).strokeBorder(Theme.hairline))
    }

    // MARK: - Actions

    private func previewGitHubInstall() {
        let raw = githubURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        busy = true
        errorBanner = nil
        statusBanner = nil
        Task {
            do {
                let preview = try await app.pluginManager.previewGitHubPlugin(repoURL: raw)
                pendingTrustPreview = preview
            } catch {
                errorBanner = error.localizedDescription
            }
            busy = false
        }
    }

    private func chooseLocalPluginFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Inspect Plugin"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            pendingTrustPreview = try app.pluginManager.inspectPluginDirectory(url, sourceLabel: url.lastPathComponent)
            errorBanner = nil
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    private func commitPreviewInstall(preview: StagedPluginPreview, scope: PluginScope, approval: PluginTrustApproval) {
        do {
            let installed = try app.pluginManager.installFromPreview(
                preview,
                scope: scope,
                workspaceURL: app.studioStore.workspaceURL,
                trust: approval
            )
            pendingTrustPreview = nil
            githubURL = ""
            errorBanner = nil
            statusBanner = "Installed \(installed.manifest.name) (\(installed.scope.rawValue))."
            app.reloadPlugins()
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    private func togglePlugin(_ plugin: InstalledPlugin, enabled: Bool) {
        if enabled && !plugin.trusted {
            if let preview = try? app.pluginManager.inspectPluginDirectory(plugin.directoryURL, sourceLabel: plugin.scope.displayName) {
                pendingTrustPreview = preview
            }
            return
        }
        do {
            try app.pluginManager.setEnabled(
                pluginID: plugin.manifest.id,
                enabled: enabled,
                manifestDigest: plugin.manifestDigestSHA256
            )
            app.reloadPlugins()
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    private func updateGitPlugin(_ plugin: InstalledPlugin) {
        busy = true
        Task {
            do {
                try await app.pluginManager.updateFromGit(
                    pluginID: plugin.manifest.id,
                    scope: plugin.scope,
                    workspaceURL: app.studioStore.workspaceURL
                )
                statusBanner = "Updated \(plugin.manifest.name) from git."
                app.reloadPlugins()
            } catch {
                errorBanner = error.localizedDescription
            }
            busy = false
        }
    }

    private func uninstallPlugin(_ plugin: InstalledPlugin) {
        do {
            try app.pluginManager.uninstall(
                pluginID: plugin.manifest.id,
                scope: plugin.scope,
                workspaceURL: app.studioStore.workspaceURL
            )
            statusBanner = "Uninstalled \(plugin.manifest.name)."
            app.reloadPlugins()
        } catch {
            errorBanner = error.localizedDescription
        }
    }
}

/// Explicit Trust & Permission Preview sheet displayed BEFORE any plugin is installed or enabled.
struct PluginTrustPromptSheet: View {
    let preview: StagedPluginPreview
    let scope: PluginScope
    let hasWorkspace: Bool
    let onConfirm: (PluginScope, PluginTrustApproval) -> Void
    let onCancel: () -> Void

    @ViewState private var selectedScope: PluginScope = .global
    @ViewState private var allowMCP = false
    @ViewState private var allowHooks = false
    @ViewState private var didInit = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space4) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Review Plugin Permissions")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                Text("\(preview.manifest.name) v\(preview.manifest.version) · \(preview.sourceLabel)")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(Theme.textSecondary)
            }

            Text(preview.manifest.description)
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.textSecondary)

            VStack(alignment: .leading, spacing: 8) {
                Text("Declared permissions")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                LabeledContent("Filesystem", value: preview.manifest.permissions.filesystem.displayLabel)
                LabeledContent("Network access", value: preview.manifest.permissions.network ? "Allowed" : "None")
                LabeledContent("Shell execution", value: preview.manifest.permissions.shell ? "Allowed" : "None")
            }
            .font(.system(size: 12))
            .padding(12)
            .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
            .overlay(RoundedRectangle(cornerRadius: Theme.chipRadius).strokeBorder(Theme.hairline))

            VStack(alignment: .leading, spacing: 6) {
                Text("Included capabilities")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                Text("Skills: \(preview.skills.isEmpty ? "None" : preview.skills.map(\.name).joined(separator: ", "))")
                Text("Commands: \(preview.commands.isEmpty ? "None" : preview.commands.map(\.trigger).joined(separator: ", "))")
                if !preview.mcpServers.isEmpty {
                    Toggle("Allow \(preview.mcpServers.count) MCP server(s): \(preview.mcpServers.map(\.name).joined(separator: ", "))", isOn: $allowMCP)
                }
                if !preview.hooks.isEmpty {
                    Toggle("Allow \(preview.hooks.count) lifecycle hook(s) (runs declared commands)", isOn: $allowHooks)
                }
            }
            .font(.system(size: 12))
            .foregroundStyle(Theme.textSecondary)

            if hasWorkspace {
                Picker("Install location", selection: $selectedScope) {
                    Text("Global (~/.maiachat/plugins)").tag(PluginScope.global)
                    Text("Current workspace (.maiachat/plugins)").tag(PluginScope.workspace)
                }
                .pickerStyle(.radioGroup)
                .font(.system(size: 12))
            }

            HStack {
                Button("Cancel") { onCancel() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Trust & Install") {
                    onConfirm(
                        selectedScope,
                        PluginTrustApproval(
                            approved: true,
                            allowMCPServers: allowMCP,
                            allowHooks: allowHooks
                        )
                    )
                }
                .buttonStyle(StudioPrimaryButtonStyle(controlSize: .regular))
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(Theme.space4)
        .frame(width: 500)
        .background(Theme.windowBackground)
        .onAppear {
            if !didInit {
                didInit = true
                selectedScope = scope
                allowMCP = !preview.mcpServers.isEmpty
                allowHooks = false
            }
        }
    }
}

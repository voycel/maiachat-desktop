import AppKit
import MaiaCore
import SwiftUI

/// Modal sheet for creating a new project on **This Mac** (local directory + optional `git init`)
/// or **MaiaChat Cloud** (persistent 24/7 Linux workspace on the server with optional Git repo URL).
struct NewProjectSheet: View {
    var initialTarget: StudioExecutionTarget = .thisMac
    var initialProjectName: String = ""
    var initialGitRepoURL: String = ""
    var onCreatedLocal: ((URL) -> Void)?
    var onCreatedCloud: ((CloudProjectBookmark) -> Void)?

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @ViewState private var target: StudioExecutionTarget = .thisMac
    @ViewState private var projectName = ""
    @ViewState private var parentDirectoryPath: String = WorkspaceManager.defaultProjectsParentURL.path
    @ViewState private var initializeGit = true
    @ViewState private var gitRepoURL = ""
    @ViewState private var busy = false
    @ViewState private var error: String?
    @ViewState private var didSeedInitialState = false

    private var trimmedName: String {
        projectName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isLocalNameValid: Bool {
        !trimmedName.isEmpty
            && trimmedName != "."
            && trimmedName != ".."
            && !trimmedName.contains("..")
            && !trimmedName.contains("/")
            && !trimmedName.contains("\\")
            && !trimmedName.contains("\0")
    }

    private var isCloudNameValid: Bool {
        !trimmedName.isEmpty
    }

    private var resolvedParentDirectory: URL {
        let trimmed = parentDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return WorkspaceManager.defaultProjectsParentURL }
        let expanded = (trimmed as NSString).expandingTildeInPath
        return URL(fileURLWithPath: expanded, isDirectory: true).standardizedFileURL
    }

    private var isParentDirectoryValid: Bool {
        let trimmed = parentDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("\0") else { return false }
        let resolved = resolvedParentDirectory
        return !WorkspaceManager.isInternalAgentDirectory(resolved.path)
    }

    private var canCreate: Bool {
        guard !busy else { return false }
        switch target {
        case .thisMac:
            return isLocalNameValid && isParentDirectoryValid
        case .maiaCloud:
            return isCloudNameValid && app.signedIn
        }
    }

    private var previewURL: URL {
        let leaf = isLocalNameValid ? trimmedName : "my-project"
        return resolvedParentDirectory.appending(path: leaf, directoryHint: .isDirectory).standardizedFileURL
    }

    private var cloudWorkspacePreview: String {
        "cloud://\(CloudProjectBookmark.sanitizeWorkspaceSlug(from: trimmedName))"
    }

    private var folderAlreadyExists: Bool {
        guard isLocalNameValid else { return false }
        return FileManager.default.fileExists(atPath: previewURL.path)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space4) {
            header

            targetSelector

            formCard

            if target == .maiaCloud && !app.signedIn {
                signInRequiredBanner
            }

            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.danger)
            }

            footerActions
        }
        .padding(Theme.space5)
        .frame(width: 540)
        .background(Theme.windowBackground)
        .onAppear {
            guard !didSeedInitialState else { return }
            didSeedInitialState = true
            target = initialTarget
            if !initialProjectName.isEmpty {
                projectName = initialProjectName
            }
            if !initialGitRepoURL.isEmpty {
                gitRepoURL = initialGitRepoURL
            }
        }
    }

    private var header: some View {
        HStack(spacing: Theme.space3) {
            ZStack {
                RoundedRectangle(cornerRadius: Theme.chipRadius)
                    .fill(Theme.accentSubtle)
                    .frame(width: 36, height: 36)
                Image(systemName: target == .maiaCloud ? "cloud.fill" : "folder.badge.plus")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.accentInk)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("New project")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                Text(target == .maiaCloud
                     ? "Create a persistent server workspace on \(app.api.serverLabel)"
                     : "Create a local folder and start a fresh Code Studio thread")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer()
        }
    }

    private var targetSelector: some View {
        VStack(alignment: .leading, spacing: Theme.space2) {
            Text("Where should this agent run?")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.textSecondary)

            HStack(spacing: Theme.space3) {
                targetCard(
                    for: .thisMac,
                    icon: "laptopcomputer",
                    title: "This Mac",
                    description: "Local folder on your Mac — uses Apple Silicon engines & Hybrid mode. Pauses if you shut off your Mac."
                )

                targetCard(
                    for: .maiaCloud,
                    icon: "cloud.fill",
                    title: "MaiaChat Cloud",
                    description: "Persistent Linux workspace on \(app.api.serverLabel) — keeps running 24/7 even when your Mac is powered off."
                )
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func targetCard(
        for option: StudioExecutionTarget,
        icon: String,
        title: String,
        description: String
    ) -> some View {
        let selected = target == option
        return Button {
            target = option
            error = nil
        } label: {
            VStack(alignment: .leading, spacing: Theme.space2) {
                HStack(spacing: Theme.space2) {
                    Image(systemName: icon)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(selected ? Theme.accentInk : Theme.textSecondary)
                        .frame(width: 18)
                    Text(title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                    Spacer(minLength: 4)
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 13))
                        .foregroundStyle(selected ? Theme.accent : Theme.textMuted.opacity(0.45))
                }

                Text(description)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(Theme.space3)
            .background(
                selected ? Theme.accentSubtle.opacity(0.55) : Theme.cardBackground,
                in: RoundedRectangle(cornerRadius: Theme.controlRadius)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.controlRadius)
                    .strokeBorder(selected ? Theme.accent : Theme.hairline, lineWidth: selected ? 1.5 : 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.controlRadius))
        }
        .buttonStyle(.plain)
    }

    private var formCard: some View {
        VStack(alignment: .leading, spacing: Theme.space3) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Project name")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                TextField(
                    target == .maiaCloud ? "e.g. overnight-api-refactor" : "e.g. local-agent-demo",
                    text: $projectName
                )
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 13))
                .onSubmit {
                    if canCreate { create() }
                }
            }

            if target == .thisMac {
                localFields
            } else {
                cloudFields
            }
        }
        .studioCard(padding: Theme.space4, cornerRadius: Theme.cardRadius)
    }

    @ViewBuilder
    private var localFields: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Parent folder")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
            HStack(spacing: Theme.space2) {
                if app.recordingMode || app.broadcastCleanMode {
                    HStack(spacing: 6) {
                        Image(systemName: "folder")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textMuted)
                        Text(app.redactedPath(resolvedParentDirectory.path))
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.head)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Theme.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.chipRadius)
                            .strokeBorder(Theme.hairline, lineWidth: 1)
                    )
                } else {
                    TextField("~/Desktop", text: $parentDirectoryPath)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                        .onSubmit {
                            if canCreate { create() }
                        }
                }

                Button("Choose…") { pickParentFolder() }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
            }
        }

        Toggle("Initialize Git repository", isOn: $initializeGit)
            .toggleStyle(.checkbox)
            .font(.system(size: 12.5))
            .foregroundStyle(Theme.textPrimary)

        VStack(alignment: .leading, spacing: 4) {
            Text("Location preview")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.textMuted)
            Text(app.redactedPath(previewURL.path))
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(isLocalNameValid ? Theme.textPrimary : Theme.textMuted)
                .lineLimit(2)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(Theme.codeBackground, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.chipRadius)
                        .strokeBorder(Theme.hairline, lineWidth: 1)
                )
            if folderAlreadyExists {
                Text("Folder already exists — MaiaChat will open it directly without overwriting existing files")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.working)
            }
        }
    }

    @ViewBuilder
    private var cloudFields: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Git repository URL (optional)")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
            TextField("https://github.com/org/repo", text: $gitRepoURL)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12.5, design: .monospaced))
                .onSubmit {
                    if canCreate { create() }
                }
        }

        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Server workspace path")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.textMuted)
                Spacer()
                Text(app.api.serverLabel)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.textMuted)
            }
            Text(app.redactedPath(cloudWorkspacePreview))
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(isCloudNameValid ? Theme.textPrimary : Theme.textMuted)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(Theme.codeBackground, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.chipRadius)
                        .strokeBorder(Theme.hairline, lineWidth: 1)
                )
        }
    }

    private var signInRequiredBanner: some View {
        HStack(spacing: Theme.space3) {
            StatusDot(color: Theme.working, size: 6)
            Text("Sign in to MaiaChat Cloud to create and run persistent 24/7 cloud workspaces")
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Theme.space2)
            Button("Sign in to MaiaChat Cloud…") {
                dismiss()
                Task { @MainActor in
                    app.presentingSignIn = true
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .fixedSize()
        }
        .padding(.horizontal, Theme.space3)
        .padding(.vertical, 10)
        .background(Theme.working.opacity(0.09), in: RoundedRectangle(cornerRadius: Theme.controlRadius))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.controlRadius)
                .strokeBorder(Theme.working.opacity(0.32), lineWidth: 1)
        )
    }

    private var footerActions: some View {
        HStack {
            Button("Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction)
                .disabled(busy)
            Spacer()
            Button(createButtonTitle) {
                create()
            }
            .buttonStyle(StudioPrimaryButtonStyle(controlSize: .regular))
            .opacity(canCreate ? 1.0 : 0.45)
            .keyboardShortcut(.defaultAction)
            .disabled(!canCreate)
        }
    }

    private var createButtonTitle: String {
        if busy { return "Creating…" }
        return target == .maiaCloud ? "Create Cloud Project" : "Create Project"
    }

    private func pickParentFolder() {
        let initial = WorkspaceManager.isInternalAgentDirectory(resolvedParentDirectory.path)
            ? WorkspaceManager.defaultProjectsParentURL
            : resolvedParentDirectory
        PanelPresenter.open(
            title: "Choose Parent Folder",
            prompt: "Select",
            initialDirectory: initial,
            canChooseFiles: false,
            canChooseDirectories: true,
            allowsMultipleSelection: false,
            canCreateDirectories: true
        ) { url in
            if !WorkspaceManager.isInternalAgentDirectory(url.path) {
                parentDirectoryPath = url.standardizedFileURL.path
            }
        }
    }

    private func create() {
        guard canCreate else { return }
        busy = true
        error = nil
        let name = trimmedName
        switch target {
        case .thisMac:
            let parent = resolvedParentDirectory
            let initGit = initializeGit
            Task {
                do {
                    let projectURL = try await app.studioStore.createNewProject(
                        name: name,
                        parentDirectory: parent,
                        initializeGit: initGit,
                        engineStore: app.engineStore
                    )
                    onCreatedLocal?(projectURL)
                    dismiss()
                } catch {
                    self.error = error.localizedDescription
                }
                busy = false
            }

        case .maiaCloud:
            let repo = gitRepoURL.trimmingCharacters(in: .whitespacesAndNewlines)
            Task {
                let project = await app.studioStore.createCloudProject(
                    name: name,
                    gitRepoURL: repo.isEmpty ? nil : repo
                )
                await app.studioStore.openCloudProject(
                    project,
                    api: app.signedIn ? app.api : nil,
                    catalog: app.catalog
                )
                onCreatedCloud?(project)
                dismiss()
                busy = false
            }
        }
    }
}

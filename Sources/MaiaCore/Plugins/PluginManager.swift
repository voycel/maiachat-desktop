import Foundation

public enum PluginManagerError: LocalizedError, Sendable {
    case invalidManifest(String)
    case invalidPluginID(String)
    case unsupportedSchemaVersion(Int)
    case trustRequired(String)
    case invalidGitHubURL(String)
    case gitOperationFailed(String)
    case pathEscape(String)

    public var errorDescription: String? {
        switch self {
        case .invalidManifest(let detail): "Invalid plugin.json: \(detail)"
        case .invalidPluginID(let id): "Invalid plugin id '\(id)'. Use lowercase alphanumeric characters and hyphens (3–64 chars)."
        case .unsupportedSchemaVersion(let v): "Unsupported plugin schemaVersion \(v) (expected 1)."
        case .trustRequired(let name): "Explicit user trust approval is required before enabling '\(name)'."
        case .invalidGitHubURL(let raw): "Only https://github.com/<owner>/<repo> plugin URLs are supported (got '\(raw)')."
        case .gitOperationFailed(let detail): "Git operation failed: \(detail)"
        case .pathEscape(let detail): "Plugin path refused for safety: \(detail)"
        }
    }
}

/// Manages portable MaiaChat plugins in `~/.maiachat/plugins/<id>/` (global) and
/// `<workspace>/.maiachat/plugins/<id>/` (project-scoped) with explicit SHA-256 trust records.
public final class PluginManager: Sendable {
    public let globalPluginsDirectory: URL
    public let stateFileURL: URL

    public init(
        globalPluginsDirectory: URL? = nil,
        stateFileURL: URL? = nil
    ) {
        let baseDir = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".maiachat", directoryHint: .isDirectory)
        self.globalPluginsDirectory = globalPluginsDirectory ?? baseDir.appending(path: "plugins", directoryHint: .isDirectory)
        self.stateFileURL = stateFileURL ?? baseDir.appending(path: "plugins-state.json")
    }

    public static func workspacePluginsDirectory(for workspaceURL: URL) -> URL {
        workspaceURL
            .appending(path: ".maiachat", directoryHint: .isDirectory)
            .appending(path: "plugins", directoryHint: .isDirectory)
    }

    // MARK: - Frontmatter Markdown Parsing (`SKILL.md` & `commands/*.md`)

    public struct ParsedFrontmatter: Hashable, Sendable {
        public let name: String?
        public let description: String?
        public let body: String
    }

    public static func parseFrontmatterMarkdown(_ raw: String) -> ParsedFrontmatter {
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
        let trimmed = normalized.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("---\n") else {
            return ParsedFrontmatter(name: nil, description: nil, body: trimmed)
        }
        let afterOpen = trimmed.dropFirst(4)
        guard let closeRange = afterOpen.range(of: "\n---") else {
            return ParsedFrontmatter(name: nil, description: nil, body: trimmed)
        }
        let header = String(afterOpen[..<closeRange.lowerBound])
        let body = String(afterOpen[closeRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)

        var name: String?
        var description: String?
        for line in header.split(separator: "\n", omittingEmptySubsequences: true) {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let key = parts[0].trimmingCharacters(in: .whitespaces).lowercased()
            var val = parts[1].trimmingCharacters(in: .whitespaces)
            if (val.hasPrefix("\"") && val.hasSuffix("\"")) || (val.hasPrefix("'") && val.hasSuffix("'")) {
                val = String(val.dropFirst().dropLast())
            }
            if key == "name" && !val.isEmpty { name = val }
            if key == "description" && !val.isEmpty { description = val }
        }
        return ParsedFrontmatter(name: name, description: description, body: body)
    }

    // MARK: - Pure Read-Only Inspection (NEVER executes scripts or commands)

    public func inspectPluginDirectory(
        _ directoryURL: URL,
        sourceLabel: String = "Local folder",
        isTemporaryStage: Bool = false
    ) throws -> StagedPluginPreview {
        let fm = FileManager.default
        let manifestURL = directoryURL.appending(path: "plugin.json")
        guard fm.fileExists(atPath: manifestURL.path) else {
            throw PluginManagerError.invalidManifest("Missing plugin.json in \(directoryURL.lastPathComponent)")
        }

        let manifestData = try Data(contentsOf: manifestURL)
        let manifest: PluginManifest
        do {
            manifest = try JSONDecoder().decode(PluginManifest.self, from: manifestData)
        } catch {
            throw PluginManagerError.invalidManifest(error.localizedDescription)
        }

        guard manifest.schemaVersion == 1 else {
            throw PluginManagerError.unsupportedSchemaVersion(manifest.schemaVersion)
        }
        guard PluginManifest.isValidPluginID(manifest.id) else {
            throw PluginManagerError.invalidPluginID(manifest.id)
        }

        var digestParts: [Data] = [manifestData]

        // Discover skills/*/SKILL.md (progressive disclosure)
        let skills = discoverSkills(in: directoryURL, pluginID: manifest.id)

        // Discover commands/*.md
        let commands = discoverCommands(in: directoryURL, pluginID: manifest.id)

        // Inspect mcp.json if declared
        var mcpServers: [PluginMCPServerSpec] = []
        if let mcpRel = manifest.capabilities.mcpServers, !mcpRel.isEmpty {
            let mcpURL = try safeRelativeURL(mcpRel, inside: directoryURL)
            if fm.fileExists(atPath: mcpURL.path) {
                let mcpData = try Data(contentsOf: mcpURL)
                digestParts.append(mcpData)
                mcpServers = parseMCPConfig(data: mcpData, pluginID: manifest.id)
            }
        }

        // Inspect hooks.json if declared
        var hooks: [PluginHookSpec] = []
        if let hooksRel = manifest.capabilities.hooks, !hooksRel.isEmpty {
            let hooksURL = try safeRelativeURL(hooksRel, inside: directoryURL)
            if fm.fileExists(atPath: hooksURL.path) {
                let hooksData = try Data(contentsOf: hooksURL)
                digestParts.append(hooksData)
                hooks = parseHooksConfig(data: hooksData, pluginID: manifest.id)
            }
        }

        let digest = PluginDigestHelper.sha256Hex(parts: digestParts)

        return StagedPluginPreview(
            manifest: manifest,
            stagedDirectoryURL: directoryURL,
            sourceLabel: sourceLabel,
            skills: skills,
            commands: commands,
            mcpServers: mcpServers,
            hooks: hooks,
            manifestDigestSHA256: digest,
            isTemporaryStage: isTemporaryStage
        )
    }

    // MARK: - Listing & Runtime Capability Projection

    public func listInstalledPlugins(workspaceURL: URL? = nil) -> [InstalledPlugin] {
        let records = loadTrustState()
        var results: [InstalledPlugin] = []

        results.append(contentsOf: scanDirectory(globalPluginsDirectory, scope: .global, trustRecords: records))
        if let workspaceURL {
            let wsDir = Self.workspacePluginsDirectory(for: workspaceURL)
            results.append(contentsOf: scanDirectory(wsDir, scope: .workspace, trustRecords: records))
        }

        return results.sorted { lhs, rhs in
            if lhs.scope != rhs.scope { return lhs.scope == .workspace }
            return lhs.manifest.name.localizedCaseInsensitiveCompare(rhs.manifest.name) == .orderedAscending
        }
    }

    /// Returns progressive-disclosure skills, slash commands, and trusted MCP servers across all enabled + trusted plugins.
    public func activeCapabilities(workspaceURL: URL? = nil) -> PluginCapabilitySummary {
        let active = listInstalledPlugins(workspaceURL: workspaceURL).filter { $0.enabled && $0.trusted }
        var skills: [PluginSkillDescriptor] = []
        var commands: [PluginSlashCommand] = []
        var mcpServers: [PluginMCPServerSpec] = []

        for plugin in active {
            skills.append(contentsOf: plugin.skills)
            commands.append(contentsOf: plugin.commands)
            if plugin.allowMCPServers {
                mcpServers.append(contentsOf: plugin.mcpServers)
            }
        }
        return PluginCapabilitySummary(skills: skills, commands: commands, mcpServers: mcpServers)
    }

    /// Loads the full `SKILL.md` body on demand for an enabled & trusted plugin skill.
    public func loadSkillBody(named skillName: String, workspaceURL: URL? = nil) -> String? {
        let normalized = skillName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let active = activeCapabilities(workspaceURL: workspaceURL)
        guard let skill = active.skills.first(where: {
            $0.name.lowercased() == normalized || $0.id.lowercased() == normalized
        }) else {
            return nil
        }
        guard let raw = try? String(contentsOfFile: skill.filePath, encoding: .utf8) else {
            return nil
        }
        let parsed = Self.parseFrontmatterMarkdown(raw)
        return parsed.body.isEmpty ? raw : parsed.body
    }

    /// Expands a `/command [args]` prompt if it matches an enabled & trusted plugin slash command.
    public func expandSlashCommand(
        _ rawPrompt: String,
        workspaceURL: URL? = nil
    ) -> (expandedPrompt: String, command: PluginSlashCommand)? {
        let trimmed = rawPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/") else { return nil }
        let parts = trimmed.split(maxSplits: 1, whereSeparator: \.isWhitespace)
        let trigger = String(parts[0]).lowercased()
        let remainder = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines) : ""

        let active = activeCapabilities(workspaceURL: workspaceURL)
        guard let command = active.commands.first(where: { $0.trigger.lowercased() == trigger }) else {
            return nil
        }

        let expanded: String
        if remainder.isEmpty {
            expanded = command.templateBody
        } else {
            expanded = "\(command.templateBody)\n\nUser focus:\n\(remainder)"
        }
        return (expanded, command)
    }

    // MARK: - Installation (Explicit Trust Gate Enforced)

    public func previewStarterPlugin(_ starter: StarterPluginDefinition) throws -> StagedPluginPreview {
        let tmpDir = FileManager.default.temporaryDirectory
            .appending(path: "maiachat-plugin-stage-\(UUID().uuidString)", directoryHint: .isDirectory)
        try writeStarterPluginFiles(starter, to: tmpDir)
        return try inspectPluginDirectory(tmpDir, sourceLabel: "Official Starter Catalog", isTemporaryStage: true)
    }

    @discardableResult
    public func installStarterPlugin(
        _ starter: StarterPluginDefinition,
        scope: PluginScope = .global,
        workspaceURL: URL? = nil,
        trust: PluginTrustApproval
    ) throws -> InstalledPlugin {
        guard trust.approved else {
            throw PluginManagerError.trustRequired(starter.manifest.name)
        }
        let targetDir = try destinationDirectory(for: starter.manifest.id, scope: scope, workspaceURL: workspaceURL)
        try writeStarterPluginFiles(starter, to: targetDir)
        let preview = try inspectPluginDirectory(targetDir, sourceLabel: "Official Starter Catalog")
        return try finalizeInstall(preview: preview, targetDir: targetDir, scope: scope, trust: trust)
    }

    @discardableResult
    public func installFromPreview(
        _ preview: StagedPluginPreview,
        scope: PluginScope = .global,
        workspaceURL: URL? = nil,
        trust: PluginTrustApproval
    ) throws -> InstalledPlugin {
        guard trust.approved else {
            throw PluginManagerError.trustRequired(preview.manifest.name)
        }
        let targetDir = try destinationDirectory(for: preview.manifest.id, scope: scope, workspaceURL: workspaceURL)
        let fm = FileManager.default
        if fm.fileExists(atPath: targetDir.path) {
            try fm.removeItem(at: targetDir)
        }
        try fm.createDirectory(at: targetDir.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.copyItem(at: preview.stagedDirectoryURL, to: targetDir)
        if preview.isTemporaryStage {
            try? fm.removeItem(at: preview.stagedDirectoryURL)
        }
        let fresh = try inspectPluginDirectory(targetDir, sourceLabel: preview.sourceLabel)
        return try finalizeInstall(preview: fresh, targetDir: targetDir, scope: scope, trust: trust)
    }

    /// Shallow-clones a validated HTTPS GitHub repository into a temporary staging folder and inspects
    /// its manifest/permissions WITHOUT running any hooks or MCP servers.
    public func previewGitHubPlugin(repoURL: String) async throws -> StagedPluginPreview {
        let cleaned = try Self.validateGitHubRepoURL(repoURL)
        let tmpDir = FileManager.default.temporaryDirectory
            .appending(path: "maiachat-plugin-gh-\(UUID().uuidString)", directoryHint: .isDirectory)

        try await runGit(arguments: ["clone", "--depth", "1", "--", cleaned, tmpDir.path], workingDirectory: nil)

        do {
            return try inspectPluginDirectory(tmpDir, sourceLabel: cleaned, isTemporaryStage: true)
        } catch {
            try? FileManager.default.removeItem(at: tmpDir)
            throw error
        }
    }

    public func setEnabled(
        pluginID: String,
        enabled: Bool,
        manifestDigest: String,
        allowMCPServers: Bool? = nil,
        allowHooks: Bool? = nil
    ) throws {
        var records = loadTrustState()
        let existing = records[pluginID]
        records[pluginID] = PluginTrustRecord(
            pluginID: pluginID,
            manifestDigestSHA256: manifestDigest,
            enabled: enabled,
            allowMCPServers: allowMCPServers ?? existing?.allowMCPServers ?? false,
            allowHooks: allowHooks ?? existing?.allowHooks ?? false,
            approvedAt: existing?.approvedAt ?? Date()
        )
        try saveTrustState(records)
    }

    public func uninstall(pluginID: String, scope: PluginScope, workspaceURL: URL? = nil) throws {
        let targetDir = try destinationDirectory(for: pluginID, scope: scope, workspaceURL: workspaceURL)
        if FileManager.default.fileExists(atPath: targetDir.path) {
            try FileManager.default.removeItem(at: targetDir)
        }
        var records = loadTrustState()
        records.removeValue(forKey: pluginID)
        try saveTrustState(records)
    }

    public func updateFromGit(pluginID: String, scope: PluginScope, workspaceURL: URL? = nil) async throws {
        let targetDir = try destinationDirectory(for: pluginID, scope: scope, workspaceURL: workspaceURL)
        try await runGit(arguments: ["pull", "--ff-only"], workingDirectory: targetDir)
    }

    public static func validateGitHubRepoURL(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              url.scheme?.lowercased() == "https",
              url.host?.lowercased() == "github.com" else {
            throw PluginManagerError.invalidGitHubURL(raw)
        }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count == 2 else {
            throw PluginManagerError.invalidGitHubURL(raw)
        }
        let owner = parts[0]
        let repo = parts[1].hasSuffix(".git") ? String(parts[1].dropLast(4)) : parts[1]
        let validSegment = #"^[A-Za-z0-9_.-]{1,100}$"#
        guard owner.range(of: validSegment, options: .regularExpression) != nil,
              repo.range(of: validSegment, options: .regularExpression) != nil else {
            throw PluginManagerError.invalidGitHubURL(raw)
        }
        return "https://github.com/\(owner)/\(repo).git"
    }

    // MARK: - Private Helpers

    private func finalizeInstall(
        preview: StagedPluginPreview,
        targetDir: URL,
        scope: PluginScope,
        trust: PluginTrustApproval
    ) throws -> InstalledPlugin {
        var records = loadTrustState()
        records[preview.manifest.id] = PluginTrustRecord(
            pluginID: preview.manifest.id,
            manifestDigestSHA256: preview.manifestDigestSHA256,
            enabled: true,
            allowMCPServers: trust.allowMCPServers,
            allowHooks: trust.allowHooks,
            approvedAt: Date()
        )
        try saveTrustState(records)
        let isGit = FileManager.default.fileExists(atPath: targetDir.appending(path: ".git").path)
        return InstalledPlugin(
            manifest: preview.manifest,
            scope: scope,
            directoryURL: targetDir,
            skills: preview.skills,
            commands: preview.commands,
            mcpServers: preview.mcpServers,
            hooks: preview.hooks,
            manifestDigestSHA256: preview.manifestDigestSHA256,
            enabled: true,
            trusted: true,
            allowMCPServers: trust.allowMCPServers,
            allowHooks: trust.allowHooks,
            isGitRepo: isGit
        )
    }

    private func destinationDirectory(for pluginID: String, scope: PluginScope, workspaceURL: URL?) throws -> URL {
        guard PluginManifest.isValidPluginID(pluginID) else {
            throw PluginManagerError.invalidPluginID(pluginID)
        }
        let root: URL
        switch scope {
        case .global:
            root = globalPluginsDirectory
        case .workspace:
            guard let workspaceURL else {
                throw PluginManagerError.pathEscape("Workspace scope requested without an active workspace.")
            }
            root = Self.workspacePluginsDirectory(for: workspaceURL)
        }
        return root.appending(path: pluginID, directoryHint: .isDirectory)
    }

    private func writeStarterPluginFiles(_ starter: StarterPluginDefinition, to directoryURL: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: directoryURL.path) {
            try fm.removeItem(at: directoryURL)
        }
        try fm.createDirectory(at: directoryURL, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let manifestData = try encoder.encode(starter.manifest)
        try manifestData.write(to: directoryURL.appending(path: "plugin.json"), options: .atomic)

        for (relativePath, content) in starter.files {
            let fileURL = try safeRelativeURL(relativePath, inside: directoryURL)
            try fm.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(content.utf8).write(to: fileURL, options: .atomic)
        }
    }

    private func safeRelativeURL(_ relative: String, inside baseDir: URL) throws -> URL {
        let trimmed = relative.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("/"), !trimmed.contains("..") else {
            throw PluginManagerError.pathEscape(relative)
        }
        let resolved = baseDir.appending(path: trimmed).standardizedFileURL
        let baseStd = baseDir.standardizedFileURL.path
        guard resolved.path.hasPrefix(baseStd + "/") else {
            throw PluginManagerError.pathEscape(relative)
        }
        return resolved
    }

    private func scanDirectory(
        _ root: URL,
        scope: PluginScope,
        trustRecords: [String: PluginTrustRecord]
    ) -> [InstalledPlugin] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var list: [InstalledPlugin] = []
        for entry in entries {
            let isDir = (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            guard isDir else { continue }
            guard let preview = try? inspectPluginDirectory(entry) else { continue }
            let record = trustRecords[preview.manifest.id]
            let trusted = record?.manifestDigestSHA256 == preview.manifestDigestSHA256
            let enabled = trusted && (record?.enabled ?? false)
            let isGit = fm.fileExists(atPath: entry.appending(path: ".git").path)
            list.append(
                InstalledPlugin(
                    manifest: preview.manifest,
                    scope: scope,
                    directoryURL: entry,
                    skills: preview.skills,
                    commands: preview.commands,
                    mcpServers: preview.mcpServers,
                    hooks: preview.hooks,
                    manifestDigestSHA256: preview.manifestDigestSHA256,
                    enabled: enabled,
                    trusted: trusted,
                    allowMCPServers: trusted && (record?.allowMCPServers ?? false),
                    allowHooks: trusted && (record?.allowHooks ?? false),
                    isGitRepo: isGit
                )
            )
        }
        return list
    }

    private func discoverSkills(in pluginDir: URL, pluginID: String) -> [PluginSkillDescriptor] {
        let fm = FileManager.default
        let skillsRoot = pluginDir.appending(path: "skills", directoryHint: .isDirectory)
        guard let folders = try? fm.contentsOfDirectory(
            at: skillsRoot,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var descriptors: [PluginSkillDescriptor] = []
        for folder in folders {
            let skillFile = folder.appending(path: "SKILL.md")
            guard fm.fileExists(atPath: skillFile.path),
                  let raw = try? String(contentsOf: skillFile, encoding: .utf8) else {
                continue
            }
            let parsed = Self.parseFrontmatterMarkdown(raw)
            let name = parsed.name ?? folder.lastPathComponent
            let desc = parsed.description ?? "Skill from \(pluginID)"
            descriptors.append(
                PluginSkillDescriptor(
                    pluginID: pluginID,
                    name: name,
                    description: desc,
                    filePath: skillFile.path
                )
            )
        }
        return descriptors.sorted { $0.name < $1.name }
    }

    private func discoverCommands(in pluginDir: URL, pluginID: String) -> [PluginSlashCommand] {
        let fm = FileManager.default
        let commandsRoot = pluginDir.appending(path: "commands", directoryHint: .isDirectory)
        guard let files = try? fm.contentsOfDirectory(
            at: commandsRoot,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var commands: [PluginSlashCommand] = []
        for file in files where file.pathExtension.lowercased() == "md" {
            guard let raw = try? String(contentsOf: file, encoding: .utf8) else { continue }
            let parsed = Self.parseFrontmatterMarkdown(raw)
            let fallbackName = file.deletingPathExtension().lastPathComponent
            let name = (parsed.name ?? fallbackName).lowercased().replacingOccurrences(of: " ", with: "-")
            let desc = parsed.description ?? "Run /\(name)"
            commands.append(
                PluginSlashCommand(
                    pluginID: pluginID,
                    name: name,
                    description: desc,
                    templateBody: parsed.body,
                    filePath: file.path
                )
            )
        }
        return commands.sorted { $0.name < $1.name }
    }

    private func parseMCPConfig(data: Data, pluginID: String) -> [PluginMCPServerSpec] {
        struct RawMCPServer: Decodable {
            let command: String?
            let args: [String]?
            let url: String?
            let env: [String: String]?
            let headers: [String: String]?
        }
        struct RawMCPFile: Decodable {
            let mcpServers: [String: RawMCPServer]?
        }
        guard let decoded = try? JSONDecoder().decode(RawMCPFile.self, from: data),
              let servers = decoded.mcpServers else {
            return []
        }
        return servers.keys.sorted().compactMap { name in
            guard let item = servers[name] else { return nil }
            return PluginMCPServerSpec(
                pluginID: pluginID,
                name: name,
                command: item.command,
                args: item.args ?? [],
                url: item.url,
                env: item.env ?? [:],
                headers: item.headers ?? [:]
            )
        }
    }

    private func parseHooksConfig(data: Data, pluginID: String) -> [PluginHookSpec] {
        struct RawHookEntry: Decodable {
            let event: PluginHookEvent
            let command: String
            let args: [String]?
        }
        struct RawHooksFile: Decodable {
            let hooks: [RawHookEntry]?
        }
        guard let decoded = try? JSONDecoder().decode(RawHooksFile.self, from: data),
              let hooks = decoded.hooks else {
            return []
        }
        return hooks.map {
            PluginHookSpec(pluginID: pluginID, event: $0.event, command: $0.command, args: $0.args ?? [])
        }
    }

    private func loadTrustState() -> [String: PluginTrustRecord] {
        guard let data = try? Data(contentsOf: stateFileURL),
              let decoded = try? JSONDecoder().decode([String: PluginTrustRecord].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private func saveTrustState(_ state: [String: PluginTrustRecord]) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: stateFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(state)
        try data.write(to: stateFileURL, options: .atomic)
    }

    private func runGit(arguments: [String], workingDirectory: URL?) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = ["git"] + arguments
            if let workingDirectory {
                process.currentDirectoryURL = workingDirectory
            }
            let stderrPipe = Pipe()
            process.standardOutput = Pipe()
            process.standardError = stderrPipe
            process.terminationHandler = { proc in
                let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                let errText = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if proc.terminationStatus == 0 {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: PluginManagerError.gitOperationFailed(errText.isEmpty ? "exit \(proc.terminationStatus)" : errText))
                }
            }
            do {
                try process.run()
            } catch {
                continuation.resume(throwing: PluginManagerError.gitOperationFailed(error.localizedDescription))
            }
        }
    }
}

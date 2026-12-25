import CryptoKit
import Foundation

/// Filesystem access tier declared in `plugin.json`.
public enum PluginFilesystemPermission: String, Codable, Hashable, CaseIterable, Sendable {
    case none
    case readOnly = "read-only"
    case workspaceOnly = "workspace-only"
    case full

    public var displayLabel: String {
        switch self {
        case .none: "None"
        case .readOnly: "Read-only"
        case .workspaceOnly: "Workspace only"
        case .full: "Full filesystem"
        }
    }
}

/// Permissions block declared in `plugin.json`.
public struct PluginPermissions: Codable, Hashable, Sendable {
    public let filesystem: PluginFilesystemPermission
    public let network: Bool
    public let shell: Bool

    public init(
        filesystem: PluginFilesystemPermission = .none,
        network: Bool = false,
        shell: Bool = false
    ) {
        self.filesystem = filesystem
        self.network = network
        self.shell = shell
    }

    public var requiresElevatedReview: Bool {
        filesystem == .full || shell
    }
}

/// Capabilities declared in `plugin.json`.
public struct PluginCapabilities: Codable, Hashable, Sendable {
    public let skills: [String]?
    public let mcpServers: String?
    public let commands: [String]?
    public let hooks: String?
    public let themes: [String]?

    public init(
        skills: [String]? = nil,
        mcpServers: String? = nil,
        commands: [String]? = nil,
        hooks: String? = nil,
        themes: [String]? = nil
    ) {
        self.skills = skills
        self.mcpServers = mcpServers
        self.commands = commands
        self.hooks = hooks
        self.themes = themes
    }
}

/// Portable MaiaChat Plugin Manifest (`plugin.json`, schemaVersion 1).
public struct PluginManifest: Codable, Hashable, Sendable {
    public let schemaVersion: Int
    public let id: String
    public let name: String
    public let version: String
    public let description: String
    public let author: String?
    public let license: String?
    public let homepage: String?
    public let capabilities: PluginCapabilities
    public let permissions: PluginPermissions

    public init(
        schemaVersion: Int = 1,
        id: String,
        name: String,
        version: String,
        description: String,
        author: String? = nil,
        license: String? = nil,
        homepage: String? = nil,
        capabilities: PluginCapabilities = PluginCapabilities(),
        permissions: PluginPermissions = PluginPermissions()
    ) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.name = name
        self.version = version
        self.description = description
        self.author = author
        self.license = license
        self.homepage = homepage
        self.capabilities = capabilities
        self.permissions = permissions
    }

    public static func isValidPluginID(_ id: String) -> Bool {
        guard id.count >= 3, id.count <= 64 else { return false }
        let pattern = #"^[a-z0-9][a-z0-9-]{1,62}[a-z0-9]$"#
        return id.range(of: pattern, options: .regularExpression) != nil
    }
}

/// Installation scope for a portable plugin.
public enum PluginScope: String, Codable, Hashable, CaseIterable, Identifiable, Sendable {
    case global
    case workspace

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .global: "Global (~/.maiachat/plugins)"
        case .workspace: "Workspace (.maiachat/plugins)"
        }
    }
}

/// Lightweight progressive-disclosure metadata extracted from `SKILL.md` frontmatter.
public struct PluginSkillDescriptor: Identifiable, Codable, Hashable, Sendable {
    public var id: String { "\(pluginID):\(name)" }
    public let pluginID: String
    public let name: String
    public let description: String
    public let filePath: String

    public init(pluginID: String, name: String, description: String, filePath: String) {
        self.pluginID = pluginID
        self.name = name
        self.description = description
        self.filePath = filePath
    }
}

/// Slash command template loaded from `commands/*.md`.
public struct PluginSlashCommand: Identifiable, Codable, Hashable, Sendable {
    public var id: String { "\(pluginID):\(name)" }
    public let pluginID: String
    public let name: String
    public let description: String
    public let templateBody: String
    public let filePath: String

    public var trigger: String { "/\(name)" }

    public init(
        pluginID: String,
        name: String,
        description: String,
        templateBody: String,
        filePath: String
    ) {
        self.pluginID = pluginID
        self.name = name
        self.description = description
        self.templateBody = templateBody
        self.filePath = filePath
    }
}

/// MCP server declaration loaded from a plugin's `mcp.json`.
public struct PluginMCPServerSpec: Identifiable, Codable, Hashable, Sendable {
    public var id: String { "\(pluginID):\(name)" }
    public let pluginID: String
    public let name: String
    public let command: String?
    public let args: [String]
    public let url: String?
    public let env: [String: String]
    public let headers: [String: String]

    public var isStdio: Bool { command != nil && !(command?.isEmpty ?? true) }
    public var isHTTP: Bool { url != nil && !(url?.isEmpty ?? true) }

    public init(
        pluginID: String,
        name: String,
        command: String? = nil,
        args: [String] = [],
        url: String? = nil,
        env: [String: String] = [:],
        headers: [String: String] = [:]
    ) {
        self.pluginID = pluginID
        self.name = name
        self.command = command
        self.args = args
        self.url = url
        self.env = env
        self.headers = headers
    }
}

/// Lifecycle hook event supported by `hooks.json`.
public enum PluginHookEvent: String, Codable, Hashable, CaseIterable, Sendable {
    case preTool = "pre_tool"
    case postTool = "post_tool"
    case sessionStart = "session_start"
    case sessionEnd = "session_end"
}

/// Single hook command entry declared in `hooks.json` (always gated by explicit user trust).
public struct PluginHookSpec: Identifiable, Codable, Hashable, Sendable {
    public var id: String { "\(pluginID):\(event.rawValue):\(command)" }
    public let pluginID: String
    public let event: PluginHookEvent
    public let command: String
    public let args: [String]

    public init(pluginID: String, event: PluginHookEvent, command: String, args: [String] = []) {
        self.pluginID = pluginID
        self.event = event
        self.command = command
        self.args = args
    }
}

/// Explicit user trust approval passed when installing or enabling a plugin.
public struct PluginTrustApproval: Codable, Hashable, Sendable {
    public let approved: Bool
    public let allowMCPServers: Bool
    public let allowHooks: Bool

    public init(approved: Bool, allowMCPServers: Bool = false, allowHooks: Bool = false) {
        self.approved = approved
        self.allowMCPServers = allowMCPServers
        self.allowHooks = allowHooks
    }
}

/// Persisted enablement & SHA-256 manifest trust record stored in `~/.maiachat/plugins-state.json`.
public struct PluginTrustRecord: Codable, Hashable, Sendable {
    public let pluginID: String
    public var manifestDigestSHA256: String
    public var enabled: Bool
    public var allowMCPServers: Bool
    public var allowHooks: Bool
    public var approvedAt: Date

    public init(
        pluginID: String,
        manifestDigestSHA256: String,
        enabled: Bool,
        allowMCPServers: Bool,
        allowHooks: Bool,
        approvedAt: Date = Date()
    ) {
        self.pluginID = pluginID
        self.manifestDigestSHA256 = manifestDigestSHA256
        self.enabled = enabled
        self.allowMCPServers = allowMCPServers
        self.allowHooks = allowHooks
        self.approvedAt = approvedAt
    }
}

/// Fully inspected plugin installed on disk (global or workspace-scoped).
public struct InstalledPlugin: Identifiable, Hashable, Sendable {
    public var id: String { "\(scope.rawValue):\(manifest.id)" }
    public let manifest: PluginManifest
    public let scope: PluginScope
    public let directoryURL: URL
    public let skills: [PluginSkillDescriptor]
    public let commands: [PluginSlashCommand]
    public let mcpServers: [PluginMCPServerSpec]
    public let hooks: [PluginHookSpec]
    public let manifestDigestSHA256: String
    public let enabled: Bool
    public let trusted: Bool
    public let allowMCPServers: Bool
    public let allowHooks: Bool
    public let isGitRepo: Bool

    public init(
        manifest: PluginManifest,
        scope: PluginScope,
        directoryURL: URL,
        skills: [PluginSkillDescriptor],
        commands: [PluginSlashCommand],
        mcpServers: [PluginMCPServerSpec],
        hooks: [PluginHookSpec],
        manifestDigestSHA256: String,
        enabled: Bool,
        trusted: Bool,
        allowMCPServers: Bool,
        allowHooks: Bool,
        isGitRepo: Bool
    ) {
        self.manifest = manifest
        self.scope = scope
        self.directoryURL = directoryURL
        self.skills = skills
        self.commands = commands
        self.mcpServers = mcpServers
        self.hooks = hooks
        self.manifestDigestSHA256 = manifestDigestSHA256
        self.enabled = enabled
        self.trusted = trusted
        self.allowMCPServers = allowMCPServers
        self.allowHooks = allowHooks
        self.isGitRepo = isGitRepo
    }
}

/// Uninstalled plugin preview shown in the Explicit Trust Prompt BEFORE enabling or running anything.
public struct StagedPluginPreview: Identifiable, Hashable, Sendable {
    public var id: String { manifest.id }
    public let manifest: PluginManifest
    public let stagedDirectoryURL: URL
    public let sourceLabel: String
    public let skills: [PluginSkillDescriptor]
    public let commands: [PluginSlashCommand]
    public let mcpServers: [PluginMCPServerSpec]
    public let hooks: [PluginHookSpec]
    public let manifestDigestSHA256: String
    public let isTemporaryStage: Bool

    public init(
        manifest: PluginManifest,
        stagedDirectoryURL: URL,
        sourceLabel: String,
        skills: [PluginSkillDescriptor],
        commands: [PluginSlashCommand],
        mcpServers: [PluginMCPServerSpec],
        hooks: [PluginHookSpec],
        manifestDigestSHA256: String,
        isTemporaryStage: Bool
    ) {
        self.manifest = manifest
        self.stagedDirectoryURL = stagedDirectoryURL
        self.sourceLabel = sourceLabel
        self.skills = skills
        self.commands = commands
        self.mcpServers = mcpServers
        self.hooks = hooks
        self.manifestDigestSHA256 = manifestDigestSHA256
        self.isTemporaryStage = isTemporaryStage
    }
}

/// Compact, progressive-disclosure plugin snapshot injected into `LocalAgentLoopRunner`.
/// Only `name` + `description` of enabled skills enter the system prompt; full `SKILL.md` bodies load on demand.
public struct PluginCapabilitySummary: Hashable, Sendable {
    public static let readSkillToolName = "read_plugin_skill"
    public static let listMCPToolsToolName = "list_plugin_mcp_tools"
    public static let callMCPToolToolName = "call_plugin_mcp_tool"

    public let skills: [PluginSkillDescriptor]
    public let commands: [PluginSlashCommand]
    public let mcpServers: [PluginMCPServerSpec]

    public init(
        skills: [PluginSkillDescriptor] = [],
        commands: [PluginSlashCommand] = [],
        mcpServers: [PluginMCPServerSpec] = []
    ) {
        self.skills = skills
        self.commands = commands
        self.mcpServers = mcpServers
    }

    public var isEmpty: Bool {
        skills.isEmpty && commands.isEmpty && mcpServers.isEmpty
    }

    /// Progressive disclosure prompt block: injects only skill names/descriptions and trusted MCP server names (never full skill bodies).
    public func systemPromptBlock() -> String? {
        var sections: [String] = []
        if !skills.isEmpty {
            var lines: [String] = [
                "INSTALLED PLUGIN SKILLS (progressive disclosure — call `\(Self.readSkillToolName)` with `name` only when a task matches a skill):"
            ]
            for skill in skills {
                lines.append("- \(skill.name) [\(skill.pluginID)]: \(skill.description)")
            }
            sections.append(lines.joined(separator: "\n"))
        }
        if !mcpServers.isEmpty {
            var lines: [String] = [
                "TRUSTED PLUGIN MCP SERVERS (call `\(Self.listMCPToolsToolName)` to inspect tools and `\(Self.callMCPToolToolName)` to invoke one):"
            ]
            for server in mcpServers {
                let transport = server.isHTTP ? "http" : "stdio"
                lines.append("- \(server.name) [\(server.pluginID), \(transport)]")
            }
            sections.append(lines.joined(separator: "\n"))
        }
        return sections.isEmpty ? nil : sections.joined(separator: "\n\n")
    }
}

enum PluginDigestHelper {
    static func sha256Hex(parts: [Data]) -> String {
        var hasher = SHA256()
        for data in parts {
            hasher.update(data: data)
            hasher.update(data: Data([0x0A]))
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

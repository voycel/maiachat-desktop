import Foundation
import Testing
@testable import MaiaCore

struct PluginSystemTests {
    private func makeTempManager() throws -> (PluginManager, URL) {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "maiachat-plugin-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let manager = PluginManager(
            globalPluginsDirectory: root.appending(path: "plugins", directoryHint: .isDirectory),
            stateFileURL: root.appending(path: "plugins-state.json")
        )
        return (manager, root)
    }

    @Test func parsesFrontmatterAndRejectsInvalidPluginIDsAndURLs() throws {
        let validID = PluginManifest.isValidPluginID("git-pr-reviewer")
        let invalidUpper = PluginManifest.isValidPluginID("GitReviewer")
        let invalidTraversal = PluginManifest.isValidPluginID("../evil")
        #expect(validID == true)
        #expect(invalidUpper == false)
        #expect(invalidTraversal == false)

        let rawSkill = """
        ---
        name: pr-review
        description: Audits pull request diffs.
        ---

        # Full Body
        Check every branch.
        """
        let parsed = PluginManager.parseFrontmatterMarkdown(rawSkill)
        #expect(parsed.name == "pr-review")
        #expect(parsed.description == "Audits pull request diffs.")
        #expect(parsed.body.contains("# Full Body"))

        let normalizedGH = try PluginManager.validateGitHubRepoURL("https://github.com/voycel/maiachat-desktop")
        #expect(normalizedGH == "https://github.com/voycel/maiachat-desktop.git")

        #expect(throws: PluginManagerError.self) {
            _ = try PluginManager.validateGitHubRepoURL("http://evil.example/repo")
        }
        #expect(throws: PluginManagerError.self) {
            _ = try PluginManager.validateGitHubRepoURL("https://github.com/only-owner")
        }
    }

    @Test func enforcesExplicitTrustGateAndInvalidatesTrustOnManifestTamper() throws {
        let (manager, root) = try makeTempManager()
        defer { try? FileManager.default.removeItem(at: root) }

        let starter = try #require(StarterPluginsCatalog.all.first(where: { $0.id == "git-pr-reviewer" }))

        // Must refuse install without explicit approval
        #expect(throws: PluginManagerError.self) {
            try manager.installStarterPlugin(
                starter,
                scope: .global,
                trust: PluginTrustApproval(approved: false)
            )
        }

        // Approved install enables plugin and exposes progressive-disclosure skills + slash commands
        let installed = try manager.installStarterPlugin(
            starter,
            scope: .global,
            trust: PluginTrustApproval(approved: true)
        )
        let isEnabled = installed.enabled
        let isTrusted = installed.trusted
        #expect(isEnabled == true)
        #expect(isTrusted == true)
        #expect(installed.skills.count == 1)
        #expect(installed.commands.count == 2)

        // Tampering with plugin.json invalidates the SHA-256 trust digest automatically
        let manifestURL = installed.directoryURL.appending(path: "plugin.json")
        var text = try String(contentsOf: manifestURL, encoding: .utf8)
        text = text.replacingOccurrences(of: "\"shell\" : false", with: "\"shell\" : true")
        text = text.replacingOccurrences(of: "\"shell\": false", with: "\"shell\": true")
        try Data(text.utf8).write(to: manifestURL)

        let reloaded = manager.listInstalledPlugins()
        let first = try #require(reloaded.first)
        let stillTrusted = first.trusted
        let stillEnabled = first.enabled
        #expect(stillTrusted == false)
        #expect(stillEnabled == false)
    }

    @Test func integratesProgressiveDisclosureSkillsSlashCommandsAndAgentToolExecution() async throws {
        let (manager, root) = try makeTempManager()
        defer { try? FileManager.default.removeItem(at: root) }

        for starter in StarterPluginsCatalog.all {
            try manager.installStarterPlugin(
                starter,
                scope: .global,
                trust: PluginTrustApproval(approved: true)
            )
        }

        let caps = manager.activeCapabilities()
        #expect(caps.skills.count == 5)
        #expect(caps.commands.count >= 6)

        // Progressive disclosure: system prompt includes skill name + description, NOT full protocol body
        let endpoint = LocalEndpointConfig(
            engineID: .ollama,
            baseURL: URL(string: "http://127.0.0.1:11434/v1")!,
            modelID: "qwen2.5-coder:7b"
        )
        let config = AgentLoopConfiguration(
            mode: .agent,
            workspaceURL: root,
            routing: HybridRoutingConfig(primaryLocal: endpoint),
            pluginCapabilities: caps
        )
        let systemPrompt = LocalAgentLoopRunner.buildSystemPrompt(configuration: config)
        let hasProgressiveHeader = systemPrompt.contains("INSTALLED PLUGIN SKILLS")
        let hasSkillName = systemPrompt.contains("pr-review")
        let leaksFullBody = systemPrompt.contains("# Git & PR Review Protocol")
        #expect(hasProgressiveHeader == true)
        #expect(hasSkillName == true)
        #expect(leaksFullBody == false)

        // Built-in tools(for:) keeps exact count 18; plugin-aware overload appends read_plugin_skill
        #expect(LocalAgentLoopRunner.tools(for: .agent).count == 18)
        #expect(LocalAgentLoopRunner.tools(for: .agent, pluginCapabilities: caps).count == 19)

        // On-demand read_plugin_skill loads full SKILL.md body via LocalAgentLoopRunner.executeTool
        let call = LocalToolCall(
            id: "call_skill_1",
            name: PluginCapabilitySummary.readSkillToolName,
            argumentsJSON: #"{"name":"pr-review"}"#
        )
        let toolResult = await LocalAgentLoopRunner.executeTool(
            call,
            workspaceURL: root,
            pluginCapabilities: caps
        )
        let toolIsError = toolResult.isError
        let loadedBody = toolResult.output.contains("# Git & PR Review Protocol")
        #expect(toolIsError == false)
        #expect(loadedBody == true)

        // Slash command expansion
        let expanded = try #require(manager.expandSlashCommand("/review-pr focus on Stripe webhook idempotency"))
        #expect(expanded.command.name == "review-pr")
        #expect(expanded.expandedPrompt.contains("git_diff"))
        #expect(expanded.expandedPrompt.contains("Stripe webhook idempotency"))
    }

    @Test func validatesMCPHTTPEndpointsAndParsesJSONRPCResponses() throws {
        let httpsURL = try PluginMCPClient.validateHTTPURL("https://mcp.example.com/v1")
        let loopbackURL = try PluginMCPClient.validateHTTPURL("http://127.0.0.1:8765/mcp")
        #expect(httpsURL.scheme == "https")
        #expect(loopbackURL.host == "127.0.0.1")

        #expect(throws: PluginMCPError.self) {
            _ = try PluginMCPClient.validateHTTPURL("http://169.254.169.254/latest/meta-data")
        }

        let toolsJSON = Data(#"{"jsonrpc":"2.0","id":1,"result":{"tools":[{"name":"query_schema","description":"Inspect table DDL"}]}}"#.utf8)
        let tools = try PluginMCPClient.parseToolsListResponse(data: toolsJSON, serverName: "pg-readonly")
        #expect(tools.count == 1)
        #expect(tools.first?.name == "query_schema")

        let callJSON = Data(#"{"jsonrpc":"2.0","id":2,"result":{"content":[{"type":"text","text":"CREATE TABLE credit_wallets (...)"}]}}"#.utf8)
        let output = try PluginMCPClient.parseToolCallResponse(data: callJSON)
        #expect(output.contains("credit_wallets"))
    }
}

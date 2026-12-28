import Foundation
import Testing
@testable import MaiaCore

struct StudioUXAndCatalogTests {
    // MARK: - Universal Open-Source Plugin & SKILL.md Importer

    @Test func importsClaudeCodePluginAndPureSkillMDRepositoriesSafely() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appending(path: "maiachat-plugin-compat-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)

        let manager = PluginManager(
            globalPluginsDirectory: root.appending(path: "installed", directoryHint: .isDirectory),
            stateFileURL: root.appending(path: "state.json")
        )

        // 1. Claude Code .claude-plugin/plugin.json layout
        let claudeDir = root.appending(path: "claude-sample", directoryHint: .isDirectory)
        try fm.createDirectory(at: claudeDir.appending(path: ".claude-plugin", directoryHint: .isDirectory), withIntermediateDirectories: true)
        try fm.createDirectory(at: claudeDir.appending(path: "skills/pr-audit", directoryHint: .isDirectory), withIntermediateDirectories: true)
        try Data("""
        {"name":"Claude Review Kit","version":"2.1.0","description":"Code review skills from Claude Code","author":{"name":"Anthropic"}}
        """.utf8).write(to: claudeDir.appending(path: ".claude-plugin/plugin.json"))
        try Data("""
        ---
        name: pr-audit
        description: Audits pull requests for correctness and security.
        ---
        # PR Audit
        Check every diff carefully.
        """.utf8).write(to: claudeDir.appending(path: "skills/pr-audit/SKILL.md"))

        let claudePreview = try manager.inspectPluginDirectory(claudeDir, sourceLabel: "https://github.com/anthropics/claude-plugins-official")
        #expect(claudePreview.manifest.name == "Claude Review Kit")
        #expect(claudePreview.skills.count == 1)
        #expect(claudePreview.skills[0].name == "pr-audit")

        let installed = try manager.installFromPreview(claudePreview, scope: .global, trust: PluginTrustApproval(approved: true))
        #expect(installed.enabled == true)
        #expect(fm.fileExists(atPath: installed.directoryURL.appending(path: "plugin.json").path))

        // 2. Pure SKILL.md repo (like anthropics/skills or NousResearch/hermes-agent)
        let skillsRepo = root.appending(path: "hermes-skills", directoryHint: .isDirectory)
        try fm.createDirectory(at: skillsRepo.appending(path: "skills/debugger", directoryHint: .isDirectory), withIntermediateDirectories: true)
        try Data("""
        ---
        name: deep-debugger
        description: Root-cause debugging workflow.
        ---
        Reproduce before patching.
        """.utf8).write(to: skillsRepo.appending(path: "skills/debugger/SKILL.md"))

        let skillPreview = try manager.inspectPluginDirectory(skillsRepo, sourceLabel: "https://github.com/NousResearch/hermes-agent")
        #expect(skillPreview.manifest.id == "nousresearch-hermes-agent")
        #expect(skillPreview.manifest.permissions.filesystem == .readOnly)
        #expect(skillPreview.skills.map(\.name) == ["deep-debugger"])
    }

    @Test func parsesGitHubRepoAndSubdirectoryURLs() throws {
        let rootParsed = try PluginManager.parseGitHubPluginURL("https://github.com/anthropics/skills")
        #expect(rootParsed.cloneURL == "https://github.com/anthropics/skills.git")
        #expect(rootParsed.subdirectory == nil)

        let subParsed = try PluginManager.parseGitHubPluginURL("https://github.com/anthropics/claude-plugins-official/tree/main/plugins/plugin-dev")
        #expect(subParsed.cloneURL == "https://github.com/anthropics/claude-plugins-official.git")
        #expect(subParsed.branch == "main")
        #expect(subParsed.subdirectory == "plugins/plugin-dev")

        #expect(throws: PluginManagerError.self) {
            _ = try PluginManager.parseGitHubPluginURL("https://github.com/owner/repo/tree/main/../../etc")
        }
        #expect(!StarterPluginsCatalog.communityRepositories.isEmpty)
    }

    // MARK: - Chat Mode + Full Desktop Computer Use + Archived Sessions

    @Test func chatModeHidesCodingToolsByDefaultAndExposesComputerUseOnlyWhenEnabled() {
        #expect(LocalAgentLoopRunner.tools(for: .chat).isEmpty)
        let plainChat = LocalAgentLoopRunner.tools(for: .chat, pluginCapabilities: nil, computerUseEnabled: false)
        #expect(plainChat.isEmpty)

        let cuChat = LocalAgentLoopRunner.tools(for: .chat, pluginCapabilities: nil, computerUseEnabled: true)
        #expect(cuChat.contains(where: { $0.name == "noca_computer_action" }))
        #expect(cuChat.contains(where: { $0.name == "noca_browser_action" }))
        #expect(!cuChat.contains(where: { $0.name == "write_file" }))
    }

    @Test func localSessionArchivedFieldDecodesBackwardCompatibly() throws {
        let legacyJSON = Data("""
        {"id":"s1","title":"Older Thread","mode":"Agent","messages":[],"pinned":false,"hasUnread":false,"lastSenderIsArchon":false,"startedByArchon":false,"createdAt":"2026-12-20T00:00:00Z","updatedAt":"2026-12-20T00:00:00Z"}
        """.utf8)
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let decoded = try dec.decode(LocalSession.self, from: legacyJSON)
        #expect(decoded.archived == false)

        var archivedCopy = decoded
        archivedCopy.archived = true
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        let roundTrip = try dec.decode(LocalSession.self, from: try enc.encode(archivedCopy))
        #expect(roundTrip.archived == true)
    }

    // MARK: - Media Studio Curated Hugging Face Catalog (Standard + Uncensored)

    @Test func mediaCatalogProvidesVerifiedRunnableImageAndVideoDownloadPlans() throws {
        let stdImages = MediaModelDownloadCatalog.entries(modality: .image, profile: .standard)
        let uncImages = MediaModelDownloadCatalog.entries(modality: .image, profile: .uncensored)
        let stdVideos = MediaModelDownloadCatalog.entries(modality: .video, profile: .standard)

        #expect(!stdImages.isEmpty)
        #expect(!uncImages.isEmpty)
        #expect(!stdVideos.isEmpty)

        for entry in MediaModelDownloadCatalog.all {
            #expect(ColabValidation.isValidHuggingFaceRepoID(entry.repoID))
            for step in entry.downloadSteps {
                #expect(ColabValidation.isValidHuggingFaceRepoID(step.repoID))
            }
        }

        let tmpRoot = FileManager.default.temporaryDirectory.appending(path: "ai-models-test-\(UUID().uuidString)")
        let imgPlan = try MediaModelDownloadCatalog.makeDownloadPlan(
            repoID: "dhairyashil/FLUX.1-schnell-mflux-4bit",
            modality: .image,
            rootDirectory: tmpRoot
        )
        #expect(imgPlan.destinationDirectory.path.contains("/media/images/"))
        #expect(imgPlan.environment["HF_XET_HIGH_PERFORMANCE"] == "1")

        let vidPlan = try MediaModelDownloadCatalog.makeDownloadPlan(
            repoID: "Anes1032/Wan2.2-TI2V-5B-mlx-q8",
            modality: .video,
            rootDirectory: tmpRoot
        )
        #expect(vidPlan.destinationDirectory.path.contains("/media/video/"))
        #expect(vidPlan.shellCommand.contains("google/umt5-xxl"))

        #expect(throws: HuggingFaceCatalogError.self) {
            _ = try MediaModelDownloadCatalog.makeDownloadPlan(repoID: "bad;rm -rf /", modality: .image, rootDirectory: tmpRoot)
        }
    }
}

import Foundation
import Testing
@testable import MaiaCore

struct EngineUpdateCheckerTests {
    @Test func shouldCompareSemanticAndCalVerAndPrereleaseVersionsAccurately() {
        let v036 = SemanticVersion.parse("0.36.0")!
        let v0432 = SemanticVersion.parse("v0.43.2")!
        #expect(v036 < v0432)

        let rc1 = SemanticVersion.parse("0.8.6rc1")!
        let rc2 = SemanticVersion.parse("0.8.6rc2")!
        let final086 = SemanticVersion.parse("0.8.6")!
        #expect(rc1 < rc2)
        #expect(rc2 < final086)

        let beta = SemanticVersion.parse("0.4.30-beta+1")!
        let stable = SemanticVersion.parse("0.4.30")!
        #expect(beta < stable)

        let cal1 = SemanticVersion.parse("v2026.12.06.1")!
        let cal2 = SemanticVersion.parse("v2026.12.08.1")!
        #expect(cal1 < cal2)

        #expect(EngineUpdateChecker.isUpdateAvailable(installed: "0.36.0", latest: "0.43.2"))
        #expect(!EngineUpdateChecker.isUpdateAvailable(installed: "1.9.2", latest: "1.9.2"))
        #expect(!EngineUpdateChecker.isUpdateAvailable(installed: "1.9.3", latest: "1.9.2"))
        #expect(EngineUpdateChecker.isUpdateAvailable(installed: "0.8.6rc1", latest: "0.8.6"))
    }

    @Test func shouldParseGitHubReleaseStrataFeedQwegnStateAndBrewJSON() {
        // GitHub array with prerelease filtering
        let ghArray = Data(#"[{"tag_name":"v0.8.7rc1","prerelease":true,"draft":false,"html_url":"https://github.com/jundot/omlx/releases/tag/v0.8.7rc1","body":"RC notes"},{"tag_name":"v0.8.6","prerelease":false,"draft":false,"html_url":"https://github.com/jundot/omlx/releases/tag/v0.8.6","body":"Stable notes"}]"#.utf8)
        let withPre = EngineUpdateChecker.parseGitHubReleaseJSON(ghArray, includePrereleases: true)
        #expect(withPre?.version == "0.8.7rc1")
        let stableOnly = EngineUpdateChecker.parseGitHubReleaseJSON(ghArray, includePrereleases: false)
        #expect(stableOnly?.version == "0.8.6")

        // Strata signed feed JSON
        let strataFeed = Data(#"{"app":{"version":"0.2.30","url":"https://github.com/Niko1221/Strata/releases/tag/v0.2.30"},"cli":{"version":"0.2.12"}}"#.utf8)
        let parsedStrata = EngineUpdateChecker.parseStrataFeedJSON(strataFeed)
        #expect(parsedStrata?.version == "0.2.30")
        #expect(parsedStrata?.url?.absoluteString == "https://github.com/Niko1221/Strata/releases/tag/v0.2.30")

        // Qwegn ~/.qwg/update-state.json
        let qwegnState = Data(#"{"cachedRelease":{"tagName":"v0.43.2","version":"0.43.2","htmlURL":"https://github.com/qwegnai/qwegn/releases/tag/v0.43.2","notes":"Restores /ui"}}"#.utf8)
        let parsedQwegn = EngineUpdateChecker.parseQwegnUpdateStateJSON(qwegnState)
        #expect(parsedQwegn?.version == "0.43.2")
        #expect(parsedQwegn?.notes == "Restores /ui")

        // Homebrew info --json=v2
        let brewJSON = Data(#"{"formulae":[{"name":"sushi","homepage":"https://github.com/beamivalice/sushi","versions":{"stable":"1.9.5"}}]}"#.utf8)
        let parsedBrew = EngineUpdateChecker.parseBrewInfoJSON(brewJSON)
        #expect(parsedBrew?.version == "1.9.5")
    }

    @Test func shouldCacheUpdateCheckAndDetectQwegnLocalStateOffline() async throws {
        let tmpHome = FileManager.default.temporaryDirectory.appending(path: "maia-qwg-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpHome) }
        let qwgDir = tmpHome.appending(path: ".qwg", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: qwgDir, withIntermediateDirectories: true)
        let stateJSON = #"{"cachedRelease":{"tagName":"v0.43.2","version":"0.43.2","htmlURL":"https://github.com/qwegnai/qwegn/releases/tag/v0.43.2"}}"#
        try Data(stateJSON.utf8).write(to: qwgDir.appending(path: "update-state.json"))

        // Use a URLSession with tiny timeout pointing nowhere for remote fallback (or local state wins cleanly).
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 0.01
        config.timeoutIntervalForResource = 0.01
        let checker = EngineUpdateChecker(session: URLSession(configuration: config), homeDirectory: tmpHome)

        let qwegnStatus = EngineStatus(
            descriptor: .descriptor(for: .qwegn),
            isInstalled: true,
            installedVersion: "0.36.0",
            state: .idle
        )
        let first = await checker.check(status: qwegnStatus)
        #expect(first.latestVersion != nil)
        #expect(first.hasUpdate == true)
        #expect(first.updateCommand == "qwg update")

        // Second call within 24h TTL returns identical cached timestamp without re-checking.
        let second = await checker.check(status: qwegnStatus, forceRefresh: false)
        #expect(second.checkedAt == first.checkedAt)
    }
}

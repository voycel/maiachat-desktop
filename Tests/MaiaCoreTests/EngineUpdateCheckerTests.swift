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

    @Test func shouldParseDotSeparatedDevVersionsAndSelectMacOSReleaseAssets() {
        #expect(LocalEngineScanner.parseVersion(from: "v0.8.10.dev2") == "0.8.10.dev2")
        #expect(LocalEngineScanner.parseVersion(from: "0.8.10.dev1") == "0.8.10.dev1")
        #expect(EngineUpdateChecker.isUpdateAvailable(installed: "0.8.8", latest: "0.8.10.dev2"))
        #expect(EngineUpdateChecker.isUpdateAvailable(installed: "0.8.10.dev1", latest: "0.8.10.dev2"))
        #expect(!EngineUpdateChecker.isUpdateAvailable(installed: "0.8.10.dev2", latest: "0.8.10.dev2"))
        #expect(EngineUpdateChecker.isUpdateAvailable(installed: "0.8.10.dev2", latest: "0.8.10"))

        let omlxAssets: [[String: Any]] = [
            ["name": "omlx-0.8.10.dev2-cp312.whl", "browser_download_url": "https://example.com/omlx.whl"],
            ["name": "oMLX-0.8.10.dev2-macos15-sequoia.dmg", "browser_download_url": "https://example.com/macos15.dmg"],
            ["name": "oMLX-0.8.10.dev2-macos26-27.dmg", "browser_download_url": "https://example.com/macos26.dmg"],
        ]
        let tahoeAsset = LocalEngineController.selectGitHubDMGAsset(from: omlxAssets, macOSMajorVersion: 27)
        #expect(tahoeAsset?.name == "oMLX-0.8.10.dev2-macos26-27.dmg")
        let sequoiaAsset = LocalEngineController.selectGitHubDMGAsset(from: omlxAssets, macOSMajorVersion: 15)
        #expect(sequoiaAsset?.name == "oMLX-0.8.10.dev2-macos15-sequoia.dmg")

        let tfAssets: [[String: Any]] = [
            ["name": "tensorfold-1.5.1-linux-aarch64.tar.gz", "browser_download_url": "https://example.com/linux.tar.gz"],
            ["name": "tensorfold-1.5.1-macos-arm64-myelin.tar.gz", "browser_download_url": "https://example.com/myelin.tar.gz"],
            ["name": "tensorfold-1.5.1-macos-arm64.tar.gz", "browser_download_url": "https://example.com/macos-arm64.tar.gz"],
            ["name": "tensorfold-1.5.1-macos-arm64.tar.gz.sha256", "browser_download_url": "https://example.com/macos-arm64.tar.gz.sha256"],
        ]
        let tfPicked = LocalEngineController.selectTensorFoldArchiveAsset(from: tfAssets, isARM64: true)
        #expect(tfPicked?.name == "tensorfold-1.5.1-macos-arm64.tar.gz")
        #expect(tfPicked?.sha256URL?.absoluteString == "https://example.com/macos-arm64.tar.gz.sha256")

        #expect(LocalEngineController.isBrowserOnlyCommand("open https://github.com/jundot/omlx/releases"))
        #expect(LocalEngineController.isBrowserOnlyCommand("open -a Ollama"))
        #expect(!LocalEngineController.isBrowserOnlyCommand("brew upgrade incoai/tap/splash"))
        #expect(!LocalEngineController.isBrowserOnlyCommand(EngineDescriptor.descriptor(for: .omlx).updateCommand))
    }
}

import Foundation
import Testing
@testable import MaiaCore

struct DexterComputerUseTests {
    // MARK: - ComputerUseSafetyGuard Scopes

    @Test func browserOnlyScopeAllowsMajorBrowsersAndBlocksNonBrowsers() {
        let guardPolicy = ComputerUseSafetyGuard(scope: .browserOnly)

        let allowedBrowsers: [(name: String, bundleID: String?)] = [
            ("Safari", "com.apple.Safari"),
            ("Google Chrome", "com.google.Chrome"),
            ("Arc", "company.thebrowser.Browser"),
            ("Brave Browser", "com.brave.Browser"),
            ("Firefox", "org.mozilla.firefox"),
            ("Microsoft Edge", "com.microsoft.edgemac"),
        ]

        for browser in allowedBrowsers {
            #expect(guardPolicy.isAppAllowed(appName: browser.name, bundleID: browser.bundleID))
            let decision = guardPolicy.evaluateAction(
                instruction: "Click the Filters button",
                targetAppName: browser.name,
                targetBundleID: browser.bundleID
            )
            #expect(decision == .allow)
        }

        let blockedApps: [(name: String, bundleID: String?)] = [
            ("Finder", "com.apple.finder"),
            ("Notes", "com.apple.Notes"),
            ("Terminal", "com.apple.Terminal"),
            ("System Settings", "com.apple.systempreferences"),
            ("Keychain Access", "com.apple.keychainaccess"),
            ("1Password", "com.1password.1password"),
        ]

        for app in blockedApps {
            #expect(!guardPolicy.isAppAllowed(appName: app.name, bundleID: app.bundleID))
            let decision = guardPolicy.evaluateAction(
                instruction: "Click the first item",
                targetAppName: app.name,
                targetBundleID: app.bundleID
            )
            #expect(decision.isBlocked)
        }
    }

    @Test func allOpenAppsScopeAllowsNormalAppsAndProtectsSecurityApps() {
        let guardPolicy = ComputerUseSafetyGuard(scope: .allOpenApps)

        #expect(guardPolicy.isAppAllowed(appName: "Finder", bundleID: "com.apple.finder"))
        #expect(guardPolicy.isAppAllowed(appName: "Notes", bundleID: "com.apple.Notes"))
        #expect(guardPolicy.isAppAllowed(appName: "Slack", bundleID: "com.tinyspeck.slackmacgap"))
        #expect(guardPolicy.isAppAllowed(appName: "Safari", bundleID: "com.apple.Safari"))

        // Protected system & credential apps remain blocked unless explicitly allowed
        #expect(!guardPolicy.isAppAllowed(appName: "System Settings", bundleID: "com.apple.systempreferences"))
        #expect(!guardPolicy.isAppAllowed(appName: "Keychain Access", bundleID: "com.apple.keychainaccess"))
        #expect(!guardPolicy.isAppAllowed(appName: "1Password", bundleID: "com.1password.1password"))
        #expect(!guardPolicy.isAppAllowed(appName: "Terminal", bundleID: "com.apple.Terminal"))

        // Explicit override works for user-approved apps
        guardPolicy.allowProtectedApp("Terminal")
        #expect(guardPolicy.isAppAllowed(appName: "Terminal", bundleID: "com.apple.Terminal"))
    }

    // MARK: - Sensitive Action Gating

    @Test func flagsSensitiveActionsForConfirmationAndAllowsBenignClicks() {
        let guardPolicy = ComputerUseSafetyGuard(scope: .browserOnly)

        let sensitiveInstructions = [
            "Click the Checkout button",
            "Click Pay Now to complete purchase",
            "Submit the wire transfer form",
            "Click Delete Account permanently",
            "Enter the password into the login field",
            "Click Publish to make the article live",
            "Click Send to deliver the email",
        ]

        for instruction in sensitiveInstructions {
            #expect(guardPolicy.requiresConfirmation(instruction: instruction, appName: "Safari"))
            let decision = guardPolicy.evaluateAction(
                instruction: instruction,
                targetAppName: "Safari",
                targetBundleID: "com.apple.Safari"
            )
            if case .requiresConfirmation(let reasons) = decision {
                #expect(!reasons.isEmpty)
            } else {
                Issue.record("Expected confirmation gate for sensitive instruction: \(instruction)")
            }

            let confirmed = guardPolicy.evaluateAction(
                instruction: instruction,
                targetAppName: "Safari",
                targetBundleID: "com.apple.Safari",
                userConfirmedSensitive: true
            )
            #expect(confirmed == .allow)
        }

        let safeInstructions = [
            "Click the Filters button",
            "Scroll down until the pricing table is visible",
            "Hover over the Documentation menu",
        ]
        for instruction in safeInstructions {
            #expect(!guardPolicy.requiresConfirmation(instruction: instruction, appName: "Safari"))
            let decision = guardPolicy.evaluateAction(
                instruction: instruction,
                targetAppName: "Safari",
                targetBundleID: "com.apple.Safari"
            )
            #expect(decision == .allow)
        }
    }

    // MARK: - Panic-Stop & Action Budget Limits

    @Test func panicStopImmediatelyHaltsAndResetsCleanly() async {
        let guardPolicy = ComputerUseSafetyGuard(scope: .browserOnly, maxActionsPerTurn: 2, actionTimeoutSeconds: 15)
        #expect(!guardPolicy.isPanicked)
        #expect(guardPolicy.actionTimeoutSeconds == 15)

        guardPolicy.triggerPanicStop(reason: "Emergency stop hotkey")
        #expect(guardPolicy.isPanicked)
        #expect(!guardPolicy.consumeActionBudget())

        let decision = guardPolicy.evaluateAction(
            instruction: "Click the Search box",
            targetAppName: "Safari",
            targetBundleID: "com.apple.Safari"
        )
        #expect(decision.isBlocked)

        // DexterBridge must honor Panic-Stop before attempting any process spawn or mouse action
        let bridge = DexterBridge()
        let mouseResult = await bridge.executeMouseAction(
            instruction: "Click the Search box",
            targetApp: "Safari",
            targetBundleID: "com.apple.Safari",
            safetyGuard: guardPolicy
        )
        #expect(!mouseResult.ok)
        #expect(mouseResult.blockedBySafety)

        // Resetting Panic-Stop restores normal budget & evaluation
        guardPolicy.resetPanicStop()
        #expect(!guardPolicy.isPanicked)
        #expect(guardPolicy.consumeActionBudget())
        #expect(guardPolicy.consumeActionBudget())
        #expect(!guardPolicy.consumeActionBudget()) // Limit of 2 reached
        #expect(guardPolicy.remainingActionsInTurn == 0)

        let limitDecision = guardPolicy.evaluateAction(
            instruction: "Click Next",
            targetAppName: "Safari",
            targetBundleID: "com.apple.Safari"
        )
        #expect(limitDecision.isBlocked)

        guardPolicy.resetTurnCounter()
        #expect(guardPolicy.remainingActionsInTurn == 2)
    }

    // MARK: - MacKeyboardBridge & Permissions

    @Test func keyboardBridgeListsOpenAppsAndSurfacesActionablePermissionErrors() {
        let apps = MacKeyboardBridge.listOpenApps()
        // On a live macOS desktop there are running GUI apps; in headless CI the call still returns cleanly.
        for app in apps {
            #expect(!app.name.isEmpty)
            #expect(app.processIdentifier > 0)
        }

        let deniedBridge = MacKeyboardBridge(
            accessibilityChecker: { false },
            screenRecordingChecker: { false }
        )
        let status = deniedBridge.permissionStatus()
        #expect(!status.accessibilityGranted)
        #expect(!status.screenRecordingGranted)
        #expect(!status.allGranted)
        #expect(status.actionableGuidance?.contains("Accessibility") == true)
        #expect(status.actionableGuidance?.contains("Screen Recording") == true)

        let typeRes = deniedBridge.typeText("hello")
        #expect(!typeRes.ok)
        #expect(typeRes.missingPermission)
        #expect(typeRes.message.contains("Accessibility"))

        let shortcutRes = deniedBridge.pressShortcut(key: "l", modifiers: [.command])
        #expect(!shortcutRes.ok)
        #expect(shortcutRes.missingPermission)
        #expect(shortcutRes.message.contains("Accessibility"))

        #expect(MacKeyModifier.parse("cmd") == .command)
        #expect(MacKeyModifier.parse("opt") == .option)
        #expect(MacKeyboardBridge.virtualKeyCode(for: "return") == 36)
        #expect(MacKeyboardBridge.virtualKeyCode(for: "escape") == 53)
    }

    // MARK: - DexterBridge Safety Gating & Portability

    @Test func dexterBridgeResolvesPathsDynamicallyAndGatesSensitiveMouseActions() async {
        let customHF = DexterBridge.resolvedHFHome(environment: ["HF_HOME": "/tmp/custom-hf-cache"])
        #expect(customHF.path == "/tmp/custom-hf-cache")

        let fakeHome = URL(fileURLWithPath: "/tmp/portable-mac-user", isDirectory: true)
        let fallbackHF = DexterBridge.resolvedHFHome(environment: [:], homeDirectory: fakeHome)
        #expect(fallbackHF.path == "/tmp/portable-mac-user/.cache/huggingface")

        let script = DexterBridge.installRuntimeScript()
        #expect(script.contains("$HOME/.maiachat/tools/dexter"))
        #expect(script.contains("uv sync --python 3.13"))
        #expect(!script.contains("/Users/"))

        let guardPolicy = ComputerUseSafetyGuard(scope: .browserOnly)
        let bridge = DexterBridge()

        let blocked = await bridge.executeMouseAction(
            instruction: "Click the Delete button",
            targetApp: "Finder",
            targetBundleID: "com.apple.finder",
            safetyGuard: guardPolicy
        )
        #expect(!blocked.ok)
        #expect(blocked.blockedBySafety)

        let gated = await bridge.executeMouseAction(
            instruction: "Click Checkout to complete payment",
            targetApp: "Safari",
            targetBundleID: "com.apple.Safari",
            safetyGuard: guardPolicy
        )
        #expect(!gated.ok)
        #expect(gated.requiresConfirmation)
        #expect(!gated.confirmationReasons.isEmpty)
    }

    @Test func newComputerUseSwiftFilesContainZeroHardcodedUserPaths() throws {
        let forbiddenFragment = "/Users/"
        let thisFileURL = URL(fileURLWithPath: #filePath)
        let repoRoot = thisFileURL
            .deletingLastPathComponent() // MaiaCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // macos-swift

        let localEnginesDir = repoRoot.appending(path: "Sources/MaiaCore/LocalEngines", directoryHint: .isDirectory)
        let filesToCheck = [
            "ComputerUseSafetyGuard.swift",
            "MacKeyboardBridge.swift",
            "DexterBridge.swift",
        ]

        for filename in filesToCheck {
            let fileURL = localEnginesDir.appending(path: filename)
            let contents = try String(contentsOf: fileURL, encoding: .utf8)
            #expect(
                !contents.contains(forbiddenFragment),
                "Found hardcoded user path in \(filename)"
            )
        }
    }
}

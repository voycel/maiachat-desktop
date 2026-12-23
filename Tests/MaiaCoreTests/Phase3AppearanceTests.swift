import Foundation
import Testing
@testable import MaiaCore

struct Phase3AppearanceTests {
    // MARK: - 1. StudioPersistedSettings Backward-Compatible Decoding & Round-Trip

    @Test func shouldDecodeLegacySettingsWithoutPhase3FieldsAndRoundTripAppearanceSettings() throws {
        // Legacy JSON missing all Phase 3 appearance fields must decode cleanly with safe defaults.
        let legacyJSON = Data(#"""
        {
          "executionMode": "orchestratorCoder",
          "maxCoderIterations": 24,
          "autoCompactThreshold": 0.8
        }
        """#.utf8)
        let decodedLegacy = try JSONDecoder().decode(StudioPersistedSettings.self, from: legacyJSON)
        #expect(decodedLegacy.uiFontScale == 1.00)
        #expect(decodedLegacy.codeFontSize == 13.0)
        #expect(decodedLegacy.codeFontFamily == "SF Mono")
        #expect(decodedLegacy.themePreset == .system)
        #expect(decodedLegacy.accentPreset == .default)

        // Clamping out-of-range font scale/size & empty font family.
        let outOfRangeJSON = Data(#"""
        {
          "uiFontScale": 3.5,
          "codeFontSize": 4.0,
          "codeFontFamily": "   "
        }
        """#.utf8)
        let clamped = try JSONDecoder().decode(StudioPersistedSettings.self, from: outOfRangeJSON)
        #expect(clamped.uiFontScale == 1.50)
        #expect(clamped.codeFontSize == 11.0)
        #expect(clamped.codeFontFamily == "SF Mono")

        // Full UserDefaults round-trip across simulated restart.
        let suite = "com.maiachat.tests.phase3appearance.\(UUID().uuidString)"
        let store = StudioPersistedSettingsStore(suiteName: suite)
        defer {
            store.clear()
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        }

        let custom = StudioPersistedSettings(
            uiFontScale: 1.25,
            codeFontSize: 15.5,
            codeFontFamily: "JetBrains Mono",
            themePreset: .nord,
            accentPreset: .vermilion
        )
        store.save(custom)

        let restored = try #require(StudioPersistedSettingsStore(suiteName: suite).load())
        #expect(restored.uiFontScale == 1.25)
        #expect(restored.codeFontSize == 15.5)
        #expect(restored.codeFontFamily == "JetBrains Mono")
        #expect(restored.themePreset == .nord)
        #expect(restored.accentPreset == .vermilion)
    }

    // MARK: - 2. Display Presets & Keyboard Zoom Helpers

    @Test func shouldApply4KRecordingHighContrastCompactPresetsAndZoomCleanly() {
        var settings = StudioPersistedSettings()

        // 4K Recording (+25%)
        settings.applyDisplayPreset(.recording4K)
        #expect(settings.uiFontScale == 1.25)
        #expect(settings.codeFontSize == 15.5)
        #expect(settings.themePreset == .system)

        // High Contrast 4K
        settings.applyDisplayPreset(.highContrast4K)
        #expect(settings.uiFontScale == 1.25)
        #expect(settings.codeFontSize == 16.0)
        #expect(settings.themePreset == .highContrast4K)
        #expect(settings.themePreset.prefersDarkAppearance == true)

        // Light Paper prefers light mode; System prefers nil (auto)
        #expect(StudioThemePreset.lightPaper.prefersDarkAppearance == false)
        #expect(StudioThemePreset.system.prefersDarkAppearance == nil)

        // Compact (90%)
        settings.applyDisplayPreset(.compact90)
        #expect(settings.uiFontScale == 0.90)
        #expect(settings.codeFontSize == 12.0)

        // Zoom in/out/reset helpers (⌘+ / ⌘- / ⌘0)
        settings.bumpZoom(steps: 2)
        #expect(settings.uiFontScale == 1.00)
        #expect(settings.codeFontSize == 14.0)

        settings.bumpZoom(steps: -1)
        #expect(settings.uiFontScale == 0.95)
        #expect(settings.codeFontSize == 13.0)

        settings.resetZoom()
        #expect(settings.uiFontScale == 1.00)
        #expect(settings.codeFontSize == 13.0)
    }

    // MARK: - 3. StudioSyntaxHighlighter Unified Diff & Multi-Language Tokenization

    @Test func shouldTokenizeUnifiedDiffLinesAndSwiftPythonJSONAndShellSyntax() {
        // Unified git diff classification & tokenization
        #expect(StudioSyntaxHighlighter.classifyDiffLine("diff --git a/app.py b/app.py") == .fileHeader)
        #expect(StudioSyntaxHighlighter.classifyDiffLine("+++ b/app.py") == .fileHeader)
        #expect(StudioSyntaxHighlighter.classifyDiffLine("--- a/app.py") == .fileHeader)
        #expect(StudioSyntaxHighlighter.classifyDiffLine("@@ -10,4 +10,5 @@ def main():") == .hunkHeader)
        #expect(StudioSyntaxHighlighter.classifyDiffLine("+    return True") == .addition)
        #expect(StudioSyntaxHighlighter.classifyDiffLine("-    return False") == .deletion)
        #expect(StudioSyntaxHighlighter.classifyDiffLine("     pass") == .context)

        #expect(StudioSyntaxHighlighter.extractDiffHeaderPath(from: "diff --git a/backend/api.py b/backend/api.py") == "backend/api.py")
        #expect(StudioSyntaxHighlighter.inferLanguage(fromPath: "backend/api.py") == "python")
        #expect(StudioSyntaxHighlighter.inferLanguage(fromPath: "Sources/App.swift") == "swift")
        #expect(StudioSyntaxHighlighter.inferLanguage(fromPath: "web/plate.tsx") == "typescript")

        let diffHeaderTokens = StudioSyntaxHighlighter.tokenizeDiffLine("diff --git a/app.py b/app.py")
        #expect(diffHeaderTokens == [StudioSyntaxToken(text: "diff --git a/app.py b/app.py", kind: .diffHeader)])

        let hunkTokens = StudioSyntaxHighlighter.tokenizeDiffLine("@@ -1,3 +1,4 @@")
        #expect(hunkTokens == [StudioSyntaxToken(text: "@@ -1,3 +1,4 @@", kind: .diffHunk)])

        let addedPythonTokens = StudioSyntaxHighlighter.tokenizeDiffLine("+def lookup(reg: str) -> int: # fast", language: "python")
        #expect(addedPythonTokens.first == StudioSyntaxToken(text: "+", kind: .diffAdd))
        #expect(addedPythonTokens.contains(StudioSyntaxToken(text: "def", kind: .keyword)))
        #expect(addedPythonTokens.contains(StudioSyntaxToken(text: "lookup", kind: .functionName)))
        #expect(addedPythonTokens.contains(StudioSyntaxToken(text: "str", kind: .typeName)))
        #expect(addedPythonTokens.contains(StudioSyntaxToken(text: "# fast", kind: .comment)))

        let removedSwiftTokens = StudioSyntaxHighlighter.tokenizeDiffLine("-let count = 42", language: "swift")
        #expect(removedSwiftTokens.first == StudioSyntaxToken(text: "-", kind: .diffRemove))
        #expect(removedSwiftTokens.contains(StudioSyntaxToken(text: "let", kind: .keyword)))
        #expect(removedSwiftTokens.contains(StudioSyntaxToken(text: "42", kind: .number)))

        // Multi-line Swift tokenization
        let swiftCode = """
        @MainActor
        struct PlateStudio {
            // Render UK plate
            func render(code: String) -> Int {
                return 2026
            }
        }
        """
        let swiftLines = StudioSyntaxHighlighter.tokenize(swiftCode, language: "swift")
        let allSwiftTokens = swiftLines.flatMap { $0 }
        #expect(allSwiftTokens.contains(StudioSyntaxToken(text: "@MainActor", kind: .attribute)))
        #expect(allSwiftTokens.contains(StudioSyntaxToken(text: "struct", kind: .keyword)))
        #expect(allSwiftTokens.contains(StudioSyntaxToken(text: "PlateStudio", kind: .typeName)))
        #expect(allSwiftTokens.contains(StudioSyntaxToken(text: "// Render UK plate", kind: .comment)))
        #expect(allSwiftTokens.contains(StudioSyntaxToken(text: "func", kind: .keyword)))
        #expect(allSwiftTokens.contains(StudioSyntaxToken(text: "render", kind: .functionName)))
        #expect(allSwiftTokens.contains(StudioSyntaxToken(text: "String", kind: .typeName)))
        #expect(allSwiftTokens.contains(StudioSyntaxToken(text: "2026", kind: .number)))

        // Python string + keyword + comment + FastAPI type
        let pythonCode = """
        # Lookup plate
        def fetch(plate: FastAPI):
            return "AB12 CDE"
        """
        let pyTokens = StudioSyntaxHighlighter.tokenize(pythonCode, language: "python").flatMap { $0 }
        #expect(pyTokens.contains(StudioSyntaxToken(text: "# Lookup plate", kind: .comment)))
        #expect(pyTokens.contains(StudioSyntaxToken(text: "def", kind: .keyword)))
        #expect(pyTokens.contains(StudioSyntaxToken(text: "FastAPI", kind: .typeName)))
        #expect(pyTokens.contains(StudioSyntaxToken(text: "\"AB12 CDE\"", kind: .string)))

        // JSON key highlighting + Shell variable highlighting
        let jsonTokens = StudioSyntaxHighlighter.tokenize(#"{"model": "qwen4", "ctx": 131072}"#, language: "json").flatMap { $0 }
        #expect(jsonTokens.contains(StudioSyntaxToken(text: "\"model\"", kind: .attribute)))
        #expect(jsonTokens.contains(StudioSyntaxToken(text: "\"qwen4\"", kind: .string)))
        #expect(jsonTokens.contains(StudioSyntaxToken(text: "131072", kind: .number)))

        let shellTokens = StudioSyntaxHighlighter.tokenize("echo \"$HOME\" # path", language: "shell").flatMap { $0 }
        #expect(shellTokens.contains(StudioSyntaxToken(text: "echo", kind: .keyword)))
        #expect(shellTokens.contains(StudioSyntaxToken(text: "# path", kind: .comment)))
    }

    // MARK: - 4. Adaptive Zero-Clip Right Dock Tab Layout

    @Test func shouldPartitionDockTabsWithoutClippingAndPromoteSelectedOverflowTab() {
        let tabs = ["Files", "Diff", "Preview", "Terminal", "Runs", "Cloud", "Logs"]
        let widths: [String: Double] = [
            "Files": 72,
            "Diff": 54,
            "Preview": 78,
            "Terminal": 84,
            "Runs": 64,
            "Cloud": 66,
            "Logs": 60,
        ]
        // Sum of widths = 478 + 6 * 4 = 502 pt

        // Wide enough for all tabs -> zero overflow.
        let wide = StudioDockTabLayout.compute(
            tabIDs: tabs,
            measuredWidths: widths,
            selectedTabID: "Files",
            availableWidth: 520,
            spacing: 4,
            overflowControlWidth: 44
        )
        #expect(wide.visible == tabs)
        #expect(wide.overflow.isEmpty)

        // Narrower (350 pt) -> budget = 350 - 44 - 4 = 302 pt:
        // Files(72) + 4 + Diff(54) + 4 + Preview(78) + 4 + Terminal(84) = 300 <= 302 -> fits 4 whole tabs!
        // Runs, Cloud, Logs disappear cleanly into overflow (never half-clipped).
        let narrow = StudioDockTabLayout.compute(
            tabIDs: tabs,
            measuredWidths: widths,
            selectedTabID: "Files",
            availableWidth: 350,
            spacing: 4,
            overflowControlWidth: 44
        )
        #expect(narrow.visible == ["Files", "Diff", "Preview", "Terminal"])
        #expect(narrow.overflow == ["Runs", "Cloud", "Logs"])

        // Selecting a hidden tab ("Logs") while narrow promotes it into visible without exceeding budget.
        let promoted = StudioDockTabLayout.compute(
            tabIDs: tabs,
            measuredWidths: widths,
            selectedTabID: "Logs",
            availableWidth: 350,
            spacing: 4,
            overflowControlWidth: 44
        )
        #expect(promoted.visible == ["Files", "Diff", "Preview", "Logs"])
        #expect(promoted.overflow == ["Terminal", "Runs", "Cloud"])
        let promotedUsed = promoted.visible.reduce(0.0) { $0 + widths[$1]! } + Double(promoted.visible.count - 1) * 4
        #expect(promotedUsed <= 350 - 44 - 4)

        // Extremely narrow width still keeps at least 1 tab visible without crashing.
        let tiny = StudioDockTabLayout.compute(
            tabIDs: tabs,
            measuredWidths: widths,
            selectedTabID: "Files",
            availableWidth: 100,
            spacing: 4,
            overflowControlWidth: 44
        )
        #expect(tiny.visible == ["Files"])
        #expect(tiny.overflow.count == 6)
    }
}

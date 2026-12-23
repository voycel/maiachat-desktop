import Foundation
import Testing
@testable import MaiaCore

struct RecordingModeTests {
    @Test(arguments: StudioThemePreset.allCases)
    func shortcutFollowsVisiblePresetAndRecallsDarkChoice(_ preset: StudioThemePreset) {
        for systemIsDark in [false, true] {
            var state = StudioAppearance(settings: .init(themePreset: preset))
            let wasDark = preset.prefersDarkAppearance ?? systemIsDark
            state.display.toggleDarkMode(systemIsDark: systemIsDark)
            #expect(state.display.mode == (wasDark ? .light : .dark))
            state.display.toggleDarkMode(systemIsDark: systemIsDark)
            #expect(state.display.theme.prefersDarkAppearance == wasDark)
            if preset != .system { #expect(state.display.theme == preset) }
        }
    }

    @Test func legacyModeOnlyAppliesToSystemAndPickersStayInSync() {
        #expect(StudioAppearance(legacy: .dark).display.theme == .studioGraphite)
        #expect(StudioAppearance(legacy: .light).display.theme == .lightPaper)
        var state = StudioAppearance(settings: .init(themePreset: .midnightInk), legacy: .light)
        #expect(state.display.mode == .dark)
        state.display.mode = .system
        #expect(state.display.theme == .system)
        state.display.mode = .dark
        #expect(state.display.theme == .midnightInk)
    }

    @Test(arguments: [false, true])
    func recordingNeverOverwritesSavedSettingsOrWeakensPrivacy(_ wasBroadcast: Bool) {
        var state = StudioAppearance(settings: .init(uiFontScale: 0.9, codeFontSize: 12,
            codeFontFamily: "Menlo", themePreset: .lightPaper, accentPreset: .slate))
        state.broadcastCleanMode = wasBroadcast
        let previous = state.display
        state.recordingMode = true
        #expect(state.display.mode == .dark)
        #expect(state.display.scale >= 1.15)
        #expect(state.display.codeSize >= 15.5)
        #expect(state.privacy == .recording)
        state.broadcastCleanMode.toggle()
        state.display.toggleDarkMode(systemIsDark: false)
        state.display.scale = 1.35
        state.display.codeSize = 19
        state.display.codeFamily = "Monaco"
        state.display.accent = .amber
        state.recordingMode = true
        #expect(state.display.mode == .light)
        #expect(state.broadcastCleanMode)
        #expect(state.saved == previous)
        state.recordingMode = false
        #expect(state.display == previous)
        #expect(state.broadcastCleanMode == wasBroadcast)
    }

    @Test func recordingRespectsExistingLargeType() {
        var state = StudioAppearance(settings: .init(uiFontScale: 1.4, codeFontSize: 21, themePreset: .nord))
        state.recordingMode = true
        #expect(state.display.scale == 1.4)
        #expect(state.display.codeSize == 21)
        state.recordingMode = false
        #expect(state.display.theme == .nord)
    }

    @Test func diagnosticRedactionIsDisplayOnly() {
        let line = "From /Users/owner/Documents/draft.swift to sample@example.org with maia_sk_TestOnly"
        #expect(PresentationPrivacy.normal.diagnostic(line) == line)
        for mode in [PresentationPrivacy.broadcast, .recording] {
            #expect(mode.diagnostic("task-runner sk-synthetic") == "task-runner ••••")
            #expect(mode.diagnostic(line) == "From •••• to •••• with ••••")
        }
    }

    @Test func newKeysRequireFreshConsentAcrossKeysAndPrivacyChanges() {
        var disclosure = APIKeyDisclosure()
        for mode in [PresentationPrivacy.normal, .broadcast, .recording] {
            #expect(mode.keyHint("TEST") == (mode == .normal ? "TEST" : "••••"))
            #expect(!disclosure.isRevealed(id: "new", privacy: mode))
            disclosure.confirm(id: "new", privacy: mode)
            #expect(disclosure.isRevealed(id: "new", privacy: mode))
            #expect(!disclosure.isRevealed(id: "next", privacy: mode))
            for other in [PresentationPrivacy.normal, .broadcast, .recording] where other != mode {
                #expect(!disclosure.isRevealed(id: "new", privacy: other))
            }
            disclosure.hide()
            #expect(!disclosure.isRevealed(id: "new", privacy: mode))
        }
    }
}

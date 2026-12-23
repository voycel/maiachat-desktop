import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// Snapshot of macOS privacy permissions required for local Computer-Use.
public struct MacComputerUsePermissions: Equatable, Sendable {
    public let accessibilityGranted: Bool
    public let screenRecordingGranted: Bool

    public var allGranted: Bool {
        accessibilityGranted && screenRecordingGranted
    }

    public static let accessibilitySettingsURL =
        "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    public static let screenRecordingSettingsURL =
        "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"

    public var actionableGuidance: String? {
        if allGranted { return nil }
        var missing: [String] = []
        if !accessibilityGranted {
            missing.append("Accessibility (System Settings → Privacy & Security → Accessibility)")
        }
        if !screenRecordingGranted {
            missing.append("Screen Recording (System Settings → Privacy & Security → Screen & System Audio Recording)")
        }
        return "Local Computer-Use requires macOS permission for: \(missing.joined(separator: " and ")). Grant access to MaiaChat and retry."
    }

    public init(accessibilityGranted: Bool, screenRecordingGranted: Bool) {
        self.accessibilityGranted = accessibilityGranted
        self.screenRecordingGranted = screenRecordingGranted
    }
}

/// Summary of an open GUI application visible on macOS.
public struct OpenAppInfo: Codable, Equatable, Hashable, Sendable {
    public let name: String
    public let bundleIdentifier: String?
    public let processIdentifier: Int32
    public let isActive: Bool
    public let isHidden: Bool

    public init(
        name: String,
        bundleIdentifier: String?,
        processIdentifier: Int32,
        isActive: Bool,
        isHidden: Bool
    ) {
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.processIdentifier = processIdentifier
        self.isActive = isActive
        self.isHidden = isHidden
    }
}

/// Result returned by `MacKeyboardBridge` text typing, shortcut dispatch, or app focusing operations.
public struct MacKeyboardActionResult: Equatable, Sendable {
    public let ok: Bool
    public let message: String
    public let missingPermission: Bool

    public init(ok: Bool, message: String, missingPermission: Bool = false) {
        self.ok = ok
        self.message = message
        self.missingPermission = missingPermission
    }
}

/// Keyboard modifier flags accepted by `MacKeyboardBridge.pressShortcut(key:modifiers:)`.
public enum MacKeyModifier: String, CaseIterable, Codable, Hashable, Sendable {
    case command
    case shift
    case option
    case control

    public var cgEventFlag: CGEventFlags {
        switch self {
        case .command: return .maskCommand
        case .shift: return .maskShift
        case .option: return .maskAlternate
        case .control: return .maskControl
        }
    }

    /// Parses common aliases such as `cmd`, `meta`, `alt`, `opt`, `ctrl`.
    public static func parse(_ raw: String) -> MacKeyModifier? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "command", "cmd", "meta", "super", "⌘":
            return .command
        case "shift", "⇧":
            return .shift
        case "option", "opt", "alt", "⌥":
            return .option
        case "control", "ctrl", "ctl", "⌃":
            return .control
        default:
            return nil
        }
    }
}

/// Native macOS app-focus, permission inspection, and `CGEvent` keyboard input bridge.
/// Complements Dexter-1 (which handles mouse gestures only) with deterministic local text and shortcut control.
public struct MacKeyboardBridge: Sendable {
    private let accessibilityChecker: @Sendable () -> Bool
    private let screenRecordingChecker: @Sendable () -> Bool

    public init(
        accessibilityChecker: @escaping @Sendable () -> Bool = { AXIsProcessTrusted() },
        screenRecordingChecker: @escaping @Sendable () -> Bool = { CGPreflightScreenCaptureAccess() }
    ) {
        self.accessibilityChecker = accessibilityChecker
        self.screenRecordingChecker = screenRecordingChecker
    }

    /// Reports current macOS Accessibility and Screen Recording grant states.
    public func permissionStatus() -> MacComputerUsePermissions {
        MacComputerUsePermissions(
            accessibilityGranted: accessibilityChecker(),
            screenRecordingGranted: screenRecordingChecker()
        )
    }

    /// Lists visible GUI applications currently running on macOS, sorted with the active frontmost app first.
    public func listOpenApps() -> [OpenAppInfo] {
        let workspace = NSWorkspace.shared
        let frontmostPID = workspace.frontmostApplication?.processIdentifier
        let apps = workspace.runningApplications
            .filter { app in
                !app.isTerminated && app.activationPolicy == .regular
            }
            .compactMap { app -> OpenAppInfo? in
                let rawName = app.localizedName?.trimmingCharacters(in: .whitespacesAndNewlines)
                let fallbackName = app.bundleIdentifier?.split(separator: ".").last.map(String.init)
                guard let name = (rawName?.isEmpty == false ? rawName : fallbackName), !name.isEmpty else {
                    return nil
                }
                return OpenAppInfo(
                    name: name,
                    bundleIdentifier: app.bundleIdentifier,
                    processIdentifier: app.processIdentifier,
                    isActive: app.isActive || app.processIdentifier == frontmostPID,
                    isHidden: app.isHidden
                )
            }

        return apps.sorted { lhs, rhs in
            if lhs.isActive != rhs.isActive { return lhs.isActive }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    /// Returns the currently active frontmost GUI application, if any.
    public func frontmostApp() -> OpenAppInfo? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let name = app.localizedName ?? app.bundleIdentifier ?? "Unknown"
        return OpenAppInfo(
            name: name,
            bundleIdentifier: app.bundleIdentifier,
            processIdentifier: app.processIdentifier,
            isActive: true,
            isHidden: app.isHidden
        )
    }

    /// Brings a running macOS application (matched by display name or bundle ID) to the foreground.
    public func focusApp(named appName: String) -> MacKeyboardActionResult {
        let query = appName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            return MacKeyboardActionResult(ok: false, message: "Application name cannot be empty.")
        }

        let running = NSWorkspace.shared.runningApplications.filter {
            !$0.isTerminated && $0.activationPolicy == .regular
        }

        let target = running.first {
            $0.localizedName?.caseInsensitiveCompare(query) == .orderedSame
                || $0.bundleIdentifier?.caseInsensitiveCompare(query) == .orderedSame
        } ?? running.first {
            ($0.localizedName?.localizedCaseInsensitiveContains(query) ?? false)
                || ($0.bundleIdentifier?.localizedCaseInsensitiveContains(query) ?? false)
        }

        guard let app = target else {
            let available = listOpenApps().map(\.name).joined(separator: ", ")
            return MacKeyboardActionResult(
                ok: false,
                message: "Could not find open application '\(query)'. Open apps: \(available.isEmpty ? "none" : available)."
            )
        }

        if app.isHidden {
            app.unhide()
        }
        let activated = app.activate(options: [])
        let resolvedName = app.localizedName ?? query
        if activated {
            return MacKeyboardActionResult(ok: true, message: "Focused application '\(resolvedName)'.")
        }
        return MacKeyboardActionResult(
            ok: false,
            message: "Requested activation for '\(resolvedName)', but macOS did not confirm foreground focus."
        )
    }

    /// Types arbitrary Unicode text via `CGEvent`, checking Accessibility permission first so failures are never silent.
    public func typeText(_ text: String, interKeyDelayMs: UInt32 = 4) -> MacKeyboardActionResult {
        guard accessibilityChecker() else {
            return MacKeyboardActionResult(
                ok: false,
                message: "Accessibility permission is not granted. Enable MaiaChat in System Settings → Privacy & Security → Accessibility (\(MacComputerUsePermissions.accessibilitySettingsURL)) before typing text.",
                missingPermission: true
            )
        }

        guard !text.isEmpty else {
            return MacKeyboardActionResult(ok: false, message: "Cannot type empty text.")
        }

        guard let source = CGEventSource(stateID: .hidSystemState) else {
            return MacKeyboardActionResult(ok: false, message: "Failed to initialize CGEventSource for keyboard input.")
        }

        for scalar in text.unicodeScalars {
            if scalar == "\n" || scalar == "\r" {
                let enterCode: CGKeyCode = 36
                guard let down = CGEvent(keyboardEventSource: source, virtualKey: enterCode, keyDown: true),
                      let up = CGEvent(keyboardEventSource: source, virtualKey: enterCode, keyDown: false)
                else {
                    return MacKeyboardActionResult(ok: false, message: "Failed to create Return key CGEvent.")
                }
                down.post(tap: .cghidEventTap)
                up.post(tap: .cghidEventTap)
            } else if scalar == "\t" {
                let tabCode: CGKeyCode = 48
                guard let down = CGEvent(keyboardEventSource: source, virtualKey: tabCode, keyDown: true),
                      let up = CGEvent(keyboardEventSource: source, virtualKey: tabCode, keyDown: false)
                else {
                    return MacKeyboardActionResult(ok: false, message: "Failed to create Tab key CGEvent.")
                }
                down.post(tap: .cghidEventTap)
                up.post(tap: .cghidEventTap)
            } else {
                var utf16Units = Array(String(scalar).utf16)
                guard let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
                      let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false)
                else {
                    return MacKeyboardActionResult(ok: false, message: "Failed to create Unicode keyboard CGEvent.")
                }
                down.keyboardSetUnicodeString(stringLength: utf16Units.count, unicodeString: &utf16Units)
                up.keyboardSetUnicodeString(stringLength: utf16Units.count, unicodeString: &utf16Units)
                down.post(tap: .cghidEventTap)
                up.post(tap: .cghidEventTap)
            }

            if interKeyDelayMs > 0 {
                usleep(interKeyDelayMs * 1_000)
            }
        }

        return MacKeyboardActionResult(ok: true, message: "Typed \(text.count) character(s).")
    }

    /// Sends a single key press with optional modifiers (e.g. `key: "l", modifiers: [.command]` for `⌘L`).
    public func pressShortcut(key: String, modifiers: [MacKeyModifier] = []) -> MacKeyboardActionResult {
        guard accessibilityChecker() else {
            return MacKeyboardActionResult(
                ok: false,
                message: "Accessibility permission is not granted. Enable MaiaChat in System Settings → Privacy & Security → Accessibility (\(MacComputerUsePermissions.accessibilitySettingsURL)) before sending keyboard shortcuts.",
                missingPermission: true
            )
        }

        guard let keyCode = Self.virtualKeyCode(for: key) else {
            return MacKeyboardActionResult(
                ok: false,
                message: "Unsupported key '\(key)'. Supported keys include a-z, 0-9, return, tab, space, escape, backspace, delete, arrows, and f1-f12."
            )
        }

        guard let source = CGEventSource(stateID: .hidSystemState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        else {
            return MacKeyboardActionResult(ok: false, message: "Failed to create CGEvent for shortcut '\(key)'.")
        }

        var flags: CGEventFlags = []
        for modifier in modifiers {
            flags.insert(modifier.cgEventFlag)
        }
        down.flags = flags
        up.flags = flags
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)

        let comboLabel = (modifiers.map(\.rawValue) + [key.lowercased()]).joined(separator: "+")
        return MacKeyboardActionResult(ok: true, message: "Pressed shortcut '\(comboLabel)'.")
    }

    /// Static convenience wrappers using default macOS permission checks.
    public static func permissionStatus() -> MacComputerUsePermissions {
        MacKeyboardBridge().permissionStatus()
    }

    public static func listOpenApps() -> [OpenAppInfo] {
        MacKeyboardBridge().listOpenApps()
    }

    public static func focusApp(named appName: String) -> MacKeyboardActionResult {
        MacKeyboardBridge().focusApp(named: appName)
    }

    public static func typeText(_ text: String) -> MacKeyboardActionResult {
        MacKeyboardBridge().typeText(text)
    }

    public static func pressShortcut(key: String, modifiers: [MacKeyModifier] = []) -> MacKeyboardActionResult {
        MacKeyboardBridge().pressShortcut(key: key, modifiers: modifiers)
    }

    /// Deterministic US-ANSI macOS virtual keycode map for `CGEvent` shortcuts.
    public static func virtualKeyCode(for key: String) -> CGKeyCode? {
        switch key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "a": return 0
        case "s": return 1
        case "d": return 2
        case "f": return 3
        case "h": return 4
        case "g": return 5
        case "z": return 6
        case "x": return 7
        case "c": return 8
        case "v": return 9
        case "b": return 11
        case "q": return 12
        case "w": return 13
        case "e": return 14
        case "r": return 15
        case "y": return 16
        case "t": return 17
        case "1": return 18
        case "2": return 19
        case "3": return 20
        case "4": return 21
        case "6": return 22
        case "5": return 23
        case "=", "equal": return 24
        case "9": return 25
        case "7": return 26
        case "-", "minus": return 27
        case "8": return 28
        case "0": return 29
        case "]": return 30
        case "o": return 31
        case "u": return 32
        case "[": return 33
        case "i": return 34
        case "p": return 35
        case "return", "enter": return 36
        case "l": return 37
        case "j": return 38
        case "'", "quote": return 39
        case "k": return 40
        case ";", "semicolon": return 41
        case "\\", "backslash": return 42
        case ",", "comma": return 43
        case "/", "slash": return 44
        case "n": return 45
        case "m": return 46
        case ".", "period": return 47
        case "tab": return 48
        case "space", " ": return 49
        case "`", "grave": return 50
        case "backspace", "delete": return 51
        case "escape", "esc": return 53
        case "f5": return 96
        case "f6": return 97
        case "f7": return 98
        case "f3": return 99
        case "f8": return 100
        case "f9": return 101
        case "f11": return 103
        case "f10": return 109
        case "f12": return 111
        case "home": return 115
        case "pageup": return 116
        case "forwarddelete": return 117
        case "f4": return 118
        case "end": return 119
        case "f2": return 120
        case "pagedown": return 121
        case "f1": return 122
        case "left", "arrowleft": return 123
        case "right", "arrowright": return 124
        case "down", "arrowdown": return 125
        case "up", "arrowup": return 126
        default: return nil
        }
    }
}

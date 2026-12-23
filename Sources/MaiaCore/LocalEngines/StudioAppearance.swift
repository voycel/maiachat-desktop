import Foundation

/// The mode picker is a projection of the selected preset, never a second preference.
public enum AppAppearance: String, CaseIterable, Identifiable, Sendable {
    case system, dark, light
    public var id: String { rawValue }
}

public enum PresentationPrivacy: Sendable {
    case normal, broadcast, recording

    public var masksPersonalInfo: Bool { self != .normal }

    /// Sanitize diagnostic output without changing the command, source file or value on disk.
    public func diagnostic(_ text: String) -> String {
        guard masksPersonalInfo else { return text }
        if text.range(of: #"(?i)(?:/Volumes/|file:/|~/|/(?:private|tmp|opt|var|mnt|Library|Applications)/|\b(?:api[_ -]?key|token|secret|password)\s*[:=])"#, options: .regularExpression) != nil {
            return "••••"
        }
        if let prefix = text.range(of: #"(?i)\bbearer\s+"#, options: .regularExpression) {
            return Self.privateValues.stringByReplacingMatches(
                in: String(text[..<prefix.upperBound]), range: NSRange(text.startIndex..<prefix.upperBound, in: text), withTemplate: "••••"
            ) + "••••"
        }
        return Self.privateValues.stringByReplacingMatches(
            in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "••••"
        )
    }

    private static let privateValues = try! NSRegularExpression(
        pattern: #"/(?:Users|Volumes|home)/[^\s"'<>]+|[\w.%+-]+@[\w.-]+\.\w+|\b(?:maia_sk_|maia_local_|sk-)[\w.-]+"#
    )

    public func keyHint(_ hint: String) -> String {
        masksPersonalInfo ? "••••" : hint
    }
}

public struct StudioAppearance: Sendable {
    public struct Display: Equatable, Sendable {
        public var theme: StudioThemePreset {
            didSet { if theme.prefersDarkAppearance == true { lastDark = theme } }
        }
        public var accent: StudioAccentPreset
        public var scale: Double
        public var codeSize: Double
        public var codeFamily: String
        private var lastDark: StudioThemePreset = .studioGraphite

        fileprivate init(_ settings: StudioPersistedSettings, legacy: AppAppearance) {
            theme = settings.themePreset
            accent = settings.accentPreset
            scale = settings.uiFontScale
            codeSize = settings.codeFontSize
            codeFamily = settings.codeFontFamily
            if theme.prefersDarkAppearance == true { lastDark = theme }
            if theme == .system { mode = legacy }
        }

        public var mode: AppAppearance {
            get {
                guard let dark = theme.prefersDarkAppearance else { return .system }
                return dark ? .dark : .light
            }
            set {
                switch newValue {
                case .system: theme = .system
                case .dark: theme = lastDark
                case .light: theme = .lightPaper
                }
            }
        }

        public mutating func toggleDarkMode(systemIsDark: Bool) {
            mode = (theme.prefersDarkAppearance ?? systemIsDark) ? .light : .dark
        }
    }

    public private(set) var saved: Display
    private var recordingDisplay: Display?
    private var broadcast = false

    public init(settings: StudioPersistedSettings = .init(), legacy: AppAppearance = .system) {
        saved = Display(settings, legacy: legacy)
    }

    /// Zoom, theme and font edits during a recording belong to that session only.
    public var display: Display {
        get { recordingDisplay ?? saved }
        set {
            if recordingMode { recordingDisplay = newValue }
            else { saved = newValue }
        }
    }

    public var recordingMode: Bool {
        get { recordingDisplay != nil }
        set {
            guard recordingMode != newValue else { return }
            guard newValue else { recordingDisplay = nil; return }
            var temporary = saved
            temporary.theme = .studioGraphite
            temporary.scale = max(saved.scale, StudioDisplayPreset.comfortable115.uiFontScale)
            temporary.codeSize = max(saved.codeSize, StudioDisplayPreset.recording4K.codeFontSize)
            recordingDisplay = temporary
        }
    }

    public var privacy: PresentationPrivacy {
        recordingMode ? .recording : (broadcast ? .broadcast : .normal)
    }

    public var broadcastCleanMode: Bool {
        get { privacy.masksPersonalInfo }
        set { if !recordingMode { broadcast = newValue } }
    }
}

import AppKit
import MaiaCore
import SwiftUI

/// Complete resolved color palette for Code Studio panels, chrome, diff rows, and syntax tokens.
struct StudioThemePalette: Sendable {
    // Surfaces
    let windowBackground: Color
    let sidebarBackground: Color
    let cardBackground: Color
    let raisedBackground: Color
    let codeBackground: Color
    let userBubble: Color

    // Hairlines
    let hairline: Color
    let hairlineStrong: Color

    // Text hierarchy
    let textPrimary: Color
    let textSecondary: Color
    let textMuted: Color

    // Accent
    let accent: Color
    let accentInk: Color
    let accentSubtle: Color

    // Semantic statuses
    let done: Color
    let working: Color
    let needsYou: Color
    let danger: Color

    // Unified diff surfaces & inks
    let diffAddedBackground: Color
    let diffRemovedBackground: Color
    let diffHunkBackground: Color
    let diffHeaderBackground: Color
    let diffAddedInk: Color
    let diffRemovedInk: Color
    let diffHunkInk: Color

    // Code syntax colors
    let syntaxPlain: Color
    let syntaxKeyword: Color
    let syntaxString: Color
    let syntaxComment: Color
    let syntaxType: Color
    let syntaxNumber: Color
    let syntaxFunction: Color
    let syntaxAttribute: Color

    /// Resolves the full calibrated palette for any combination of `StudioThemePreset` + `StudioAccentPreset`.
    static func resolve(
        theme: StudioThemePreset,
        accent preset: StudioAccentPreset,
        recording: Bool = false
    ) -> StudioThemePalette {
        let accentColors = resolveAccent(preset, isLightOnly: theme == .lightPaper, isHighContrast: theme == .highContrast4K || recording)

        if recording && theme == .studioGraphite {
            return StudioThemePalette(
                windowBackground: Color(hex: 0x242528),
                sidebarBackground: Color(hex: 0x191B1E),
                cardBackground: Color(hex: 0x2F3135),
                raisedBackground: Color(hex: 0x3C3F45),
                codeBackground: Color(hex: 0x1D1F23),
                userBubble: Color(hex: 0x304564),
                hairline: Color(hex: 0xF3EEE4).opacity(0.16),
                hairlineStrong: Color(hex: 0xF3EEE4).opacity(0.30),
                textPrimary: Color(hex: 0xF3EEE4),
                textSecondary: Color(hex: 0xD1CDC6),
                textMuted: Color(hex: 0xB2B4BC),
                accent: accentColors.accent,
                accentInk: accentColors.accentInk,
                accentSubtle: accentColors.accentSubtle,
                done: Color(hex: 0x78DDA9),
                working: Color(hex: 0xF8C477),
                needsYou: Color(hex: 0xFF98BF),
                danger: Color(hex: 0xFF8989),
                diffAddedBackground: Color(hex: 0x244438),
                diffRemovedBackground: Color(hex: 0x502D35),
                diffHunkBackground: Color(hex: 0x293D59),
                diffHeaderBackground: Color(hex: 0x35383E),
                diffAddedInk: Color(hex: 0x91E9B8),
                diffRemovedInk: Color(hex: 0xFFA1A3),
                diffHunkInk: Color(hex: 0xA6D4FF),
                syntaxPlain: Color(hex: 0xF3EEE4),
                syntaxKeyword: Color(hex: 0xF6A6D1),
                syntaxString: Color(hex: 0x98E3B2),
                syntaxComment: Color(hex: 0xABB6C6),
                syntaxType: Color(hex: 0x91C8FF),
                syntaxNumber: Color(hex: 0xFFC083),
                syntaxFunction: Color(hex: 0x9BDFF2),
                syntaxAttribute: Color(hex: 0xC9B8FF)
            )
        }

        switch theme {
        case .system:
            return StudioThemePalette(
                windowBackground: Color(light: 0xFAFAFA, dark: 0x121316),
                sidebarBackground: Color(light: 0xF4F4F5, dark: 0x0F1013),
                cardBackground: Color(light: 0xFFFFFF, dark: 0x181A1F),
                raisedBackground: Color(light: 0xF4F4F5, dark: 0x22252C),
                codeBackground: Color(light: 0xF6F7F9, dark: 0x14161A),
                userBubble: Color(light: 0xDCE6F8, dark: 0x203254),
                hairline: Color(light: 0x171717, dark: 0xEDEDED).opacity(0.09),
                hairlineStrong: Color(light: 0x171717, dark: 0xEDEDED).opacity(0.16),
                textPrimary: Color(light: 0x171717, dark: 0xEDEDED),
                textSecondary: Color(light: 0x525252, dark: 0xA1A1A6),
                textMuted: Color(light: 0x737373, dark: 0x85858B),
                accent: accentColors.accent,
                accentInk: accentColors.accentInk,
                accentSubtle: accentColors.accentSubtle,
                done: Color(light: 0x16A34A, dark: 0x4CC38A),
                working: Color(light: 0xC77700, dark: 0xE5A94C),
                needsYou: Color(light: 0xB0306A, dark: 0xE87AA4),
                danger: Color(light: 0xDC2626, dark: 0xE5484D),
                diffAddedBackground: Color(light: 0x16A34A, dark: 0x4CC38A).opacity(0.12),
                diffRemovedBackground: Color(light: 0xDC2626, dark: 0xE5484D).opacity(0.12),
                diffHunkBackground: accentColors.accentSubtle.opacity(0.65),
                diffHeaderBackground: Color(light: 0xF4F4F5, dark: 0x22252C).opacity(0.75),
                diffAddedInk: Color(light: 0x15803D, dark: 0x5AD298),
                diffRemovedInk: Color(light: 0xB91C1C, dark: 0xF26D71),
                diffHunkInk: accentColors.accentInk,
                syntaxPlain: Color(light: 0x1F2328, dark: 0xE2E5EC),
                syntaxKeyword: Color(light: 0x9E2A66, dark: 0xD782B6),
                syntaxString: Color(light: 0x1E6B3A, dark: 0x7BC89C),
                syntaxComment: Color(light: 0x6E7781, dark: 0x737B8A),
                syntaxType: Color(light: 0x1C5B9E, dark: 0x7AB0EA),
                syntaxNumber: Color(light: 0x9A5016, dark: 0xE2A66D),
                syntaxFunction: Color(light: 0x2B5EA7, dark: 0x89C0F8),
                syntaxAttribute: Color(light: 0x5A45A6, dark: 0xA89BE8)
            )

        case .studioGraphite:
            return StudioThemePalette(
                windowBackground: Color(hex: 0x121316),
                sidebarBackground: Color(hex: 0x0F1013),
                cardBackground: Color(hex: 0x181A1F),
                raisedBackground: Color(hex: 0x22252C),
                codeBackground: Color(hex: 0x14161A),
                userBubble: Color(hex: 0x203254),
                hairline: Color(hex: 0xEDEDED).opacity(0.09),
                hairlineStrong: Color(hex: 0xEDEDED).opacity(0.17),
                textPrimary: Color(hex: 0xEDEDED),
                textSecondary: Color(hex: 0xA1A1A6),
                textMuted: Color(hex: 0x85858B),
                accent: accentColors.accent,
                accentInk: accentColors.accentInk,
                accentSubtle: accentColors.accentSubtle,
                done: Color(hex: 0x4CC38A),
                working: Color(hex: 0xE5A94C),
                needsYou: Color(hex: 0xE87AA4),
                danger: Color(hex: 0xE5484D),
                diffAddedBackground: Color(hex: 0x4CC38A).opacity(0.13),
                diffRemovedBackground: Color(hex: 0xE5484D).opacity(0.13),
                diffHunkBackground: accentColors.accentSubtle.opacity(0.70),
                diffHeaderBackground: Color(hex: 0x22252C).opacity(0.85),
                diffAddedInk: Color(hex: 0x63D49E),
                diffRemovedInk: Color(hex: 0xF26D71),
                diffHunkInk: accentColors.accentInk,
                syntaxPlain: Color(hex: 0xE2E5EC),
                syntaxKeyword: Color(hex: 0xD782B6),
                syntaxString: Color(hex: 0x7BC89C),
                syntaxComment: Color(hex: 0x737B8A),
                syntaxType: Color(hex: 0x7AB0EA),
                syntaxNumber: Color(hex: 0xE2A66D),
                syntaxFunction: Color(hex: 0x8BC1F7),
                syntaxAttribute: Color(hex: 0xA89BE8)
            )

        case .lightPaper:
            return StudioThemePalette(
                windowBackground: Color(hex: 0xFAF9F6),
                sidebarBackground: Color(hex: 0xF3F2EE),
                cardBackground: Color(hex: 0xFFFFFF),
                raisedBackground: Color(hex: 0xF1F0EC),
                codeBackground: Color(hex: 0xF6F6F3),
                userBubble: Color(hex: 0xDCE6F8),
                hairline: Color(hex: 0x171717).opacity(0.09),
                hairlineStrong: Color(hex: 0x171717).opacity(0.18),
                textPrimary: Color(hex: 0x171717),
                textSecondary: Color(hex: 0x50535A),
                textMuted: Color(hex: 0x737780),
                accent: accentColors.accent,
                accentInk: accentColors.accentInk,
                accentSubtle: accentColors.accentSubtle,
                done: Color(hex: 0x15803D),
                working: Color(hex: 0xB45309),
                needsYou: Color(hex: 0xB0306A),
                danger: Color(hex: 0xDC2626),
                diffAddedBackground: Color(hex: 0x16A34A).opacity(0.11),
                diffRemovedBackground: Color(hex: 0xDC2626).opacity(0.10),
                diffHunkBackground: accentColors.accentSubtle.opacity(0.85),
                diffHeaderBackground: Color(hex: 0xEAE9E4),
                diffAddedInk: Color(hex: 0x146C34),
                diffRemovedInk: Color(hex: 0xB91C1C),
                diffHunkInk: accentColors.accentInk,
                syntaxPlain: Color(hex: 0x1F2328),
                syntaxKeyword: Color(hex: 0x9E2A66),
                syntaxString: Color(hex: 0x1E6B3A),
                syntaxComment: Color(hex: 0x6E7781),
                syntaxType: Color(hex: 0x1C5B9E),
                syntaxNumber: Color(hex: 0x9A5016),
                syntaxFunction: Color(hex: 0x25589E),
                syntaxAttribute: Color(hex: 0x5A45A6)
            )

        case .midnightInk:
            return StudioThemePalette(
                windowBackground: Color(hex: 0x0B101B),
                sidebarBackground: Color(hex: 0x080C15),
                cardBackground: Color(hex: 0x111827),
                raisedBackground: Color(hex: 0x1A2336),
                codeBackground: Color(hex: 0x0D1320),
                userBubble: Color(hex: 0x1D3054),
                hairline: Color(hex: 0xCBD5E1).opacity(0.10),
                hairlineStrong: Color(hex: 0xCBD5E1).opacity(0.19),
                textPrimary: Color(hex: 0xE6EDF6),
                textSecondary: Color(hex: 0x9AA8BD),
                textMuted: Color(hex: 0x6E7E96),
                accent: accentColors.accent,
                accentInk: accentColors.accentInk,
                accentSubtle: accentColors.accentSubtle,
                done: Color(hex: 0x34D399),
                working: Color(hex: 0xF5B547),
                needsYou: Color(hex: 0xF472B6),
                danger: Color(hex: 0xF87171),
                diffAddedBackground: Color(hex: 0x34D399).opacity(0.13),
                diffRemovedBackground: Color(hex: 0xF87171).opacity(0.13),
                diffHunkBackground: accentColors.accentSubtle.opacity(0.75),
                diffHeaderBackground: Color(hex: 0x1A2336),
                diffAddedInk: Color(hex: 0x5CE1AE),
                diffRemovedInk: Color(hex: 0xFCA5A5),
                diffHunkInk: accentColors.accentInk,
                syntaxPlain: Color(hex: 0xE2E8F0),
                syntaxKeyword: Color(hex: 0xC4B5FD),
                syntaxString: Color(hex: 0x6EE7B7),
                syntaxComment: Color(hex: 0x64748B),
                syntaxType: Color(hex: 0x7DD3FC),
                syntaxNumber: Color(hex: 0xFDBA74),
                syntaxFunction: Color(hex: 0x93C5FD),
                syntaxAttribute: Color(hex: 0xF9A8D4)
            )

        case .nord:
            return StudioThemePalette(
                windowBackground: Color(hex: 0x2E3440),
                sidebarBackground: Color(hex: 0x272C36),
                cardBackground: Color(hex: 0x353C4A),
                raisedBackground: Color(hex: 0x3F4758),
                codeBackground: Color(hex: 0x292E39),
                userBubble: Color(hex: 0x3B4D6B),
                hairline: Color(hex: 0xECEFF4).opacity(0.10),
                hairlineStrong: Color(hex: 0xECEFF4).opacity(0.20),
                textPrimary: Color(hex: 0xECEFF4),
                textSecondary: Color(hex: 0xC2CAD8),
                textMuted: Color(hex: 0x8F9BB0),
                accent: accentColors.accent,
                accentInk: accentColors.accentInk,
                accentSubtle: accentColors.accentSubtle,
                done: Color(hex: 0xA3BE8C),
                working: Color(hex: 0xEBCB8B),
                needsYou: Color(hex: 0xB48EAD),
                danger: Color(hex: 0xBF616A),
                diffAddedBackground: Color(hex: 0xA3BE8C).opacity(0.16),
                diffRemovedBackground: Color(hex: 0xBF616A).opacity(0.18),
                diffHunkBackground: Color(hex: 0x5E81AC).opacity(0.26),
                diffHeaderBackground: Color(hex: 0x3B4252),
                diffAddedInk: Color(hex: 0xB4D09C),
                diffRemovedInk: Color(hex: 0xD9828B),
                diffHunkInk: Color(hex: 0x88C0D0),
                syntaxPlain: Color(hex: 0xE5E9F0),
                syntaxKeyword: Color(hex: 0x81A1C1),
                syntaxString: Color(hex: 0xA3BE8C),
                syntaxComment: Color(hex: 0x7B88A1),
                syntaxType: Color(hex: 0x8FBCBB),
                syntaxNumber: Color(hex: 0xB48EAD),
                syntaxFunction: Color(hex: 0x88C0D0),
                syntaxAttribute: Color(hex: 0xD08770)
            )

        case .solarizedDark:
            return StudioThemePalette(
                windowBackground: Color(hex: 0x002B36),
                sidebarBackground: Color(hex: 0x00222B),
                cardBackground: Color(hex: 0x073642),
                raisedBackground: Color(hex: 0x0E4351),
                codeBackground: Color(hex: 0x00252E),
                userBubble: Color(hex: 0x0E4858),
                hairline: Color(hex: 0x93A1A1).opacity(0.18),
                hairlineStrong: Color(hex: 0x93A1A1).opacity(0.30),
                textPrimary: Color(hex: 0xEEE8D5),
                textSecondary: Color(hex: 0xA6B5B5),
                textMuted: Color(hex: 0x6F868C),
                accent: accentColors.accent,
                accentInk: accentColors.accentInk,
                accentSubtle: accentColors.accentSubtle,
                done: Color(hex: 0x859900),
                working: Color(hex: 0xB58900),
                needsYou: Color(hex: 0xD33682),
                danger: Color(hex: 0xDC322F),
                diffAddedBackground: Color(hex: 0x859900).opacity(0.18),
                diffRemovedBackground: Color(hex: 0xDC322F).opacity(0.18),
                diffHunkBackground: Color(hex: 0x268BD2).opacity(0.22),
                diffHeaderBackground: Color(hex: 0x0B3D4A),
                diffAddedInk: Color(hex: 0xA7C019),
                diffRemovedInk: Color(hex: 0xEF6A68),
                diffHunkInk: Color(hex: 0x2AA198),
                syntaxPlain: Color(hex: 0x93A1A1),
                syntaxKeyword: Color(hex: 0x859900),
                syntaxString: Color(hex: 0x2AA198),
                syntaxComment: Color(hex: 0x586E75),
                syntaxType: Color(hex: 0xB58900),
                syntaxNumber: Color(hex: 0xD33682),
                syntaxFunction: Color(hex: 0x268BD2),
                syntaxAttribute: Color(hex: 0xCB4B16)
            )

        case .highContrast4K:
            return StudioThemePalette(
                windowBackground: Color(hex: 0x0A0B0E),
                sidebarBackground: Color(hex: 0x07080A),
                cardBackground: Color(hex: 0x12141A),
                raisedBackground: Color(hex: 0x1C2029),
                codeBackground: Color(hex: 0x0C0E13),
                userBubble: Color(hex: 0x1D3560),
                hairline: Color(hex: 0xFFFFFF).opacity(0.18),
                hairlineStrong: Color(hex: 0xFFFFFF).opacity(0.34),
                textPrimary: Color(hex: 0xFFFFFF),
                textSecondary: Color(hex: 0xD4D7DF),
                textMuted: Color(hex: 0xA3A8B5),
                accent: accentColors.accent,
                accentInk: accentColors.accentInk,
                accentSubtle: accentColors.accentSubtle,
                done: Color(hex: 0x52E09C),
                working: Color(hex: 0xFFBE55),
                needsYou: Color(hex: 0xFF84B5),
                danger: Color(hex: 0xFF6B6E),
                diffAddedBackground: Color(hex: 0x52E09C).opacity(0.18),
                diffRemovedBackground: Color(hex: 0xFF6B6E).opacity(0.18),
                diffHunkBackground: accentColors.accentSubtle.opacity(0.85),
                diffHeaderBackground: Color(hex: 0x1E2330),
                diffAddedInk: Color(hex: 0x6EF0B2),
                diffRemovedInk: Color(hex: 0xFF8B8E),
                diffHunkInk: accentColors.accentInk,
                syntaxPlain: Color(hex: 0xF8FAFC),
                syntaxKeyword: Color(hex: 0xF49FD3),
                syntaxString: Color(hex: 0x7CE8AE),
                syntaxComment: Color(hex: 0x99A3B8),
                syntaxType: Color(hex: 0x85C7FF),
                syntaxNumber: Color(hex: 0xFFC078),
                syntaxFunction: Color(hex: 0x9AD2FF),
                syntaxAttribute: Color(hex: 0xC4B5FF)
            )
        }
    }

    static func accentSwatchColor(for preset: StudioAccentPreset) -> Color {
        resolveAccent(preset, isLightOnly: false, isHighContrast: false).accent
    }

    private static func resolveAccent(
        _ preset: StudioAccentPreset,
        isLightOnly: Bool,
        isHighContrast: Bool
    ) -> (accent: Color, accentInk: Color, accentSubtle: Color) {
        if isLightOnly {
            switch preset {
            case .default:
                return (Color(hex: 0x2050A8), Color(hex: 0x1D4899), Color(hex: 0xE8EFFB))
            case .vermilion:
                return (Color(hex: 0xC2410C), Color(hex: 0x9A3412), Color(hex: 0xFFEDD5))
            case .steelBlue:
                return (Color(hex: 0x2563EB), Color(hex: 0x1D4ED8), Color(hex: 0xDBEAFE))
            case .emerald:
                return (Color(hex: 0x0F766E), Color(hex: 0x115E59), Color(hex: 0xCCFBF1))
            case .amber:
                return (Color(hex: 0xB45309), Color(hex: 0x92400E), Color(hex: 0xFEF3C7))
            case .slate:
                return (Color(hex: 0x475569), Color(hex: 0x334155), Color(hex: 0xE2E8F0))
            }
        }

        switch preset {
        case .default:
            return (
                Color(light: 0x2050A8, dark: isHighContrast ? 0x6199FF : 0x4A7FE0),
                Color(light: 0x1D4899, dark: isHighContrast ? 0x92BAFF : 0x7BA6F0),
                Color(light: 0xE8EFFB, dark: 0x1E2E4D)
            )
        case .vermilion:
            return (
                Color(light: 0xC2410C, dark: isHighContrast ? 0xF97316 : 0xE06338),
                Color(light: 0x9A3412, dark: isHighContrast ? 0xFDBA74 : 0xF08B67),
                Color(light: 0xFFEDD5, dark: 0x3E2118)
            )
        case .steelBlue:
            return (
                Color(light: 0x2563EB, dark: isHighContrast ? 0x60A5FA : 0x4C8CE5),
                Color(light: 0x1D4ED8, dark: isHighContrast ? 0x93C5FD : 0x7CB1F5),
                Color(light: 0xDBEAFE, dark: 0x1A2E4C)
            )
        case .emerald:
            return (
                Color(light: 0x0F766E, dark: isHighContrast ? 0x34D399 : 0x2EA880),
                Color(light: 0x115E59, dark: isHighContrast ? 0x6EE7B7 : 0x5CC9A4),
                Color(light: 0xCCFBF1, dark: 0x15362D)
            )
        case .amber:
            return (
                Color(light: 0xB45309, dark: isHighContrast ? 0xFBBF24 : 0xD99B38),
                Color(light: 0x92400E, dark: isHighContrast ? 0xFDE68A : 0xE8BA67),
                Color(light: 0xFEF3C7, dark: 0x3B2B14)
            )
        case .slate:
            return (
                Color(light: 0x475569, dark: isHighContrast ? 0xCBD5E1 : 0x8291A6),
                Color(light: 0x334155, dark: isHighContrast ? 0xE2E8F0 : 0xA8B5C8),
                Color(light: 0xE2E8F0, dark: 0x252D3A)
            )
        }
    }
}

/// Discovers installed developer monospace font families on macOS via `NSFontManager`
/// and constructs SwiftUI `Font` values cleanly.
enum StudioFontCatalog {
    static let builtInFamilies: [String] = [
        "SF Mono",
        "Menlo",
        "Monaco",
        "Courier New",
    ]

    private static let knownDeveloperMonospaceFamilies: [String] = [
        "JetBrains Mono",
        "Fira Code",
        "Cascadia Code",
        "MesloLGS NF",
        "MesloLGM Nerd Font",
        "Hack",
        "Iosevka",
        "Source Code Pro",
        "IBM Plex Mono",
        "Geist Mono",
        "Berkeley Mono",
        "Commit Mono",
        "Victor Mono",
        "Monaspace Neon",
        "Monaspace Argon",
    ]

    /// Returns built-in macOS monospace families followed by any installed developer monospace fonts.
    @MainActor
    static func availableMonospaceFamilies() -> [String] {
        let installedSet = Set(NSFontManager.shared.availableFontFamilies)
        var families = builtInFamilies
        for candidate in knownDeveloperMonospaceFamilies {
            if installedSet.contains(candidate), !families.contains(candidate) {
                families.append(candidate)
            }
        }
        return families
    }

    /// Builds a SwiftUI code font honoring `family`, `size`, and `weight`.
    static func codeFont(family: String, size: CGFloat, weight: Font.Weight = .regular) -> Font {
        let trimmed = family.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.caseInsensitiveCompare("SF Mono") == .orderedSame {
            return .system(size: size, weight: weight, design: .monospaced)
        }
        return Font.custom(trimmed, size: size).weight(weight)
    }
}

/// Renders `StudioSyntaxHighlighter` token streams into SwiftUI `AttributedString` using the active `StudioThemePalette`.
enum StudioSyntaxRenderer {
    static func color(for kind: StudioSyntaxTokenKind, in palette: StudioThemePalette) -> Color {
        switch kind {
        case .plain: palette.syntaxPlain
        case .keyword: palette.syntaxKeyword
        case .string: palette.syntaxString
        case .comment: palette.syntaxComment
        case .typeName: palette.syntaxType
        case .number: palette.syntaxNumber
        case .functionName: palette.syntaxFunction
        case .attribute: palette.syntaxAttribute
        case .diffAdd: palette.diffAddedInk
        case .diffRemove: palette.diffRemovedInk
        case .diffHunk: palette.diffHunkInk
        case .diffHeader: palette.textPrimary
        }
    }

    static func render(_ code: String, language: String?, palette: StudioThemePalette) -> AttributedString {
        let lines = StudioSyntaxHighlighter.tokenize(code, language: language)
        var out = AttributedString()
        for (idx, lineTokens) in lines.enumerated() {
            for token in lineTokens {
                var span = AttributedString(token.text)
                span.foregroundColor = color(for: token.kind, in: palette)
                out.append(span)
            }
            if idx < lines.count - 1 {
                out.append(AttributedString("\n"))
            }
        }
        return out
    }

    static func renderDiffLine(_ rawLine: String, language: String?, palette: StudioThemePalette) -> AttributedString {
        let tokens = StudioSyntaxHighlighter.tokenizeDiffLine(rawLine, language: language)
        var out = AttributedString()
        for token in tokens {
            var span = AttributedString(token.text)
            span.foregroundColor = color(for: token.kind, in: palette)
            out.append(span)
        }
        return out
    }
}

private struct StudioPaletteEnvironmentKey: EnvironmentKey {
    static let defaultValue = StudioThemePalette.resolve(theme: .system, accent: .default)
}

extension EnvironmentValues {
    var studioPalette: StudioThemePalette {
        get { self[StudioPaletteEnvironmentKey.self] }
        set { self[StudioPaletteEnvironmentKey.self] = newValue }
    }
}

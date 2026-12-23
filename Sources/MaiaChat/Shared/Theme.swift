import AppKit
import SwiftUI

/// MaiaChat semantic colour roles, spacing and corner radii.
enum Theme {
    // Resolve at draw time, including inside shared modifiers and default button/tag arguments.
    // There is no second set of light/dark values here.
    private struct PaletteColor: ShapeStyle, Hashable {
        let role: KeyPath<StudioThemePalette, Color> & Sendable

        func resolve(in environment: EnvironmentValues) -> Color.Resolved {
            environment.studioPalette[keyPath: role].resolve(in: environment)
        }
    }

    static let accent = Color(PaletteColor(role: \.accent))
    static let accentInk = Color(PaletteColor(role: \.accentInk))
    static let accentSubtle = Color(PaletteColor(role: \.accentSubtle))
    static let done = Color(PaletteColor(role: \.done))
    static let working = Color(PaletteColor(role: \.working))
    static let needsYou = Color(PaletteColor(role: \.needsYou))
    static let danger = Color(PaletteColor(role: \.danger))
    static let sidebarBackground = Color(PaletteColor(role: \.sidebarBackground))
    static let windowBackground = Color(PaletteColor(role: \.windowBackground))
    static let cardBackground = Color(PaletteColor(role: \.cardBackground))
    static let raisedBackground = Color(PaletteColor(role: \.raisedBackground))
    static let codeBackground = Color(PaletteColor(role: \.codeBackground))
    static let hairline = Color(PaletteColor(role: \.hairline))
    static let hairlineStrong = Color(PaletteColor(role: \.hairlineStrong))
    static let textPrimary = Color(PaletteColor(role: \.textPrimary))
    static let textSecondary = Color(PaletteColor(role: \.textSecondary))
    static let textMuted = Color(PaletteColor(role: \.textMuted))
    static let userBubble = Color(PaletteColor(role: \.userBubble))

    // MARK: - Nested Radii (4px grid)

    static let tagRadius: CGFloat = 6
    static let chipRadius: CGFloat = 8
    static let controlRadius: CGFloat = 10
    static let cardRadius: CGFloat = 14
    static let bubbleRadius: CGFloat = 16
    static let composerRadius: CGFloat = 20

    // MARK: - Spacing Scale (4px grid)

    static let space1: CGFloat = 4
    static let space2: CGFloat = 8
    static let space3: CGFloat = 12
    static let space4: CGFloat = 16
    static let space5: CGFloat = 20
    static let space6: CGFloat = 24

    // MARK: - Agent Profile Colors

    /// An agent's colour name from its profile (legacy teal remapped to calibrated slate blue).
    static func agent(_ name: String?) -> Color {
        let hex: Int = switch name {
        case "amber": 0xC77700
        case "green": 0x2E7D32
        case "orange": 0xD9541E
        case "rose": 0xB0306A
        case "slate": 0x55606E
        case "teal": 0x3A6EA5
        case "violet": 0x6B4BC4
        default: 0x2050A8
        }
        return Color(hex: hex)
    }
}

extension Color {
    init(hex: Int) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }

    /// A colour that follows the window's light or dark appearance.
    init(light: Int, dark: Int) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(
                red: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1
            )
        })
    }
}

/// Never keep a plaintext path or address in the view hierarchy during screen sharing.
struct PrivateTextField: View {
    @Environment(AppModel.self) private var app
    let title: String
    @Binding var text: String

    var body: some View {
        if app.broadcastCleanMode {
            SecureField(title, text: $text)
        } else {
            TextField(title, text: $text)
        }
    }
}

/// Reusable studio card surface with quiet hairline stroke and crisp contrast on dark and light modes.
struct StudioCardModifier: ViewModifier {
    var padding: CGFloat = Theme.space4
    var cornerRadius: CGFloat = Theme.cardRadius
    var background: Color = Theme.cardBackground
    var border: Color = Theme.hairline

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(background, in: RoundedRectangle(cornerRadius: cornerRadius))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius)
                    .strokeBorder(border, lineWidth: 1)
            )
    }
}

extension View {
    func studioCard(
        padding: CGFloat = Theme.space4,
        cornerRadius: CGFloat = Theme.cardRadius,
        background: Color = Theme.cardBackground,
        border: Color = Theme.hairline
    ) -> some View {
        modifier(StudioCardModifier(padding: padding, cornerRadius: cornerRadius, background: background, border: border))
    }
}

/// Quiet 6px solid status dot (signature precision detail).
struct StatusDot: View {
    let color: Color
    var size: CGFloat = 6

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// Compact rounded tag pill (never a full capsule pill) for engine capabilities, versions, and storage tiers.
struct StudioTag: View {
    let text: String
    var foreground: Color = Theme.textSecondary
    var background: Color = Theme.raisedBackground
    var border: Color = Theme.hairline
    var monospaced: Bool = false

    var body: some View {
        Text(text)
            .font(monospaced ? .system(size: 11, weight: .medium, design: .monospaced) : .system(size: 11, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(foreground)
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(background, in: RoundedRectangle(cornerRadius: Theme.tagRadius))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.tagRadius)
                    .strokeBorder(border, lineWidth: 0.75)
            )
    }
}

/// Primary Maia Blue button style that maintains crisp contrast regardless of window focus state.
struct StudioPrimaryButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var colorScheme
    var controlSize: ControlSize = .regular

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: controlSize == .large ? 13 : (controlSize == .small ? 11.5 : 12.5), weight: .medium))
            .foregroundStyle(colorScheme == .dark ? Theme.sidebarBackground : Theme.cardBackground)
            .padding(.horizontal, controlSize == .large ? 16 : (controlSize == .small ? 10 : 12))
            .padding(.vertical, controlSize == .large ? 9 : (controlSize == .small ? 4 : 6))
            .background(
                Theme.accent.opacity(configuration.isPressed ? 0.85 : 1.0),
                in: RoundedRectangle(cornerRadius: controlSize == .small ? Theme.tagRadius : Theme.chipRadius)
            )
            .overlay(
                RoundedRectangle(cornerRadius: controlSize == .small ? Theme.tagRadius : Theme.chipRadius)
                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
            )
            .scaleEffect(configuration.isPressed ? 0.985 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Zero-dependency wrapping horizontal layout so capability tags never clip inside compact cards.
struct WrappingTagLayout: Layout {
    var spacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        var usedWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += lineHeight + spacing
                lineHeight = 0
            }
            usedWidth = max(usedWidth, x + size.width)
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        return CGSize(width: min(usedWidth, maxWidth), height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var lineHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += lineHeight + spacing
                lineHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}

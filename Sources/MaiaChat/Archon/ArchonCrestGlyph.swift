import MaiaCore
import SwiftUI

/// Parses a `#RRGGBB` hex color string into a SwiftUI `Color`, falling back to `Theme.accent`.
extension Color {
    static func fromHexString(_ raw: String, fallback: Color = Theme.accent) -> Color {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        guard cleaned.count == 6, let value = Int(cleaned, radix: 16) else { return fallback }
        return Color(hex: value)
    }
}

/// Crisp vector renderer of the original Archon Crest emblem (matching `public/icons/archon-crest.svg`
/// generated via Unlimited-SVG) plus selectable icon styles. Scales cleanly from 14pt to 48pt in Dark & Light modes.
struct ArchonGlyph: View {
    let style: ArchonIconStyle
    var accent: Color = Theme.accent
    var size: CGFloat = 16

    var body: some View {
        switch style {
        case .crest:
            ArchonCrestVector(accent: accent)
                .frame(width: size, height: size)
        case .compass:
            Image(systemName: "safari")
                .font(.system(size: size * 0.88, weight: .medium))
                .foregroundStyle(accent)
                .frame(width: size, height: size)
        case .shield:
            Image(systemName: "shield.lefthalf.filled")
                .font(.system(size: size * 0.88, weight: .medium))
                .foregroundStyle(accent)
                .frame(width: size, height: size)
        case .helm:
            Image(systemName: "helm")
                .font(.system(size: size * 0.88, weight: .medium))
                .foregroundStyle(accent)
                .frame(width: size, height: size)
        case .prism:
            Image(systemName: "diamond.inset.filled")
                .font(.system(size: size * 0.88, weight: .medium))
                .foregroundStyle(accent)
                .frame(width: size, height: size)
        }
    }
}

/// Exact geometric SwiftUI vector version of `archon-crest.svg` (viewBox 136 196 752 632).
private struct ArchonCrestVector: View {
    let accent: Color

    var body: some View {
        Canvas { ctx, size in
            let w = size.width
            let h = size.height
            let vbX: CGFloat = 136
            let vbY: CGFloat = 196
            let vbW: CGFloat = 752
            let vbH: CGFloat = 632
            let scale = min(w / vbW, h / vbH)
            let dx = (w - vbW * scale) * 0.5
            let dy = (h - vbH * scale) * 0.5

            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: (x - vbX) * scale + dx, y: (y - vbY) * scale + dy)
            }

            func poly(_ coords: [(CGFloat, CGFloat)]) -> Path {
                var p = Path()
                guard let first = coords.first else { return p }
                p.move(to: pt(first.0, first.1))
                for c in coords.dropFirst() {
                    p.addLine(to: pt(c.0, c.1))
                }
                p.closeSubpath()
                return p
            }

            let primaryShading = GraphicsContext.Shading.color(accent)
            let secondaryShading = GraphicsContext.Shading.color(accent.opacity(0.78))

            // Side wings
            ctx.fill(poly([(153, 334), (313, 428), (296, 481), (181, 404)]), with: secondaryShading)
            ctx.fill(poly([(205, 446), (291, 497), (276, 542), (228, 515)]), with: secondaryShading)
            ctx.fill(poly([(871, 334), (711, 428), (728, 481), (843, 404)]), with: secondaryShading)
            ctx.fill(poly([(819, 446), (733, 497), (748, 542), (796, 515)]), with: secondaryShading)

            // Hooded orbital arch frame
            ctx.fill(poly([
                (512, 211), (645, 287), (736, 560), (611, 659), (611, 586),
                (674, 531), (611, 359), (512, 303), (413, 359), (350, 531),
                (413, 586), (413, 659), (288, 560), (379, 287),
            ]), with: primaryShading)

            // Faceted 4-point star core
            ctx.fill(poly([(512, 368), (546, 444), (621, 478), (546, 512), (512, 588), (478, 512), (403, 478), (478, 444)]), with: primaryShading)

            // Twin stacked command chevrons
            ctx.fill(poly([(413, 685), (512, 623), (611, 685), (611, 736), (512, 674), (413, 736)]), with: primaryShading)
            ctx.fill(poly([(413, 762), (512, 700), (611, 762), (611, 813), (512, 751), (413, 813)]), with: secondaryShading)
        }
        .accessibilityHidden(true)
    }
}

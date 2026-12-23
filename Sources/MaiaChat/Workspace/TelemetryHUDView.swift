import MaiaCore
import SwiftUI

/// Compact, broadcast-ready live performance HUD displaying tabular `tok/s`, `TTFT`,
/// `Spec/Burst` speedup, and Apple Silicon UMA memory utilization.
struct TelemetryHUDView: View {
    let telemetry: LocalStreamTelemetry?
    let memory: MacMemorySnapshot
    var isStreaming: Bool = false
    var compact: Bool = false
    var broadcastMode: Bool = false

    private var valueFontSize: CGFloat { broadcastMode ? 12.5 : 11 }
    private var unitFontSize: CGFloat { broadcastMode ? 11 : 10 }

    var body: some View {
        HStack(spacing: compact ? 8 : 10) {
            if broadcastMode && !compact {
                Text("Clean")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.accentInk)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Theme.accentSubtle, in: RoundedRectangle(cornerRadius: 4))
            }

            if let telemetry, let tps = telemetry.decodeTokensPerSecond, tps > 0 {
                metricSegment(
                    value: String(format: "%.1f", tps),
                    unit: "tok/s",
                    accent: isStreaming ? Theme.done : Theme.textPrimary
                )
                separator
            }

            if let telemetry, let ttft = telemetry.ttftMs, ttft > 0 {
                let formatted = ttft >= 1000
                    ? String(format: "%.2fs", ttft / 1000.0)
                    : String(format: "%.0fms", ttft)
                metricSegment(value: formatted, unit: "TTFT", accent: Theme.textSecondary)
                separator
            }

            if !compact, let telemetry {
                if let speedup = telemetry.speculativeSpeedup, speedup > 1.0 {
                    metricSegment(value: String(format: "%.2fx", speedup), unit: "Spec", accent: Theme.accentInk)
                    separator
                } else if let burst = telemetry.burstAcceptedTokens, burst > 0 {
                    metricSegment(value: "+\(burst)", unit: "Burst", accent: Theme.accentInk)
                    separator
                }
            }

            HStack(spacing: 6) {
                StatusDot(color: umaColor, size: 6)
                Text(String(format: "%.0f / %.0f GB", memory.usedGB, memory.totalGB))
                    .font(.system(size: valueFontSize, weight: broadcastMode ? .semibold : .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(broadcastMode ? Theme.textPrimary : Theme.textSecondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                if !compact {
                    umaMiniBar
                }
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 10)
        .padding(.vertical, broadcastMode ? 6 : 5)
        .background(Theme.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.chipRadius)
                .strokeBorder(broadcastMode ? Theme.hairlineStrong : Theme.hairline, lineWidth: 0.75)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilitySummary)
    }

    private func metricSegment(value: String, unit: String, accent: Color) -> some View {
        HStack(spacing: 3) {
            Text(value)
                .font(.system(size: valueFontSize, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(accent)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            Text(unit)
                .font(.system(size: unitFontSize, weight: .regular))
                .foregroundStyle(Theme.textMuted)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var separator: some View {
        Rectangle()
            .fill(Theme.hairlineStrong)
            .frame(width: 1, height: 10)
    }

    private var umaMiniBar: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Theme.hairlineStrong)
                RoundedRectangle(cornerRadius: 2)
                    .fill(umaColor)
                    .frame(width: max(2, geo.size.width * memory.utilizationFraction))
            }
        }
        .frame(width: 34, height: 4)
    }

    private var umaColor: Color {
        if memory.utilizationFraction >= 0.88 { return Theme.danger }
        if memory.utilizationFraction >= 0.72 { return Theme.working }
        return Theme.accent
    }

    private var accessibilitySummary: String {
        var parts: [String] = []
        if let t = telemetry, !t.formattedSummary.isEmpty {
            parts.append(t.formattedSummary)
        }
        parts.append("\(memory.compactBadgeText) UMA")
        return parts.joined(separator: ", ")
    }
}

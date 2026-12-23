import MaiaCore
import SwiftUI

/// Compact, tabular run telemetry, cost comparison, and file-attribution ledger card
/// displayed at the end of a Code Studio run (live while running, finalized on completion).
struct RunTelemetryCardView: View {
    @Environment(AppModel.self) private var app
    let metrics: StudioRunMetrics
    let isRunning: Bool
    let onSelectFile: (String) -> Void

    @ViewState private var expanded = true

    private var summary: StudioRunMetrics.AggregateSummary { metrics.summary }
    private var isDualRole: Bool { summary.orchestrator.turnCount > 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: expanded ? Theme.space3 : 0) {
            headerRow

            if expanded {
                Divider().overlay(Theme.hairline)

                VStack(alignment: .leading, spacing: Theme.space2) {
                    if summary.orchestrator.turnCount > 0 {
                        orchestratorRow
                    }
                    if summary.coder.turnCount > 0 {
                        coderRow
                    }
                }

                if summary.comparison.opusOnlyEquivalentCostUSD > 0 {
                    costComparisonStrip
                }

                if !metrics.uniqueFileAttributions.isEmpty {
                    fileAttributionSection
                }
            }
        }
        .studioCard(
            padding: expanded ? Theme.space4 : Theme.space3,
            cornerRadius: Theme.cardRadius,
            background: Theme.cardBackground,
            border: Theme.hairlineStrong
        )
    }

    // MARK: - Header

    private var headerRow: some View {
        Button {
            withAnimation(.easeOut(duration: 0.14)) { expanded.toggle() }
        } label: {
            HStack(spacing: Theme.space2) {
                StatusDot(color: isRunning ? Theme.working : Theme.done, size: 6)

                Text(metrics.executionMode == .swarm
                     ? "Swarm run telemetry"
                     : (isDualRole ? "Dual-role run telemetry" : "Run telemetry"))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)

                if !expanded && summary.comparison.opusOnlyEquivalentCostUSD > 0 {
                    Text("·")
                        .foregroundStyle(Theme.textMuted)
                    Text("Est. Opus equiv \(LocalStreamTelemetry.formatUSD(summary.comparison.opusOnlyEquivalentCostUSD))")
                        .font(.system(size: 11.5, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(Theme.textSecondary)
                    if summary.comparison.savedPercent >= 0.5 {
                        Text("(\(Int(summary.comparison.savedPercent.rounded()))% saved)")
                            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(Theme.done)
                    }
                }

                Spacer(minLength: 8)

                if summary.comparison.totalElapsedSeconds > 0 {
                    Text(formatDuration(summary.comparison.totalElapsedSeconds))
                        .font(.system(size: 11, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(Theme.textMuted)
                }

                Image(systemName: expanded ? "chevron.up" : "chevron.down")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.textMuted)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Role Rows

    private var orchestratorRow: some View {
        let orch = summary.orchestrator
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: Theme.space2) {
                StudioTag(
                    text: "Orchestrator",
                    foreground: Theme.accentInk,
                    background: Theme.accentSubtle,
                    border: Theme.accent.opacity(0.32)
                )
                .fixedSize()

                Text(metrics.orchestratorLabel ?? "Orchestrator")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 8)

                HStack(spacing: 6) {
                    Text("API equiv \(LocalStreamTelemetry.formatUSD(orch.apiEquivalentCostUSD))")
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(Theme.textPrimary)
                    if metrics.orchestratorIsSubscriptionCLI {
                        let isCodex = (metrics.orchestratorLabel ?? "").localizedCaseInsensitiveContains("codex")
                        Text(isCodex ? "(included in Codex sub)" : "(included in Claude sub)")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.textMuted)
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
            }

            HStack(spacing: Theme.space2) {
                Text(orchestratorTokenLine(orch))
                    .font(.system(size: 11, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textSecondary)
                Text("·")
                    .foregroundStyle(Theme.textMuted)
                Text(formatDuration(orch.elapsedSeconds))
                    .font(.system(size: 11, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textMuted)
                Text("·")
                    .foregroundStyle(Theme.textMuted)
                Text("\(orch.turnCount) \(orch.turnCount == 1 ? "turn" : "turns")")
                    .font(.system(size: 11, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textMuted)
            }
        }
    }

    private var coderRow: some View {
        let coder = summary.coder
        let roleLabel = metrics.executionMode == .swarm
            ? "Swarm Workers"
            : (metrics.executionMode == .orchestratorAndWorker ? "Coder" : "Model")

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: Theme.space2) {
                StudioTag(
                    text: roleLabel,
                    foreground: Theme.done,
                    background: Theme.done.opacity(0.14),
                    border: Theme.done.opacity(0.32)
                )
                .fixedSize()

                Text(metrics.coderLabel)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 8)

                if coder.isLocal {
                    Text("$0.00 local")
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(Theme.done)
                        .fixedSize()
                } else {
                    Text(LocalStreamTelemetry.formatUSD(coder.actualCostUSD))
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(Theme.textPrimary)
                        .fixedSize()
                }
            }

            HStack(spacing: Theme.space2) {
                Text("\(formatInt(coder.promptTokens)) in · \(formatInt(coder.outputTokens)) out")
                    .font(.system(size: 11, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textSecondary)

                if let tps = coder.weightedDecodeTPS, tps > 0 {
                    Text("·")
                        .foregroundStyle(Theme.textMuted)
                    Text(String(format: "%.1f tok/s", tps))
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(Theme.textPrimary)
                    if let peak = coder.peakDecodeTPS, peak > tps + 2.0, coder.turnCount > 1 {
                        Text(String(format: "(peak %.1f)", peak))
                            .font(.system(size: 10.5, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(Theme.textMuted)
                    }
                }

                Text("·")
                    .foregroundStyle(Theme.textMuted)
                Text(metrics.executionMode == .swarm
                     ? "\(formatDuration(coder.elapsedSeconds)) compute"
                     : formatDuration(coder.elapsedSeconds))
                    .font(.system(size: 11, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textMuted)
                Text("·")
                    .foregroundStyle(Theme.textMuted)
                Text("\(coder.turnCount) \(coder.turnCount == 1 ? "turn" : "turns")")
                    .font(.system(size: 11, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textMuted)
            }
        }
    }

    // MARK: - Cost Comparison Strip

    private var costComparisonStrip: some View {
        let comp = summary.comparison
        return HStack(spacing: Theme.space3) {
            HStack(spacing: 6) {
                Text("Est. Opus-only equiv")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.textSecondary)
                Text(LocalStreamTelemetry.formatUSD(comp.opusOnlyEquivalentCostUSD))
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textPrimary)
            }

            Spacer(minLength: 8)

            if comp.savedUSD > 0 {
                HStack(spacing: Theme.space2) {
                    Text("Saved \(LocalStreamTelemetry.formatUSD(comp.savedUSD))")
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(Theme.textSecondary)
                    StudioTag(
                        text: String(format: "%.0f%% saved", comp.savedPercent),
                        foreground: Theme.done,
                        background: Theme.done.opacity(0.14),
                        border: Theme.done.opacity(0.32),
                        monospaced: true
                    )
                }
            }
        }
        .padding(.horizontal, Theme.space3)
        .padding(.vertical, Theme.space2)
        .background(Theme.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.chipRadius)
                .strokeBorder(Theme.hairline, lineWidth: 0.75)
        )
    }

    // MARK: - File Attribution

    private var fileAttributionSection: some View {
        let files = metrics.uniqueFileAttributions
        let coderFiles = files.filter { $0.authorRole != StudioRunRole.orchestrator.rawValue }
        let headingRole = metrics.executionMode == .swarm
            ? "Swarm Workers"
            : (metrics.executionMode == .orchestratorAndWorker ? "Coder" : "Model")
        let displayFiles = coderFiles.isEmpty ? files : coderFiles

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "doc.badge.gearshape")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textMuted)
                Text("Files written by \(headingRole) (\(displayFiles.count))")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                    .monospacedDigit()
                Spacer()
                Text(metrics.coderLabel)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(Theme.textMuted)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            WrappingTagLayout(spacing: 6) {
                ForEach(displayFiles) { entry in
                    Button {
                        onSelectFile(entry.path)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: entry.action == "edit_file" ? "pencil" : "doc.text")
                                .font(.system(size: 9.5))
                                .foregroundStyle(Theme.done)
                            Text(app.redactedDiagnostic(entry.path))
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Theme.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.tagRadius))
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.tagRadius)
                                .strokeBorder(Theme.hairline, lineWidth: 0.75)
                        )
                    }
                    .buttonStyle(.plain)
                    .help("\(entry.action) by \(entry.authorRole) (\(entry.modelLabel)) — click to preview")
                }
            }
        }
    }

    // MARK: - Formatting Helpers

    private func orchestratorTokenLine(_ orch: StudioRunMetrics.OrchestratorSummary) -> String {
        var parts: [String] = []
        let totalInput = orch.promptTokens + orch.cacheReadTokens + orch.cacheCreationTokens
        if orch.cacheReadTokens > 0 || orch.cacheCreationTokens > 0 {
            parts.append("\(formatInt(totalInput)) in (\(formatInt(orch.cacheReadTokens)) cached)")
        } else {
            parts.append("\(formatInt(orch.promptTokens)) in")
        }
        parts.append("\(formatInt(orch.outputTokens)) out")
        return parts.joined(separator: " · ")
    }

    private func formatInt(_ value: Int) -> String {
        value.formatted(.number.grouping(.automatic))
    }

    private func formatDuration(_ seconds: Double) -> String {
        if seconds >= 60 {
            let mins = Int(seconds) / 60
            let rem = seconds.truncatingRemainder(dividingBy: 60)
            return String(format: "%dm %.1fs", mins, rem)
        }
        return String(format: "%.1fs", seconds)
    }
}

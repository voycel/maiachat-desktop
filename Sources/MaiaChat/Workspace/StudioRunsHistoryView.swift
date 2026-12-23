import MaiaCore
import SwiftUI

/// Right Utility Dock `Runs` tab displaying persisted `.maiachat/runs/*.json` run telemetry ledgers.
struct StudioRunsHistoryView: View {
    let runs: [StudioRunMetrics]
    let workspaceURL: URL?
    let onRefresh: () -> Void
    let onSelectFile: (String) -> Void

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().overlay(Theme.hairline)

            if workspaceURL == nil {
                emptyState(
                    title: "No workspace open",
                    detail: "Open a project folder to inspect saved run telemetry in .maiachat/runs/."
                )
            } else if runs.isEmpty {
                emptyState(
                    title: "No saved runs yet",
                    detail: "Completed agent runs automatically save token, speed, cost, and file attribution ledgers to .maiachat/runs/."
                )
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Theme.space2) {
                        ForEach(runs, id: \.runID) { run in
                            StudioRunHistoryCard(
                                metrics: run,
                                onSelectFile: onSelectFile
                            )
                        }
                    }
                    .padding(Theme.space3)
                }
            }
        }
        .background(Theme.sidebarBackground)
    }

    private var headerBar: some View {
        HStack(spacing: Theme.space2) {
            Text("Saved runs")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.textPrimary)

            if !runs.isEmpty {
                Text("\(runs.count)")
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textMuted)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Theme.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.tagRadius))
            }

            Spacer(minLength: 4)

            Text(".maiachat/runs")
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(Theme.textMuted)
                .lineLimit(1)

            Button {
                onRefresh()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11))
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .help("Reload run history from .maiachat/runs/")
        }
        .padding(.horizontal, Theme.space3)
        .padding(.vertical, 8)
        .background(Theme.cardBackground)
    }

    private func emptyState(title: String, detail: String) -> some View {
        VStack(spacing: Theme.space2) {
            Spacer()
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 22))
                .foregroundStyle(Theme.textMuted)
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.textPrimary)
            Text(detail)
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 260)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(Theme.space4)
    }
}

private struct StudioRunHistoryCard: View {
    @Environment(AppModel.self) private var app
    let metrics: StudioRunMetrics
    let onSelectFile: (String) -> Void

    @ViewState private var expanded = false

    private var summary: StudioRunMetrics.AggregateSummary { metrics.summary }
    private var totalTurns: Int { summary.orchestrator.turnCount + summary.coder.turnCount }
    private var totalTokens: Int { summary.orchestrator.totalTokens + summary.coder.totalTokens }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space2) {
            Button {
                withAnimation(.easeOut(duration: 0.14)) { expanded.toggle() }
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        StudioTag(
                            text: modeLabel,
                            foreground: isDualRole ? Theme.accentInk : Theme.done,
                            background: isDualRole ? Theme.accentSubtle : Theme.done.opacity(0.14),
                            border: (isDualRole ? Theme.accent : Theme.done).opacity(0.32)
                        )
                        .fixedSize()

                        Text(formattedDate(metrics.startedAt))
                            .font(.system(size: 11, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(Theme.textSecondary)

                        Spacer(minLength: 4)

                        if summary.comparison.totalElapsedSeconds > 0 {
                            Text(formatDuration(summary.comparison.totalElapsedSeconds))
                                .font(.system(size: 10.5, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(Theme.textMuted)
                        }

                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(Theme.textMuted)
                    }

                    if !metrics.promptPreview.isEmpty {
                        Text(metrics.promptPreview)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(expanded ? 3 : 1)
                            .multilineTextAlignment(.leading)
                    }

                    modelLine

                    metricsStrip
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)

            if expanded {
                Divider().overlay(Theme.hairline)
                expandedDetails
            }
        }
        .studioCard(
            padding: Theme.space3,
            cornerRadius: Theme.controlRadius,
            background: Theme.cardBackground,
            border: Theme.hairline
        )
    }

    private var isDualRole: Bool {
        metrics.executionMode == .orchestratorAndWorker
            || metrics.executionMode == .swarm
            || summary.orchestrator.turnCount > 0
    }

    private var modeLabel: String {
        switch metrics.executionMode {
        case .single: "Single"
        case .escalationFallback: "Auto-Escalate"
        case .orchestratorAndWorker: "Orchestrator + Coder"
        case .swarm: "Swarm"
        }
    }

    private var modelLine: some View {
        HStack(spacing: 4) {
            if let orch = metrics.orchestratorLabel, !orch.isEmpty {
                Text(orch)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("+")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textMuted)
            }
            Text(metrics.coderLabel)
                .font(.system(size: 11))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    private var metricsStrip: some View {
        WrappingTagLayout(spacing: 5) {
            StudioTag(
                text: "\(totalTurns) \(totalTurns == 1 ? "turn" : "turns")",
                monospaced: true
            )
            if totalTokens > 0 {
                StudioTag(
                    text: "\(formatCompactTokens(totalTokens)) tok",
                    monospaced: true
                )
            }
            if let avgTPS = summary.coder.weightedDecodeTPS, avgTPS > 0 {
                let peakText: String = {
                    if let peak = summary.coder.peakDecodeTPS, peak > avgTPS + 2.0 {
                        return String(format: "%.0f tok/s (peak %.0f)", avgTPS, peak)
                    }
                    return String(format: "%.0f tok/s", avgTPS)
                }()
                StudioTag(
                    text: peakText,
                    foreground: Theme.done,
                    background: Theme.done.opacity(0.12),
                    border: Theme.done.opacity(0.28),
                    monospaced: true
                )
            }
            if let cacheRate = summary.coder.cacheHitRate ?? summary.overallCacheHitRate {
                StudioTag(
                    text: "Cache \(Int((cacheRate * 100.0).rounded()))%",
                    monospaced: true
                )
            }
            if summary.comparison.hybridAPIEquivalentCostUSD > 0 || summary.coder.isLocal {
                let costText = summary.orchestrator.turnCount > 0
                    ? "API \(LocalStreamTelemetry.formatUSD(summary.comparison.hybridAPIEquivalentCostUSD))"
                    : (summary.coder.isLocal ? "$0.00 local" : LocalStreamTelemetry.formatUSD(summary.coder.actualCostUSD))
                StudioTag(text: costText, monospaced: true)
            }
            if summary.comparison.savedPercent >= 1.0 {
                StudioTag(
                    text: "\(Int(summary.comparison.savedPercent.rounded()))% saved",
                    foreground: Theme.done,
                    background: Theme.done.opacity(0.12),
                    border: Theme.done.opacity(0.28),
                    monospaced: true
                )
            }
            if summary.filesWrittenCount > 0 {
                StudioTag(
                    text: "\(summary.filesWrittenCount) \(summary.filesWrittenCount == 1 ? "file" : "files")",
                    monospaced: true
                )
            }
        }
    }

    private var expandedDetails: some View {
        VStack(alignment: .leading, spacing: Theme.space2) {
            if summary.orchestrator.turnCount > 0 {
                HStack(spacing: 6) {
                    Text("Orchestrator")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.accentInk)
                    Spacer()
                    Text("\(formatCompactTokens(summary.orchestrator.totalTokens)) tok · \(LocalStreamTelemetry.formatUSD(summary.orchestrator.apiEquivalentCostUSD))")
                        .font(.system(size: 11, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(Theme.textSecondary)
                }
            }

            if summary.coder.turnCount > 0 {
                HStack(spacing: 6) {
                    Text(isDualRole ? "Coder" : "Model")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.done)
                    Spacer()
                    let cost = summary.coder.isLocal ? "$0.00 local" : LocalStreamTelemetry.formatUSD(summary.coder.actualCostUSD)
                    Text("\(formatCompactTokens(summary.coder.promptTokens)) in · \(formatCompactTokens(summary.coder.outputTokens)) out · \(cost)")
                        .font(.system(size: 11, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(Theme.textSecondary)
                }
            }

            if !metrics.uniqueFileAttributions.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Files written (\(metrics.uniqueFileAttributions.count))")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textMuted)
                    WrappingTagLayout(spacing: 5) {
                        ForEach(metrics.uniqueFileAttributions) { entry in
                            Button {
                                onSelectFile(entry.path)
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: entry.action == "edit_file" ? "pencil" : "doc.text")
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(Theme.textMuted)
                                    Text(app.redactedDiagnostic(entry.path))
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(Theme.textPrimary)
                                        .lineLimit(1)
                                        .truncationMode(.head)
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
                        }
                    }
                }
            }
        }
    }

    private func formattedDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d, HH:mm"
        return formatter.string(from: date)
    }

    private func formatDuration(_ seconds: Double) -> String {
        if seconds < 60 {
            return String(format: "%.1fs", seconds)
        }
        let mins = Int(seconds) / 60
        let rem = Int(seconds) % 60
        return "\(mins)m \(rem)s"
    }

    private func formatCompactTokens(_ count: Int) -> String {
        if count >= 1_000_000 {
            return String(format: "%.1fM", Double(count) / 1_000_000.0)
        }
        if count >= 10_000 {
            return String(format: "%.0fK", Double(count) / 1_000.0)
        }
        if count >= 1_000 {
            return String(format: "%.1fK", Double(count) / 1_000.0)
        }
        return "\(count)"
    }
}

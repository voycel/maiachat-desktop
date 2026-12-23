import MaiaCore
import SwiftUI

/// Collapsible native macOS Swarm Board card displayed in Code Studio during and after
/// parallel Local / Cloud multi-agent Swarm runs.
struct StudioSwarmBoardView: View {
    @Environment(AppModel.self) private var app

    let orchestratorLabel: String
    let plan: SwarmPlan?
    let workers: [SwarmWorkerState]
    let reviewNote: String?
    let adaptiveActiveLimit: Int?
    let adaptiveReason: String?
    let isRunning: Bool
    @Binding var selectedWorkerID: String?
    let onSelectFile: (String) -> Void

    @ViewState private var expanded = true

    private var store: WorkspaceStudioStore { app.studioStore }
    private var palette: StudioThemePalette { store.activePalette }

    private var activeCount: Int {
        workers.filter { $0.status == .running }.count
    }

    private var completedCount: Int {
        workers.filter { $0.status == .completed }.count
    }

    private var failedCount: Int {
        workers.filter { $0.status == .failed }.count
    }

    private var aggregateTPS: Double {
        let running = workers.filter { $0.status == .running }
        let source = running.isEmpty ? workers : running
        return source.compactMap(\.decodeTPS).filter { $0 > 0 }.reduce(0, +)
    }

    private var statusColor: Color {
        if isRunning || activeCount > 0 { return Theme.working }
        if failedCount > 0 { return Theme.danger }
        return Theme.done
    }

    var body: some View {
        VStack(alignment: .leading, spacing: expanded ? Theme.space3 : 0) {
            headerBar

            if expanded {
                if let summary = plan?.summary, !summary.isEmpty {
                    Text(summary)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(2)
                }

                Divider().overlay(Theme.hairline)

                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 220, maximum: 380), spacing: Theme.space2)],
                    alignment: .leading,
                    spacing: Theme.space2
                ) {
                    ForEach(workers) { worker in
                        SwarmWorkerCard(
                            worker: worker,
                            isSelected: selectedWorkerID == worker.id,
                            onTap: {
                                withAnimation(.easeOut(duration: 0.14)) {
                                    selectedWorkerID = selectedWorkerID == worker.id ? nil : worker.id
                                }
                            }
                        )
                    }
                }

                if let selectedID = selectedWorkerID,
                   let worker = workers.first(where: { $0.id == selectedID }) {
                    workerDetailDrawer(worker)
                }

                if let reason = adaptiveReason, !reason.isEmpty {
                    HStack(spacing: Theme.space2) {
                        Image(systemName: "gauge.with.dots.needle.67percent")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.working)
                        Text(reason)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(2)
                    }
                    .padding(.horizontal, Theme.space2)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.working.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.tagRadius))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.tagRadius)
                            .strokeBorder(Theme.working.opacity(0.28), lineWidth: 0.75)
                    )
                }

                if let reviewNote, !reviewNote.isEmpty {
                    HStack(spacing: Theme.space2) {
                        Image(systemName: reviewNote.contains("APPROVED") ? "checkmark.circle" : "arrow.triangle.2.circlepath")
                            .font(.system(size: 11))
                            .foregroundStyle(reviewNote.contains("APPROVED") ? Theme.done : Theme.working)
                        Text(reviewNote)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(2)
                    }
                    .padding(.horizontal, Theme.space2)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.tagRadius))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.tagRadius)
                            .strokeBorder(Theme.hairline, lineWidth: 0.75)
                    )
                }
            }
        }
        .studioCard(
            padding: expanded ? Theme.space4 : Theme.space3,
            cornerRadius: Theme.cardRadius,
            background: palette.cardBackground,
            border: isRunning ? palette.accent.opacity(0.42) : palette.hairlineStrong
        )
    }

    // MARK: - Header Bar

    private var headerBar: some View {
        Button {
            withAnimation(.easeOut(duration: 0.14)) { expanded.toggle() }
        } label: {
            HStack(spacing: Theme.space2) {
                StatusDot(color: statusColor, size: 6)

                Text("Swarm")
                    .font(store.uiFont(12.5, weight: .semibold))
                    .foregroundStyle(palette.textPrimary)

                Text("·")
                    .foregroundStyle(palette.textMuted)

                Text("Orchestrator (\(orchestratorLabel))")
                    .font(store.uiFont(12))
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 8)

                if let limit = adaptiveActiveLimit, limit < workers.count {
                    StudioTag(
                        text: "Adaptive \(limit)/\(workers.count)",
                        foreground: Theme.working,
                        background: Theme.working.opacity(0.14),
                        border: Theme.working.opacity(0.32),
                        monospaced: true
                    )
                    .help(adaptiveReason ?? "Adaptive Swarm Concurrency stepped active local workers down to protect peak decode speed.")
                }

                let workerFraction = isRunning
                    ? "\(activeCount)/\(workers.count) active"
                    : "\(completedCount)/\(workers.count) done"
                Text(workerFraction)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textSecondary)

                if aggregateTPS > 0 {
                    Text("·")
                        .foregroundStyle(Theme.textMuted)
                    Text(String(format: "%.0f tok/s", aggregateTPS))
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(isRunning ? Theme.done : Theme.textPrimary)
                }

                Image(systemName: expanded ? "chevron.up" : "chevron.down")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.textMuted)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Selected Worker Inspector Drawer

    private func workerDetailDrawer(_ worker: SwarmWorkerState) -> some View {
        VStack(alignment: .leading, spacing: Theme.space2) {
            HStack(spacing: Theme.space2) {
                Text("\(worker.id) · \(worker.role)")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                StudioTag(
                    text: worker.modelLabel,
                    foreground: worker.isLocal ? Theme.done : Theme.accentInk,
                    background: worker.isLocal ? Theme.done.opacity(0.12) : Theme.accentSubtle,
                    monospaced: true
                )
                Spacer(minLength: 4)
                Button {
                    selectedWorkerID = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.textMuted)
                }
                .buttonStyle(.plain)
            }

            if !worker.filesWritten.isEmpty {
                WrappingTagLayout(spacing: 5) {
                    ForEach(worker.filesWritten, id: \.self) { path in
                        Button {
                            onSelectFile(path)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "doc.text")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(Theme.done)
                                Text(app.redactedDiagnostic(path))
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(Theme.textPrimary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.tagRadius))
                            .overlay(
                                RoundedRectangle(cornerRadius: Theme.tagRadius)
                                    .strokeBorder(Theme.hairline, lineWidth: 0.75)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if let err = worker.error, !err.isEmpty {
                Text(err)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(Theme.danger)
                    .textSelection(.enabled)
            }

            if !worker.logEntries.isEmpty {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(worker.logEntries.suffix(30).enumerated()), id: \.offset) { _, line in
                            Text(app.redactedDiagnostic(line))
                                .font(store.codeFont(sizeDelta: -2))
                                .foregroundStyle(line.hasPrefix("✕") ? palette.danger : (line.hasPrefix("✓") ? palette.done : palette.textSecondary))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                    }
                }
                .frame(maxHeight: 130)
                .padding(Theme.space2)
                .background(palette.codeBackground, in: RoundedRectangle(cornerRadius: Theme.tagRadius))
            }

            if !worker.summary.isEmpty {
                Text(worker.summary)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(5)
                    .textSelection(.enabled)
            }
        }
        .padding(Theme.space3)
        .background(Theme.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.controlRadius))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.controlRadius)
                .strokeBorder(Theme.hairlineStrong, lineWidth: 0.75)
        )
    }
}

private struct SwarmWorkerCard: View {
    @Environment(AppModel.self) private var app
    let worker: SwarmWorkerState
    let isSelected: Bool
    let onTap: () -> Void

    private var store: WorkspaceStudioStore { app.studioStore }
    private var palette: StudioThemePalette { store.activePalette }

    private var statusColor: Color {
        switch worker.status {
        case .queued: palette.textMuted
        case .running: palette.working
        case .completed: palette.done
        case .failed: palette.danger
        }
    }

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: Theme.space2) {
                HStack(spacing: 6) {
                    StatusDot(color: statusColor, size: 6)
                    Text("\(worker.id) · \(worker.role)")
                        .font(store.uiFont(12, weight: .medium))
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 4)
                    Image(systemName: worker.isLocal ? "cpu" : "cloud")
                        .font(.system(size: 10))
                        .foregroundStyle(worker.isLocal ? palette.done : palette.accentInk)
                }

                Text(worker.modelLabel)
                    .font(store.codeFont(sizeDelta: -2.5))
                    .foregroundStyle(palette.textMuted)
                    .lineLimit(1)
                    .truncationMode(.middle)

                if !worker.ownedFiles.isEmpty {
                    let previewFiles = Array(worker.ownedFiles.prefix(3))
                    let overflow = max(0, worker.ownedFiles.count - previewFiles.count)
                    WrappingTagLayout(spacing: 4) {
                        ForEach(previewFiles, id: \.self) { file in
                            Text(file)
                                .font(store.codeFont(sizeDelta: -3))
                                .foregroundStyle(palette.textSecondary)
                                .lineLimit(1)
                                .truncationMode(.head)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: 4))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 4)
                                        .strokeBorder(palette.hairline, lineWidth: 0.5)
                                )
                        }
                        if overflow > 0 {
                            Text("+\(overflow)")
                                .font(store.codeFont(sizeDelta: -3))
                                .monospacedDigit()
                                .foregroundStyle(palette.textMuted)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                        }
                    }
                }

                HStack(spacing: 5) {
                    if worker.status == .running {
                        ProgressView().controlSize(.mini)
                    }
                    Text(worker.currentAction)
                        .font(store.codeFont(sizeDelta: -2.5))
                        .foregroundStyle(worker.status == .failed ? palette.danger : palette.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Divider().overlay(palette.hairline)

                HStack(spacing: 6) {
                    Text("\(worker.turns)t")
                        .font(store.codeFont(sizeDelta: -2.5))
                        .monospacedDigit()
                        .foregroundStyle(palette.textMuted)

                    if worker.promptTokens + worker.outputTokens > 0 {
                        Text("\(formatCompact(worker.promptTokens + worker.outputTokens)) tok")
                            .font(store.codeFont(sizeDelta: -2.5))
                            .monospacedDigit()
                            .foregroundStyle(palette.textMuted)
                    }

                    Spacer(minLength: 4)

                    if let tps = worker.decodeTPS, tps > 0 {
                        Text(String(format: "%.0f tok/s", tps))
                            .font(store.codeFont(sizeDelta: -2.5, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(worker.status == .running ? palette.done : palette.textSecondary)
                    }
                }
            }
            .padding(Theme.space3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isSelected ? palette.accentSubtle.opacity(0.45) : palette.raisedBackground,
                in: RoundedRectangle(cornerRadius: Theme.controlRadius)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.controlRadius)
                    .strokeBorder(
                        isSelected ? palette.accent.opacity(0.55) : palette.hairline,
                        lineWidth: isSelected ? 1 : 0.75
                    )
            )
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func formatCompact(_ count: Int) -> String {
        if count >= 1_000_000 { return String(format: "%.1fM", Double(count) / 1_000_000.0) }
        if count >= 1_000 { return String(format: "%.1fK", Double(count) / 1_000.0) }
        return "\(count)"
    }
}

import MaiaCore
import SwiftUI

/// Pinned top-level sidebar entry for Archon — always visible in both Local Studio and Cloud modes.
/// Displays the original Archon Crest, calm tonal emphasis, live activity digest bars on unread events,
/// and a hover settings trigger without neon glows or visual noise.
struct ArchonSidebarRow: View {
    @Binding var selection: SidebarItem?
    @Environment(AppModel.self) private var app
    @ViewState private var isHovered = false
    @ViewState private var showDigestPopover = false

    private var archon: ArchonStore { app.archonStore }
    private var isSelected: Bool { selection == .archon }
    private var accent: Color { archon.accentColor }

    var body: some View {
        HStack(spacing: 8) {
            ArchonGlyph(
                style: archon.config.iconStyle,
                accent: isSelected ? Color.white : (archon.config.mode == .off ? Theme.textMuted : accent),
                size: 16
            )
            .frame(width: 18, height: 18)

            Text("Archon")
                .font(app.studioStore.uiFont(13, weight: .medium))
                .foregroundStyle(isSelected ? Color.white : (archon.config.mode == .off ? Theme.textSecondary : Theme.textPrimary))
                .lineLimit(1)

            Spacer(minLength: 4)

            trailingIndicator

            if isHovered {
                Button {
                    archon.presentingSettings = true
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(isSelected ? Color.white.opacity(0.9) : Theme.textSecondary)
                        .frame(width: 20, height: 18)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help("Archon settings")
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background(rowBackground, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.chipRadius)
                .strokeBorder(rowBorder, lineWidth: 0.75)
        )
        .contentShape(.rect)
        .onHover { hovering in
            isHovered = hovering
        }
        .contextMenu {
            Button("Sweep Now") {
                selection = .archon
                archon.sweepNow()
            }
            .disabled(archon.isRunning)

            Button("Scan Recent Threads") {
                selection = .archon
                archon.scanRecentThreads()
            }
            .disabled(archon.isRunning)

            Divider()

            Menu("Mode") {
                ForEach(ArchonMode.allCases) { mode in
                    Button {
                        archon.setMode(mode)
                    } label: {
                        HStack {
                            if archon.config.mode == mode {
                                Image(systemName: "checkmark")
                            }
                            Text(mode.displayName)
                        }
                    }
                }
            }

            Divider()

            Button("Archon Settings…") {
                archon.presentingSettings = true
            }
        }
    }

    private var rowBackground: Color {
        if isSelected {
            return .clear
        }
        if archon.config.mode == .off {
            return isHovered ? Theme.raisedBackground.opacity(0.6) : .clear
        }
        return accent.opacity(isHovered ? 0.10 : 0.05)
    }

    private var rowBorder: Color {
        if isSelected || archon.config.mode == .off {
            return .clear
        }
        return accent.opacity(0.14)
    }

    @ViewBuilder
    private var trailingIndicator: some View {
        if archon.isRunning {
            ProgressView()
                .controlSize(.mini)
                .scaleEffect(0.75)
                .help(archon.activityStatus ?? "Archon is sweeping sessions…")
        } else if !app.recordingMode && archon.unreadDigest.totalCount > 0 {
            digestBarsView
                .onHover { hovering in
                    showDigestPopover = hovering
                }
                .popover(isPresented: $showDigestPopover, arrowEdge: .trailing) {
                    digestPopoverContent
                }
        } else if !app.recordingMode && archon.waitingApprovalCount > 0 {
            HStack(spacing: 4) {
                StatusDot(color: Theme.working, size: 6)
                Text("\(archon.waitingApprovalCount)")
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(Theme.working)
            }
            .help("\(archon.waitingApprovalCount) coding session(s) waiting for approval")
        } else if archon.config.mode == .off {
            Text("Paused")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Theme.textMuted)
        } else if archon.showLearningProgress {
            Text(archon.learningMeterText)
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(isSelected ? Color.white.opacity(0.92) : Theme.textSecondary)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(
                    isSelected ? Color.white.opacity(0.18) : Theme.raisedBackground.opacity(0.85),
                    in: RoundedRectangle(cornerRadius: 4)
                )
                .help("Learning mode progress: \(archon.learned.reviewed) of \(archon.config.learningGoal) turns reviewed")
        } else if archon.config.mode == .autonomous {
            StatusDot(color: isSelected ? Color.white : accent, size: 6)
                .help("Archon autonomous mode active")
        }
    }

    /// Signature tactile detail: crisp 2.5px vertical digest bars (accent = Archon acted, muted = needs you).
    private var digestBarsView: some View {
        let digest = archon.unreadDigest
        let actedBars = min(4, digest.actedCount)
        let needsYouBars = min(max(0, 6 - actedBars), digest.needsYouCount)
        return HStack(spacing: 2) {
            ForEach(0..<actedBars, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 1)
                    .fill(accent)
                    .frame(width: 2.5, height: 11)
            }
            ForEach(0..<needsYouBars, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 1)
                    .fill(Theme.working)
                    .frame(width: 2.5, height: 8)
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .accessibilityLabel("\(digest.actedCount) acted, \(digest.needsYouCount) waiting for you")
    }

    private var digestPopoverContent: some View {
        let digest = archon.unreadDigest
        return VStack(alignment: .leading, spacing: 6) {
            Text("Since you last checked Archon")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
            if digest.actedCount > 0 {
                HStack(spacing: 6) {
                    StatusDot(color: accent, size: 6)
                    Text("\(digest.actedCount) \(digest.actedCount == 1 ? "action" : "actions") taken")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            if digest.needsYouCount > 0 {
                HStack(spacing: 6) {
                    StatusDot(color: Theme.working, size: 6)
                    Text("\(digest.needsYouCount) left for your decision")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            if !digest.items.isEmpty {
                Divider().overlay(Theme.hairline)
                ForEach(digest.items.prefix(4)) { entry in
                    HStack(spacing: 6) {
                        Text(entry.kind.displayName)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Theme.textMuted)
                            .frame(width: 72, alignment: .leading)
                        Text(entry.sessionTitle)
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                    }
                }
            }
        }
        .padding(10)
        .frame(width: 250, alignment: .leading)
    }
}

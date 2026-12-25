import MaiaCore
import SwiftUI

/// Global on-screen 5-minute idle countdown overlay mounted in `MainWindow`.
/// Appears wherever the user is working whenever the active Google Colab session sits idle past
/// the configured threshold so users never accidentally burn through their Compute Units.
struct ColabIdleWarningBanner: View {
    @Environment(AppModel.self) private var app

    private var store: ColabStore { app.colabStore }

    var body: some View {
        if store.isShowingIdleWarning, let conn = store.activeConnection {
            VStack(alignment: .leading, spacing: Theme.space3) {
                HStack(alignment: .center, spacing: Theme.space3) {
                    StatusDot(color: Theme.working, size: 8)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: Theme.space2) {
                            Text("Google Colab session is idle")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(Theme.textPrimary)
                            StudioTag(
                                text: app.broadcastCleanMode ? "Cloud GPU" : conn.accelerator.shortTag,
                                foreground: Theme.working,
                                background: Theme.working.opacity(0.14),
                                border: Theme.working.opacity(0.32),
                                monospaced: true
                            )
                        }
                        Text(subtitleText)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: Theme.space3)

                    VStack(alignment: .trailing, spacing: 1) {
                        Text(store.formattedCountdown)
                            .font(.system(size: 20, weight: .semibold, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(Theme.working)
                        Text("until auto-stop")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Theme.textMuted)
                    }

                    HStack(spacing: Theme.space2) {
                        Button("Continue Session") {
                            store.continueSessionFromWarning()
                        }
                        .buttonStyle(StudioPrimaryButtonStyle(controlSize: .regular))

                        Button("+30 min") {
                            store.snoozeSessionFromWarning(minutes: 30)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)

                        Button("Stop Now", role: .destructive) {
                            store.stopRuntime()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                    }
                }

                // Live countdown progress bar
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Theme.raisedBackground)
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Theme.working)
                            .frame(width: max(4, geo.size.width * store.warningProgressFraction))
                    }
                }
                .frame(height: 4)
            }
            .padding(Theme.space4)
            .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.cardRadius))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.cardRadius)
                    .strokeBorder(Theme.working.opacity(0.6), lineWidth: 1.25)
            )
            .shadow(color: Color.black.opacity(0.28), radius: 14, y: 6)
            .frame(maxWidth: 980)
            .padding(.horizontal, Theme.space6)
            .padding(.bottom, Theme.space4)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private var subtitleText: String {
        let rate = String(format: "%.1f CU/hr", store.liveBurnRatePerHour)
        if let verdict = store.watchdog.lastAdvisorVerdict {
            return "Auto-disconnecting to save Compute Units (~\(rate)). Local advisor (\(verdict.modelLabel)): \(verdict.reason)"
        }
        return "Auto-disconnecting to protect your Colab Compute Units (~\(rate)). Click Continue Session to keep the GPU running."
    }
}

/// Compact summary row shown inside Local Engines Hub next to Remote GPU so Colab is one click away.
struct GoogleColabHubEntry: View {
    @Environment(AppModel.self) private var app
    let onOpenColabStudio: () -> Void

    private var store: ColabStore { app.colabStore }

    var body: some View {
        HStack(spacing: Theme.space3) {
            StatusDot(
                color: store.isShowingIdleWarning ? Theme.working : (store.isConnected ? Theme.done : Theme.textMuted),
                size: 8
            )
            Image(systemName: "cloud.bolt.fill")
                .font(.system(size: 13))
                .foregroundStyle(store.isConnected ? Theme.accentInk : Theme.textSecondary)
            Text("Google Colab GPU")
                .font(app.studioStore.uiFont(14, weight: .medium))
                .foregroundStyle(Theme.textPrimary)

            if let conn = store.activeConnection {
                StudioTag(
                    text: app.broadcastCleanMode ? "Connected" : conn.accelerator.shortTag,
                    foreground: Theme.done,
                    background: Theme.done.opacity(0.12),
                    border: Theme.done.opacity(0.3),
                    monospaced: true
                )
                if !app.broadcastCleanMode, let usage = store.usage {
                    Text(String(format: "%.1f CU · %.1f/hr", usage.currentBalance, store.liveBurnRatePerHour))
                        .font(.system(size: 12, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(Theme.textSecondary)
                }
            } else if let usage = store.usage, !app.broadcastCleanMode {
                Text(String(format: "%.1f Compute Units available", usage.currentBalance))
                    .font(.system(size: 12.5, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textSecondary)
            } else {
                Text("Use Google AI Pro / Ultra Colab GPUs for chat, coding, images & video")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: Theme.space2)

            if store.isConnected {
                Button("Stop GPU", role: .destructive) {
                    store.stopRuntime()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Button(store.isConnected ? "Open Colab Studio" : "Configure Colab…") {
                onOpenColabStudio()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .studioCard()
    }
}

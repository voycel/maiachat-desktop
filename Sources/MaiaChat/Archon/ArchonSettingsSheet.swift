import MaiaCore
import SwiftUI

/// Dedicated 2-column Studio Graphite settings modal for MaiaChat's Archon v2 Neuro-Symbolic Policy Kernel.
/// Supports configuring Tier 1 (Fast Triage) and Tier 2 (Deep Steering + Fallbacks) across ALL MaiaChat routes:
/// Local Engines (14 Apple Silicon runtimes), Subscription CLIs, Cloud APIs / MaiaChat Cloud Credits, Remote GPU, and Colab.
struct ArchonSettingsSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @ViewState private var showIconPopover = false
    @ViewState private var showTier1RoutePicker = false
    @ViewState private var showTier2PrimaryPicker = false
    @ViewState private var addingFallback = false
    @ViewState private var showHuggingFaceDownloader = false

    private var archon: ArchonStore { app.archonStore }
    private var accent: Color { archon.accentColor }

    private let calibratedAccents: [(name: String, hex: String)] = [
        ("Steel Blue", "#3A6EA5"),
        ("Slate Indigo", "#4D6398"),
        ("Pine", "#2F7D57"),
        ("Amber", "#B8741E"),
        ("Terracotta", "#B4533C"),
        ("Graphite", "#687382"),
    ]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                HStack(spacing: 8) {
                    ArchonGlyph(style: archon.config.iconStyle, accent: accent, size: 18)
                    Text("Archon Policy Kernel Settings")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                }
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))
            }
            .padding(.horizontal, Theme.space5)
            .padding(.vertical, 12)
            .background(Theme.cardBackground)

            Divider().overlay(Theme.hairline)

            HStack(spacing: 0) {
                leftRail
                    .frame(width: 252)
                    .background(Theme.sidebarBackground)

                Divider().overlay(Theme.hairline)

                rightPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.windowBackground)
            }
        }
        .frame(width: 780, height: 580)
        .sheet(isPresented: $showHuggingFaceDownloader) {
            HuggingFaceDownloaderSheet()
                .environment(app)
        }
    }

    // MARK: - Left Rail

    private var leftRail: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.space4) {
                // Identity tile
                Button {
                    showIconPopover.toggle()
                } label: {
                    HStack(spacing: 10) {
                        ArchonGlyph(style: archon.config.iconStyle, accent: accent, size: 24)
                            .frame(width: 36, height: 36)
                            .background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: Theme.chipRadius))
                            .overlay(
                                RoundedRectangle(cornerRadius: Theme.chipRadius)
                                    .strokeBorder(accent.opacity(0.28), lineWidth: 0.75)
                            )
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Archon")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(Theme.textPrimary)
                            Text("Customize crest & accent")
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.textMuted)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.textMuted)
                    }
                    .padding(10)
                    .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.controlRadius))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.controlRadius)
                            .strokeBorder(Theme.hairline, lineWidth: 1)
                    )
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showIconPopover, arrowEdge: .trailing) {
                    iconAccentPopover
                }

                // 3-state Kernel Mode
                VStack(alignment: .leading, spacing: 6) {
                    Text("Kernel mode")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)

                    ForEach(ArchonKernelMode.allCases) { mode in
                        let selected = archon.config.mode == mode
                        Button {
                            archon.setMode(mode)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(mode.displayName)
                                        .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                                        .foregroundStyle(selected ? Theme.textPrimary : Theme.textSecondary)
                                    Spacer()
                                    if selected {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.system(size: 12))
                                            .foregroundStyle(accent)
                                    }
                                }
                                Text(mode.subtitle)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(Theme.textMuted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(9)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(selected ? accent.opacity(0.11) : Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
                            .overlay(
                                RoundedRectangle(cornerRadius: Theme.chipRadius)
                                    .strokeBorder(selected ? accent.opacity(0.35) : Theme.hairline, lineWidth: 0.75)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }

                // Event-driven & Verification toggles
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Event-driven watch (<50ms)", isOn: Binding(
                        get: { archon.config.eventDrivenEnabled },
                        set: { val in archon.updateConfig { $0.eventDrivenEnabled = val } }
                    ))
                    .font(.system(size: 12))

                    Toggle("Mechanical verification gate", isOn: Binding(
                        get: { archon.config.enableMechanicalVerification },
                        set: { val in archon.updateConfig { $0.enableMechanicalVerification = val } }
                    ))
                    .font(.system(size: 12))

                    Toggle("Inline Code Studio delegate offer", isOn: Binding(
                        get: { archon.config.offerInlineDelegate },
                        set: { val in archon.updateConfig { $0.offerInlineDelegate = val } }
                    ))
                    .font(.system(size: 12))
                }
                .padding(10)
                .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.controlRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.controlRadius)
                        .strokeBorder(Theme.hairline, lineWidth: 0.75)
                )

                Button("Reset Command History") {
                    archon.resetCommandHistory()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(Theme.space4)
        }
    }

    // MARK: - Right Pane (3-Tier Cascade Routes & Focus)

    private var rightPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.space4) {
                // Tier 0 summary
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Tier 0 · Symbolic Policy Engine & Safety Firewall")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.textPrimary)
                        Spacer()
                        Text("0 tokens · <5ms")
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Theme.done)
                    }
                    Text("Handles ArchonSafetyGuard hard blocks, compiled rules in `~/.maiachat/policies.json`, transient retries, and mechanical git/build/test verification with zero LLM spend.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textSecondary)
                }
                .padding(14)
                .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.controlRadius))
                .overlay(RoundedRectangle(cornerRadius: Theme.controlRadius).strokeBorder(Theme.hairline))

                // Tier 1 Fast Triage Route
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Tier 1 · Fast Triage Route (Structured JSON)")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.textPrimary)
                        Spacer()
                        Text("Auto: fastest live local model")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Theme.textMuted)
                    }
                    Text("Classifies ambiguous stopped sessions into JSON actions. Works with Local MLX/GGUF models (3B–35B recommended), Subscription CLIs, Cloud APIs, or Colab.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textSecondary)

                    HStack {
                        Button {
                            showTier1RoutePicker = true
                        } label: {
                            HStack {
                                Image(systemName: "bolt.fill").foregroundStyle(accent)
                                Text(archon.config.tier1TriageRoute?.label ?? "Auto (Fastest Live Local Model)")
                                    .lineLimit(1)
                                Spacer()
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.system(size: 10))
                                    .foregroundStyle(Theme.textMuted)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(Theme.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
                            .overlay(RoundedRectangle(cornerRadius: Theme.chipRadius).strokeBorder(Theme.hairline))
                        }
                        .buttonStyle(.plain)
                        .popover(isPresented: $showTier1RoutePicker, arrowEdge: .bottom) {
                            StudioRoutePickerPopover(
                                title: "Tier 1 · Fast Triage Route",
                                selection: resolvedTarget(for: archon.config.tier1TriageRoute),
                                onSelect: { target in
                                    let c = target.persistedComponents
                                    archon.updateConfig {
                                        $0.tier1TriageRoute = ArchonRouteRef(endpointID: c.endpointID, provider: c.provider, modelID: c.modelID, label: c.label)
                                    }
                                    showTier1RoutePicker = false
                                },
                                onOpenHuggingFaceDownloader: {
                                    showTier1RoutePicker = false
                                    showHuggingFaceDownloader = true
                                },
                                dismiss: { showTier1RoutePicker = false }
                            )
                            .environment(app)
                        }

                        if archon.config.tier1TriageRoute != nil {
                            Button("Auto") {
                                archon.updateConfig { $0.tier1TriageRoute = nil }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }

                    HStack {
                        Text("Escalation confidence threshold")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.textSecondary)
                        Slider(value: Binding(
                            get: { archon.config.tier1ConfidenceThreshold },
                            set: { val in archon.updateConfig { $0.tier1ConfidenceThreshold = val } }
                        ), in: 0.55...0.95, step: 0.05)
                        Text("\(Int(archon.config.tier1ConfidenceThreshold * 100))%")
                            .font(.system(size: 11, design: .monospaced))
                            .frame(width: 36, alignment: .trailing)
                    }
                }
                .padding(14)
                .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.controlRadius))
                .overlay(RoundedRectangle(cornerRadius: Theme.controlRadius).strokeBorder(Theme.hairline))

                // Tier 2 Deep Steering Primary + Fallbacks
                VStack(alignment: .leading, spacing: 8) {
                    Text("Tier 2 · Deep Steering & Direct Command Route")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Text("Invoked only when Tier 1 escalates or when you send a direct Command Center instruction. Supports Local Engines, Subscription CLIs, Cloud APIs, MaiaChat Cloud Credits, and Colab with automatic failover.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textSecondary)

                    HStack {
                        Button {
                            showTier2PrimaryPicker = true
                        } label: {
                            HStack {
                                Image(systemName: "cpu").foregroundStyle(accent)
                                Text(archon.config.tier2PrimaryRoute?.label ?? "Auto (Code Studio Orchestrator / Primary)")
                                    .lineLimit(1)
                                Spacer()
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.system(size: 10))
                                    .foregroundStyle(Theme.textMuted)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(Theme.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
                            .overlay(RoundedRectangle(cornerRadius: Theme.chipRadius).strokeBorder(Theme.hairline))
                        }
                        .buttonStyle(.plain)
                        .popover(isPresented: $showTier2PrimaryPicker, arrowEdge: .bottom) {
                            StudioRoutePickerPopover(
                                title: "Tier 2 · Deep Steering Route",
                                selection: resolvedTarget(for: archon.config.tier2PrimaryRoute),
                                onSelect: { target in
                                    let c = target.persistedComponents
                                    archon.updateConfig {
                                        $0.tier2PrimaryRoute = ArchonRouteRef(endpointID: c.endpointID, provider: c.provider, modelID: c.modelID, label: c.label)
                                    }
                                    showTier2PrimaryPicker = false
                                },
                                onOpenHuggingFaceDownloader: {
                                    showTier2PrimaryPicker = false
                                    showHuggingFaceDownloader = true
                                },
                                dismiss: { showTier2PrimaryPicker = false }
                            )
                            .environment(app)
                        }

                        if archon.config.tier2PrimaryRoute != nil {
                            Button("Auto") {
                                archon.updateConfig { $0.tier2PrimaryRoute = nil }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }

                    // Ordered fallbacks
                    if !archon.config.tier2FallbackRoutes.isEmpty {
                        ForEach(Array(archon.config.tier2FallbackRoutes.enumerated()), id: \.element.id) { idx, fb in
                            HStack {
                                Text("Fallback #\(idx + 1)")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(Theme.textMuted)
                                Text(fb.label)
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.textPrimary)
                                    .lineLimit(1)
                                Spacer()
                                Button {
                                    archon.updateConfig { $0.tier2FallbackRoutes.remove(at: idx) }
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(Theme.textMuted)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(Theme.raisedBackground.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
                        }
                    }

                    if archon.config.tier2FallbackRoutes.count < ArchonConfig.maxFallbacks {
                        Button {
                            addingFallback = true
                        } label: {
                            Label("Add Failover Route", systemImage: "plus")
                                .font(.system(size: 11.5))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .popover(isPresented: $addingFallback, arrowEdge: .bottom) {
                            StudioRoutePickerPopover(
                                title: "Add Tier 2 Failover Route",
                                selection: nil,
                                onSelect: { target in
                                    let c = target.persistedComponents
                                    let ref = ArchonRouteRef(endpointID: c.endpointID, provider: c.provider, modelID: c.modelID, label: c.label)
                                    archon.updateConfig {
                                        if !$0.tier2FallbackRoutes.contains(ref) {
                                            $0.tier2FallbackRoutes.append(ref)
                                        }
                                    }
                                    addingFallback = false
                                },
                                onOpenHuggingFaceDownloader: {
                                    addingFallback = false
                                    showHuggingFaceDownloader = true
                                },
                                dismiss: { addingFallback = false }
                            )
                            .environment(app)
                        }
                    }
                }
                .padding(14)
                .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.controlRadius))
                .overlay(RoundedRectangle(cornerRadius: Theme.controlRadius).strokeBorder(Theme.hairline))

                // Watch Focus Scope
                VStack(alignment: .leading, spacing: 8) {
                    Text("Watched session scope")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)

                    Picker("Focus", selection: Binding(
                        get: { archon.config.focusPreset },
                        set: { val in archon.updateConfig { $0.focusPreset = val } }
                    )) {
                        ForEach(ArchonFocusPreset.allCases) { preset in
                            Text(preset.displayName).tag(preset)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                .padding(14)
                .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.controlRadius))
                .overlay(RoundedRectangle(cornerRadius: Theme.controlRadius).strokeBorder(Theme.hairline))
            }
            .padding(Theme.space5)
        }
    }

    private var iconAccentPopover: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Archon Crest")
                .font(.system(size: 12, weight: .semibold))
            HStack(spacing: 8) {
                ForEach(ArchonIconStyle.allCases) { style in
                    let active = archon.config.iconStyle == style
                    Button {
                        archon.updateConfig { $0.iconStyle = style }
                    } label: {
                        ArchonGlyph(style: style, accent: accent, size: 20)
                            .frame(width: 34, height: 34)
                            .background(active ? accent.opacity(0.18) : Theme.raisedBackground, in: RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(active ? accent : Theme.hairline))
                    }
                    .buttonStyle(.plain)
                }
            }
            Text("Accent")
                .font(.system(size: 12, weight: .semibold))
            HStack(spacing: 8) {
                ForEach(calibratedAccents, id: \.hex) { item in
                    let active = archon.config.accentHex.caseInsensitiveCompare(item.hex) == .orderedSame
                    Button {
                        archon.updateConfig { $0.accentHex = item.hex }
                    } label: {
                        Circle()
                            .fill(Color.fromHexString(item.hex, fallback: Theme.accent))
                            .frame(width: 22, height: 22)
                            .overlay(Circle().strokeBorder(Color.white, lineWidth: active ? 2 : 0))
                    }
                    .buttonStyle(.plain)
                    .help(item.name)
                }
            }
        }
        .padding(14)
    }

    private func resolvedTarget(for ref: ArchonRouteRef?) -> StudioRouteTarget? {
        guard let ref else { return nil }
        return StudioRouteTarget.fromPersisted(
            endpointID: ref.endpointID,
            provider: ref.provider,
            modelID: ref.modelID,
            label: ref.label
        )
    }
}

import MaiaCore
import SwiftUI

/// Dedicated 2-column Studio Graphite settings modal for Archon:
/// Left rail: identity glyph/accent, 3-state mode, approval authority, instant approval watch, quick actions.
/// Right pane: wake-up interval, primary + fallback model routes, focus scope, compaction, and prompt customization.
struct ArchonSettingsSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @ViewState private var showIconPopover = false
    @ViewState private var showPrimaryRoutePicker = false
    @ViewState private var editingFallbackIndex: Int? = nil
    @ViewState private var addingFallback = false
    @ViewState private var showPromptsSection = false
    @ViewState private var showHuggingFaceDownloader = false

    private var archon: ArchonStore { app.archonStore }
    private var accent: Color { archon.accentColor }

    private let intervalPresets: [(minutes: Int, label: String)] = [
        (2, "2m"), (5, "5m"), (10, "10m"), (15, "15m"),
        (30, "30m"), (60, "1h"), (120, "2h"), (240, "4h"),
    ]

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
                    Text("Archon Settings")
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
                    .frame(width: 248)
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

                // 3-state mode selector
                VStack(alignment: .leading, spacing: 6) {
                    Text("Operating mode")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)

                    ForEach(ArchonMode.allCases) { mode in
                        let selected = archon.config.mode == mode
                        Button {
                            archon.setMode(mode)
                        } label: {
                            HStack(spacing: 8) {
                                StatusDot(
                                    color: selected ? (mode == .off ? Theme.textMuted : (mode == .learning ? Theme.working : accent)) : Theme.hairlineStrong,
                                    size: 7
                                )
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(mode.displayName)
                                        .font(.system(size: 12, weight: selected ? .semibold : .regular))
                                        .foregroundStyle(Theme.textPrimary)
                                    Text(modeDescription(mode))
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(Theme.textMuted)
                                        .lineLimit(2)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(8)
                            .background(selected ? Theme.cardBackground : .clear, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
                            .overlay(
                                RoundedRectangle(cornerRadius: Theme.chipRadius)
                                    .strokeBorder(selected ? accent.opacity(0.4) : Theme.hairline, lineWidth: 0.75)
                            )
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }

                Divider().overlay(Theme.hairline)

                // Quick actions
                VStack(alignment: .leading, spacing: 6) {
                    Text("Actions")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)

                    Button {
                        dismiss()
                        app.pendingSelection = .archon
                        archon.sweepNow()
                    } label: {
                        Label("Sweep sessions now", systemImage: "play.fill")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .disabled(archon.isRunning)

                    Button {
                        dismiss()
                        app.pendingSelection = .archon
                        archon.scanRecentThreads()
                    } label: {
                        Label("Scan recent threads", systemImage: "text.magnifyingglass")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .disabled(archon.isRunning)

                    Button(role: .destructive) {
                        archon.resetChat()
                    } label: {
                        Label("Reset Archon chat", systemImage: "arrow.counterclockwise")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                }
            }
            .padding(Theme.space4)
        }
    }

    private var iconAccentPopover: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Emblem")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Theme.textSecondary)
            HStack(spacing: 8) {
                ForEach(ArchonIconStyle.allCases) { style in
                    let selected = archon.config.iconStyle == style
                    Button {
                        archon.updateConfig { $0.iconStyle = style }
                    } label: {
                        VStack(spacing: 4) {
                            ArchonGlyph(style: style, accent: accent, size: 18)
                            Text(style.displayName)
                                .font(.system(size: 10))
                                .foregroundStyle(Theme.textSecondary)
                        }
                        .frame(width: 48, height: 44)
                        .background(selected ? accent.opacity(0.14) : Theme.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.tagRadius))
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.tagRadius)
                                .strokeBorder(selected ? accent : Theme.hairline, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            Text("Accent tone")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Theme.textSecondary)
            HStack(spacing: 8) {
                ForEach(calibratedAccents, id: \.hex) { swatch in
                    let active = archon.config.accentHex.caseInsensitiveCompare(swatch.hex) == .orderedSame
                    Button {
                        archon.updateConfig { $0.accentHex = swatch.hex }
                    } label: {
                        Circle()
                            .fill(Color.fromHexString(swatch.hex))
                            .frame(width: 22, height: 22)
                            .overlay(
                                Circle()
                                    .strokeBorder(active ? Theme.textPrimary : .clear, lineWidth: 2)
                                    .padding(-2)
                            )
                    }
                    .buttonStyle(.plain)
                    .help(swatch.name)
                }
            }
        }
        .padding(14)
    }

    private func modeDescription(_ mode: ArchonMode) -> String {
        switch mode {
        case .off: "Idle — no automatic sweeps or approvals"
        case .learning: "Dry-run proposals for you to approve or teach"
        case .autonomous: "Unblocks stalled threads & safe approvals directly"
        }
    }

    // MARK: - Right Settings Pane

    private var rightPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.space5) {
                // Approval Authority & Safety Firewall
                settingsSection("Tool approval authority", subtitle: "Controls whether Archon can resolve pending tool or command approvals across concurrent sessions.") {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(ArchonApprovalAuthority.allCases) { auth in
                            let selected = archon.config.approvalAuthority == auth
                            Button {
                                archon.updateConfig { $0.approvalAuthority = auth }
                            } label: {
                                HStack(alignment: .top, spacing: 8) {
                                    Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                                        .font(.system(size: 12))
                                        .foregroundStyle(selected ? accent : Theme.textMuted)
                                        .padding(.top, 2)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(auth.displayName)
                                            .font(.system(size: 12.5, weight: .medium))
                                            .foregroundStyle(Theme.textPrimary)
                                        Text(auth.shortDescription)
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(Theme.textSecondary)
                                    }
                                    Spacer()
                                }
                                .padding(8)
                                .background(selected ? Theme.raisedBackground : .clear, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }

                        Toggle(isOn: Binding(
                            get: { archon.config.instantApprovalWatch },
                            set: { on in archon.updateConfig { $0.instantApprovalWatch = on } }
                        )) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Instant approval watch")
                                    .font(.system(size: 12.5, weight: .medium))
                                Text("Wake Archon within 2 seconds whenever any concurrent coding thread pauses for a tool approval.")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.textSecondary)
                            }
                        }
                        .toggleStyle(.switch)
                        .padding(.top, 4)

                        HStack(spacing: 6) {
                            Image(systemName: "shield.lefthalf.filled")
                                .font(.system(size: 11.5))
                                .foregroundStyle(Theme.done)
                            Text("Hard guardrail: destructive shell commands (rm -rf, sudo, force-push, DROP TABLE), secret paths (.env/.ssh), file deletes, and OS automation are never auto-approved.")
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.textMuted)
                        }
                        .padding(8)
                        .background(Theme.raisedBackground.opacity(0.6), in: RoundedRectangle(cornerRadius: Theme.tagRadius))
                    }
                }

                // Models & Failover Chain
                settingsSection("Model & fallback chain", subtitle: "Use your strongest local model, API key, or CLI subscription. If a model hits rate limits, Archon automatically fails over.") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Primary")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Theme.textSecondary)
                                .frame(width: 72, alignment: .leading)

                            Button {
                                showPrimaryRoutePicker.toggle()
                            } label: {
                                HStack(spacing: 6) {
                                    Text(archon.config.primaryRoute?.label ?? "Inherit Code Studio route")
                                        .font(.system(size: 12, weight: .medium))
                                        .lineLimit(1)
                                    Spacer()
                                    Image(systemName: "chevron.up.chevron.down")
                                        .font(.system(size: 9))
                                        .foregroundStyle(Theme.textMuted)
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .popover(isPresented: $showPrimaryRoutePicker, arrowEdge: .bottom) {
                                StudioRoutePickerPopover(
                                    title: "Choose Archon primary model",
                                    selection: primaryTargetSelection,
                                    onSelect: { target in
                                        let c = target.persistedComponents
                                        archon.updateConfig {
                                            $0.primaryRoute = ArchonRouteRef(endpointID: c.endpointID, provider: c.provider, modelID: c.modelID, label: c.label)
                                        }
                                    },
                                    onOpenHuggingFaceDownloader: { showHuggingFaceDownloader = true },
                                    dismiss: { showPrimaryRoutePicker = false }
                                )
                                .environment(app)
                            }

                            if archon.config.primaryRoute != nil {
                                Button {
                                    archon.updateConfig { $0.primaryRoute = nil }
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 10))
                                }
                                .buttonStyle(.borderless)
                                .help("Reset to inherit Code Studio route")
                            }
                        }

                        ForEach(Array(archon.config.fallbackRoutes.enumerated()), id: \.element.id) { idx, fb in
                            HStack {
                                Text("Fallback \(idx + 1)")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.textMuted)
                                    .frame(width: 72, alignment: .leading)

                                Button {
                                    editingFallbackIndex = idx
                                } label: {
                                    HStack {
                                        Text(fb.label)
                                            .font(.system(size: 12))
                                            .lineLimit(1)
                                        Spacer()
                                        Image(systemName: "chevron.up.chevron.down")
                                            .font(.system(size: 9))
                                            .foregroundStyle(Theme.textMuted)
                                    }
                                    .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .popover(isPresented: Binding(
                                    get: { editingFallbackIndex == idx },
                                    set: { if !$0 { editingFallbackIndex = nil } }
                                ), arrowEdge: .bottom) {
                                    StudioRoutePickerPopover(
                                        title: "Choose fallback model #\(idx + 1)",
                                        selection: targetFromRef(fb),
                                        onSelect: { target in
                                            let c = target.persistedComponents
                                            archon.updateConfig {
                                                if idx < $0.fallbackRoutes.count {
                                                    $0.fallbackRoutes[idx] = ArchonRouteRef(endpointID: c.endpointID, provider: c.provider, modelID: c.modelID, label: c.label)
                                                }
                                            }
                                        },
                                        onOpenHuggingFaceDownloader: { showHuggingFaceDownloader = true },
                                        dismiss: { editingFallbackIndex = nil }
                                    )
                                    .environment(app)
                                }

                                Button {
                                    archon.updateConfig {
                                        if idx < $0.fallbackRoutes.count {
                                            $0.fallbackRoutes.remove(at: idx)
                                        }
                                    }
                                } label: {
                                    Image(systemName: "minus.circle")
                                        .font(.system(size: 12))
                                        .foregroundStyle(Theme.textMuted)
                                }
                                .buttonStyle(.borderless)
                                .help("Remove fallback")
                            }
                        }

                        if archon.config.fallbackRoutes.count < 3 {
                            Button {
                                addingFallback = true
                            } label: {
                                Label("Add fallback model", systemImage: "plus")
                                    .font(.system(size: 11.5, weight: .medium))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .popover(isPresented: $addingFallback, arrowEdge: .bottom) {
                                StudioRoutePickerPopover(
                                    title: "Add Archon fallback model",
                                    selection: nil,
                                    onSelect: { target in
                                        let c = target.persistedComponents
                                        archon.updateConfig {
                                            let ref = ArchonRouteRef(endpointID: c.endpointID, provider: c.provider, modelID: c.modelID, label: c.label)
                                            if !$0.fallbackRoutes.contains(where: { $0.id == ref.id }) {
                                                $0.fallbackRoutes.append(ref)
                                            }
                                        }
                                    },
                                    onOpenHuggingFaceDownloader: { showHuggingFaceDownloader = true },
                                    dismiss: { addingFallback = false }
                                )
                                .environment(app)
                            }
                        }
                    }
                }

                // Wake-up Schedule
                settingsSection("Wake-up cadence", subtitle: "Archon consumes zero tokens when no watched threads have changed since the last sweep.") {
                    WrappingTagLayout(spacing: 6) {
                        ForEach(intervalPresets, id: \.minutes) { preset in
                            let selected = archon.config.intervalMinutes == preset.minutes
                            Button(preset.label) {
                                archon.updateConfig { $0.intervalMinutes = preset.minutes }
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 12, weight: selected ? .semibold : .regular, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(selected ? Theme.textPrimary : Theme.textSecondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(selected ? accent.opacity(0.14) : Theme.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.tagRadius))
                            .overlay(
                                RoundedRectangle(cornerRadius: Theme.tagRadius)
                                    .strokeBorder(selected ? accent : Theme.hairline, lineWidth: 0.75)
                            )
                        }
                    }
                }

                // Focus Scope
                settingsSection("Focus scope", subtitle: "Choose which coding threads Archon monitors during background sweeps.") {
                    VStack(alignment: .leading, spacing: 10) {
                        Picker("Scope", selection: Binding(
                            get: { archon.config.focusPreset },
                            set: { next in archon.updateConfig { $0.focusPreset = next } }
                        )) {
                            ForEach(ArchonFocusPreset.allCases) { preset in
                                Text(preset.displayName).tag(preset)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()

                        if archon.config.focusPreset == .selectedProjects {
                            let knownProjects = availableProjectEntries
                            if knownProjects.isEmpty {
                                Text("Open one or more project folders in Code Studio to pick specific projects here.")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(Theme.textMuted)
                            } else {
                                WrappingTagLayout(spacing: 6) {
                                    ForEach(knownProjects, id: \.path) { proj in
                                        let included = archon.config.watchedProjectPaths.contains(proj.path)
                                        Button {
                                            archon.updateConfig { cfg in
                                                if let idx = cfg.watchedProjectPaths.firstIndex(of: proj.path) {
                                                    cfg.watchedProjectPaths.remove(at: idx)
                                                } else {
                                                    cfg.watchedProjectPaths.append(proj.path)
                                                }
                                            }
                                        } label: {
                                            HStack(spacing: 4) {
                                                Image(systemName: included ? "checkmark" : "folder")
                                                    .font(.system(size: 10))
                                                Text(proj.name)
                                                    .font(.system(size: 11.5, weight: included ? .medium : .regular))
                                            }
                                            .foregroundStyle(included ? Theme.textPrimary : Theme.textSecondary)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .background(included ? accent.opacity(0.14) : Theme.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.tagRadius))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: Theme.tagRadius)
                                                    .strokeBorder(included ? accent : Theme.hairline, lineWidth: 0.75)
                                            )
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }

                        Toggle("Show quiet inline Delegate suggestion inside Code Studio", isOn: Binding(
                            get: { archon.config.offerInlineDelegate },
                            set: { on in archon.updateConfig { $0.offerInlineDelegate = on } }
                        ))
                        .toggleStyle(.switch)
                        .font(.system(size: 12))
                    }
                }

                // Auto-compaction
                settingsSection("Context compaction", subtitle: "Keeps Archon's long-running thread fast and token-efficient across days of sweeps.") {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("Auto-compact Archon conversation", isOn: Binding(
                            get: { archon.config.autoCompactEnabled },
                            set: { on in archon.updateConfig { $0.autoCompactEnabled = on } }
                        ))
                        .toggleStyle(.switch)
                        .font(.system(size: 12))

                        if archon.config.autoCompactEnabled {
                            HStack {
                                Text("Compact at")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(Theme.textSecondary)
                                Slider(
                                    value: Binding(
                                        get: { Double(archon.config.autoCompactPercent) },
                                        set: { val in archon.updateConfig { $0.autoCompactPercent = Int(val.rounded()) } }
                                    ),
                                    in: 30...95,
                                    step: 5
                                )
                                Text("\(archon.config.autoCompactPercent)%")
                                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                    .monospacedDigit()
                                    .frame(width: 38, alignment: .trailing)
                            }
                        }
                    }
                }

                // Prompt customization
                DisclosureGroup("System & sweep prompts", isExpanded: $showPromptsSection) {
                    VStack(alignment: .leading, spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Role prompt")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(Theme.textSecondary)
                                Spacer()
                                Button("Reset default") {
                                    archon.updateConfig { $0.rolePrompt = ArchonPromptBuilder.defaultRolePrompt }
                                }
                                .buttonStyle(.borderless)
                                .font(.system(size: 11))
                            }
                            TextEditor(text: Binding(
                                get: { archon.config.rolePrompt },
                                set: { text in
                                    archon.updateConfig { $0.rolePrompt = text }
                                }
                            ))
                            .font(.system(size: 11.5, design: .monospaced))
                            .frame(height: 110)
                            .scrollContentBackground(.hidden)
                            .padding(6)
                            .background(Theme.codeBackground, in: RoundedRectangle(cornerRadius: Theme.tagRadius))
                            .overlay(RoundedRectangle(cornerRadius: Theme.tagRadius).strokeBorder(Theme.hairline))
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Sweep guidance prompt")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(Theme.textSecondary)
                                Spacer()
                                Button("Reset default") {
                                    archon.updateConfig { $0.pingPrompt = ArchonPromptBuilder.defaultPingPrompt }
                                }
                                .buttonStyle(.borderless)
                                .font(.system(size: 11))
                            }
                            TextEditor(text: Binding(
                                get: { archon.config.pingPrompt },
                                set: { text in
                                    archon.updateConfig { $0.pingPrompt = text }
                                }
                            ))
                            .font(.system(size: 11.5, design: .monospaced))
                            .frame(height: 80)
                            .scrollContentBackground(.hidden)
                            .padding(6)
                            .background(Theme.codeBackground, in: RoundedRectangle(cornerRadius: Theme.tagRadius))
                            .overlay(RoundedRectangle(cornerRadius: Theme.tagRadius).strokeBorder(Theme.hairline))
                        }
                    }
                    .padding(.top, 8)
                }
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .studioCard(padding: Theme.space4)
            }
            .padding(Theme.space5)
        }
    }

    private func settingsSection<Content: View>(
        _ title: String,
        subtitle: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: Theme.space3) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.textSecondary)
            }
            content()
        }
        .studioCard(padding: Theme.space4)
    }

    private var primaryTargetSelection: StudioRouteTarget? {
        archon.config.primaryRoute.flatMap(targetFromRef)
    }

    private func targetFromRef(_ ref: ArchonRouteRef) -> StudioRouteTarget? {
        StudioRouteTarget.fromPersisted(
            endpointID: ref.endpointID,
            provider: ref.provider,
            modelID: ref.modelID,
            label: ref.label
        )
    }

    private var availableProjectEntries: [(name: String, path: String)] {
        var seen = Set<String>()
        var out: [(String, String)] = []
        for b in app.studioStore.recentWorkspaces {
            if seen.insert(b.path).inserted { out.append((b.name, b.path)) }
        }
        for s in archon.watchedSessions {
            if let wp = s.workspacePath, !wp.isEmpty, seen.insert(wp).inserted {
                out.append((s.projectName, wp))
            }
        }
        return out.sorted { $0.0.localizedCaseInsensitiveCompare($1.0) == .orderedAscending }
    }
}

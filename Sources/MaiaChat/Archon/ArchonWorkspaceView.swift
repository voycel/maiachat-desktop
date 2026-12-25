import AppKit
import MaiaCore
import SwiftUI

/// Top-level Studio Graphite Command Center for MaiaChat's Archon v2 Neuro-Symbolic Policy Kernel:
/// - **Command**: 3-Tier Cascade Telemetry Strip, Pending Human Decision Cards (with 1-click "Approve & Compile Auto-Rule"), and Direct Command composer.
/// - **Policies**: Per-Capability Trust Matrix + Compiled Symbolic Policies (`~/.maiachat/policies.json`) with live hit counts and rule builder.
/// - **Receipts**: Immutable Decision Receipt audit trail filterable by Tier 0 / Tier 1 / Tier 2 with exact latency, tokens saved, and mechanical verification evidence.
/// - **Sessions**: Concurrent Local + Cloud coding sessions with 1-click Verify Workspace, Inspect, and Delegate controls.
struct ArchonWorkspaceView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case command = "Command"
        case policies = "Policies"
        case receipts = "Receipts"
        case sessions = "Sessions"

        var id: String { rawValue }
    }

    @Environment(AppModel.self) private var app
    @ViewState private var tierFilter: DecisionTier? = nil
    @ViewState private var newPolicyName = ""
    @ViewState private var newPolicyTool = "run_command"
    @ViewState private var newPolicyCommandPrefix = "swift test"
    @ViewState private var newPolicyPathPrefix = ""
    @ViewState private var newPolicyProject = ""
    @ViewState private var newPolicyGlobalScope = true
    @FocusState private var composerFocused: Bool

    private var archon: ArchonStore { app.archonStore }
    private var accent: Color { archon.accentColor }
    private var selectedTab: Tab {
        get { Tab(rawValue: archon.activeTabRawValue) ?? .command }
        nonmutating set { archon.activeTabRawValue = newValue.rawValue }
    }

    var body: some View {
        @Bindable var bindableArchon = app.archonStore
        VStack(spacing: 0) {
            headerBar
            Divider().overlay(Theme.hairline)

            switch selectedTab {
            case .command:
                commandPane
            case .policies:
                policiesPane
            case .receipts:
                receiptsPane
            case .sessions:
                sessionsPane
            }
        }
        .background(Theme.windowBackground)
        .navigationTitle("Archon")
        .overlay(alignment: .bottom) {
            if !app.broadcastCleanMode {
                NoticeBar(text: $bindableArchon.notice)
                    .padding(.bottom, selectedTab == .command ? 82 : 16)
            }
        }
        .onAppear {
            archon.refreshWatchedSessions()
            archon.markRead()
        }
        .onChange(of: selectedTab) { _, tab in
            if tab == .sessions || tab == .receipts {
                archon.refreshWatchedSessions()
            }
            if tab == .command || tab == .receipts {
                archon.markRead()
            }
        }
    }

    // MARK: - Header Bar

    private var headerBar: some View {
        HStack(spacing: Theme.space3) {
            HStack(spacing: 8) {
                ArchonGlyph(style: archon.config.iconStyle, accent: accent, size: 20)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text("Archon Policy Kernel")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.textPrimary)
                        modeTag
                    }
                    Text(headerSubtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textMuted)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            HStack(spacing: 2) {
                ForEach(Tab.allCases) { tab in
                    tabButton(tab)
                }
            }
            .padding(2)
            .background(Theme.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.chipRadius))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.chipRadius)
                    .strokeBorder(Theme.hairline, lineWidth: 0.75)
            )

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                if archon.isRunning {
                    Button {
                        archon.stopCurrentTurn()
                    } label: {
                        Label("Stop", systemImage: "stop.fill")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                } else {
                    Button {
                        archon.inspectFocusNow()
                    } label: {
                        Label("Inspect Focus", systemImage: "bolt.shield")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Run the 3-Tier Neuro-Symbolic Cascade across stopped or waiting sessions in focus")
                }

                Button {
                    archon.presentingSettings = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Configure Tier 1 / Tier 2 routes, event watch, and verification commands")
            }
        }
        .padding(.horizontal, Theme.space5)
        .padding(.vertical, 10)
        .background(Theme.cardBackground)
    }

    private var modeTag: some View {
        let color: Color = switch archon.config.mode {
        case .paused: Theme.textMuted
        case .supervised: Theme.working
        case .enforced: accent
        }
        return HStack(spacing: 4) {
            StatusDot(color: color, size: 6)
            Text(archon.config.mode.displayName)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(color)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: Theme.tagRadius))
    }

    private var headerSubtitle: String {
        if let status = archon.activityStatus { return status }
        let modeText = archon.config.eventDrivenEnabled ? "Event-driven (<50ms)" : "Manual only"
        let verifyText = archon.config.enableMechanicalVerification ? "Mechanical Verification ON" : "Verification OFF"
        return "\(modeText) · \(verifyText) · \(archon.enabledPoliciesCount) compiled policies"
    }

    private func tabButton(_ tab: Tab) -> some View {
        let active = selectedTab == tab
        let badge: Int = switch tab {
        case .command: archon.openPendingDecisions.count
        case .policies: archon.enabledPoliciesCount
        case .receipts: archon.receipts.count
        case .sessions: archon.watchedSessions.count
        }
        return Button {
            selectedTab = tab
        } label: {
            HStack(spacing: 5) {
                Text(tab.rawValue)
                    .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                if badge > 0 {
                    Text("\(badge)")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(active ? accent : Theme.textMuted)
                }
            }
            .foregroundStyle(active ? Theme.textPrimary : Theme.textSecondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(active ? Theme.cardBackground : .clear, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
    }

    // MARK: - 1. Command Pane (Cascade HUD + Pending Decisions + Direct Command)

    private var commandPane: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.space4) {
                    cascadeTelemetryStrip

                    if let err = archon.error {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(Theme.danger)
                            Text(err)
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.danger)
                            Spacer()
                            Button("Dismiss") { archon.error = nil }
                                .buttonStyle(.plain)
                                .font(.system(size: 11))
                        }
                        .padding(10)
                        .background(Theme.danger.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.controlRadius))
                    }

                    if !archon.openPendingDecisions.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Pending Decisions (\(archon.openPendingDecisions.count))")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Theme.textSecondary)
                            ForEach(archon.openPendingDecisions) { decision in
                                pendingDecisionCard(decision)
                            }
                        }
                    }

                    if archon.commandMessages.isEmpty && archon.openPendingDecisions.isEmpty && !archon.isRunning {
                        emptyCommandOverview
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(archon.commandMessages) { msg in
                                commandMessageCard(msg)
                            }
                            if archon.isRunning {
                                liveKernelActivityCard
                            }
                        }
                    }
                }
                .padding(Theme.space5)
                .frame(maxWidth: 920, alignment: .leading)
                .frame(maxWidth: .infinity)
            }

            Divider().overlay(Theme.hairline)
            commandComposer
        }
    }

    private var cascadeTelemetryStrip: some View {
        HStack(spacing: 10) {
            telemetryStatCard(
                title: "Tier 0 Symbolic",
                value: "\(archon.stats.tier0Decisions)",
                detail: "\(archon.stats.tier0RatioPercent)% zero-token",
                tint: Theme.done
            )
            telemetryStatCard(
                title: "Tier 1 / Tier 2",
                value: "\(archon.stats.tier1Decisions) / \(archon.stats.tier2Decisions)",
                detail: "Fast local · Deep steer",
                tint: accent
            )
            telemetryStatCard(
                title: "Tokens Saved",
                value: formatCompactCount(archon.stats.estimatedTokensSaved),
                detail: "\(formatCompactCount(archon.stats.totalTokensUsed)) used",
                tint: Theme.done
            )
            telemetryStatCard(
                title: "Verifications",
                value: "\(archon.stats.verificationsPassed) pass",
                detail: "\(archon.stats.falseCompletionsCaught) bugs caught",
                tint: archon.stats.falseCompletionsCaught > 0 ? Theme.working : Theme.textSecondary
            )
        }
    }

    private func telemetryStatCard(title: String, value: String, detail: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Theme.textMuted)
            Text(value)
                .font(.system(size: 16, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(tint)
            Text(detail)
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.controlRadius))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.controlRadius)
                .strokeBorder(Theme.hairline, lineWidth: 1)
        )
    }

    private func pendingDecisionCard(_ decision: PendingHumanDecision) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(decision.proposedByTier.compactTag)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
                Text(decision.capability.displayName)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                Text(decision.projectName)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(Theme.textMuted)
            }

            Text(decision.title)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)

            Text(decision.rationale)
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
                .textSelection(.enabled)

            if let v = decision.verification {
                verificationBadgeView(v)
            }

            HStack(spacing: 8) {
                if let compiled = decision.compilablePolicy {
                    Button {
                        archon.resolvePendingDecision(decision.id, approve: true, compileAutoRule: true)
                    } label: {
                        Label("Approve & Compile Auto-Rule", systemImage: "bolt.badge.checkmark")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))
                    .help("Approves now and compiles `\(compiled.name)` into ~/.maiachat/policies.json so future matches run at Tier 0 (0 tokens)")
                }

                Button("Approve Once") {
                    archon.resolvePendingDecision(decision.id, approve: true, compileAutoRule: false)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Deny", role: .destructive) {
                    archon.resolvePendingDecision(decision.id, approve: false, compileAutoRule: false)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(14)
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.controlRadius))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.controlRadius)
                .strokeBorder(Theme.working.opacity(0.42), lineWidth: 1)
        )
    }

    private var emptyCommandOverview: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Event-Driven Neuro-Symbolic Supervision")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
            Text("Archon wakes instantly (<50ms) when a coding session requests tool approval, hits a transient error, or finishes work. Routine checks run deterministically at Tier 0 (0 tokens), ambiguous stops triage via your fast local Tier-1 model, and complex steering escalates to your Tier-2 Local, Subscription, Cloud, or Colab model.")
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button("Inspect Focus Sessions") {
                    archon.inspectFocusNow()
                }
                .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))

                Button("Configure Policies & Trust Matrix") {
                    selectedTab = .policies
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Model Routes & Settings…") {
                    archon.presentingSettings = true
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.controlRadius))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.controlRadius)
                .strokeBorder(Theme.hairline, lineWidth: 1)
        )
    }

    private func commandMessageCard(_ msg: ArchonCommandMessage) -> some View {
        let isUser = msg.role == .user
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(isUser ? "You" : "Archon Kernel")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(isUser ? Theme.textPrimary : accent)
                if let tier = msg.tier {
                    Text(tier.compactTag)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Theme.textMuted)
                }
                if let route = msg.routeLabel {
                    Text("· \(route)")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.textMuted)
                }
                Spacer()
                Text(msg.createdAt.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Theme.textMuted)
            }
            Text(msg.content)
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.textPrimary)
                .textSelection(.enabled)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isUser ? Theme.raisedBackground : Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.controlRadius))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.controlRadius)
                .strokeBorder(isUser ? Theme.hairline : accent.opacity(0.24), lineWidth: 0.75)
        )
    }

    private var liveKernelActivityCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(archon.activityStatus ?? "Evaluating…")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(accent)
                if let route = archon.activeRouteLabel {
                    Text("· \(route)")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textMuted)
                }
            }
            if !archon.streamingText.isEmpty {
                Text(archon.streamingText)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.textPrimary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.controlRadius))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.controlRadius)
                .strokeBorder(accent.opacity(0.35), lineWidth: 1)
        )
    }

    private var commandComposer: some View {
        @Bindable var bindableArchon = app.archonStore
        return HStack(spacing: 10) {
            TextField("Issue a command across watched coding sessions (e.g. \"Verify all idle repos and unblock safe failures\")…", text: $bindableArchon.draft)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($composerFocused)
                .onSubmit {
                    archon.sendCommand()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Theme.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.controlRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.controlRadius)
                        .strokeBorder(Theme.hairline, lineWidth: 1)
                )

            Button {
                archon.sendCommand()
            } label: {
                Label("Run", systemImage: "paperplane.fill")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(StudioPrimaryButtonStyle(controlSize: .regular))
            .disabled(archon.isRunning || archon.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.horizontal, Theme.space5)
        .padding(.vertical, 12)
        .background(Theme.cardBackground)
    }

    // MARK: - 2. Policies Pane (Per-Capability Trust Matrix + Compiled Symbolic Policies)

    private var policiesPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.space5) {
                // Trust Matrix
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Per-Capability Trust Matrix")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Theme.textPrimary)
                            Text("Grant autonomy independently per risk class. Destructive, secret, and GUI actions remain permanently hard-locked.")
                                .font(.system(size: 11.5))
                                .foregroundStyle(Theme.textMuted)
                        }
                        Spacer()
                        Text(archon.portablePoliciesPathDisplay)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(Theme.textMuted)
                    }

                    ForEach(ArchonCapability.allCases) { cap in
                        trustMatrixRow(cap)
                    }
                }
                .padding(16)
                .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.controlRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.controlRadius)
                        .strokeBorder(Theme.hairline, lineWidth: 1)
                )

                // Compiled Policy Builder
                VStack(alignment: .leading, spacing: 10) {
                    Text("Compile New Tier-0 Symbolic Policy")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)

                    HStack(spacing: 8) {
                        TextField("Policy name (e.g. Allow swift test)", text: $newPolicyName)
                            .textFieldStyle(.roundedBorder)
                        TextField("Tool (e.g. run_command)", text: $newPolicyTool)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 150)
                        TextField("Command prefix (e.g. swift test)", text: $newPolicyCommandPrefix)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 180)
                    }
                    HStack(spacing: 8) {
                        Toggle("Global scope", isOn: $newPolicyGlobalScope)
                            .toggleStyle(.checkbox)
                            .font(.system(size: 11.5))
                        if !newPolicyGlobalScope {
                            TextField("Project name", text: $newPolicyProject)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 160)
                        }
                        TextField("Optional path prefix (e.g. Sources/)", text: $newPolicyPathPrefix)
                            .textFieldStyle(.roundedBorder)
                        Spacer()
                        Button("Compile Policy") {
                            let scope: PolicyScope = newPolicyGlobalScope || newPolicyProject.trimmingCharacters(in: .whitespaces).isEmpty
                                ? .global
                                : .project(newPolicyProject.trimmingCharacters(in: .whitespaces))
                            archon.addManualPolicy(
                                name: newPolicyName,
                                scope: scope,
                                trigger: .toolApproval,
                                toolName: newPolicyTool,
                                commandPrefix: newPolicyCommandPrefix,
                                pathPrefix: newPolicyPathPrefix,
                                effect: .allowTool(note: "User-compiled Tier-0 rule")
                            )
                            newPolicyName = ""
                        }
                        .buttonStyle(StudioPrimaryButtonStyle(controlSize: .small))
                        .disabled(newPolicyName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .padding(16)
                .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.controlRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.controlRadius)
                        .strokeBorder(Theme.hairline, lineWidth: 1)
                )

                // Existing compiled policies
                VStack(alignment: .leading, spacing: 8) {
                    Text("Compiled Policies (\(archon.policies.count))")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)

                    if archon.policies.isEmpty {
                        Text("No compiled rules yet. Approve any pending action with \"Approve & Compile Auto-Rule\" or compile one above.")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textMuted)
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.controlRadius))
                    } else {
                        ForEach(archon.policies) { rule in
                            compiledPolicyRow(rule)
                        }
                    }
                }
            }
            .padding(Theme.space5)
            .frame(maxWidth: 960, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    private func trustMatrixRow(_ cap: ArchonCapability) -> some View {
        let entry = archon.trustMatrix.entry(for: cap)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(cap.displayName)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                    if entry.cleanApprovals > 0 {
                        Text("\(entry.cleanApprovals) ok")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(Theme.done)
                    }
                }
                Text(cap.description)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textMuted)
            }
            Spacer()
            if cap.isPermanentlyLocked {
                Label("Hard Locked", systemImage: "lock.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.danger)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Theme.danger.opacity(0.10), in: RoundedRectangle(cornerRadius: 6))
            } else {
                Picker("", selection: Binding(
                    get: { entry.level },
                    set: { archon.setCapabilityTrust($0, for: cap) }
                )) {
                    Text("Always Ask").tag(CapabilityTrustLevel.alwaysAsk)
                    Text("Ask First").tag(CapabilityTrustLevel.askFirst)
                    Text("Autonomous").tag(CapabilityTrustLevel.autonomous)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 240)
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 10)
        .background(Theme.raisedBackground.opacity(0.6), in: RoundedRectangle(cornerRadius: Theme.chipRadius))
    }

    private func compiledPolicyRow(_ rule: CompiledPolicyRule) -> some View {
        HStack(spacing: 10) {
            Toggle("", isOn: Binding(
                get: { rule.enabled },
                set: { _ in archon.togglePolicyEnabled(rule.id) }
            ))
            .toggleStyle(.switch)
            .labelsHidden()
            .controlSize(.mini)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(rule.name)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(rule.enabled ? Theme.textPrimary : Theme.textMuted)
                    Text(rule.scope.displayLabel)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(accent)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
                }
                Text("\(rule.trigger.displayName) · \(rule.effect.summary)")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary)
            }

            Spacer()

            Text("\(rule.hitCount) hits")
                .font(.system(size: 10.5, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(Theme.textMuted)

            Button {
                archon.deletePolicy(rule.id)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textMuted)
            }
            .buttonStyle(.plain)
        }
        .padding(10)
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.controlRadius))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.controlRadius)
                .strokeBorder(Theme.hairline, lineWidth: 0.75)
        )
    }

    // MARK: - 3. Receipts Pane (Immutable Decision Audit Trail)

    private var receiptsPane: some View {
        let filtered = archon.receipts.filter { tierFilter == nil || $0.tier == tierFilter }
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                filterChip("All (\(archon.receipts.count))", active: tierFilter == nil) { tierFilter = nil }
                ForEach(DecisionTier.allCases) { tier in
                    let count = archon.receipts.count { $0.tier == tier }
                    filterChip("\(tier.compactTag) (\(count))", active: tierFilter == tier) { tierFilter = tier }
                }
                Spacer()
                Text("Append-only audit ledger: archon-decisions.jsonl")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(Theme.textMuted)
            }
            .padding(.horizontal, Theme.space5)
            .padding(.vertical, 10)
            .background(Theme.cardBackground)

            Divider().overlay(Theme.hairline)

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if filtered.isEmpty {
                        Text("No Decision Receipts recorded for this filter yet.")
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.textMuted)
                            .padding(24)
                    } else {
                        ForEach(filtered) { receipt in
                            receiptCard(receipt)
                        }
                    }
                }
                .padding(Theme.space5)
                .frame(maxWidth: 960, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func receiptCard(_ r: IncidentDecision) -> some View {
        let tierColor: Color = switch r.tier {
        case .tier0Symbolic: Theme.done
        case .tier1FastTriage: accent
        case .tier2DeepSteer: Theme.working
        }
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(r.tier.compactTag)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(tierColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(tierColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))

                Text(r.outcome.displayName)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)

                Text("· \(r.projectName) / \(r.sessionTitle)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)

                Spacer()

                Text("\(r.latencyMs)ms · \(r.tokensUsed) tok")
                    .font(.system(size: 10.5, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textMuted)

                Text(r.timestamp.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(Theme.textMuted)
            }

            Text(r.actionSummary)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Theme.textPrimary)

            Text(r.rationale)
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.textSecondary)

            if let v = r.verification {
                verificationBadgeView(v)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.controlRadius))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.controlRadius)
                .strokeBorder(Theme.hairline, lineWidth: 0.75)
        )
    }

    private func verificationBadgeView(_ v: VerificationReceipt) -> some View {
        HStack(spacing: 8) {
            Image(systemName: v.passed ? "checkmark.seal.fill" : "xmark.octagon.fill")
                .foregroundStyle(v.passed ? Theme.done : Theme.danger)
            Text("`\(v.command)` · exit \(v.exitCode) · \(v.durationMs)ms · \(v.changedFileCount) changed file(s)")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background((v.passed ? Theme.done : Theme.danger).opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
    }

    // MARK: - 4. Sessions Pane (Concurrent Local + Cloud Sessions)

    private var sessionsPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if archon.watchedSessions.isEmpty {
                    Text("No active or saved coding sessions yet. Open Code Studio to start a session.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.textMuted)
                        .padding(24)
                } else {
                    ForEach(archon.watchedSessions) { session in
                        sessionRow(session)
                    }
                }
            }
            .padding(Theme.space5)
            .frame(maxWidth: 960, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    private func sessionRow(_ s: WatchedSessionSnapshot) -> some View {
        HStack(spacing: 12) {
            StatusDot(
                color: s.status == .running ? Theme.done : (s.status == .waitingApproval || s.status == .failed ? Theme.working : Theme.textMuted),
                size: 7
            )
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(s.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    Text(s.projectName)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(Theme.textMuted)
                    if let branch = s.gitBranch, !branch.isEmpty {
                        Text(branch)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(accent)
                    }
                }
                Text("\(s.status.rawValue) · \(s.modelLabel ?? "Default route")")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            if s.workspacePath != nil {
                Button("Verify") {
                    archon.verifyWorkspace(sessionID: s.id)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(archon.isRunning)
                .help("Run Mechanical Verification Gate (git + safe build/test check) at Tier 0")
            }
            Button("Delegate") {
                archon.delegateSession(s.id)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(archon.isRunning || s.status == .running)
        }
        .padding(12)
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.controlRadius))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.controlRadius)
                .strokeBorder(Theme.hairline, lineWidth: 0.75)
        )
    }

    private func filterChip(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.system(size: 11, weight: active ? .semibold : .medium))
            .foregroundStyle(active ? accent : Theme.textSecondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(active ? accent.opacity(0.14) : Theme.raisedBackground, in: RoundedRectangle(cornerRadius: 6))
            .buttonStyle(.plain)
    }

    private func formatCompactCount(_ n: Int) -> String {
        if n >= 1_000_000 { return String(format: "%.1fM", Double(n) / 1_000_000.0) }
        if n >= 1_000 { return String(format: "%.1fK", Double(n) / 1_000.0) }
        return "\(n)"
    }
}

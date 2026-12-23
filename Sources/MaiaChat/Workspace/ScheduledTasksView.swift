import AppKit
import MaiaCore
import SwiftUI

/// Right Utility Dock `Schedules` tab for managing recurring local MaiaChat automations.
struct ScheduledTasksView: View {
    let tasks: [ScheduledTask]
    let runningTaskIDs: Set<UUID>
    let currentWorkspacePath: String?
    let onToggleEnabled: (UUID, Bool) -> Void
    let onRunNow: (UUID) -> Void
    let onSaveTask: (ScheduledTask) -> Void
    let onDeleteTask: (UUID) -> Void
    let onAddStarterTemplate: () -> Void

    @Environment(\.studioPalette) private var palette
    @ViewState private var editingTask: ScheduledTask?
    @ViewState private var showingNewSheet = false

    private var hasEbayStarterTemplate: Bool {
        tasks.contains { $0.name.localizedCaseInsensitiveContains("eBay GPU Deal Check") }
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().overlay(palette.hairline)

            if tasks.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Theme.space2) {
                        ForEach(tasks) { task in
                            ScheduledTaskRowCard(
                                task: task,
                                isRunning: runningTaskIDs.contains(task.id) || task.lastStatus == .running,
                                onToggleEnabled: { enabled in
                                    onToggleEnabled(task.id, enabled)
                                },
                                onRunNow: {
                                    onRunNow(task.id)
                                },
                                onEdit: {
                                    editingTask = task
                                },
                                onDelete: {
                                    onDeleteTask(task.id)
                                }
                            )
                        }

                        if !hasEbayStarterTemplate {
                            starterTemplateBanner
                        }
                    }
                    .padding(Theme.space3)
                }
            }
        }
        .background(palette.sidebarBackground)
        .sheet(isPresented: $showingNewSheet) {
            ScheduledTaskEditorSheet(
                existingTask: nil,
                defaultWorkspacePath: currentWorkspacePath ?? "",
                onSave: { newTask in
                    onSaveTask(newTask)
                    showingNewSheet = false
                },
                onCancel: {
                    showingNewSheet = false
                }
            )
        }
        .sheet(item: $editingTask) { task in
            ScheduledTaskEditorSheet(
                existingTask: task,
                defaultWorkspacePath: currentWorkspacePath ?? "",
                onSave: { updated in
                    onSaveTask(updated)
                    editingTask = nil
                },
                onCancel: {
                    editingTask = nil
                }
            )
        }
    }

    private var headerBar: some View {
        HStack(spacing: Theme.space2) {
            Text("Scheduled tasks")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(palette.textPrimary)

            if !tasks.isEmpty {
                let enabledCount = tasks.filter(\.isEnabled).count
                Text("\(enabledCount)/\(tasks.count) active")
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(palette.textMuted)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(palette.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.tagRadius))
            }

            Spacer(minLength: 4)

            Button {
                showingNewSheet = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .semibold))
                    Text("New Schedule")
                        .font(.system(size: 11, weight: .medium))
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(palette.accent)
            .controlSize(.mini)
        }
        .padding(.horizontal, Theme.space3)
        .padding(.vertical, 8)
        .background(palette.cardBackground)
    }

    private var emptyState: some View {
        VStack(spacing: Theme.space3) {
            Spacer()

            Image(systemName: "calendar.badge.clock")
                .font(.system(size: 22))
                .foregroundStyle(palette.textMuted)

            VStack(spacing: 4) {
                Text("No scheduled tasks")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(palette.textPrimary)

                Text("Run local prompts on an hourly or daily cadence while MaiaChat stays open.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 260)
            }

            VStack(spacing: Theme.space2) {
                Button("New Schedule") {
                    showingNewSheet = true
                }
                .buttonStyle(.borderedProminent)
                .tint(palette.accent)
                .controlSize(.small)

                Button {
                    onAddStarterTemplate()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "clock")
                            .font(.system(size: 11))
                        Text("eBay GPU Deal Check — Every 2 hours")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Adds a disabled starter schedule you can inspect, edit, or run immediately")
            }

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(Theme.space4)
    }

    private var starterTemplateBanner: some View {
        HStack(spacing: Theme.space2) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Starter template")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.textPrimary)
                Text("eBay GPU Deal Check — Every 2 hours (disabled)")
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button("Add") {
                onAddStarterTemplate()
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
        }
        .studioCard(
            padding: Theme.space2,
            cornerRadius: Theme.controlRadius,
            background: palette.cardBackground,
            border: palette.hairline
        )
    }
}

private struct ScheduledTaskRowCard: View {
    let task: ScheduledTask
    let isRunning: Bool
    let onToggleEnabled: (Bool) -> Void
    let onRunNow: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    @Environment(\.studioPalette) private var palette
    @ViewState private var expanded = false

    private var statusColor: Color {
        if isRunning { return palette.working }
        switch task.lastStatus {
        case .idle: return palette.textMuted
        case .running: return palette.working
        case .succeeded: return palette.done
        case .failed: return palette.danger
        }
    }

    private var statusLabel: String {
        isRunning ? "Running" : task.lastStatus.displayLabel
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space2) {
            HStack(alignment: .center, spacing: Theme.space2) {
                StatusDot(color: statusColor, size: 7)

                Text(task.name)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                Toggle("", isOn: Binding(
                    get: { task.isEnabled },
                    set: { onToggleEnabled($0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .help(task.isEnabled ? "Pause schedule" : "Enable schedule")
            }

            HStack(spacing: 6) {
                StudioTag(
                    text: task.schedule.displayLabel,
                    foreground: palette.textSecondary,
                    background: palette.raisedBackground,
                    border: palette.hairline
                )
                .fixedSize()

                if task.allowComputerControl {
                    StudioTag(
                        text: "Computer Control",
                        foreground: palette.accentInk,
                        background: palette.accentSubtle,
                        border: palette.accent.opacity(0.30)
                    )
                    .fixedSize()
                }

                Spacer(minLength: 4)

                Text(statusLabel)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(statusColor)
            }

            Text(task.prompt)
                .font(.system(size: 11))
                .foregroundStyle(palette.textSecondary)
                .lineLimit(expanded ? 6 : 2)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: Theme.space2) {
                if let nextRun = task.nextRunAt, task.isEnabled {
                    Text("Next \(formattedTimestamp(nextRun))")
                        .font(.system(size: 10.5, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(palette.textMuted)
                } else {
                    Text(task.isEnabled ? "Pending" : "Paused")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(palette.textMuted)
                }

                if let lastRun = task.lastRunAt {
                    Text("·")
                        .foregroundStyle(palette.textMuted)
                    Text("Last \(formattedTimestamp(lastRun))")
                        .font(.system(size: 10.5, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(palette.textMuted)
                }

                Spacer(minLength: 0)
            }

            if let summary = task.lastSummary, !summary.isEmpty {
                Text(summary)
                    .font(.system(size: 10.5))
                    .foregroundStyle(task.lastStatus == .failed ? palette.danger : palette.textSecondary)
                    .lineLimit(expanded ? 4 : 1)
            }

            HStack(spacing: 6) {
                Button {
                    onRunNow()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isRunning ? "hourglass" : "play.fill")
                            .font(.system(size: 9.5))
                        Text(isRunning ? "Running" : "Run Now")
                            .font(.system(size: 11, weight: .medium))
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(isRunning)

                Button("Edit") {
                    onEdit()
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                Button {
                    withAnimation(.easeOut(duration: 0.14)) { expanded.toggle() }
                } label: {
                    HStack(spacing: 3) {
                        Text("History (\(task.runHistory.count))")
                            .font(.system(size: 10.5, design: .monospaced))
                            .monospacedDigit()
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 8.5, weight: .medium))
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(palette.textSecondary)

                Spacer(minLength: 4)

                Button(role: .destructive) {
                    onDelete()
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 10.5))
                }
                .buttonStyle(.plain)
                .foregroundStyle(palette.textMuted)
                .help("Delete schedule")
            }

            if expanded {
                Divider().overlay(palette.hairline)
                historySection
            }
        }
        .studioCard(
            padding: Theme.space3,
            cornerRadius: Theme.controlRadius,
            background: palette.cardBackground,
            border: palette.hairline
        )
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !task.workspacePath.isEmpty {
                HStack(spacing: 4) {
                    Image(systemName: "folder")
                        .font(.system(size: 10))
                        .foregroundStyle(palette.textMuted)
                    Text(URL(fileURLWithPath: task.workspacePath).lastPathComponent)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)
                }
            }

            if task.runHistory.isEmpty {
                Text("No runs recorded yet")
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.textMuted)
            } else {
                ForEach(task.runHistory) { run in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            StatusDot(
                                color: run.status == .succeeded ? palette.done : palette.danger,
                                size: 5
                            )
                            Text(formattedTimestamp(run.finishedAt))
                                .font(.system(size: 10, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(palette.textSecondary)
                            Spacer(minLength: 4)
                            Text(String(format: "%.1fs", run.durationSeconds))
                                .font(.system(size: 10, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(palette.textMuted)
                        }
                        Text(run.errorMessage ?? run.summary)
                            .font(.system(size: 10.5))
                            .foregroundStyle(run.status == .failed ? palette.danger : palette.textSecondary)
                            .lineLimit(2)
                    }
                    .padding(.vertical, 4)
                    .padding(.horizontal, 8)
                    .background(palette.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.tagRadius))
                }
            }
        }
    }

    private func formattedTimestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        if !Calendar.current.isDateInToday(date) {
            formatter.dateFormat = "MMM d HH:mm"
        }
        return formatter.string(from: date)
    }
}

private enum SchedulePresetKind: String, CaseIterable, Identifiable {
    case every1Hour = "Every 1 hour"
    case every2Hours = "Every 2 hours"
    case every6Hours = "Every 6 hours"
    case daily = "Daily"
    case customMinutes = "Custom minutes"

    var id: String { rawValue }
}

private struct ScheduledTaskEditorSheet: View {
    let existingTask: ScheduledTask?
    let defaultWorkspacePath: String
    let onSave: (ScheduledTask) -> Void
    let onCancel: () -> Void

    @Environment(\.studioPalette) private var palette
    @ViewState private var name: String
    @ViewState private var prompt: String
    @ViewState private var workspacePath: String
    @ViewState private var preset: SchedulePresetKind
    @ViewState private var customMinutes: Int
    @ViewState private var dailyHour: Int
    @ViewState private var dailyMinute: Int
    @ViewState private var isEnabled: Bool
    @ViewState private var allowComputerControl: Bool

    init(
        existingTask: ScheduledTask?,
        defaultWorkspacePath: String,
        onSave: @escaping (ScheduledTask) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.existingTask = existingTask
        self.defaultWorkspacePath = defaultWorkspacePath
        self.onSave = onSave
        self.onCancel = onCancel

        _name = ViewState(initialValue: existingTask?.name ?? "")
        _prompt = ViewState(initialValue: existingTask?.prompt ?? "")
        _workspacePath = ViewState(initialValue: existingTask?.workspacePath ?? defaultWorkspacePath)
        _isEnabled = ViewState(initialValue: existingTask?.isEnabled ?? true)
        _allowComputerControl = ViewState(initialValue: existingTask?.allowComputerControl ?? false)

        switch existingTask?.schedule {
        case .everyHours(1):
            _preset = ViewState(initialValue: .every1Hour)
            _customMinutes = ViewState(initialValue: 30)
            _dailyHour = ViewState(initialValue: 9)
            _dailyMinute = ViewState(initialValue: 0)
        case .everyHours(2):
            _preset = ViewState(initialValue: .every2Hours)
            _customMinutes = ViewState(initialValue: 30)
            _dailyHour = ViewState(initialValue: 9)
            _dailyMinute = ViewState(initialValue: 0)
        case .everyHours(6):
            _preset = ViewState(initialValue: .every6Hours)
            _customMinutes = ViewState(initialValue: 30)
            _dailyHour = ViewState(initialValue: 9)
            _dailyMinute = ViewState(initialValue: 0)
        case .everyHours(let h):
            _preset = ViewState(initialValue: .customMinutes)
            _customMinutes = ViewState(initialValue: max(1, h * 60))
            _dailyHour = ViewState(initialValue: 9)
            _dailyMinute = ViewState(initialValue: 0)
        case .everyMinutes(let m):
            _preset = ViewState(initialValue: .customMinutes)
            _customMinutes = ViewState(initialValue: max(1, m))
            _dailyHour = ViewState(initialValue: 9)
            _dailyMinute = ViewState(initialValue: 0)
        case .daily(let h, let m):
            _preset = ViewState(initialValue: .daily)
            _customMinutes = ViewState(initialValue: 30)
            _dailyHour = ViewState(initialValue: h)
            _dailyMinute = ViewState(initialValue: m)
        case nil:
            _preset = ViewState(initialValue: .every2Hours)
            _customMinutes = ViewState(initialValue: 30)
            _dailyHour = ViewState(initialValue: 9)
            _dailyMinute = ViewState(initialValue: 0)
        }
    }

    private var builtSchedule: TaskSchedule {
        switch preset {
        case .every1Hour: .everyHours(1)
        case .every2Hours: .everyHours(2)
        case .every6Hours: .everyHours(6)
        case .daily: .daily(hour: dailyHour, minute: dailyMinute)
        case .customMinutes: .everyMinutes(max(1, customMinutes))
        }
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space3) {
            HStack {
                Text(existingTask == nil ? "New scheduled task" : "Edit scheduled task")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(palette.textPrimary)
                Spacer()
                Text(builtSchedule.displayLabel)
                    .font(.system(size: 11, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(palette.textMuted)
            }

            Divider().overlay(palette.hairline)

            VStack(alignment: .leading, spacing: Theme.space2) {
                Text("Name")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(palette.textSecondary)
                TextField("Daily repo health check", text: $name)
                    .textFieldStyle(.roundedBorder)
            }

            VStack(alignment: .leading, spacing: Theme.space2) {
                Text("Schedule")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(palette.textSecondary)

                Picker("Cadence", selection: $preset) {
                    ForEach(SchedulePresetKind.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)

                if preset == .customMinutes {
                    Stepper(value: $customMinutes, in: 1...1440, step: 5) {
                        Text("Interval: \(customMinutes) minutes")
                            .font(.system(size: 11.5, design: .monospaced))
                            .monospacedDigit()
                    }
                } else if preset == .daily {
                    HStack(spacing: Theme.space3) {
                        Stepper(value: $dailyHour, in: 0...23) {
                            Text(String(format: "Hour %02d", dailyHour))
                                .font(.system(size: 11.5, design: .monospaced))
                                .monospacedDigit()
                        }
                        Stepper(value: $dailyMinute, in: 0...59, step: 5) {
                            Text(String(format: "Minute %02d", dailyMinute))
                                .font(.system(size: 11.5, design: .monospaced))
                                .monospacedDigit()
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: Theme.space2) {
                Text("Prompt")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(palette.textSecondary)

                TextEditor(text: $prompt)
                    .font(.system(size: 12))
                    .frame(height: 96)
                    .padding(4)
                    .background(palette.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.controlRadius))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.controlRadius)
                            .strokeBorder(palette.hairline, lineWidth: 1)
                    )
            }

            VStack(alignment: .leading, spacing: Theme.space2) {
                Text("Workspace folder")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(palette.textSecondary)

                HStack(spacing: Theme.space2) {
                    PrivateTextField(title: "Current active workspace", text: $workspacePath)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5, design: .monospaced))

                    Button("Browse") {
                        pickWorkspaceFolder()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Toggle("Allow Computer Control (mouse & keyboard)", isOn: $allowComputerControl)
                    .font(.system(size: 12))
                Text("Respects ComputerUseSafetyGuard scope and Panic-Stop (⌃⌥⎋).")
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.textMuted)

                Toggle("Schedule enabled", isOn: $isEnabled)
                    .font(.system(size: 12))
            }

            Divider().overlay(palette.hairline)

            HStack {
                Button("Cancel") {
                    onCancel()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button(existingTask == nil ? "Create Schedule" : "Save Changes") {
                    let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
                    let resolvedWorkspace = workspacePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? defaultWorkspacePath
                        : workspacePath.trimmingCharacters(in: .whitespacesAndNewlines)
                    let now = Date()
                    let task = ScheduledTask(
                        id: existingTask?.id ?? UUID(),
                        name: trimmedName,
                        prompt: trimmedPrompt,
                        workspacePath: resolvedWorkspace,
                        schedule: builtSchedule,
                        isEnabled: isEnabled,
                        allowComputerControl: allowComputerControl,
                        createdAt: existingTask?.createdAt ?? now,
                        lastRunAt: existingTask?.lastRunAt,
                        nextRunAt: isEnabled ? builtSchedule.nextFireDate(after: now) : nil,
                        lastStatus: existingTask?.lastStatus ?? .idle,
                        lastSummary: existingTask?.lastSummary,
                        runHistory: existingTask?.runHistory ?? []
                    )
                    onSave(task)
                }
                .buttonStyle(.borderedProminent)
                .tint(palette.accent)
                .disabled(!canSave)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(Theme.space4)
        .frame(width: 460)
        .background(palette.sidebarBackground)
    }

    private func pickWorkspaceFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Select"
        if panel.runModal() == .OK, let url = panel.url {
            workspacePath = url.path
        }
    }
}

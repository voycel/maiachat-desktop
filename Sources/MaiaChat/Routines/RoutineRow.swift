import MaiaCore
import SwiftUI

/// A routine: its schedule, next and last run, a pause switch, Run Now, Edit, and Delete.
struct RoutineRow: View {
    let routine: Routine
    @Environment(AppModel.self) private var app
    @ViewState private var running = false
    @ViewState private var enabled = true
    @ViewState private var editing = false
    @ViewState private var confirmingDelete = false

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(routine.name).font(.headline)
                Text(Schedule.describe(routine.cron)).foregroundStyle(.secondary)
                Text(routine.enabled ? "Next: \(RelativeDate.ahead(routine.nextRunAt))" : "Paused").font(.callout)
                if let error = routine.lastError {
                    Text("Last run failed: \(error)").font(.callout).foregroundStyle(.red).lineLimit(2)
                } else if let output = routine.lastOutput {
                    Text("Last result (\(RelativeDate.past(routine.lastRunAt))): \(output.trimmingCharacters(in: .whitespacesAndNewlines))")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .textSelection(.enabled)
                } else if routine.lastRunAt == nil {
                    Text("Hasn't run yet").font(.callout).foregroundStyle(.secondary)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 8) {
                Toggle(routine.enabled ? "Pause \(routine.name)" : "Resume \(routine.name)", isOn: $enabled)
                    .toggleStyle(.switch)
                    .labelsHidden()
                HStack(spacing: 6) {
                    Button(running ? "Running…" : "Run Now", systemImage: "play.fill") { run() }
                        .disabled(running || app.offline)
                    Button("Edit", systemImage: "pencil") { editing = true }
                        .labelStyle(.iconOnly)
                        .help("Edit routine")
                    Button("Delete", systemImage: "trash", role: .destructive) { confirmingDelete = true }
                        .labelStyle(.iconOnly)
                        .help("Delete routine")
                }
            }
        }
        .padding(.vertical, 6)
        .onAppear { enabled = routine.enabled }
        .onChange(of: routine.enabled) { _, value in enabled = value }
        .onChange(of: enabled) { _, value in
            guard value != routine.enabled else { return }
            Task { await app.setEnabled(routine, value) }
        }
        .sheet(isPresented: $editing) { NewRoutineSheet(editing: routine) }
        .confirmationDialog("Delete \(routine.name)?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete Routine", role: .destructive) { Task { await app.deleteRoutine(routine) } }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func run() {
        running = true
        Task {
            app.message = await app.runNow(routine)
            running = false
        }
    }
}

import MaiaCore
import SwiftUI

/// Create or edit a routine: name, prompt, schedule, and model in the user's time zone.
struct NewRoutineSheet: View {
    var editing: Routine? = nil
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @ViewState private var name = ""
    @ViewState private var prompt = ""
    @ViewState private var repeatOption = RepeatOption.daily
    @ViewState private var time = Calendar.current.date(bySettingHour: 7, minute: 30, second: 0, of: .now) ?? .now
    @ViewState private var cron = ""
    @ViewState private var modelId: String?
    @ViewState private var saving = false
    @ViewState private var error: String?

    private var built: String {
        if repeatOption == .custom { return cron.trimmingCharacters(in: .whitespaces) }
        let parts = Calendar.current.dateComponents([.hour, .minute], from: time)
        return Schedule.cron(hour: parts.hour ?? 7, minute: parts.minute ?? 30, weekdays: repeatOption.weekdays)
    }

    private var valid: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && !prompt.trimmingCharacters(in: .whitespaces).isEmpty
            && built.split(whereSeparator: \.isWhitespace).count == 5
    }

    var body: some View {
        Form {
            TextField("Name", text: $name, prompt: Text("Morning news"))
            TextField("What should it do?", text: $prompt, prompt: Text("Summarise the top tech news in five bullets."), axis: .vertical)
                .lineLimit(3...6)
            HStack {
                Text("Model")
                Spacer()
                ModelPickerButton(selectedModelId: $modelId)
            }
            Picker("Repeat", selection: $repeatOption) {
                ForEach(RepeatOption.allCases) { Text($0.rawValue).tag($0) }
            }
            if repeatOption == .custom {
                TextField("Cron", text: $cron, prompt: Text("0 9 * * 1-5"))
                Text("minute hour day month weekday").font(.callout).foregroundStyle(.secondary)
            } else {
                DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute)
            }
            Text("\(Schedule.describe(built)) · \(TimeZone.current.identifier). Runs with \(modelName). You'll get a notification with the result.")
                .font(.callout)
                .foregroundStyle(.secondary)
            if let error { Text(error).foregroundStyle(.red) }
        }
        .formStyle(.grouped)
        .navigationTitle(editing == nil ? "New Routine" : "Edit Routine")
        .frame(width: 500)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button(saving ? "Saving…" : "Save Routine") { save() }.disabled(!valid || saving || app.offline)
            }
        }
        .onAppear { populate() }
    }

    private var modelName: String {
        let id = modelId ?? app.defaultModel()
        return app.catalog.models.first { $0.id == id }?.displayName ?? "your default model"
    }

    private func populate() {
        if let routine = editing {
            name = routine.name
            prompt = routine.prompt ?? ""
            modelId = routine.modelId ?? app.defaultModel()
            if let existingCron = routine.cron, !existingCron.isEmpty {
                repeatOption = .custom
                cron = existingCron
            }
        } else if modelId == nil {
            modelId = app.defaultModel()
        }
    }

    private func save() {
        saving = true
        error = nil
        let chosenModel = modelId ?? app.defaultModel()
        Task {
            do {
                if let editing {
                    try await app.updateRoutine(editing, name: name, prompt: prompt, cron: built, modelId: chosenModel)
                } else {
                    try await app.createRoutine(name: name, prompt: prompt, cron: built, modelId: chosenModel)
                }
                dismiss()
            } catch {
                self.error = "Couldn't save the routine: \((error as? APIError)?.message ?? error.localizedDescription)"
            }
            saving = false
        }
    }
}

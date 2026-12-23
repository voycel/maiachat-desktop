import MaiaCore
import SwiftUI

/// Prompts that run on a schedule; results arrive in Activity and as notifications.
struct RoutinesView: View {
    @Environment(AppModel.self) private var app
    @ViewState private var creating = false

    var body: some View {
        List {
            ForEach(app.routines) { routine in
                RoutineRow(routine: routine)
            }
        }
        .overlay {
            if app.routines.isEmpty {
                ContentUnavailableView {
                    Label("No routines yet", systemImage: "clock.arrow.circlepath")
                } description: {
                    Text("Ask Maia to do something every morning, every weekday or once a week.")
                } actions: {
                    Button("New Routine…") { creating = true }
                }
            }
        }
        .navigationTitle("Routines")
        .toolbar {
            Button("New Routine", systemImage: "plus") { creating = true }
                .help("Create a routine")
        }
        .sheet(isPresented: $creating) { NewRoutineSheet() }
        .task { await app.loadRoutines() }
    }
}

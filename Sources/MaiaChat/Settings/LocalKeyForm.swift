import MaiaCore
import SwiftUI

struct LocalKeyForm: View {
    @Environment(AppModel.self) private var app
    let cancel: () -> Void
    let save: (String, Set<LocalAPIScope>, Date?, Int, Set<String>?, Int?) throws -> Void
    @ViewState private var label = ""
    @ViewState private var chat = true
    @ViewState private var images = false
    @ViewState private var videos = false
    @ViewState private var days = 0
    @ViewState private var date = Date.now.addingTimeInterval(86400)
    @ViewState private var rpm = "60"
    @ViewState private var models = ""
    @ViewState private var cloud = false
    @ViewState private var dollars = ""
    @ViewState private var error: String?

    private var scopes: Set<LocalAPIScope> {
        var result = Set<LocalAPIScope>()
        if chat { result.insert(.chat) }
        if images { result.insert(.images) }
        if videos { result.insert(.videos) }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Text("Key label")
                PrivateTextField(title: "App name", text: $label).accessibilityLabel("Key label")
                Text("Requests/min")
                TextField("60", text: $rpm).frame(width: 68).accessibilityLabel("Requests per minute")
            }
            HStack(spacing: 16) {
                Toggle("Chat", isOn: $chat)
                Toggle("Images", isOn: $images)
                Toggle("Videos", isOn: $videos)
                Spacer()
                Picker("Expires", selection: $days) {
                    Text("Never").tag(0)
                    ForEach([7, 30, 90], id: \.self) { Text("\($0) days").tag($0) }
                    Text("Custom").tag(-1)
                }.fixedSize()
                if days == -1 {
                    DatePicker("Expiry", selection: $date, in: Date.now..., displayedComponents: [.date, .hourAndMinute])
                        .labelsHidden()
                }
            }
            HStack(spacing: 12) {
                Text("Allowed models")
                PrivateTextField(title: "Comma-separated model IDs", text: $models).accessibilityLabel("Allowed models")
                Text("Leave blank for all").foregroundStyle(Theme.textSecondary)
            }
            HStack {
                Toggle("Allow paid OpenRouter chat", isOn: $cloud).disabled(!chat)
                    .onChange(of: chat) { if !chat { cloud = false } }
                if cloud {
                    Text("Lifetime cap in USD")
                    TextField("0.00", text: $dollars).frame(width: 96).accessibilityLabel("Cloud spend cap in USD")
                }
                Spacer()
                Button("Cancel", action: cancel)
                Button("Create Key", action: create).buttonStyle(StudioPrimaryButtonStyle())
                    .disabled(!canCreate).opacity(canCreate ? 1 : 0.5)
            }
            if cloud {
                Text("Prompts leave this Mac. Each request reserves the full context and output allowance until the provider reports cost. Interrupted requests retain the reservation.")
                    .fixedSize(horizontal: false, vertical: true).foregroundStyle(Theme.working)
            }
            if let error { Text(error).foregroundStyle(Theme.danger) }
        }
    }

    private var canCreate: Bool { !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !scopes.isEmpty }

    private func create() {
        var cap: Int?
        if cloud {
            guard app.hasStandaloneOpenRouterKey else {
                error = "Configure an OpenRouter key in API Keys first."
                return
            }
            guard let amount = Double(dollars), (0.01...1000).contains(amount) else {
                error = "Enter a lifetime cap between $0.01 and $1,000."
                return
            }
            cap = Int((amount * 1e6).rounded(.down))
        }
        guard let rate = Int(rpm), (1...600).contains(rate) else {
            error = "Enter a limit between 1 and 600 requests per minute."
            return
        }
        let expiry = days == -1 ? date : days == 0 ? nil : Calendar.current.date(byAdding: .day, value: days, to: .now)
        let allowed = Set(models.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
        let all = models.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        do {
            try save(label, scopes, expiry, rate, all ? nil : allowed, cap)
        } catch { self.error = error.localizedDescription }
    }
}

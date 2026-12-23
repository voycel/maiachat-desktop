/// How often a new routine runs; the same choices as the Android app.
enum RepeatOption: String, CaseIterable, Identifiable {
    case daily = "Every morning"
    case weekdays = "Weekdays"
    case weekly = "Weekly"
    case custom = "Custom"

    var id: Self { self }

    /// The cron weekday field; custom routines type the whole cron.
    var weekdays: String {
        switch self {
        case .daily, .custom: "*"
        case .weekdays: "1-5"
        case .weekly: "1"
        }
    }
}

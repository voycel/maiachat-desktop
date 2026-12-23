/// Cron strings in words, matching the Android app: "0 7 * * 1-5" is "Weekdays at 07:00".
public enum Schedule {
    public static func describe(_ cron: String?) -> String {
        guard let cron else { return "No schedule" }
        let parts = cron.split(whereSeparator: \.isWhitespace).map(String.init)
        guard parts.count == 5 else { return cron }
        guard let minute = Int(parts[0]), let hour = Int(parts[1]), parts[2] == "*", parts[3] == "*",
              parts[0].allSatisfy(\.isNumber), parts[1].allSatisfy(\.isNumber)
        else { return cron }
        let time = String(format: "%02d:%02d", hour, minute)
        let days = ["*": "Every day", "1-5": "Weekdays", "0": "Sundays", "7": "Sundays", "1": "Mondays", "2": "Tuesdays",
                    "3": "Wednesdays", "4": "Thursdays", "5": "Fridays", "6": "Saturdays"]
        return days[parts[4]].map { "\($0) at \(time)" } ?? cron
    }

    /// A cron line for the new-routine form's repeat choices.
    public static func cron(hour: Int, minute: Int, weekdays: String) -> String {
        "\(minute) \(hour) * * \(weekdays)"
    }
}

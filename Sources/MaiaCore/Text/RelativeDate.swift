import Foundation

/// Server timestamps (ISO 8601, with or without fractional seconds) as short, human times.
public enum RelativeDate {
    public static func parse(_ iso: String?) -> Date? {
        guard let iso else { return nil }
        return (try? Date(iso, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
            ?? (try? Date(iso, strategy: .iso8601))
    }

    /// "Just now", "5 min ago", a time today, "Yesterday", a weekday, then a date.
    public static func past(_ iso: String?, now: Date = .now, calendar: Calendar = .current) -> String {
        guard let date = parse(iso) else { return "" }
        let minutes = Int(now.timeIntervalSince(date) / 60)
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        switch true {
        case minutes < 1: return "Just now"
        case minutes < 60: return "\(minutes) min ago"
        case days == 0: return date.formatted(date: .omitted, time: .shortened)
        case days == 1: return "Yesterday"
        case days < 7: return date.formatted(.dateTime.weekday(.wide))
        default: return date.formatted(.dateTime.day().month(.abbreviated))
        }
    }

    /// "any moment", "in 12 min", "today 07:30", "tomorrow 07:30", then a date.
    public static func ahead(_ iso: String?, now: Date = .now, calendar: Calendar = .current) -> String {
        guard let date = parse(iso) else { return iso ?? "" }
        let minutes = Int(date.timeIntervalSince(now) / 60)
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        let clock = date.formatted(date: .omitted, time: .shortened)
        switch true {
        case minutes < 1: return "any moment"
        case minutes < 60: return "in \(minutes) min"
        case days == 0: return "today \(clock)"
        case days == 1: return "tomorrow \(clock)"
        default: return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())
        }
    }
}

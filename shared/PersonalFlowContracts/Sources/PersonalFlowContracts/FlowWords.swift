import Foundation

/// Plain wording both apps share.
public enum FlowWords {
    /// "Never", "Just now" or "5 min ago", from the time sync saved.
    public static func syncAge(_ saved: String, now: Date = Date()) -> String {
        guard let date = ISO8601DateFormatter().date(from: saved) else { return "Never" }
        guard now.timeIntervalSince(date) >= 60 else { return "Just now" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: now)
    }

    /// The time at the end of a row: "now", "5m", "3h", "Tue", "Dec 12" or "12/12/25".
    static func rowTime(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let age = now.timeIntervalSince(date)
        if age < 60 { return "now" }
        if age < 3600 { return "\(Int(age / 60))m" }
        if age < 86400 { return "\(Int(age / 3600))h" }
        let style = Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone)
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        if days < 7 { return date.formatted(style.weekday(.abbreviated)) }
        if calendar.isDate(date, equalTo: now, toGranularity: .year) { return date.formatted(style.month(.abbreviated).day()) }
        return date.formatted(style.month(.defaultDigits).day().year(.twoDigits))
    }

    /// Over the records of one day: "Today", "Yesterday", "Tuesday, December 22" or "December 22, 2025".
    static func day(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        if days == 0 { return "Today" }
        if days == 1 { return "Yesterday" }
        let style = Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).month(.wide).day()
        return date.formatted(calendar.isDate(date, equalTo: now, toGranularity: .year) ? style.weekday(.wide) : style.year())
    }

    /// "Dec 12 at 2:05 PM", with the year only when it is not this one.
    public static func moment(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let day = Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).month(.abbreviated).day().hour().minute()
        return date.formatted(calendar.isDate(date, equalTo: now, toGranularity: .year) ? day : day.year())
    }

    /// "up 12%" against an earlier amount. Nothing to say when there was no earlier amount.
    public static func change(from before: Int, to now: Int) -> String? {
        guard before > 0 else { return nil }
        let percent = Int((Double(now - before) / Double(before) * 100).rounded())
        return percent == 0 ? "same" : percent > 0 ? "up \(percent)%" : "down \(-percent)%"
    }
}

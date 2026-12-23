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
}

// Lets a page be opened for one record.
extension HistoryItem: Hashable {
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

extension QuickNote: Hashable {
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

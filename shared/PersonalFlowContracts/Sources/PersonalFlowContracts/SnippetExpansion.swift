import Foundation

public struct TypedSnippetMatch: Equatable {
    public let range: NSRange
    public let replacement: String
}

public enum SnippetExpansion {
    public static let typedEnabledSetting = "snippet.typedExpansion.enabled"
    public static func render(_ entry: SnippetEntry, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard entry.templatesEnabled == true else { return entry.expansion }
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: now)
        let date = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        let time = String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
        return entry.expansion
            .replacingOccurrences(of: "{{date}}", with: date)
            .replacingOccurrences(of: "{{time}}", with: time)
            .replacingOccurrences(of: "{{datetime}}", with: date + " " + time)
    }

    /// Explicit prefix prevents ordinary words and one-letter suggestions from expanding.
    /// The range is in UTF-16 units for text input clients and includes the final whitespace.
    public static func typedMatch(in text: String, snippets: [SnippetEntry], enabled: Bool, now: Date = Date()) -> TypedSnippetMatch? {
        guard enabled, let last = text.last, last.isWhitespace else { return nil }
        let beforeSpace = text.dropLast()
        let token = beforeSpace.reversed().prefix { !$0.isWhitespace }.reversed()
        guard token.first == ";", token.count > 1 else { return nil }
        let trigger = String(token.dropFirst())
        let candidates = snippets.filter {
            $0.deletedAt == nil && $0.trigger.compare(trigger, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }
        guard candidates.count == 1, let entry = candidates.first else { return nil }
        let original = String(token) + String(last)
        let length = (original as NSString).length
        return TypedSnippetMatch(range: NSRange(location: (text as NSString).length - length, length: length),
                                 replacement: render(entry, now: now) + String(last))
    }
}

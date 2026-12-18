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

    /// Quick Text accepts simple tokens only. One-letter and multiword triggers remain
    /// available through the existing explicit prefix and spoken expansion paths.
    public static func isQuickTextTrigger(_ trigger: String) -> Bool {
        let bytes = trigger.utf8
        return bytes.count >= 2 && bytes.allSatisfy {
            (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0)
        }
    }

    /// Match only at the end of the input, after a standalone token. The UTF-16
    /// range includes the delimiter, which is preserved in the replacement.
    public static func quickMatch(in text: String, snippets: [SnippetEntry], now: Date = Date()) -> TypedSnippetMatch? {
        guard let boundary = quickBoundary(in: text) else { return nil }
        let trigger = boundary.trigger
        let key = SnippetCSV.normalizedTrigger(trigger)
        var match: SnippetEntry?
        for entry in snippets where entry.deletedAt == nil {
            guard SnippetCSV.normalizedTrigger(entry.trigger) == key else { continue }
            guard match == nil else { return nil }
            match = entry
        }
        guard let entry = match, entry.quickText == true else { return nil }
        return quickResult(boundary, entry: entry, now: now)
    }

    struct QuickBoundary {
        let trigger: String
        let delimiter: String
        let range: NSRange
    }

    static func quickBoundary(in text: String) -> QuickBoundary? {
        guard let delimiter = text.last,
              delimiter.isWhitespace || ",.!?;:".contains(delimiter) else { return nil }
        let before = text.dropLast()
        let token = before.reversed().prefix { !$0.isWhitespace }.reversed()
        let trigger = String(token)
        guard isQuickTextTrigger(trigger) else { return nil }
        let length = ((trigger + String(delimiter)) as NSString).length
        return QuickBoundary(trigger: trigger, delimiter: String(delimiter),
                             range: NSRange(location: (text as NSString).length - length, length: length))
    }

    static func quickResult(_ boundary: QuickBoundary, entry: SnippetEntry, now: Date) -> TypedSnippetMatch {
        TypedSnippetMatch(range: boundary.range, replacement: render(entry, now: now) + boundary.delimiter)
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

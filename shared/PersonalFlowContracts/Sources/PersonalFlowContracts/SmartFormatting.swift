import Foundation

/// List markers and layout. This file has the part used while typing and inserting, and depends on nothing
/// else. Dictation is formatted in DictationFormatting.swift.
public enum SmartFormatting {
    // MARK: - Lists while typing

    public static func emptyListMarker(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if ["-", "•", "*", "[ ]", "[x]", "[X]", "- [ ]", "- [x]", "- [X]"].contains(trimmed) { return true }
        return trimmed.range(of: #"^\d{1,3}[.)]$"#, options: .regularExpression) != nil
    }

    /// Continue an existing list on Return, at the same indent. An empty list item ends the list.
    public static func nextListPrefix(for line: String) -> String? {
        guard !emptyListMarker(line) else { return nil }
        let indent = String(line.prefix { $0 == " " || $0 == "\t" })
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("- [ ] ") || trimmed.hasPrefix("- [x] ") || trimmed.hasPrefix("- [X] ") { return indent + "- [ ] " }
        if trimmed.hasPrefix("[ ] ") || trimmed.hasPrefix("[x] ") || trimmed.hasPrefix("[X] ") { return indent + "[ ] " }
        for marker in ["- ", "• ", "* "] where trimmed.hasPrefix(marker) { return indent + marker }
        let re = try! NSRegularExpression(pattern: #"^(\d{1,3})([.)])\s+\S"#)
        let ns = trimmed as NSString
        guard let hit = re.firstMatch(in: trimmed, range: NSRange(location: 0, length: ns.length)),
              let n = Int(ns.substring(with: hit.range(at: 1))), n < 999 else { return nil }
        return "\(indent)\(n + 1)\(ns.substring(with: hit.range(at: 2))) "
    }

    // MARK: - Lists where the cursor is

    /// The text to insert at the cursor. A list starts on its own line and ends before the text that
    /// follows it. Everything else, and anything going into a one-line field, is returned unchanged.
    public static func placed(_ text: String, before: String?, after: String?, isSingleLine: Bool = false) -> String {
        guard !isSingleLine else { return text }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        // "1. Main Street" alone is a sentence with a number in it. A list of one has a bullet.
        func isItem(_ line: Substring?) -> Bool {
            guard let line, let prefix = nextListPrefix(for: String(line)) else { return false }
            return lines.count > 1 || prefix.first?.isNumber == false
        }
        func hasWords(_ line: Substring?) -> Bool { line?.contains { !$0.isWhitespace } == true }
        var placed = text
        if isItem(lines.first), hasWords(before?.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).last) {
            placed = "\n" + placed
        }
        if isItem(lines.last), hasWords(after?.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).first) {
            placed += "\n"
        }
        return placed
    }

    /// The same for a field whose whole text is known. `selection` is in UTF-16 units, and is what the text replaces.
    public static func placed(_ text: String, in field: String, selection: NSRange, isSingleLine: Bool = false) -> String {
        let field = field as NSString
        guard selection.location >= 0, selection.length >= 0, NSMaxRange(selection) <= field.length else { return text }
        return placed(text, before: field.substring(to: selection.location), after: field.substring(from: NSMaxRange(selection)),
                      isSingleLine: isSingleLine)
    }
}

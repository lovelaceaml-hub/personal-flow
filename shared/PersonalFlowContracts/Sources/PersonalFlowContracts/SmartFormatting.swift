import Foundation

/// List markers and layout. This file has the part the keyboard uses while typing and depends on nothing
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
}

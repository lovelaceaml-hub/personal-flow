import Foundation

/// Local formatting of dictated layout. Works offline and never drops a word that is not a cue.
///
/// Line breaks, bullets and checkboxes are said on purpose and always apply. With smart formatting on,
/// headings and numbered steps do too, and structure that is only implied ("First, … Second, …",
/// "Shopping list: …") is read when it is unmistakable. Anything less clear stays prose, because a
/// wrong list is worse than a missed one.
public enum SmartFormatting {
    struct Options: Sendable, Equatable {
        /// Read headings, numbered steps, implied lists and topic changes. Off when the user turns smart formatting off.
        var infersStructure = true
        /// Put the greeting and the sign-off of an email on their own lines.
        var isEmail = false
        var destination = FormattingDestination.plain
    }

    static func format(_ text: String, options: Options = Options()) -> String {
        guard !isCode(text), let masked = Masked(SpokenCommands.applyQuotations(text)) else { return text }
        let spoken = SpokenCommands.applyPunctuation(SpokenCommands.applyBacktracking(masked.text))
        var options = options
        // Implied lists have nowhere to go in a one-line field, so the sentence is left alone.
        if options.destination == .singleLine { options.infersStructure = false; options.isEmail = false }

        let given = FormattedDocument(layout: spoken)
        // A list the recognizer already laid out is kept as it is.
        let document = given.hasList && spoken.contains("\n") ? given : DictationParser(options: options).document(from: spoken)
        let layout = document.text(for: options.destination)
        let result = masked.restore(layout)
        guard layout != spoken else { return result }
        // Last check: a layout that lost or swapped a number is not used.
        // "Bullet point three eggs" says three, not point three.
        let said = Self.bulletRegex.stringByReplacingMatches(
            in: spoken, range: NSRange(location: 0, length: (spoken as NSString).length), withTemplate: "item")
        let check = TextPipeline.evaluateSemanticInvariant(
            rawDeterministic: masked.restore(said), polishedCandidate: result, allowExpansion: true)
        let lostNumber = ["dropped_protected_token", "invented_protected_token", "reordered_numbers"].contains(check.reason ?? "")
        guard lostNumber else { return result }
        let plain = options.destination == .singleLine ? FormattedDocument(layout: spoken).text(for: .singleLine) : spoken
        return masked.restore(plain)
    }

    // MARK: - Text that is never read for cues

    /// Case matters: "SELECT name" is code, "please select the red one" is speech.
    private static let code = try! NSRegularExpression(
        pattern: #"\b(?:(?:let|var|const)\s+\w+\s*=|(?:func|def)\s+\w+\(|(?:SELECT|curl|sudo)\s+)|[{}]"#)

    private static func isCode(_ text: String) -> Bool {
        code.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil
    }

    /// Quotations, links, addresses, code and saved snippets, each swapped for one private character so
    /// a cue inside them is left alone and the text around them can still be formatted.
    private struct Masked {
        let text: String
        private let values: [UnicodeScalar: String]

        private static let literal = try! NSRegularExpression(
            pattern: #"\[\[PF_SNIP_\d+\]\]|"[^"\n]*"|“[^”\n]*”|\x60[^\x60\n]*\x60|(?i:https?://|www\.)\S*[^\s.,;:!?)]|\b[^\s@]+@[^\s@]*[^\s@.,;:!?)]|\b\w+_\w+"#)

        init?(_ source: String) {
            guard !source.unicodeScalars.contains(where: DictationParser.isLiteral) else { return nil }
            let ns = source as NSString
            let matches = Self.literal.matches(in: source, range: NSRange(location: 0, length: ns.length))
            guard matches.count <= 1024 else { return nil }
            let out = NSMutableString(string: source)
            var values: [UnicodeScalar: String] = [:]
            for (index, match) in matches.enumerated().reversed() {
                guard let scalar = UnicodeScalar(0xE000 + index) else { return nil }
                values[scalar] = ns.substring(with: match.range)
                out.replaceCharacters(in: match.range, with: String(scalar))
            }
            text = out as String
            self.values = values
        }

        func restore(_ text: String) -> String {
            var out = ""
            for scalar in text.unicodeScalars {
                if let value = values[scalar] { out += value } else { out.unicodeScalars.append(scalar) }
            }
            return out
        }
    }

    // MARK: - Item cues shared with "scratch that"

    static let numberWords = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"]

    /// Phrases that start a bullet or a checkbox. Used inside larger patterns, so it has no capture groups.
    static let bulletCue = #"(?:sub|nested|indented)[- ]?bullet(?: point)?|sub[- ]point|(?:(?:new|next) )?bullet point|(?:new|next) bullet|bullet item|(?:(?:new|next) )?checkbox|check box|checklist item|to-?do item"#
    /// Those, and the other phrases that start a list item.
    static let itemCue = bulletCue + "|next item|(?:number|step) (?:" + numberWords.joined(separator: "|") + #"|\d{1,2})"#

    private static let itemCueRegex = try! NSRegularExpression(pattern: #"\b(?i:"# + itemCue + #")\b[.,:;]?[ \t]*"#)

    private static let bulletRegex = try! NSRegularExpression(pattern: #"\b(?i:"# + bulletCue + #")\b"#)

    static func startsWithItemCue(_ text: String) -> Bool {
        itemCueRegex.firstMatch(in: text, options: .anchored, range: NSRange(location: 0, length: (text as NSString).length)) != nil
    }

    static func lastItemCue(in text: String, range: NSRange) -> NSRange? {
        itemCueRegex.matches(in: text, range: range).last?.range
    }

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

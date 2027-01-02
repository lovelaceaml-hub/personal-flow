import Foundation

/// Local formatting of dictated layout. Works offline and never drops a word that is not a cue.
///
/// Line breaks, bullets and checkboxes are said on purpose and always apply. With smart formatting on,
/// headings and numbered steps do too, and structure that is only implied ("First, … Second, …",
/// "Shopping list: …") is read when it is unmistakable. Anything less clear stays prose, because a
/// wrong list is worse than a missed one.
extension SmartFormatting {
    struct Options: Sendable, Equatable {
        /// Read headings, numbered steps, implied lists and topic changes. Off when the user turns smart formatting off.
        var infersStructure = true
        /// Put the greeting and the sign-off of an email on their own lines.
        var isEmail = false
        var destination = FormattingDestination.plain
        /// The writing service reads the text next, so "scratch that" stays where only the meaning says how far it reaches.
        var isForService = false
    }

    static func format(_ text: String, options: Options = Options()) -> String {
        guard !isCode(text), let masked = Masked(SpokenCommands.applyQuotations(text)) else { return text }
        let spoken = SpokenCommands.applyPunctuation(SpokenCommands.applyBacktracking(masked.text, onlyWhenSure: options.isForService))
        var options = options
        // Implied lists have nowhere to go in a one-line field, so the sentence is left alone.
        if options.destination == .singleLine { options.infersStructure = false; options.isEmail = false }

        let parser = DictationParser(options: options)
        let given = FormattedDocument(layout: spoken)
        let layout: String
        if given.hasList, options.destination == .singleLine {
            layout = given.text(for: .singleLine)
        } else if given.hasList, spoken.contains("\n") {
            layout = parser.separatingNumberedItems(in: spoken)
        } else {
            layout = parser.document(from: spoken).text(for: options.destination)
        }
        let result = masked.restore(layout)
        guard layout != spoken else { return result }
        // Last check: a layout that lost or swapped a number is not used.
        // "Bullet point three eggs" says three, not point three.
        let said = Self.bulletRegex.stringByReplacingMatches(
            in: spoken, range: NSRange(location: 0, length: (spoken as NSString).length), withTemplate: "item")
        let check = TextPipeline.evaluateSemanticInvariant(
            rawDeterministic: masked.restore(said), polishedCandidate: result, allowExpansion: true)
        guard check.changedNumbers else { return result }
        let plain = options.destination == .singleLine ? FormattedDocument(layout: spoken).text(for: .singleLine) : spoken
        return masked.restore(plain)
    }

    public enum ListStyle { case numbered, bullets, checklist }

    /// Use the same item boundaries in the selection preview as in dictation. The keyboard
    /// already masked literals. Never apply spoken edits like "scratch that" to selected text.
    public static func reformatList(_ text: String, as style: ListStyle) -> String? {
        guard !isCode(text) else { return nil }
        guard var document = DictationParser(options: Options()).selectedList(from: text) else { return nil }
        // Check the inferred boundaries before changing the list markers. On
        // failure keep the selection intact instead of falling back to splitting on periods.
        let parsed = document.text()
        if parsed != text, TextPipeline.evaluateSemanticInvariant(rawDeterministic: text, polishedCandidate: parsed,
                                                                  allowExpansion: true).changedNumbers { return text }
        for index in document.blocks.indices {
            guard case .list(var items) = document.blocks[index].content else { continue }
            // Preserve a selected slice such as 2, 3. Mixed or duplicated
            // markers need a fresh sequence when Numbered is requested.
            if style == .numbered, case .number(let start)? = items.first?.marker,
               items.indices.allSatisfy({ items[$0].marker == .number(start + $0) }) { continue }
            for i in items.indices {
                switch style {
                case .numbered: items[i].marker = .number(i + 1)
                case .bullets: items[i].marker = .bullet
                case .checklist:
                    if case .checkbox = items[i].marker { continue }
                    items[i].marker = .checkbox(done: false)
                }
            }
            document.blocks[index].content = .list(items)
        }
        return document.text()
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
}

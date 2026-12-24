import Foundation
import NaturalLanguage

/// The rules behind Clean up in every place: spacing, punctuation, repeated words and capitals. Nothing leaves the device.
public enum LocalCleanup {
    public static let maximumLength = 12_000

    /// What an app corrects a word to, given the text up to and after it. Nil leaves the word alone.
    public typealias Speller = (_ word: String, _ before: String, _ after: String) -> String?

    public static func clean(_ input: String, spell: Speller = { _, _, _ in nil }) -> String {
        let guess = language(of: input)
        return keepingLiterals(in: input) {
            tidy($0, isEnglish: guess?.language == .english, isForeign: isForeign(guess), spell: spell)
        }
    }

    /// What a style starts from: the person's own words with only spacing and punctuation tidied. "Friday.please" would
    /// count as a web address that has to stay. Spelling is left to the writing service, which knows the whole text.
    public static func forRewriting(_ text: String) -> String { clean(text) }

    /// The corrections of both apps know English only. In text that is surely in another language they would put wrong words.
    public static func isInAnotherLanguage(_ text: String) -> Bool { isForeign(language(of: text)) }

    private static func language(of text: String) -> (language: NLLanguage, certainty: Double)? {
        let guess = NLLanguageRecognizer()
        guess.processString(text)
        return guess.languageHypotheses(withMaximum: 1).first.map { ($0.key, $0.value) }
    }

    private static func isForeign(_ guess: (language: NLLanguage, certainty: Double)?) -> Bool {
        guard let guess else { return false }
        return guess.language != .english && guess.certainty > 0.8
    }

    /// Keeps links, quotes, code and identifiers byte for byte, while the text around them may change.
    public static func keepingLiterals(in input: String, _ change: (String) -> String) -> String {
        guard !input.isEmpty, input.utf16.count <= maximumLength else { return input }
        guard !input.unicodeScalars.contains(where: { (0xE000...0xF8FF).contains($0.value) }) else { return input }
        let original = input as NSString
        let matches = literal.matches(in: input, range: NSRange(location: 0, length: original.length))
        guard matches.count <= 1024 else { return input }
        let masked = NSMutableString(string: input)
        var values = [UnicodeScalar: String]()
        for (i, match) in matches.enumerated().reversed() {
            guard let code = UnicodeScalar(0xE000 + i) else { return input }
            values[code] = original.substring(with: match.range)
            masked.replaceCharacters(in: match.range, with: String(code))
        }
        var restored = ""
        for scalar in change(masked as String).unicodeScalars {
            if let literal = values.removeValue(forKey: scalar) { restored += literal }
            else { restored.unicodeScalars.append(scalar) }
        }
        return values.isEmpty ? restored : input
    }

    private static let literal = try! NSRegularExpression(
        pattern: #"(?i:https?://|www\.)\S+|\b[^\s@]+@[^\s@]+|\x60[^\x60]*\x60|“[^”]*”|"[^"\n]*"|\b\w+_\w+|\b\p{L}*[a-z][A-Z][a-zA-Z]*\b|\b(?i:Dr|Mrs|Ms|Mr|Jr|Sr|Prof|etc|vs|approx|Inc|Ltd|Corp|Ph\.D|e\.g|i\.e)\.(?=[\s,:;)])|\b[\p{L}\d-]+(?:\.[\p{L}\d-]+)*\.\p{L}{2,}[/?]\S+|\b[\p{L}\d-]+(?:\.[\p{L}\d-]+)*\.(?:com|org|net|dev|io|swift|js|py|html|json|pdf|txt)\b(?:[/?#:][^\s]*)?"#)
    private static let words = try! NSRegularExpression(pattern: #"\b[A-Za-z]+(?:['’][A-Za-z]+)?\b"#)

    private static func replace(_ text: String, _ pattern: String, _ replacement: String) -> String {
        text.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
    }

    private static func tidy(_ input: String, isEnglish: Bool, isForeign: Bool, spell: Speller) -> String {
        var text = replace(input, #"(?<=\S)[ \t]{2,}(?=\S)"#, " ")
        // French puts a space before ! ? and ;.
        text = replace(text, isForeign ? #"(?<=\p{L})[ \t]+(?=,)"# : #"(?<=\p{L})[ \t]+(?=[,!?;])"#, "")
        text = replace(text, #"([,!?;])(?=\p{L})"#, "$1 ")
        // Avoid decimal points, domains and abbreviations. "it" and "i" are left out: they end addresses and initials.
        text = replace(text, #"(?i)(?<=\p{L})\.(?=(?:please|the|we|you|this|that|thank|let|can|what)\b)"#, ". ")
        // "is", "in" and "on" are left out: "what it is is" and "log in in time" are right. So is "with it it's".
        if !isForeign { text = replace(text, #"(?i)\b(the|a|an|to|and|of|for|we|it|you|i)(?:[ \t]+\1\b(?!['’-]))+"#, "$1") }
        // "i" is a word of its own in other languages, and part of names, numbering and "i.e."
        if isEnglish { text = replace(text, #"(?<![\w.'’/-])i(?![\w/)-]|\.\w)"#, "I") }
        let ns = text as NSString
        let hits = words.matches(in: text, range: NSRange(location: 0, length: ns.length))
        let mutable = NSMutableString(string: text)
        for hit in hits.reversed() {
            let word = ns.substring(with: hit.range)
            guard word.count >= 3, word.count <= 24,
                  // Keep initials, abbreviations, names and words adjacent to digits.
                  word == word.lowercased() || word == word.prefix(1).uppercased() + word.dropFirst().lowercased() else { continue }
            if Task.isCancelled { return input }
            let end = NSMaxRange(hit.range)
            let count = min(end, 160)
            let before = ns.substring(with: NSRange(location: end - count, length: count))
            let after = ns.substring(with: NSRange(location: end, length: min(24, ns.length - end)))
            if let better = spell(word, before, after) { mutable.replaceCharacters(in: hit.range, with: better) }
        }
        text = mutable as String
        let capitals = try! NSRegularExpression(pattern: #"(?m)(^[ \t]*(?:(?:[-•*]|\d+[.)])[ \t]+)?|(?<!\b\p{L}\.\p{L})[.!?][ \t]+)([a-z])"#)
        let original = text as NSString
        let result = NSMutableString(string: text)
        for hit in capitals.matches(in: text, range: NSRange(location: 0, length: original.length)).reversed() {
            let letter = hit.range(at: 2)
            if goesOn(original, at: hit.range.location, isForeign: isForeign) { continue }
            result.replaceCharacters(in: letter, with: original.substring(with: letter).uppercased())
        }
        return result as String
    }

    /// Whether the text before a possible sentence start is not finished: a long line that was only wrapped,
    /// or a day like "3." in a language that writes it so.
    private static func goesOn(_ text: NSString, at start: Int, isForeign: Bool) -> Bool {
        guard start > 0 else { return false }
        func character(_ index: Int) -> Character? { UnicodeScalar(text.character(at: index)).map(Character.init) }
        guard character(start - 1) == "\n" else {
            return isForeign && character(start) == "." && character(start - 1)?.isNumber == true
        }
        let line = text.substring(with: text.lineRange(for: NSRange(location: start - 1, length: 0))).trimmingCharacters(in: .whitespacesAndNewlines)
        return line.count > 40 && line.last?.isLetter == true && character(start)?.isLowercase == true
    }
}

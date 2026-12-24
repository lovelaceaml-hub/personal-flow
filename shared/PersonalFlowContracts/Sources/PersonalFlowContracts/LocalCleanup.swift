import Foundation
import NaturalLanguage

/// The rules behind Clean up in every place: spacing, punctuation, repeated words and capitals. Nothing leaves the device.
public enum LocalCleanup {
    public static let maximumLength = 12_000

    /// What an app corrects a word to, given the text up to and after it. Nil leaves the word alone.
    public typealias Speller = (_ word: String, _ before: String, _ after: String) -> String?

    /// `endsText` is for a text that is finished: its last sentence gets the period it lacks. Part of a text may go on.
    public static func clean(_ input: String, endsText: Bool = false, spell: Speller = { _, _, _ in nil }) -> String {
        guard input.utf16.count <= maximumLength else { return input }
        let guess = language(of: input), isEnglish = guess?.language == .english
        return keepingLiterals(in: input) {
            let text = tidy($0, isEnglish: isEnglish, isForeign: isForeign(guess), spell: spell)
            return endsText && isEnglish ? ended(text) : text
        }
    }

    /// What a style starts from: the person's own words with only spacing and punctuation tidied. "Friday.please" would
    /// count as a web address that has to stay. Spelling is left to the writing service, which knows the whole text.
    public static func forRewriting(_ text: String) -> String { clean(text) }

    private static func language(of text: String) -> (language: NLLanguage, certainty: Double)? {
        let guess = NLLanguageRecognizer()
        guess.processString(text)
        return guess.languageHypotheses(withMaximum: 1).first.map { ($0.key, $0.value) }
    }

    /// Surely not English.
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
        pattern: #"(?i:https?://|www\.)\S+|\b[^\s@]+@[^\s@]+|\x60[^\x60]*\x60|“[^”]*”|"[^"\n]*"|\b\w+_\w+|\b\p{L}*[a-z][A-Z][a-zA-Z]*\b|\b(?i:Dr|Mrs|Ms|Mr|Jr|Sr|Prof|etc|vs|approx|Inc|Ltd|Corp|Ph\.D|e\.g|i\.e)\.(?=[\s,:;)])|\b[\p{L}\d-]{1,63}(?:\.[\p{L}\d-]{1,63}){0,6}\.\p{L}{2,}[/?]\S+|\b[\p{L}\d-]{1,63}(?:\.[\p{L}\d-]{1,63}){0,6}\.(?:com|org|net|dev|io|swift|js|py|html|json|pdf|txt)\b(?:[/?#:][^\s]*)?"#)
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
        // Only words that are hardly ever right twice. "What it is is", "log in in time", "without it it stops",
        // "the hall we went to to eat", "I told you you could" and "vitamin A a day" are.
        if !isForeign { text = replace(text, #"(?i)\b(the|an|and|of|for|we|i)(?:[ \t]+\1\b(?!['’-]))+"#, "$1") }
        // "i" is a word of its own in other languages, and part of names, numbering and "i.e."
        if isEnglish { text = replace(text, #"(?m)(?!^i[.)])(?<![\w.'’/-])i(?![\w/)-]|\.\w)"#, "I") }
        let ns = text as NSString
        let hits = words.matches(in: text, range: NSRange(location: 0, length: ns.length))
        let mutable = NSMutableString(string: text)
        for hit in hits.reversed() {
            let word = ns.substring(with: hit.range)
            guard word.count >= 3, word.count <= 24,
                  // Keep initials, abbreviations, names and words adjacent to digits.
                  word == word.lowercased() || word == word.prefix(1).uppercased() + word.dropFirst().lowercased() else { continue }
            // The corrections of both apps know English only.
            if isForeign { break }
            if Task.isCancelled { return input }
            let end = NSMaxRange(hit.range)
            let count = min(end, 160)
            let before = ns.substring(with: NSRange(location: end - count, length: count))
            let after = ns.substring(with: NSRange(location: end, length: min(24, ns.length - end)))
            if let better = spell(word, before, after) { mutable.replaceCharacters(in: hit.range, with: better) }
        }
        text = mutable as String
        let capitals = try! NSRegularExpression(pattern: #"(?m)(^[ \t]*(?:(?:[-•*]|\d+[.)])[ \t]+)?|(?<!\b\p{L}\.\p{L})[.!?][ \t]+)(?![ivx]+[.)])([a-z])"#)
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
    /// a pause like "well... yes", or a day like "3." in a language that writes it so.
    private static func goesOn(_ text: NSString, at start: Int, isForeign: Bool) -> Bool {
        guard start > 0 else { return false }
        func character(_ index: Int) -> Character? { UnicodeScalar(text.character(at: index)).map(Character.init) }
        guard character(start - 1) == "\n" else {
            guard character(start) == "." else { return false }
            return character(start - 1) == "." || (isForeign && character(start - 1)?.isNumber == true)
        }
        let line = text.substring(with: text.lineRange(for: NSRange(location: start - 1, length: 0))).trimmingCharacters(in: .whitespacesAndNewlines)
        return line.count > 40 && line.last.map { !".!?:".contains($0) } == true && character(start)?.isLowercase == true
    }

    /// A period after the last sentence. A missing one is a small thing and a wrong one is not, so it is left out after
    /// what may be a question, a few words, a list, a signature, a code, an address, an emoji or an unfinished sentence.
    private static func ended(_ text: String) -> String {
        let end = text.lastIndex { !$0.isWhitespace }.map(text.index(after:)) ?? text.startIndex
        let whole = text[..<end]
        guard whole.last?.isLetter == true || whole.last?.isNumber == true else { return text }
        let lines = whole.split(separator: "\n", omittingEmptySubsequences: false)
        guard let line = lines.last, lines.count < 2 || lines[lines.count - 2].allSatisfy(\.isWhitespace),
              line.range(of: #"^\s*(?:[-•*]|(?:\d{1,3}|\p{L}|[ivxIVX]+)[.)])\s"#, options: .regularExpression) == nil else { return text }
        let start = line.range(of: #"[.!?]\s+(?=[^.!?]*$)"#, options: .regularExpression)?.upperBound ?? line.startIndex
        let words = line.split(separator: " ")
        // After an earlier paragraph a short line may be a signature.
        guard words.count >= (lines.count < 2 ? 4 : 6), let last = words.last, !isCodeOrOpen(last),
              line[start...].range(of: question, options: [.regularExpression, .caseInsensitive]) == nil else { return text }
        return String(whole) + "." + String(text[end...])
    }

    /// A password, a code or an address that somebody may copy, or a word that a sentence hardly ends with.
    private static func isCodeOrOpen(_ word: Substring) -> Bool {
        let digits = word.count(where: \.isNumber)
        return digits >= 4 || (digits > 0 && word.contains(where: \.isLetter)) || word.contains { ".@#/\\_".contains($0) }
            || open.contains(word.lowercased())
    }

    private static let open: Set<String> = [
        "a", "an", "the", "and", "or", "but", "so", "because", "if", "than", "that", "to", "of", "for", "with", "from", "by", "at", "in",
        "on", "my", "your", "our", "their", "his", "is", "are", "was", "were", "very",
    ]

    /// Finds more than questions, on purpose.
    private static let question = {
        let asking = #"(?:can|could|would|will|do|does|did|is|are|am|was|were|has|have|had|should|shall|may|might|\w+n['’]t)"#
        // The first line also finds what somebody may copy: "The password is sunflower".
        return #"\b(?:password|passcode|code|pin|who|whose|whom|what|when|where|why|which|how|any\w*)\b"#
            + #"|(?:^|[,:;])\W*(?:(?:and|but|so|or|ok|okay|hey|hi|hello|well|also|please)\b\W*)*"# + asking + #"\b"#
            + #"|\b"# + asking + #"\s+(?:you|we|i|they|he|she|it|there)\b"#
            + #"|^\W*(?:hey|hi|hello|good\s+\w+)\b.*\b"# + asking + #"\b"#
            + #"|\b(?:can|could|would|will|should|do|does|did)\s+(?:the|this|that|these|those|my|your|our)\b"#
    }()
}

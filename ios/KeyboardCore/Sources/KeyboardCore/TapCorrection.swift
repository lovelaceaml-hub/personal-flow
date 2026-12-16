import Foundation

/// Conservative boundary-time correction decisions. This type does not read or
/// write a document; callers decide when a boundary has been committed.
enum TapCorrection {
    struct Decision: Sendable, Equatable {
        let typed: String
        let replacement: String
    }

    private static let phrases: [(String, String)] = [
        ("as soon", "as soon as possible"),
        ("looking forward", "looking forward to seeing"),
        ("thank you for", "thank you for your"),
        ("thanks for the", "thanks for the update"),
        ("let me know", "let me know if"),
        ("on my way", "on my way home"),
        ("have a great", "have a great day")
    ]
    private static let certainTypos: [String: String] = [
        "teh": "the", "dont": "don't", "doesnt": "doesn't", "didnt": "didn't", "isnt": "isn't",
        "wasnt": "wasn't", "couldnt": "couldn't", "wouldnt": "wouldn't", "shouldnt": "shouldn't",
        "youre": "you're", "theyre": "they're", "havent": "haven't", "hasnt": "hasn't"
    ]

    /// Returns a correction only when one unambiguous, known candidate is a
    /// single plausible keyboard typo away. `before` includes the typed token.
    static func decision(
        for typed: String,
        before: String?,
        after: String?,
        candidates: [String] = [],
        personalWords: Set<String> = [],
        isKnownWord: (String) -> Bool
    ) -> Decision? {
        let normalizedTyped = typed.replacingOccurrences(of: "’", with: "'")
        let source = normalizedTyped.lowercased()
        let contextBefore = before?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard TypingBehavior.isCorrectionWord(source),
              !isProtectedContext(source, before: contextBefore, after: after),
              !personalWords.contains(source) else { return nil }

        let isLowercase = normalizedTyped == source
        let isSentenceCapitalized = normalizedTyped == source.prefix(1).uppercased() + String(source.dropFirst())
            && isSentenceStart(before: contextBefore, typed: typed)
        guard isLowercase || isSentenceCapitalized else { return nil }

        if let certain = certainTypos[source], !personalWords.contains(source) {
            let replacement = isSentenceCapitalized
                ? certain.prefix(1).uppercased() + certain.dropFirst()
                : certain
            return Decision(typed: typed, replacement: typed.contains("’") ? replacement.replacingOccurrences(of: "'", with: "’") : replacement)
        }
        // A title-cased word may be a name even at the start of a sentence.
        // Only the narrow, explicit typo table above can change one.
        guard isLowercase, !isKnownWord(source),
              !candidates.contains(where: { $0.lowercased() == source }) else { return nil }

        var eligible: [String] = []
        var seen = Set<String>()
        for candidate in candidates {
            let word = candidate.lowercased()
            guard word != source, candidate == word, !personalWords.contains(word),
                  isPlainWord(word), isKnownWord(word), plausibleTypo(source, word),
                  seen.insert(word).inserted else { continue }
            eligible.append(candidate)
        }
        guard eligible.count == 1, let replacement = eligible.first else { return nil }
        let styled = typed.contains("’") ? replacement.replacingOccurrences(of: "'", with: "’") : replacement
        return Decision(typed: typed, replacement: styled)
    }

    /// Optional phrase expansion. The caller should offer this only when the
    /// relevant phrase-completion preference is enabled.
    static func phraseCompletion(before: String?, enabled: Bool = false) -> Decision? {
        guard enabled, let before, before.last?.isWhitespace == true else { return nil }
        let normalized = before.replacingOccurrences(of: "’", with: "'")
        let line = normalized.split(whereSeparator: \.isNewline).last.map(String.init) ?? normalized
        let words = line.split(whereSeparator: \.isWhitespace).map(String.init)
        for (phrase, replacement) in phrases.sorted(by: { $0.0.count > $1.0.count }) {
            let components = phrase.split(separator: " ").map(String.init)
            guard words.count >= components.count,
                  zip(words.suffix(components.count), components).allSatisfy({ pair in
                      pair.0.lowercased() == pair.1
                  }),
                  words.suffix(components.count).joined(separator: " ").lowercased() == phrase else { continue }
            let typedPhrase = words.suffix(components.count).joined(separator: " ")
            return Decision(typed: typedPhrase, replacement: preservingCase(of: typedPhrase, in: replacement))
        }
        return nil
    }

    private static func isPlainWord(_ word: String) -> Bool {
        TypingBehavior.isCorrectionWord(word, minimumLength: 4)
    }

    private static func isProtectedContext(_ word: String, before: String?, after: String?) -> Bool {
        guard let before else { return true }
        guard before.lowercased().replacingOccurrences(of: "’", with: "'").hasSuffix(word) else { return true }
        let prefix = String(before.dropLast(word.count)).lowercased().replacingOccurrences(of: "’", with: "'")
        let currentTokenPrefix = String(prefix.split(whereSeparator: \.isWhitespace).last ?? "")
        let currentTokenSuffix = String((after ?? "").prefix(while: { !$0.isWhitespace }))
        let surrounding = currentTokenPrefix + currentTokenSuffix
        if surrounding.contains("@") || surrounding.contains("://") || surrounding.contains("www.") {
            return true
        }
        if let previous = prefix.last, previous.isLetter || previous.isNumber || previous == "_" || previous == "." || previous == "-" {
            return true
        }
        if let after, let next = after.first {
            if next.isLetter || next.isNumber || next == "_" || next == "-" || next == "@" { return true }
            if next == ".", after.dropFirst().first.map({ $0.isLetter || $0.isNumber }) == true { return true }
        }
        return false
    }

    private static func isSentenceStart(before: String?, typed: String) -> Bool {
        guard let before, before.hasSuffix(typed) else { return false }
        let prefix = before.dropLast(typed.count)
        let trimmed = prefix.reversed().drop(while: { $0.isWhitespace })
        guard let last = trimmed.first else { return true }
        return last.isNewline || ".!?".contains(last)
    }

    private static func preservingCase(of source: String, in replacement: String) -> String {
        if source == source.uppercased() { return replacement.uppercased() }
        if source.first?.isUppercase == true {
            return replacement.prefix(1).uppercased() + replacement.dropFirst()
        }
        return replacement
    }

    private static func plausibleTypo(_ source: String, _ target: String) -> Bool {
        if target.filter({ $0 != "'" }) == source || source.filter({ $0 != "'" }) == target {
            return target.filter({ $0 == "'" }).count + source.filter({ $0 == "'" }).count == 1
        }
        let a = Array(source)
        let b = Array(target)
        guard abs(a.count - b.count) <= 1 else { return false }

        if a.count == b.count {
            let differences = a.indices.filter { a[$0] != b[$0] }
            if differences.count == 1 {
                let i = differences[0]
                return areKeyboardNeighbors(a[i], b[i]) || (i > 0 && a[i] == a[i - 1] && b[i] == a[i - 1])
            }
            if differences.count == 2 {
                let first = differences[0], second = differences[1]
                if second == first + 1 && a[first] == b[second] && a[second] == b[first] { return true }
                return second == first + 1 && a[first] == a[second] && b[first] == b[second]
                    && areKeyboardNeighbors(a[first], b[first])
            }
            return false
        }

        let longer = a.count > b.count ? a : b
        let shorter = a.count > b.count ? b : a
        var i = 0, j = 0, skipped = false
        while i < longer.count, j < shorter.count {
            if longer[i] == shorter[j] { i += 1; j += 1 }
            else if !skipped { skipped = true; i += 1 }
            else { return false }
        }
        if i < longer.count { i += 1; skipped = true }
        guard i == longer.count, skipped else { return false }
        // An added or omitted repeated key is especially common and low ambiguity.
        return longer.count > shorter.count && longer.enumerated().contains { index, char in
            index > 0 && longer[index - 1] == char
        }
    }

    private static func areKeyboardNeighbors(_ lhs: Character, _ rhs: Character) -> Bool {
        let rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
        let offsets = [0.0, 0.5, 1.5]
        func location(of key: Character) -> (Double, Double)? {
            for (row, letters) in rows.enumerated() {
                if let index = letters.firstIndex(of: key) {
                    return (Double(letters.distance(from: letters.startIndex, to: index)) + offsets[row], Double(row))
                }
            }
            return nil
        }
        guard let a = location(of: lhs), let b = location(of: rhs) else { return false }
        let dx = a.0 - b.0, dy = a.1 - b.1
        return dx * dx + dy * dy <= 1.2 * 1.2 && (dx != 0 || dy != 0)
    }
}

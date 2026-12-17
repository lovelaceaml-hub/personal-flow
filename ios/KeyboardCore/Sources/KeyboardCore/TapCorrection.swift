import Foundation

/// Conservative boundary-time correction decisions. This type does not read or
/// write a document; callers decide when a boundary has been committed.
enum TapCorrection {
    struct Decision: Sendable, Equatable {
        let typed: String
        let replacement: String
    }

    struct Ranking {
        let words: [String]
        let confident: Bool
    }

    private static let phrases: [(words: [String], replacement: String)] = [
        ("as soon", "as soon as possible"),
        ("looking forward", "looking forward to seeing"),
        ("thank you for", "thank you for your"),
        ("thanks for the", "thanks for the update"),
        ("let me know", "let me know if"),
        ("on my way", "on my way home"),
        ("have a great", "have a great day")
    ].map { (words: $0.0.split(separator: " ").map(String.init), replacement: $0.1) }
        .sorted { $0.words.count > $1.words.count }

    private static let certainTypos: [String: String] = [
        "helo": "hello", "adress": "address", "mispelled": "misspelled", "adn": "and",
        "taht": "that", "thier": "their", "ive": "I've", "arent": "aren't", "werent": "weren't",
        "teh": "the", "dont": "don't", "doesnt": "doesn't", "didnt": "didn't", "isnt": "isn't",
        "wasnt": "wasn't", "couldnt": "couldn't", "wouldnt": "wouldn't", "shouldnt": "shouldn't",
        "youre": "you're", "theyre": "they're", "havent": "haven't", "hasnt": "hasn't"
    ]

    /// Boundary-time correction and explicit suggestions share the same ranking.
    static func decision(
        for typed: String, before: String?, after: String?,
        candidates: [String] = [], personalWords: Set<String> = [],
        isKnownWord: (String) -> Bool
    ) -> Decision? {
        guard let result = ranked(for: typed, before: before, after: after,
                                  candidates: candidates, personalWords: personalWords,
                                  isKnownWord: isKnownWord), result.confident else { return nil }
        return Decision(typed: typed, replacement: result.words[0])
    }

    static func suggestions(
        for typed: String, before: String?, after: String?,
        candidates: [String] = [], personalWords: Set<String> = [],
        isKnownWord: (String) -> Bool
    ) -> [String] {
        ranked(for: typed, before: before, after: after, candidates: candidates,
               personalWords: personalWords, isKnownWord: isKnownWord)?.words ?? []
    }

    /// Reuse this result when the caller needs both the suggestion bar and
    /// the automatic boundary decision.
    static func ranked(
        for typed: String, before: String?, after: String?,
        candidates: @autoclosure () -> [String] = [], personalWords: Set<String> = [],
        isKnownWord: (String) -> Bool
    ) -> Ranking? {
        let normalized = typed.replacingOccurrences(of: "’", with: "'")
        let source = normalized.lowercased()
        let context = before
        let personal = personalWords
        guard TypingBehavior.isCorrectionWord(source),
              !isProtectedContext(source, before: context, after: after),
              !personal.contains(source) else { return nil }
        let lower = normalized == source
        let title = normalized == source.prefix(1).uppercased() + String(source.dropFirst())
            && isSentenceStart(before: context, typed: typed)
        guard lower || title else { return nil }
        func style(_ word: String) -> String {
            let cased = title ? word.prefix(1).uppercased() + String(word.dropFirst()) : word
            return typed.contains("’") ? cased.replacingOccurrences(of: "'", with: "’") : cased
        }
        if let certain = certainTypos[source] {
            return Ranking(words: [style(certain)], confident: true)
        }
        let explicitSpacing = JoinedWords.hasExplicitSpacing(source)
        if !explicitSpacing && (TypingLexicon.frequency(source) != nil || isKnownWord(source)) { return nil }
        if let before, let split = JoinedWords.evaluate(source, before: before, after: after, personalWords: personal) {
            return Ranking(words: [preservingCase(of: typed, in: split.text)], confident: split.certain)
        }
        guard !explicitSpacing else { return nil }
        let candidates = candidates()
        guard !candidates.contains(where: { $0.lowercased() == source }) else { return nil }

        // Sentence-initial capitalization often marks a name. Only long words
        // with a strong lexical correction may pass this additional guard.
        guard lower || source.count >= 8 else { return nil }
        let nearby = Set(TypingLexicon.nearby(source))
        let supplied = Set(candidates.prefix(12).filter { $0 == $0.lowercased() })
        let pool = supplied.union(nearby)
        let previous = context.map { String($0.dropLast(typed.count)).split(whereSeparator: \.isWhitespace).last.map(String.init) } ?? nil
        let next = after?.split(whereSeparator: \.isWhitespace).first.map(String.init)
        func contextScore(_ word: String) -> Double {
            var count = 0
            if let previous { count += SwipeContext.count(previous.lowercased() + " " + word) }
            if let next { count += SwipeContext.count(word + " " + next.lowercased()) }
            return min(1.0, log1p(Double(count)) * 0.2)
        }
        var scored: [(word: String, score: Double, cost: Double, frequency: Double?)] = []
        for word in pool {
            guard word != source, !personal.contains(word),
                  TypingBehavior.isCorrectionWord(word),
                  let cost = editCost(source, word), cost <= 2.15, isKnownWord(word) else { continue }
            let frequency = TypingLexicon.frequency(word)
            let score = -cost * 2.0 + (frequency ?? 3.5) * 0.42 + contextScore(word)
            scored.append((word, score, cost, frequency))
        }
        scored.sort { $0.score == $1.score ? $0.word < $1.word : $0.score > $1.score }
        guard let best = scored.first else { return nil }
        let margin = scored.count > 1 ? best.score - scored[1].score : Double.infinity
        let limit = source.count >= 8 ? 2.15 : 1.25
        // Frequency alone should never settle two plausible short neighbors.
        let ambiguousShort = source.count <= 4 && scored.dropFirst().contains { $0.cost <= best.cost }
        let confident = !ambiguousShort && best.cost <= limit && margin >= (source.count <= 5 ? 0.75 : 0.6)
            && (lower || ((best.frequency ?? 0) >= 4.5 && best.cost <= 1.25))
        return Ranking(words: scored.prefix(3).map { style($0.word) }, confident: confident)
    }

    /// Optimal string alignment with bounded keyboard-aware costs. A stray
    /// trailing key is protected unless it repeats the preceding key.
    private static func editCost(_ source: String, _ target: String) -> Double? {
        if plausibleTypo(source, target) { return 0.8 }
        let a = Array(source), b = Array(target)
        guard abs(a.count - b.count) <= 2 else { return nil }
        // Fast path for a single internal insertion or deletion.
        if abs(a.count - b.count) == 1 {
            let longer = a.count > b.count ? a : b
            let shorter = a.count > b.count ? b : a
            let index = shorter.indices.first { longer[$0] != shorter[$0] } ?? shorter.count
            if index < longer.count - 1,
               longer.dropFirst(index + 1).elementsEqual(shorter.dropFirst(index)) {
                return min(a.count, b.count) >= 5 ? 1.0 : nil
            }
        }
        // Preserve short words with an extra suffix or a missing final letter.
        if a.count != b.count && (a.starts(with: b) || b.starts(with: a)) {
            let longer = a.count > b.count ? a : b
            let shorter = a.count > b.count ? b : a
            guard longer.count == shorter.count + 1, longer.last == shorter.last else { return nil }
        }
        guard min(a.count, b.count) >= 5 else { return nil }
        var d = Array(repeating: Array(repeating: 0.0, count: b.count + 1), count: a.count + 1)
        for i in 1...a.count { d[i][0] = Double(i) }
        for j in 1...b.count { d[0][j] = Double(j) }
        for i in 1...a.count {
            for j in 1...b.count {
                let substitution = a[i-1] == b[j-1] ? 0.0 : (areKeyboardNeighbors(a[i-1], b[j-1]) ? 0.8 : 1.25)
                let deletion = i > 1 && a[i-1] == a[i-2] ? 0.6 : 1.0
                let insertion = j > 1 && b[j-1] == b[j-2] ? 0.6 : 1.0
                d[i][j] = min(d[i-1][j] + deletion, d[i][j-1] + insertion,
                              d[i-1][j-1] + substitution)
                if i > 1 && j > 1 && a[i-1] == b[j-2] && a[i-2] == b[j-1] {
                    d[i][j] = min(d[i][j], d[i-2][j-2] + 0.7)
                }
            }
        }
        return d[a.count][b.count]
    }

    /// Optional phrase expansion. The caller should offer this only when the
    /// relevant phrase-completion preference is enabled.
    static func phraseCompletion(before: String?, enabled: Bool = false) -> Decision? {
        guard enabled, let before, before.last?.isWhitespace == true else { return nil }
        let tail = before.suffix(96)
        let line = tail.lastIndex(where: \.isNewline).map { tail[tail.index(after: $0)...] } ?? tail
        let words = line.split(whereSeparator: \.isWhitespace)
        for (phrase, replacement) in phrases where words.count >= phrase.count {
            let suffix = words.suffix(phrase.count)
            guard zip(suffix, phrase).allSatisfy({ $0.0.lowercased() == $0.1 }) else { continue }
            let typedPhrase = suffix.joined(separator: " ")
            return Decision(typed: typedPhrase, replacement: preservingCase(of: typedPhrase, in: replacement))
        }
        return nil
    }

    private static func isProtectedContext(_ word: String, before: String?, after: String?) -> Bool {
        guard let before else { return true }
        guard before.lowercased().replacingOccurrences(of: "’", with: "'").hasSuffix(word) else { return true }
        let prefix = String(before.dropLast(word.count)).lowercased().replacingOccurrences(of: "’", with: "'")
        let line = String(prefix.suffix(160).reversed().prefix(while: { !$0.isNewline }))
        if line.contains("`") || line.contains("{") || line.contains("}") || line.contains(">-") {
            return true
        }
        let currentTokenPrefix = String(prefix.reversed().prefix(while: { !$0.isWhitespace }).reversed())
        let currentTokenSuffix = String((after ?? "").prefix(while: { !$0.isWhitespace }))
        let surrounding = currentTokenPrefix + currentTokenSuffix
        if surrounding.contains("@") || surrounding.contains("/") || surrounding.contains("\\")
            || surrounding.contains("_") || surrounding.contains("#") || surrounding.contains("www.") {
            return true
        }
        if let previous = prefix.last, previous.isLetter || previous.isNumber || previous == "_" || previous == "." || previous == "-" || previous == "/" || previous == "\\" || previous == "#" {
            return true
        }
        if let after, let next = after.first {
            if next.isLetter || next.isNumber || next == "_" || next == "-" || next == "@" || next == "/" || next == "\\" { return true }
            if next == ".", after.dropFirst().first.map({ $0.isLetter || $0.isNumber }) == true { return true }
        }
        return false
    }

    private static func isSentenceStart(before: String?, typed: String) -> Bool {
        guard let before, before.hasSuffix(typed) else { return false }
        let prefix = before.dropLast(typed.count)
        for last in prefix.reversed() {
            if last.isNewline { return true }
            if !last.isWhitespace { return ".!?".contains(last) }
        }
        return true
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
                return areKeyboardNeighbors(a[i], b[i])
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
        // The extra key itself must repeat. A double letter elsewhere in
        // the word is no evidence that this edit was accidental.
        let index = shorter.indices.first { longer[$0] != shorter[$0] } ?? shorter.count
        guard index > 0, longer[index] == longer[index - 1] else { return false }
        return longer.dropFirst(index + 1).elementsEqual(shorter.dropFirst(index))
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

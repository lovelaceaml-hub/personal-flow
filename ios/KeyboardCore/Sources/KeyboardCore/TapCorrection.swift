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
        "wierd": "weird", "helo": "hello", "adress": "address", "mispelled": "misspelled", "adn": "and",
        "taht": "that", "thier": "their", "ive": "I've", "arent": "aren't", "werent": "weren't",
        "teh": "the", "dont": "don't", "doesnt": "doesn't", "didnt": "didn't", "isnt": "isn't",
        "wasnt": "wasn't", "couldnt": "couldn't", "wouldnt": "wouldn't", "shouldnt": "shouldn't",
        "youre": "you're", "theyre": "they're", "havent": "haven't", "hasnt": "hasn't"
    ]

    /// Boundary-time correction and explicit suggestions share the same ranking.
    static func decision(
        for typed: String, before: String?, after: String?,
        candidates: [String] = [], personalWords: Set<String> = [],
        level: CorrectionLevel = .balanced, isKnownWord: (String) -> Bool
    ) -> Decision? {
        guard let result = ranked(for: typed, before: before, after: after,
                                  candidates: candidates, personalWords: personalWords, level: level,
                                  isKnownWord: isKnownWord), result.confident else { return nil }
        return Decision(typed: typed, replacement: result.words[0])
    }

    /// Reuse this result when the caller needs both the suggestion bar and
    /// the automatic boundary decision.
    static func ranked(
        for typed: String, before: String?, after: String?,
        candidates: @autoclosure () -> [String] = [], personalWords: Set<String> = [],
        level: CorrectionLevel = .balanced, automaticInitial: Bool = false,
        isKnownWord: (String) -> Bool
    ) -> Ranking? {
        let normalized = typed.replacingOccurrences(of: "’", with: "'")
        let source = normalized.lowercased()
        let context = before.map { String($0.suffix(160)) }
        let personal = personalWords
        guard TypingBehavior.isCorrectionWord(source),
              !isProtectedContext(source, before: context, after: after),
              !personal.contains(source) else { return nil }
        let lower = normalized == source
        let title = normalized == source.prefix(1).uppercased() + String(source.dropFirst())
            && isSentenceStart(before: context, typed: typed)
        let joined = JoinedWords.hasExplicitSpacing(source)
        let caps = normalized == source.uppercased()
        let initialCap = normalized == source.prefix(1).uppercased() + source.dropFirst()
        guard lower || initialCap || caps || joined else { return nil }
        func style(_ word: String) -> String {
            let cased = title ? word.prefix(1).uppercased() + String(word.dropFirst()) : word
            return typed.contains("’") ? cased.replacingOccurrences(of: "'", with: "’") : cased
        }
        if lower || title, let certain = certainTypos[source] {
            return Ranking(words: [style(certain)], confident: true)
        }
        if !joined && (TypingLexicon.frequency(source) != nil || isKnownWord(source)) { return nil }
        if let before, let split = JoinedWords.evaluate(source, before: before, after: after, personalWords: personal, level: level) {
            return Ranking(words: [preservingCase(of: typed, in: split.text)], confident: split.certain)
        }
        guard !joined else { return nil }
        let nearby = Set(TypingLexicon.nearby(source))
        // Skip the deeper search on clear, common single-key repairs.
        let direct = nearby.count == 1 && nearby.contains { word in
            (TypingLexicon.frequency(word) ?? 0) >= 4.7 && (editCost(source, word) ?? 2) <= 0.8
        }
        let combined = direct ? [] : TypingLexicon.combinedSlips(source, neighbors: neighborKeys)
        if nearby.isEmpty, let before, let split = JoinedWords.fuzzy(source, before: before, after: after,
                                                     personalWords: personal, level: level) {
            // A plausible single word should not silently turn into two
            // unrelated words merely because their pair exists in the corpus.
            let spaced = preservingCase(of: typed, in: split.text)
            let alternative = combined.sorted().first { word in
                !personal.contains(word) && (TypingLexicon.frequency(word) ?? 0) >= 4.7 &&
                    (editCost(source, word) ?? 2) <= 1.6 && isKnownWord(word)
            }
            if let alternative {
                return Ranking(words: [spaced, preservingCase(of: typed, in: alternative)], confident: false)
            }
            return Ranking(words: [spaced], confident: split.certain)
        }
        guard lower || title else { return nil }
        let candidates = candidates()
        guard !candidates.contains(where: { $0.lowercased() == source }) else { return nil }

        // The keyboard's automatic Shift should not shield a short typo.
        // Keep manually capitalized names protected.
        let autoTitle = automaticInitial && title && source.count >= 5
        guard lower || autoTitle || source.count >= 8 else { return nil }
        let supplied = Set(candidates.prefix(12).filter { $0 == $0.lowercased() })
        let pool = supplied.union(nearby).union(combined)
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
        let multiple = combined.contains(best.word) && !nearby.contains(best.word)
        let confident: Bool
        if multiple {
            // Require common words, physical key evidence and a clear win.
            // An isolated system guess does not establish a two-error repair.
            let minimum = level == .aggressive ? 4.2 : 4.7
            let maxCost = level == .aggressive ? 1.85 : 1.6
            confident = (lower || autoTitle) && level != .conservative && (best.frequency ?? 0) >= minimum &&
                best.cost <= maxCost && margin >= level.automaticMargin
        } else {
            let limit = source.count >= 8 ? 2.15 : 1.25
            // Frequency alone should never settle two plausible short neighbors.
            let ambiguousShort = source.count <= 4 && scored.dropFirst().contains { $0.cost <= best.cost }
            let shortOmission = source.count == 4 && best.word.count == 5 && best.cost == 1
            let supported = (!shortOmission && (lower || source.count >= 8)) ||
                (level != .conservative && (best.frequency ?? 0) >= 5.0)
            // A closer spelling can still be the wrong word when two adjacent
            // key slips explain a more common alternative. Offer both on a tie.
            let competing = scored.dropFirst().contains {
                combined.contains($0.word) && $0.cost <= 1.6 && ($0.frequency ?? 0) > (best.frequency ?? 0) &&
                    best.score - $0.score < level.automaticMargin * 1.6
            }
            let requiredMargin = level.automaticMargin * (source.count <= 5 ? 1 : 0.8)
            confident = supported && !ambiguousShort && !competing && best.cost <= limit &&
                margin >= requiredMargin &&
                (lower || ((best.frequency ?? 0) >= 4.5 && best.cost <= 1.25))
        }
        return Ranking(words: scored.prefix(3).map { style($0.word) }, confident: confident)
    }

    /// Optimal string alignment with bounded keyboard-aware costs. A stray
    /// trailing key is protected unless it repeats the preceding key.
    private static func editCost(_ source: String, _ target: String) -> Double? {
        let a = Array(source), b = Array(target)
        guard abs(a.count - b.count) <= 2 else { return nil }
        if a.count == b.count {
            let changes = a.indices.filter { a[$0] != b[$0] }
            if changes.count == 1, let i = changes.first, areKeyboardNeighbors(a[i], b[i]) { return 0.8 }
            if changes.count == 2, changes[1] == changes[0] + 1 {
                let i = changes[0], j = changes[1]
                if a[i] == b[j] && a[j] == b[i] { return 0.7 }
                if a[i] == a[j], b[i] == b[j], areKeyboardNeighbors(a[i], b[i]) { return 0.8 }
            }
        } else {
            let longer = a.count > b.count ? a : b
            let shorter = a.count > b.count ? b : a
            if longer.count == shorter.count + 1 {
                let i = shorter.indices.first { longer[$0] != shorter[$0] } ?? shorter.count
                if longer.dropFirst(i + 1).elementsEqual(shorter.dropFirst(i)) {
                    if longer[i] == "'" || (i > 0 && longer[i] == longer[i - 1]) { return 0.8 }
                    // A suffix can be intentional. Never remove it just because
                    // the word happens to contain a repeated letter elsewhere.
                    let internalOmission = a.count == 4 && b.count == 5 && i > 0
                    return i < shorter.count && (shorter.count >= 5 || internalOmission) ? 1.0 : nil
                }
            }
            if longer.starts(with: shorter) { return nil }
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
        guard let original = before else { return true }
        let before = String(original.suffix(160))
        guard before.lowercased().replacingOccurrences(of: "’", with: "'").hasSuffix(word) else { return true }
        let prefix = String(before.dropLast(word.count)).lowercased().replacingOccurrences(of: "’", with: "'")
        let line = String(prefix.suffix(160).reversed().prefix(while: { !$0.isNewline }).reversed())
        if line.contains(where: { "`{}=<>".contains($0) }) {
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

    // Cache coordinates once. Edit scoring can compare many candidate letters.
    private static let keyPositions: [Character: (Double, Double)] = {
        var positions: [Character: (Double, Double)] = [:]
        for (row, letters) in ["qwertyuiop", "asdfghjkl", "zxcvbnm"].enumerated() {
            let offset = [0.0, 0.5, 1.5][row]
            for (column, letter) in letters.enumerated() {
                positions[letter] = (Double(column) + offset, Double(row))
            }
        }
        return positions
    }()

    private static let neighborKeys: [UInt8: [UInt8]] = {
        var result = [UInt8: [UInt8]]()
        for key in keyPositions.keys {
            guard let code = key.asciiValue else { continue }
            result[code] = keyPositions.keys.filter { areKeyboardNeighbors(key, $0) }.compactMap(\.asciiValue)
        }
        return result
    }()

    private static func areKeyboardNeighbors(_ lhs: Character, _ rhs: Character) -> Bool {
        guard let a = keyPositions[lhs], let b = keyPositions[rhs] else { return false }
        let dx = a.0 - b.0, dy = a.1 - b.1
        return dx * dx + dy * dy <= 1.44 && (dx != 0 || dy != 0)
    }
}

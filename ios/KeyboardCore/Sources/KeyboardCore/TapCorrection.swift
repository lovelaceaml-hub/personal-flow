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
        "youre": "you're", "theyre": "they're", "havent": "haven't", "hasnt": "hasn't",
        "im": "I'm", "thats": "that's", "whats": "what's", "theres": "there's", "cant": "can't",
        "hes": "he's", "shes": "she's", "theyll": "they'll", "weve": "we've", "itll": "it'll",
        "youve": "you've", "theyve": "they've", "shouldve": "should've", "couldve": "could've",
        "wouldve": "would've", "wont": "won't", "hadnt": "hadn't", "mustnt": "mustn't", "itd": "it'd",
        "youd": "you'd", "youll": "you'll", "hed": "he'd", "theyd": "they'd", "whos": "who's",
        "heres": "here's", "wheres": "where's", "hows": "how's", "thatll": "that'll"
    ]

    /// Real words that are also a contraction without its apostrophe. Offer only.
    private static let possibleContractions: [String: String] = [
        "lets": "let's", "ill": "I'll", "id": "I'd",
        "well": "we'll", "were": "we're", "shed": "she'd"
    ]

    /// Only the contraction tables cover two-letter words.
    static func minimumLength(for word: String) -> Int {
        ["im", "id"].contains(word.lowercased()) ? 2 : 3
    }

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
        evidence: [TapCalibration.Evidence] = [], isKnownWord: (String) -> Bool
    ) -> Ranking? {
        let normalized = typed.replacingOccurrences(of: "’", with: "'")
        let source = normalized.lowercased()
        let context = before.map { String($0.suffix(160)) }
        let personal = personalWords
        guard TypingBehavior.isCorrectionWord(source, minimumLength: minimumLength(for: source)),
              !isProtectedContext(source, before: context, after: after),
              !personal.contains(source) else { return nil }
        let lower = normalized == source
        let title = normalized == source.prefix(1).uppercased() + String(source.dropFirst())
            && isSentenceStart(before: context, typed: typed)
        let joined = JoinedWords.hasExplicitSpacing(source)
        // "I'm" keeps its capital anywhere, so a capital there says nothing about a name.
        let capitalI = normalized.first == "I" && normalized.dropFirst() == source.dropFirst()
        if let certain = certainTypos[source], lower || title || (capitalI && certain.hasPrefix("I'")) {
            let cased = title ? certain.prefix(1).uppercased() + certain.dropFirst() : certain
            return Ranking(words: [typed.contains("’") ? cased.replacingOccurrences(of: "'", with: "’") : cased],
                           confident: true)
        }
        if let contraction = possibleContractions[source], lower || title {
            return Ranking(words: [preservingCase(of: typed, in: contraction)], confident: false)
        }
        // The checker accepts many names only with their capital.
        if !joined && (TypingLexicon.frequency(source) != nil || isKnownWord(source)
                       || (normalized != source && isKnownWord(normalized))) { return nil }

        // Explicit phrases have priority over spelling guesses. For all other
        // words, let a plausible single spelling compete with the best split.
        let nearby = joined ? Set<String>() : Set(TypingLexicon.nearby(source))
        let splits = JoinedWords.candidates(source, before: context ?? "", after: after,
                                           personalWords: personal, level: level,
                                           allowEdits: nearby.isEmpty)
        let spaced = splits.map { preservingCase(of: typed, in: $0.text) }
        let split = splits.first.map { top in
            Ranking(words: spaced, confident: top.certain)
        }
        if joined { return split }
        let exact = spaced.first.map { $0.lowercased().replacingOccurrences(of: " ", with: "") == source } ?? false
        // An observed high-frequency pair (e.g. "a little") must win over
        // deleting its leading word as if that tap had been accidental.
        if let split, split.confident, exact, nearby.isEmpty || splits[0].attested {
            return split
        }
        let autoTitle = automaticInitial && title
        guard lower || (title && (autoTitle || source.count >= 8)) else { return split }
        let guesses = candidates()
        guard !guesses.contains(where: { $0.lowercased() == source }) else { return nil }

        let touch = evidence.isEmpty ? [:] : TapCalibration.alternatives(for: source, evidence: evidence)
        let spelling = rankWord(source, before: context, after: after, nearby: nearby, touch: touch,
                                candidates: guesses, personal: personal, level: level,
                                lower: lower, autoTitle: autoTitle, isKnownWord: isKnownWord)
        guard let spelling, let best = spelling.words.first else { return split }
        let words = spelling.words.map { word -> String in
            let styled = title ? word.prefix(1).uppercased() + word.dropFirst() : word
            return typed.contains("’") ? styled.replacingOccurrences(of: "'", with: "’") : styled
        }
        guard let split else { return Ranking(words: words, confident: spelling.confident) }
        // A reliable single-key repair takes precedence over an inferred
        // phrase. When two weak explanations compete, show both and keep
        // the literal until the user chooses.
        let direct = nearby.contains(best) && spelling.confident
        let preferSplit = !direct && (exact || (split.confident && !spelling.confident))
        let primary = preferSplit ? spaced : words
        let alternate = preferSplit ? words : spaced
        let options = [primary[0], alternate[0]] + primary.dropFirst().prefix(1)
        let confident = direct || (preferSplit && split.confident && !spelling.confident) ||
            (!preferSplit && spelling.confident && !split.confident && !exact)
        return Ranking(words: Array(options), confident: confident)
    }

    private static func rankWord(
        _ source: String, before context: String?, after: String?,
        nearby: Set<String>, touch: [String: Double], candidates: [String],
        personal: Set<String>, level: CorrectionLevel, lower: Bool,
        autoTitle: Bool, isKnownWord: (String) -> Bool
    ) -> Ranking? {
        let direct = nearby.count == 1 && nearby.contains { word in
            (TypingLexicon.frequency(word) ?? 0) >= 4.7 && (editCost(source, word) ?? 2) <= 0.8
        }
        let combined = direct ? [] : TypingLexicon.combinedSlips(source, neighbors: neighborKeys)
        let supplied = Set(candidates.prefix(12).filter { $0 == $0.lowercased() })
        let pool = supplied.union(nearby).union(combined).union(touch.keys)
        let previous = context.map { String($0.dropLast(source.count)).split(whereSeparator: \.isWhitespace).last.map(String.init) } ?? nil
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
            let score = -cost * 2.0 + (frequency ?? 3.5) * 0.42 + contextScore(word) + (touch[word] ?? 0)
            scored.append((word, score, cost, frequency))
        }
        scored.sort { $0.score == $1.score ? $0.word < $1.word : $0.score > $1.score }
        guard let best = scored.first else { return nil }
        let margin = scored.count > 1 ? best.score - scored[1].score : Double.infinity
        let multiple = !nearby.contains(best.word) &&
            (combined.contains(best.word) || touch[best.word] != nil)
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
            let supportedByTap = level != .conservative && source.count == 4 &&
                (touch[best.word] ?? 0) >= 0.42 && (best.frequency ?? 0) >= 5 && best.cost <= 0.8
            let ambiguousShort = source.count <= 4 && !supportedByTap &&
                scored.dropFirst().contains { $0.cost <= best.cost }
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
            // The checker also accepts rare words, so a missing or low frequency is
            // no evidence. A short word needs a more common match than a long one.
            let frequency = best.frequency ?? 0
            let common = frequency >= (source.count >= 8 ? 3.0 : 4.0)
            let evidenced = common && (source.count > 3 || best.cost == 0.7 || frequency >= 6.3
                || (touch[best.word] ?? 0) > 0)
            confident = supported && evidenced && !ambiguousShort && !competing && best.cost <= limit &&
                margin >= requiredMargin &&
                (lower || ((best.frequency ?? 0) >= 4.5 && best.cost <= 1.25))
        }
        // A short first word can be a name or slang the checker does not know, such as Jhon or Heyy.
        // Only a very common word replaces it.
        let mayBeName = autoTitle && source.count < 5 && (best.frequency ?? 0) < 6
        return Ranking(words: scored.prefix(3).map(\.word), confident: confident && !mayBeName)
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
        if LiteralContext.protects(before: before, after: after) { return true }
        if let previous = prefix.last, previous.isLetter || previous.isNumber || ".-".contains(previous) {
            return true
        }
        if let after, let next = after.first {
            if next.isLetter || next.isNumber || next == "-" { return true }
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

    static func areKeyboardNeighbors(_ lhs: Character, _ rhs: Character) -> Bool {
        guard let a = keyPositions[lhs], let b = keyPositions[rhs] else { return false }
        let dx = a.0 - b.0, dy = a.1 - b.1
        return dx * dx + dy * dy <= 1.44 && (dx != 0 || dy != 0)
    }
}

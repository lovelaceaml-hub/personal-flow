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

    /// Short forms of chat that no checker knows. They are meant as typed.
    private static let chat: Set<String> = Set("""
        afaik asap bff bffs brb btw dm dms fomo ftw fwiw fyi gg gtg hbu hmu icymi idc idk iirc ikr ily imho imo irl iykyk
        jk lmao lmk lol lmfao nbd ngl np nvm omg omw pls plz ppl rofl rsvp smh sry tbh tbt tfw thx tldr tmi ttyl ty tysm
        ur wbu wdym wfh wtf wth wya xoxo yw ya yall yolo yup nah nope gonna wanna gotta kinda lemme gimme dunno cuz bday
        congrats prob probs def obvi tho thru fam bestie bruh bro sis yikes ugh hmm hmmm haha hahaha hehe aww yay
        """.split(whereSeparator: \.isWhitespace).map(String.init))

    /// A word of any length can be repaired. How likely a repair is decides, never the number of letters.
    static func minimumLength(for word: String) -> Int { 1 }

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
        guard let found = weighed(typed, before: before, after: after, personalWords: personalWords,
                                  automaticInitial: automaticInitial, evidence: evidence, isKnownWord: isKnownWord) else { return nil }
        let margin = found.onlyApostrophe ? TypingDecoder.apostropheMargin(found.kind, level) : TypingDecoder.margin(found.kind, level)
        let confident = margin.map { found.lead > $0 } == true && found.mayReplace
        // A word that was left as typed still gets its likely repairs in the bar.
        guard confident || (!found.chosenCapital && (found.kind == .unknown || found.onlyApostrophe || found.lead > 0)) else { return nil }
        let words = found.readings.prefix(3).map { text in
            let styled = typed.first?.isUppercase == true ? text.prefix(1).uppercased() + text.dropFirst() : text
            return typed.contains("’") ? styled.replacingOccurrences(of: "'", with: "’") : styled
        }
        return Ranking(words: words, confident: confident)
    }

    /// What the decoder finds for a typed word, before the level decides whether that is enough.
    struct Weighed {
        let readings: [String]
        /// How far the best reading is ahead of "exactly what was typed".
        let lead: Float
        let kind: TypingDecoder.Kind
        let onlyApostrophe: Bool
        /// The person asked for this capital with Shift, so the word is probably a name.
        let chosenCapital: Bool
        let mayReplace: Bool
    }

    static func weighed(_ typed: String, before: String?, after: String?, personalWords: Set<String>, automaticInitial: Bool,
                        evidence: [TapCalibration.Evidence], isKnownWord: (String) -> Bool) -> Weighed? {
        let normalized = typed.replacingOccurrences(of: "’", with: "'")
        let source = normalized.lowercased()
        let context = before.map { String($0.suffix(160)) }
        guard TypingBehavior.isCorrectionWord(source, minimumLength: 1), let letters = WordTree.letters(source),
              !isProtectedContext(source, before: context, after: after),
              !personalWords.contains(source), !chat.contains(source) else { return nil }
        let capital = source.prefix(1).uppercased() + source.dropFirst()
        // Capitals inside a word mean a name or a code.
        let title = normalized != source
        guard !title || normalized == capital else { return nil }
        let starts = title && isSentenceStart(before: context, typed: typed)
        let chosen = title && !(starts && (automaticInitial || source.count >= 8))

        let previous = context.flatMap(previousWord(before: typed.count))
        let taps = TouchModel.taps(letters, evidence: evidence)
        let decoder = TypingDecoder(tree: .shared)
        let readings = decoder.readings(taps, after: previous, limit: 6).filter { reading in
            // An apostrophe that was typed stays, at most it moves.
            reading.text.lowercased() != source && (!source.contains("'") || onlyApostrophe(reading.text, source))
                && reading.words.allSatisfy { TypingLexicon.frequency($0) != nil || isKnownWord($0) }
        }
        guard let best = readings.first else { return nil }
        // "Dont" and "alot": the letters are right and only the spelling is not.
        let apostrophe = !source.contains("'") && onlyApostrophe(best.text, source) || WordTree.slips.contains(source)
        let kind: TypingDecoder.Kind = decoder.tree.id(source) != nil ? .listed : WordTree.slips.contains(source) ? .unknown
            : isKnownWord(source) ? .accepted : isKnownWord(capital) ? .name : .unknown
        // The checker knows it with the capital it was typed with.
        if title && kind == .name { return nil }
        // A short first word can be a name or slang that no checker knows, such as Kye or Heyy. Only a very common
        // word replaces it.
        let mayBeName = title && kind == .unknown && source.count < 5 && !apostrophe
            && (TypingLexicon.frequency(best.text) ?? 0) < 6
        // Three words or more in one, with a rare word among them, are more often a handle or a tag.
        let handle = best.words.count > 2 && best.words.contains { (TypingLexicon.frequency($0) ?? 0) < 4.5 }
        return Weighed(readings: readings.map(\.text), lead: best.score - decoder.literal(source, taps, after: previous, known: kind == .accepted),
                       kind: kind,
                       onlyApostrophe: apostrophe, chosenCapital: chosen,
                       mayReplace: (!chosen || (apostrophe && (starts || best.text.hasPrefix("I'")))) && !stretched(source, best.text)
                           && !mayBeName && !handle)
    }

    /// The word before the one being typed, or nil at the start of a sentence or after other punctuation.
    private static func previousWord(before length: Int) -> (String) -> String? {
        { context in
            guard let last = context.dropLast(length).split(whereSeparator: \.isWhitespace).last,
                  let end = last.last, end.isLetter else { return nil }
            return TypingLexicon.normalized(String(last))
        }
    }

    /// Whether two spellings differ only in their apostrophes.
    private static func onlyApostrophe(_ a: String, _ b: String) -> Bool {
        a.contains("'") && a.lowercased().filter { $0 != "'" } == b.filter { $0 != "'" }
    }

    /// "Sooo" and "heyyy" are meant that way, "alll" is a slip.
    private static func stretched(_ source: String, _ word: String) -> Bool {
        guard let last = source.last, source.suffix(3).allSatisfy({ $0 == last }), source.count > 3 else { return false }
        let base = String(source.prefix { $0 != last })
        return word.lowercased() == base + String(last)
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

    static func areKeyboardNeighbors(_ lhs: Character, _ rhs: Character) -> Bool {
        guard let a = keyPositions[lhs], let b = keyPositions[rhs] else { return false }
        let dx = a.0 - b.0, dy = a.1 - b.1
        return dx * dx + dy * dy <= 1.44 && (dx != 0 || dy != 0)
    }
}

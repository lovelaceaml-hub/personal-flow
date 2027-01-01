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

    /// Boundary-time correction and explicit suggestions share the same ranking.
    static func decision(
        for typed: String, before: String?, after: String?,
        personalWords: Set<String> = [],
        isKnownWord: (String) -> Bool
    ) -> Decision? {
        guard let result = ranked(for: typed, before: before, after: after,
                                  personalWords: personalWords,
                                  isKnownWord: isKnownWord), result.confident else { return nil }
        return Decision(typed: typed, replacement: result.words[0])
    }

    /// Reuse this result when the caller needs both the suggestion bar and
    /// the automatic boundary decision.
    static func ranked(
        for typed: String, before: String?, after: String?,
        personalWords: Set<String> = [],
        automaticInitial: Bool = false,
        evidence: [TouchEvidence] = [], isKnownWord: (String) -> Bool
    ) -> Ranking? {
        guard let found = weighed(typed, before: before, after: after, personalWords: personalWords,
                                  automaticInitial: automaticInitial, evidence: evidence, isKnownWord: isKnownWord) else { return nil }
        let margin = TypingDecoder.margin(found.kind, onlyApostrophe: found.onlyApostrophe)
        // When the typed spelling is very unlikely, fix a slip like "quuet" more readily.
        // Require the full lead to supply extra letters or to change a known word.
        let clearTypo = found.kind == .unknown && found.lead > TypingDecoder.clear
            && found.readings[0].utf8.count <= typed.utf8.count
        let confident = found.mayReplace && found.lead > margin && found.gap > (clearTypo ? 2.5 : TypingDecoder.clear)
        // A word that was left as typed still gets its likely repairs in the bar.
        guard confident || (found.chosenCapital ? found.starts && found.lead > 0
            : found.kind == .unknown || found.onlyApostrophe || found.lead > 0) else { return nil }
        let words = found.readings.prefix(3).map { text in
            if typed.count > 1, typed == typed.uppercased() { return text.uppercased() }
            let styled = typed.first?.isUppercase == true ? text.prefix(1).uppercased() + text.dropFirst() : text
            return typed.contains("’") ? styled.replacingOccurrences(of: "'", with: "’") : styled
        }
        return Ranking(words: words, confident: confident)
    }

    /// What the decoder finds for a typed word, before deciding whether to replace the word.
    struct Weighed {
        let readings: [String]
        /// How far the best reading is ahead of "exactly what was typed".
        let lead: Float
        /// How far it is ahead of the next reading that competes with it.
        let gap: Float
        let kind: TypingDecoder.Kind
        let onlyApostrophe: Bool
        /// The person asked for this capital with Shift, so the word is probably a name.
        let chosenCapital: Bool
        let starts: Bool
        let mayReplace: Bool
    }

    static func weighed(_ typed: String, before: String?, after: String?, personalWords: Set<String>, automaticInitial: Bool,
                        evidence: [TouchEvidence], isKnownWord: (String) -> Bool) -> Weighed? {
        let normalized = typed.replacingOccurrences(of: "’", with: "'")
        let source = normalized.lowercased()
        let context = before.map { String($0.suffix(160)) }
        guard TypingBehavior.isCorrectionWord(source, minimumLength: 1), let letters = WordTree.letters(source),
              !isProtectedContext(source, before: context, after: after),
              !personalWords.contains(source), !chat.contains(source) else { return nil }
        let capital = source.prefix(1).uppercased() + source.dropFirst()
        // Capitals inside a word mean a name or a code. Two long words without their space are only offered.
        let title = normalized != source
        guard !title || normalized == capital else { return isKnownWord(normalized) ? nil : joined(source) }
        let starts = title && isSentenceStart(before: context, typed: typed)
        let chosen = title && !(starts && (automaticInitial || source.count >= 8))

        let previous = context.flatMap(previousWord(before: typed.count))
        let taps = TouchModel.taps(letters, evidence: evidence)
        let decoder = TypingDecoder(tree: .shared)
        let found = decoder.readings(taps, after: previous, limit: 6).filter { reading in
            // An apostrophe that was typed stays, at most it moves.
            reading.text.lowercased() != source && (!source.contains("'") || onlyApostrophe(reading.text, source))
                && reading.words.allSatisfy { $0.count == 1 || TypingLexicon.frequency($0) != nil || isKnownWord($0) }
        }
        // The bar offers a saved name by itself, with its own capitals. Never put it in without asking.
        func isPersonal(_ text: String) -> Bool { personalWords.contains(TypingLexicon.normalized(text)) }
        let readings = found.filter { !isPersonal($0.text) }
        guard let best = readings.first, let likeliest = found.first else { return nil }
        // "Dont" and "alot": the letters are right and only the spelling is not.
        let apostrophe = !source.contains("'") && onlyApostrophe(best.text, source) || WordTree.slips.contains(source)
        // The checker decides what is a word. The list has common slips too, such as "te", and only says how common.
        let kind: TypingDecoder.Kind = WordTree.slips.contains(source) ? .unknown
            : isKnownWord(source) ? (decoder.tree.id(source) != nil ? .listed : .accepted) : isKnownWord(capital) ? .name : .unknown
        // The checker knows it with the capital it was typed with. "Im" is still "I'm".
        if title && kind == .name && !apostrophe { return nil }
        // A short first word can be a name or slang that no checker knows, such as Kye or Heyy. Only a very common
        // word replaces it.
        let mayBeName = title && kind == .unknown && source.count < 5 && !apostrophe
            && (TypingLexicon.frequency(best.text) ?? 0) < 6
        // Three words or more in one, with a rare word among them, are more often a handle or a tag.
        let handle = best.words.count > 2 && best.words.contains { (TypingLexicon.frequency($0) ?? 0) < 4.5 }
        // When every letter is right, only another way to space them competes: "the sea" and "these a".
        let right = bare(best.text) == source
        let next = found.first { plain($0.text) != plain(best.text) && (!right || bare($0.text) == source) }
        // "Toher" is "to her" without its space at least as often as a slip for "other", so the bar asks.
        let twoWords = !right && found.contains { reading in
            reading.words.count == 2 && bare(reading.text) == source
                && reading.words.allSatisfy { $0.count == 1 || (TypingLexicon.frequency($0) ?? 0) >= 6 }
        }
        return Weighed(readings: readings.map(\.text), lead: best.score - decoder.literal(source, taps, after: previous, known: kind == .accepted),
                       gap: next.map { best.score - $0.score } ?? .infinity, kind: kind,
                       onlyApostrophe: apostrophe, chosenCapital: chosen, starts: starts,
                       mayReplace: (!chosen || (apostrophe && (starts || best.text.hasPrefix("I'")))) && !stretched(source, best.text)
                           && !mayBeName && !handle && !twoWords && !isPersonal(likeliest.text))
    }

    /// Offers "Keyboards work" for "KeyboardsWork".
    private static func joined(_ source: String) -> Weighed? {
        guard source.count >= 8, let letters = WordTree.letters(source) else { return nil }
        let found = TypingDecoder(tree: .shared).readings(TouchModel.taps(letters, evidence: []), after: nil).filter { reading in
            reading.words.count > 1 && bare(reading.text) == source && reading.words.allSatisfy { $0.count > 3 }
        }
        guard !found.isEmpty else { return nil }
        return Weighed(readings: found.map(\.text), lead: 1, gap: 0, kind: .unknown, onlyApostrophe: false, chosenCapital: false,
                       starts: false, mayReplace: false)
    }

    /// The word before the one being typed, or nil at the start of a sentence or after other punctuation.
    private static func previousWord(before length: Int) -> (String) -> String? {
        { context in
            guard let last = context.dropLast(length).split(whereSeparator: \.isWhitespace).last,
                  let end = last.last, end.isLetter else { return nil }
            return TypingLexicon.normalized(String(last))
        }
    }

    private static func plain(_ text: String) -> String { text.lowercased().filter { $0 != "'" } }
    private static func bare(_ text: String) -> String { plain(text).filter { $0 != " " } }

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
        if let previous = prefix.last, previous.isLetter || previous.isNumber || (".-".contains(previous) && !TypedToken.afterDots(prefix)) {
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
}

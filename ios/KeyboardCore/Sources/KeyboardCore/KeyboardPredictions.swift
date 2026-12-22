import Foundation

/// Common English continuations supplement the system spelling checker.
/// No text is logged or learned from the host.
enum KeyboardPredictions {
    private static func key(_ word: String) -> String { TypingLexicon.normalized(word) }

    // A bounded set of familiar words keeps next-word lookup inexpensive.
    private static let fallbackWords: [String] = {
        Set(TypingLexicon.completions("", limit: 96) + ["the", "to", "and"]).sorted()
    }()
    private static let next: [String: [String]] = [
        "i": ["am", "will", "have"], "i'm": ["going", "not", "so"],
        "i will": ["be", "send", "let"], "i am": ["going", "not", "so"],
        "i have": ["a", "to", "been"], "i would": ["like", "love", "be"],
        "i think": ["we", "it", "that"], "let me": ["know", "check", "see"],
        "can you": ["please", "send", "help"], "could you": ["please", "send", "help"],
        "do you": ["have", "want", "know"], "are you": ["going", "still", "free"],
        "how are": ["you", "things", "we"], "thank you": ["for", "so", "very"],
        "talk to": ["you", "me", "the"], "see you": ["soon", "tomorrow", "then"],
        "on my": ["way", "phone", "end"], "have a": ["great", "good", "nice"],
        "going to": ["the", "be", "get"], "would like": ["to", "a", "the"],
        "thank": ["you", "everyone", "them"], "thanks": ["for", "so", "again"],
        "please": ["let", "send", "confirm"], "let": ["me", "us", "them"],
        "can": ["you", "we", "I"], "could": ["you", "we", "I"],
        "will": ["be", "send", "you"], "would": ["you", "like", "be"],
        "we": ["can", "will", "are"], "you": ["are", "can", "have"],
        "they": ["are", "will", "have"], "it": ["is", "was", "will"],
        "is": ["the", "a", "that"], "are": ["you", "we", "the"],
        "do": ["you", "we", "not"], "did": ["you", "we", "not"],
        "what": ["is", "time", "are"], "when": ["you", "can", "is"],
        "how": ["are", "can", "much"], "where": ["is", "are", "can"],
        "that": ["is", "you", "we"], "this": ["is", "week", "will"],
        "there": ["is", "are", "was"], "need": ["to", "a", "the"],
        "want": ["to", "a", "the"], "have": ["a", "to", "the"],
        "like": ["to", "a", "the"], "going": ["to", "on", "back"],
        "see": ["you", "the", "if"], "love": ["you", "it", "this"],
        "call": ["me", "you", "back"], "send": ["me", "you", "the"],
        "check": ["the", "in", "on"], "hello": ["world", "there", "everyone"],
        "hi": ["there", "everyone", "how"], "good": ["morning", "night", "afternoon"],
        "happy": ["birthday", "to", "new"], "happy new": ["year", "beginning", "chapter"],
        "on": ["the", "my", "a"], "in": ["the", "a", "my"],
        "for": ["the", "your", "a"], "to": ["the", "be", "you"],
        "and": ["I", "the", "then"], "of": ["the", "your", "a"],
        "at": ["the", "home", "work"], "with": ["you", "the", "me"],
        "a": ["few", "good", "little"], "the": ["same", "first", "next"],
        "my": ["phone", "way", "family"], "your": ["time", "help", "message"],
        "what time": ["is", "are", "does"], "how long": ["will", "does", "is"],
        "how much": ["is", "do", "does"], "do we": ["have", "need", "want"],
        "can we": ["meet", "talk", "get"], "will you": ["be", "please", "have"],
        "would you": ["like", "be", "please"], "let's": ["go", "meet", "talk"],
        "i'll": ["be", "let", "call"], "i've": ["been", "got", "already"],
        "i can": ["do", "help", "send"], "i need": ["to", "a", "some"],
        "i don't": ["know", "think", "have"], "don't": ["forget", "know", "worry"],
        "don't forget": ["to", "the", "your"], "i hope": ["you", "it", "we"],
        "are we": ["still", "going", "meeting"], "we are": ["going", "on", "still"],
        "on the": ["way", "phone", "same"], "be there": ["in", "at", "soon"],
        "get back": ["to", "home", "from"], "get home": ["safe", "soon", "today"],
        "call me": ["when", "back", "at"], "let you": ["know", "go", "see"],
        "as soon": ["as"], "looking forward": ["to"],
        "sounds": ["good", "great", "like"], "no": ["problem", "worries", "thanks"],
        "running": ["late", "out", "a"], "right": ["now", "away", "there"],
        "let me know": ["if", "when", "what"], "let you know": ["when", "if", "as"],
        "as soon as": ["possible", "I", "you"], "looking forward to": ["seeing", "it", "hearing"],
        "thank you for": ["your", "the", "everything"], "thanks for the": ["update", "help", "reminder"],
        "i will be": ["there", "home", "back"], "i'll be there": ["in", "at", "soon"],
        "i am going": ["to", "home", "out"], "i'm on my": ["way", "phone", "own"],
        "i'm running": ["late", "behind", "out"], "running late": ["today", "for", "again"],
        "can you please": ["send", "check", "call"], "do you want": ["to", "me", "a"],
        "do you have": ["a", "any", "time"], "when you get": ["home", "a", "there"],
        "how are you": ["doing", "feeling", "today"], "hope you are": ["doing", "well", "having"],
        "see you in": ["a", "the", "ten"], "have a great": ["day", "weekend", "time"],
        "get back to": ["you", "me", "work"], "on my way": ["home", "to", "now"]
    ]

    static func nextWords(before text: String, capitalized: Bool, locked: Bool,
                          corrections: [SwipeLearning.Record] = [],
                          phrases: Bool = false, enabled: Bool = true,
                          contextualFallback: Bool = true, learned: [String] = []) -> [String] {
        guard enabled else { return [] }
        guard text.isEmpty || text.last?.isWhitespace == true else { return [] }
        let tail = text.suffix(48)
        let line = tail.lastIndex(where: { $0.isNewline }).map { tail[tail.index(after: $0)...] } ?? tail
        let words = line.lowercased().replacingOccurrences(of: "’", with: "'")
            .split(whereSeparator: { $0.isWhitespace })
        let last = words.last.map(String.init) ?? ""
        let start = last.isEmpty || text.last?.isNewline == true || last.last.map { ".?!".contains($0) } == true
        let phrase = words.suffix(2).joined(separator: " ")
        let longer = words.count >= 3 ? next[words.suffix(3).joined(separator: " ")] : nil
        let curated: [String]
        if start {
            curated = ["I", "the", "hi"]
        } else if let known = longer ?? next[phrase] ?? next[last] {
            curated = known
        } else if contextualFallback {
            let context = words.suffix(2).map(String.init)
            var ranked: [(word: String, score: Double)] = []
            for word in fallbackWords where word != last {
                let score = SwipeContext.score(context, word)
                if score > 0 { ranked.append((word, score)) }
            }
            ranked.sort { $0.score > $1.score }
            curated = ranked.isEmpty ? ["the", "to", "and"] : ranked.prefix(3).map(\.word)
        } else {
            curated = ["the", "to", "and"]
        }
        var choices = curated
        // Promote only an existing contextual choice. Do not inject unrelated
        // words from past corrections into this sentence.
        for pair in corrections.reversed() where pair.count >= 2 {
            guard let index = choices.firstIndex(where: { key($0) == key(pair.intended) }) else { continue }
            let preferred = choices.remove(at: index)
            choices.insert(preferred, at: 0)
            break
        }
        if phrases || !learned.isEmpty {
            let continuations = PhrasePredictions.continuations(before: text, learned: learned, phrases: phrases)
            if !continuations.isEmpty {
                // Retain the ordinary next word after a short prompt like “Thank”.
                let position = words.count == 1 && learned.isEmpty ? min(1, choices.count) : 0
                choices.insert(contentsOf: continuations.prefix(3), at: position)
            }
        }
        if let phrase = TapCorrection.phraseCompletion(before: text, enabled: phrases) {
            let suffix = String(phrase.replacement.dropFirst(phrase.typed.count + 1))
            if !suffix.isEmpty { choices.insert(suffix, at: 0) }
        }
        var seen = Set<String>()
        return choices.filter { (start || key($0) != last) && seen.insert(key($0)).inserted }.prefix(3).map { word in
            if locked { return word.uppercased() }
            if capitalized { return word.prefix(1).uppercased() + word.dropFirst() }
            return word
        }
    }

    /// Start predicting after a single letter, but never replace a word fragment
    /// that continues beyond the cursor or started outside the visible context.
    static func prefix(before: String?, after: String?) -> String? {
        if let word = TypingBehavior.suggestionWord(before: before, after: after) { return word }
        guard let before, let last = before.last, last.isLetter,
              before.dropLast().last?.isWhitespace ?? true else { return nil }
        if let first = after?.first, !first.isWhitespace && !".,!?;:)]}".contains(first) { return nil }
        return String(last)
    }

    private static let commonStarts: [String: [String]] = [
        "a": ["and", "are"], "b": ["be", "but"], "c": ["can", "come"],
        "d": ["do", "did"], "e": ["even", "each"], "f": ["for", "from"],
        "g": ["get", "go"], "h": ["have", "how"], "i": ["in", "is"],
        "j": ["just", "join"], "k": ["know", "keep"], "l": ["like", "let"],
        "m": ["my", "me"], "n": ["not", "now"], "o": ["of", "on"],
        "p": ["please", "people"], "q": ["quite", "quick"], "r": ["right", "really"],
        "s": ["so", "see"], "t": ["the", "to"], "u": ["up", "use"],
        "v": ["very", "visit"], "w": ["we", "will"], "y": ["you", "yes"],
        "z": ["zero", "zone"]
    ]

    /// Built when the personal dictionary changes, then reused for each keystroke.
    struct VocabularyIndex {
        private var prefixes: [String: [String]] = [:]
        let keys: Set<String>

        init(_ vocabulary: [String]) {
            keys = Set(vocabulary.map { TypingLexicon.normalized($0) })
            for word in vocabulary {
                guard word.split(separator: " ", omittingEmptySubsequences: false)
                    .allSatisfy({ KeyboardPredictions.isWord(String($0)) }) else { continue }
                let key = TypingLexicon.normalized(word)
                for length in 2...max(2, min(24, key.count)) where length <= key.count {
                    prefixes[String(key.prefix(length)), default: []].append(word)
                }
            }
            for key in Array(prefixes.keys) {
                prefixes[key]?.sort { $0.count < $1.count }
            }
        }

        func match(_ prefix: String, excluding: Set<String>) -> String? {
            let key = TypingLexicon.normalized(prefix)
            guard key.count >= 2 else { return nil }
            return prefixes[String(key.prefix(24))]?.first {
                let candidate = TypingLexicon.normalized($0)
                return candidate.hasPrefix(key) && candidate != key && !excluding.contains(candidate)
                    && key.count >= KeyboardPredictions.personalMinimum(for: $0)
            }
        }
    }

    static func matching(_ prefix: String, before: String, capitalized: Bool,
                         vocabulary: [String] = [], corrections: [SwipeLearning.Record] = [],
                         index: VocabularyIndex? = nil) -> [String] {
        guard !prefix.isEmpty else { return [] }
        let typedLetters = prefix.filter(\.isLetter).count
        let prior = String(before.dropLast(prefix.count))
        let lower = key(prefix)
        let contextual = nextWords(before: prior, capitalized: capitalized, locked: false,
                                   corrections: corrections, contextualFallback: false).filter {
            let candidate = key($0)
            return candidate.hasPrefix(lower) && candidate != lower
        }
        let contextKeys = Set(contextual.map { key($0) })
        if typedLetters == 1 {
            let common = (commonStarts[lower] ?? []).filter { !contextKeys.contains($0) }
            return contextual + common.map { word in
                capitalized ? word.prefix(1).uppercased() + word.dropFirst() : word
            }
        }

        // Scan all available spellings before picking one. Favor the least text
        // left to complete and keep library order for equally close matches.
        if let index {
            let personal = index.match(lower, excluding: contextKeys)
            return contextual + (personal.map { [$0] } ?? [])
        }
        let personal = vocabulary.filter {
            let candidate = key($0)
            return candidate.hasPrefix(lower) && candidate != lower && !contextKeys.contains(candidate)
                && typedLetters >= personalMinimum(for: $0)
                && $0.split(separator: " ", omittingEmptySubsequences: false).allSatisfy { isWord(String($0)) }
        }.min { $0.count < $1.count }

        return contextual + (personal.map { [$0] } ?? [])
    }

    static func suggestionWords(for prefix: String, before: String, capitalized: Bool,
                                vocabulary: [String], corrections: [SwipeLearning.Record],
                                protected: Set<String>? = nil,
                                correctionsForPrefix: () -> [String] = { [] },
                                guesses: () -> [String], completions: () -> [String],
                                learned: [String] = [], phrases: Bool = false,
                                index: VocabularyIndex? = nil) -> [String] {
        let local = matching(prefix, before: before, capitalized: capitalized,
                             vocabulary: vocabulary, corrections: corrections, index: index)
        let typedLetters = prefix.filter(\.isLetter).count
        guard typedLetters > 1 else { return Array(local.prefix(2)) }

        let continuations = (phrases || !learned.isEmpty)
            ? PhrasePredictions.completions(prefix: prefix, before: before, learned: learned, phrases: phrases) : []
        let personalKeys = index?.keys ?? protected ?? Set(vocabulary.map { key($0) })
        let personalMatch = local.first { personalKeys.contains(key($0)) }
        // Contextual common words must not hide a correction or a learned phrase.
        // Keep the strongest personal match, then let the other sources compete.
        var rankedLocal = [String]()
        if let personalMatch { rankedLocal.append(personalMatch) }
        for continuation in continuations where !rankedLocal.contains(where: { key($0) == key(continuation) }) {
            rankedLocal.append(continuation)
            break
        }
        // Keep the explicit personal completion. A spelling repair still
        // competes with an unconfirmed prediction for the second position.
        var seen = Set(rankedLocal.prefix(1).map { key($0) })
        seen.insert(key(prefix))
        let prior = String(before.dropLast(prefix.count)).suffix(48)
        let line = prior.split(separator: "\n", omittingEmptySubsequences: false).last ?? ""
        let context = line.lowercased().replacingOccurrences(of: "’", with: "'")
            .split(whereSeparator: { $0.isWhitespace }).suffix(2).map(String.init)
        func allowedSystemWords(_ candidates: [String]) -> [String] {
            let allowed = candidates.filter { candidate in
                let normalized = key(candidate)
                guard isWord(candidate), !personalKeys.contains(normalized) else { return false }
                // The system may offer proper names that aren't in this profile.
                if candidate.first?.isUppercase == true, typedLetters < personalMinimum(for: candidate) {
                    return false
                }
                return seen.insert(normalized).inserted
            }
            guard !context.isEmpty else { return allowed }
            return allowed.enumerated().map { (index: $0.offset, word: $0.element,
                support: SwipeContext.score(context, key($0.element))) }.sorted {
                // Keep the original order unless the phrase offers clear support.
                let a = Int($0.support / 0.08), b = Int($1.support / 0.08)
                return a == b ? $0.index < $1.index : a > b
            }.map(\.word)
        }

        let repairs = correctionsForPrefix().filter { seen.insert(key($0)).inserted }
        let remaining = rankedLocal.dropFirst().filter { seen.insert(key($0)).inserted }
        let contextual = local.filter { seen.insert(key($0)).inserted }
        var preferred = Array(rankedLocal.prefix(1))
        preferred += repairs.prefix(2 - preferred.count)
        preferred += remaining.prefix(2 - preferred.count)
        preferred += contextual.prefix(min(1, 2 - preferred.count))
        if preferred.count >= 2 { return preferred }
        var result = Array((preferred + allowedSystemWords(guesses())).prefix(2))
        // The remaining contextual alternatives are still available when the
        // system has no useful guess. Avoid querying completions in that case
        // until these inexpensive candidates have been considered.
        result += contextual.dropFirst().prefix(2 - result.count)
        guard result.count < 2 else { return result }
        let lower = key(prefix)
        result += allowedSystemWords(completions().filter { key($0).hasPrefix(lower) }).prefix(2 - result.count)
        guard result.count < 2, typedLetters >= 3 else { return result }
        let offline = TypingLexicon.completions(lower, limit: 8).filter {
            result.isEmpty || vocabulary.isEmpty || SwipeContext.score(context, key($0)) > 0.08
        }
        result += allowedSystemWords(offline).prefix(2 - result.count)
        return result
    }

    private static func personalMinimum(for word: String) -> Int {
        switch word.count {
        case 0...4: 2
        case 5...7: 3
        default: 4
        }
    }

    private static func isWord(_ word: String) -> Bool {
        word.first?.isLetter == true && word.last?.isLetter == true
            && word.allSatisfy { $0.isLetter || "'’-".contains($0) }
    }
}

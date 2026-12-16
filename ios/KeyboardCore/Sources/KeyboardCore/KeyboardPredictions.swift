import Foundation

/// Common English continuations supplement the system spelling checker.
/// No text is logged or learned from the host.
enum KeyboardPredictions {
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
                          phrases: Bool = false, enabled: Bool = true) -> [String] {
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
        let curated = start ? ["I", "the", "hi"] : longer ?? next[phrase] ?? next[last] ?? ["the", "to", "and"]
        var choices = curated
        // Promote only an existing contextual choice. Do not inject unrelated
        // words from past corrections into this sentence.
        for pair in corrections.reversed() where pair.count >= 2 {
            guard let index = choices.firstIndex(where: { $0.lowercased() == pair.intended }) else { continue }
            let preferred = choices.remove(at: index)
            choices.insert(preferred, at: 0)
            break
        }
        if let phrase = TapCorrection.phraseCompletion(before: text, enabled: phrases) {
            let suffix = String(phrase.replacement.dropFirst(phrase.typed.count + 1))
            if !suffix.isEmpty { choices.insert(suffix, at: 0) }
        }
        var seen = Set<String>()
        return choices.filter { seen.insert($0.lowercased()).inserted }.prefix(3).map { word in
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

    static func matching(_ prefix: String, before: String, capitalized: Bool,
                         vocabulary: [String] = [], corrections: [SwipeLearning.Record] = []) -> [String] {
        let prior = String(before.dropLast(prefix.count))
        let lower = prefix.lowercased()
        let choices = nextWords(before: prior, capitalized: capitalized, locked: false,
                                corrections: corrections)
            + vocabulary.prefix(64).map { word in
                guard capitalized else { return word }
                return word.prefix(1).uppercased() + word.dropFirst()
            }
        var seen = Set<String>()
        return choices.filter {
            let candidate = $0.lowercased()
            return candidate.hasPrefix(lower) && candidate != lower && seen.insert(candidate).inserted
        }
    }
}

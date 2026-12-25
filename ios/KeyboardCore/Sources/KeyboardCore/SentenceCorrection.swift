import Foundation

/// Conservative local English corrections based on adjacent words.
enum SentenceCorrection {
    private static let alternatives: [String: [String]] = [
        "your": ["you're"], "you're": ["your"],
        "their": ["they're", "there"], "they're": ["their", "there"],
        "there": ["their", "they're"], "its": ["it's"], "it's": ["its"]
    ]

    private static let boundaries: Set<String> = [" ", ".", "!", "?", "\n"]

    /// A real word that is also a contraction without its apostrophe, and the next words that settle it.
    /// "Its" cannot own an article or an adverb, so those pairs hold anywhere. The other pairs need the start
    /// of a sentence, or for "ill" and "id" the start of a clause.
    private static let contractions: [String: (word: String, anywhere: Set<String>, atStart: Set<String>)] = [
        "its": ("it's", ["a", "an", "the", "not", "so", "too", "just", "been"],
                ["ok", "okay", "like", "my", "really", "almost", "always", "raining", "snowing", "happening"]),
        "ill": ("I'll", [], ["be", "have", "call", "send", "see", "get", "go", "do", "let", "text", "take", "bring", "make",
                             "pick", "try", "meet", "ask", "tell", "check", "come", "give", "find", "wait", "grab", "pay",
                             "need", "just", "probably", "never", "also", "still", "always"]),
        "id": ("I'd", [], ["like", "love", "rather", "prefer", "say", "be", "have", "never", "just", "probably"]),
        "lets": ("let's", [], ["go", "get", "do", "see", "meet", "make", "try", "just", "not", "talk", "eat", "start",
                               "take", "keep", "have", "be", "find", "say", "wait", "leave"]),
        "well": ("we'll", [], ["be", "need"])
    ]
    /// "Were" starts a sentence only as a question, and then one of these or a name follows it.
    private static let subjects: Set<String> = objects.union([
        "you", "they", "we", "there", "he", "she", "i", "his", "its", "any", "all", "some", "both", "either", "many", "most",
        "people", "things", "kids", "no", "two", "three"
    ])
    private static let joiners: Set<String> = ["and", "but", "so", "then"]

    private static func key(_ s: String) -> String { TypingLexicon.normalized(s) }

    private static func safe(_ before: String, _ after: String?) -> Bool {
        guard !LiteralContext.protects(before: before, after: after) else { return false }
        if let c = after?.first, c.isLetter || c.isNumber { return false }
        if after?.hasPrefix(".") == true, after?.dropFirst().first.map({ $0.isLetter || $0.isNumber }) == true { return false }
        return true
    }

    private static func styled(_ replacement: String, like original: String) -> String {
        var result = replacement
        if original.first?.isUppercase == true {
            result = result.prefix(1).uppercased() + result.dropFirst()
        }
        if original.contains("’") { result = result.replacingOccurrences(of: "'", with: "’") }
        return result
    }

    private static let movement: Set<String> = [
        "going", "coming", "doing", "working", "looking", "trying", "getting",
        "making", "taking", "saying", "thinking", "waiting"
    ]
    private static let links: Set<String> = ["to", "on", "with", "for", "in", "at", "now", "home", "there", "here"]
    private static let nouns: Set<String> = ["car", "house", "phone", "book", "office", "team", "dog"]
    private static let clauseStarts: Set<String> = ["hope", "think", "know", "guess", "see", "because", "that", "if", "when", "said", "says"]
    private static let verbForms = [
        "backup": "back up", "setup": "set up", "login": "log in", "followup": "follow up"
    ]
    private static let verbCues: Set<String> = ["please", "will", "would", "can", "could", "should", "must", "to"]
    private static let objects: Set<String> = [
        "the", "a", "an", "this", "that", "these", "those", "my", "your", "our", "their",
        "it", "them", "him", "her", "us"
    ]

    /// Resolve a previously typed word only after enough context has been entered.
    /// The returned span excludes the boundary so the caller can preserve it.
    static func completed(tokens: [String], before: String, after: String?, boundary: String,
                          personalWords: Set<String>) -> TapCorrection.Decision? {
        guard tokens.count >= 2, tokens.count <= 3, safe(before, after),
              boundaries.contains(boundary) else { return nil }
        let span = tokens.joined(separator: " ")
        guard before.hasSuffix(span) else { return nil }
        let prefix = before.dropLast(span.count)
        guard prefix.last == nil || prefix.last == " " else { return nil }
        guard tokens.allSatisfy({ word in
            !word.isEmpty && word.count <= 16 &&
            word.allSatisfy { $0.isLetter || $0 == "'" || $0 == "’" } &&
            !personalWords.contains(key(word))
        }) else { return nil }
        let first = tokens[0]
        let firstKey = key(first)
        let keys = tokens.map(key)
        let sentenceStart = prefix.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            prefix.trimmingCharacters(in: .whitespacesAndNewlines).last.map { ".!?".contains($0) } == true
        guard first == first.lowercased() ||
              (sentenceStart && first == first.prefix(1).uppercased() + first.dropFirst().lowercased()),
              tokens.dropFirst().allSatisfy({ $0 == $0.lowercased() }) else { return nil }
        // A modal or polite imperative followed by an object strongly supports
        // the two-word verb. A noun such as "backup plan" stays untouched.
        let verbIndex = tokens.count - 2
        let verb = keys[verbIndex]
        let priorText = String(prefix).trimmingCharacters(in: .whitespacesAndNewlines)
        let cue = verbIndex > 0 ? keys[verbIndex - 1] : key(String(priorText.split(whereSeparator: \.isWhitespace).last ?? ""))
        let verbAtStart = verbIndex == 0 && sentenceStart
        let next = keys.last ?? ""
        let verbComplement = objects.contains(next) ||
            (verb == "login" && next == "to") || (verb == "followup" && next == "with")
        if let form = verbForms[verb], verbComplement,
           verbAtStart || verbCues.contains(cue) {
            var parts = tokens
            parts[verbIndex] = styled(form, like: tokens[verbIndex])
            return .init(typed: span, replacement: parts.joined(separator: " "))
        }
        if tokens.count == 3, !alternatives.keys.contains(key(tokens[0])) {
            return completed(tokens: Array(tokens.suffix(2)), before: before, after: after,
                             boundary: boundary, personalWords: personalWords)
        }
        let prior = key(String(prefix.split(whereSeparator: \.isWhitespace).last ?? ""))
        let clause = sentenceStart || clauseStarts.contains(prior)
        let startsClause = sentenceStart || (["ill", "id"].contains(firstKey) && (clause || joiners.contains(prior)))
        let terminated = boundary != " " && (after?.first.map { $0.isWhitespace } ?? true)
        let second = keys[1]
        var replacement: String?
        if tokens.count == 3 {
            let third = keys[2]
            if clause, ["your", "their", "there"].contains(firstKey),
               movement.contains(second), links.contains(third) || (second == "doing" && third == "well") {
                replacement = firstKey == "your" ? "you're" : "they're"
            } else if clause, firstKey == "it's", ["color", "name", "size", "purpose"].contains(second),
                      ["is", "was", "has"].contains(third) {
                replacement = "its"
            } else if clause, firstKey == "there", nouns.contains(second), ["is", "was"].contains(third) {
                replacement = "their"
            } else if clause, firstKey == "they're", nouns.contains(second), ["is", "was"].contains(third) {
                replacement = "their"
            } else if clause, firstKey == "its", second == "a",
                      ["good", "great", "new", "little", "big", "long", "short", "shame", "problem", "test"].contains(third) {
                replacement = "it's"
            } else if firstKey == "its", second == "going", third == "to" {
                replacement = "it's"
            } else if clause, firstKey == "their", second == "are",
                      ["many", "several", "some", "no", "two", "three", "more", "too"].contains(third) {
                replacement = "there"
            } else if clause, firstKey == "your", second == "the", ["best", "one", "only"].contains(third) {
                replacement = "you're"
            } else if clause, firstKey == "your", second == "so", ["right", "wrong", "welcome", "late", "ready"].contains(third) {
                replacement = "you're"
            }
        } else if let form = contractions[firstKey], form.anywhere.contains(second) || (startsClause && form.atStart.contains(second)) {
            replacement = form.word
        } else if firstKey == "were", sentenceStart, !subjects.contains(second) {
            replacement = "we're"
        } else if clause {
            if firstKey == "your", terminated, ["welcome", "right", "wrong", "late", "early", "ready", "sure"].contains(second) {
                replacement = "you're"
            } else if firstKey == "their", ["is", "was"].contains(second), terminated {
                replacement = "there"
            } else if firstKey == "their", second == "are", terminated {
                replacement = "there"
            } else if firstKey == "it's", second == "own" {
                replacement = "its"
            } else if firstKey == "you're", second == "own" {
                replacement = "your"
            }
        }
        guard let replacement else { return nil }
        let suffix = tokens.dropFirst().joined(separator: " ")
        return .init(typed: span, replacement: styled(replacement, like: first) + " " + suffix)
    }

    /// A low-confidence exact split may become clear after one more tapped
    /// word. Only reconsider a single proposal at the verified end of a field.
    static func confirmSplit(_ previous: String, as proposal: String, next: String,
                             before: String, after: String, boundary: String,
                             personalWords: Set<String>) -> TapCorrection.Decision? {
        let parts = proposal.split(separator: " ")
        let span = previous + " " + next
        guard (2...3).contains(parts.count), let last = parts.last,
              previous.count >= 6, previous == previous.lowercased(),
              proposal.replacingOccurrences(of: " ", with: "") == previous,
              before.hasSuffix(span), after.isEmpty, safe(before, after),
              boundaries.contains(boundary),
              before.dropLast(span.count).last?.isWhitespace != false,
              !personalWords.contains(previous), !personalWords.contains(next),
              next == next.lowercased(), TypingLexicon.frequency(next) != nil,
              SwipeContext.count(parts.joined(separator: " ")) >= 3,
              SwipeContext.count(String(last) + " " + next) >= 50,
              SwipeContext.count(previous + " " + next) == 0 else { return nil }
        return .init(typed: span, replacement: proposal + " " + next)
    }

    /// Offer nearby alternatives when the current word has grammatical support.
    static func ranked(for typed: String, before: String, after: String?, personalWords: Set<String>) -> TapCorrection.Ranking? {
        let word = key(typed)
        guard let options = alternatives[word], safe(before, after), before.hasSuffix(typed),
              !personalWords.contains(word), typed == typed.lowercased() || typed == typed.prefix(1).uppercased() + typed.dropFirst().lowercased() else { return nil }
        // Offer alternatives without changing a valid word until context resolves it.
        return .init(words: options.map { styled($0, like: typed) }, confident: false)
    }
}

import Foundation

/// Conservative local English corrections based on adjacent words.
enum SentenceCorrection {
    private static let alternatives: [String: [String]] = [
        "your": ["you're"], "you're": ["your"],
        "their": ["they're", "there"], "they're": ["their", "there"],
        "there": ["their", "they're"], "its": ["it's"], "it's": ["its"]
    ]

    private static func key(_ s: String) -> String { TypingLexicon.normalized(s) }

    private static func safe(_ before: String, _ after: String?) -> Bool {
        let line = before.suffix(160).split(separator: "\n", omittingEmptySubsequences: false).last ?? ""
        guard !line.contains(where: { "`{}_=<>/\\@#".contains($0) }) else { return false }
        if let c = after?.first, c.isLetter || c.isNumber || "_@/".contains(c) { return false }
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

    /// Resolve a previously typed word only after enough context has been entered.
    /// The returned span excludes the boundary so the caller can preserve it.
    static func completed(tokens: [String], before: String, after: String?, boundary: String,
                          personalWords: Set<String>) -> TapCorrection.Decision? {
        guard tokens.count >= 2, tokens.count <= 3, safe(before, after),
              boundary == " " || ".!?".contains(boundary), !boundary.isEmpty else { return nil }
        if tokens.count == 3, !alternatives.keys.contains(key(tokens[0])) {
            return completed(tokens: Array(tokens.suffix(2)), before: before, after: after,
                             boundary: boundary, personalWords: personalWords)
        }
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
        let prior = key(String(prefix.split(whereSeparator: \.isWhitespace).last ?? ""))
        let clause = sentenceStart || clauseStarts.contains(prior)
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
            } else if clause, firstKey == "your", second == "the", ["best", "one", "only"].contains(third) {
                replacement = "you're"
            } else if clause, firstKey == "your", second == "so", ["right", "wrong", "welcome", "late", "ready"].contains(third) {
                replacement = "you're"
            }
        } else if clause {
            if firstKey == "your", terminated, ["welcome", "right", "wrong", "late", "early", "ready", "sure"].contains(second) {
                replacement = "you're"
            } else if firstKey == "its", ["raining", "snowing", "happening"].contains(second) {
                replacement = "it's"
            } else if firstKey == "their", ["is", "was"].contains(second), terminated {
                replacement = "there"
            } else if firstKey == "its", second == "been" {
                replacement = "it's"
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

    /// Offer nearby alternatives when the current word has grammatical support.
    static func ranked(for typed: String, before: String, after: String?, personalWords: Set<String>) -> TapCorrection.Ranking? {
        let word = key(typed)
        guard let options = alternatives[word], safe(before, after), before.hasSuffix(typed),
              !personalWords.contains(word), typed == typed.lowercased() || typed == typed.prefix(1).uppercased() + typed.dropFirst().lowercased() else { return nil }
        // Offer alternatives without changing a valid word until context resolves it.
        return .init(words: options.map { styled($0, like: typed) }, confident: false)
    }
}

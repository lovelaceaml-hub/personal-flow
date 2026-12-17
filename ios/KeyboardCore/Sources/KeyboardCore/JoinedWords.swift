import Foundation

/// Repairs a missing space only at a confirmed word boundary. All evidence is local.
enum JoinedWords {
    // Common forms whose intended spacing can be obscured by the lexicon or sparse
    // phrase counts. Other splits require evidence from the phrase corpus.
    private static let certain: [String: String] = {
        var pairs = [
            "thankyou": "thank you", "howareyou": "how are you",
            "goodmorning": "good morning", "inthe": "in the",
            "canyou": "can you", "onmyway": "on my way",
            "letmeknow": "let me know", "alot": "a lot",
            "helloworld": "hello world", "seeyou": "see you", "callme": "call me",
            "needto": "need to", "thisis": "this is", "whatabout": "what about",
            "imgoing": "I'm going", "ivebeen": "I've been", "howsitgoing": "how's it going"
        ]
        for verb in ["am", "would", "will", "want", "need", "think", "love", "have", "hope",
                     "can", "should", "was", "know", "like", "just", "feel", "miss", "agree"] {
            pairs["i" + verb] = "I " + verb
        }
        return pairs
    }()

    static func repair(_ source: String, before: String, after: String?,
                       personalWords: Set<String>) -> String? {
        guard let result = evaluate(source, before: before, after: after,
                                    personalWords: personalWords), result.certain else { return nil }
        return result.text
    }

    struct Result {
        let text: String
        let certain: Bool
    }

    static func hasExplicitSpacing(_ word: String) -> Bool {
        certain[word] != nil
    }

    static func evaluate(_ source: String, before: String, after: String?,
                         personalWords: Set<String>) -> Result? {
        let word = source.lowercased()
        guard (3...24).contains(word.count), word == source,
              word.utf8.allSatisfy({ (97...122).contains($0) }) else { return nil }
        let before = String(before.suffix(160))
        guard before.suffix(word.count).lowercased() == word else { return nil }

        let raw = String(before.suffix(word.count))
        let prefix = before.dropLast(word.count)
        // Require a whole whitespace-delimited token. This also excludes URLs,
        // email addresses, identifiers and punctuation inside addresses.
        guard prefix.last == nil || prefix.last?.isWhitespace == true else { return nil }
        let following = String((after ?? "").prefix(3))
        if let first = following.first, !first.isWhitespace {
            guard ".,!?;:".contains(first),
                  following.dropFirst().first == nil || following.dropFirst().first?.isWhitespace == true else { return nil }
        }
        let line = String(prefix.reversed().prefix(while: { !$0.isNewline }).reversed())
        guard !line.contains("`"),
              !line.contains("{"), !line.contains("}"),
              !line.contains("="), !line.contains("_"), !line.contains("<"), !line.contains(">") else { return nil }
        guard !personalWords.contains(word) else { return nil }

        // Preserve names and abbreviations. Capitalized words need stronger evidence.
        let sentenceInitial = prefix.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || prefix.trimmingCharacters(in: .whitespacesAndNewlines).last.map { ".!?".contains($0) } == true
        let capitalized = raw == word.prefix(1).uppercased() + word.dropFirst()
        guard raw == word || (sentenceInitial && capitalized) else { return nil }

        if let explicit = certain[word] {
            // "a lot" is a common orthographic exception. Other
            // recognized single words are protected, even when a split exists.
            if TypingLexicon.frequency(word) != nil && word != "alot" { return nil }
            return Result(text: explicit, certain: true)
        }
        guard word.count >= 4, TypingLexicon.frequency(word) == nil else { return nil }

        let letters = Array(word)
        var candidates: [(text: String, score: Double, minCount: Int)] = []
        func valid(_ part: String) -> Bool {
            // Single letters cannot be swiped and are absent from that word list.
            // Only allow these when counts also support the resulting phrase.
            if part.count == 1 { return part == "a" || part == "i" }
            return (TypingLexicon.frequency(part) ?? 0) >= 3.5
        }
        func add(_ parts: [String]) {
            let counts = zip(parts, parts.dropFirst()).map { SwipeContext.count($0 + " " + $1) }
            guard let minimum = counts.min(), minimum >= 3 else { return }
            let score = counts.reduce(0.0) { $0 + log1p(Double($1)) } / Double(counts.count)
                - Double(parts.count - 2) * 0.65
            let text = parts.map { $0 == "i" ? "I" : $0 }.joined(separator: " ")
            candidates.append((text, score, minimum))
        }
        for split in 1..<letters.count {
            let left = String(letters[..<split])
            guard valid(left) else { continue }
            let right = String(letters[split...])
            if valid(right) { add([left, right]) }
            if right.count >= 2 {
                for end in (split + 1)..<letters.count {
                    let middle = String(letters[split..<end])
                    let last = String(letters[end...])
                    if valid(middle), valid(last) { add([left, middle, last]) }
                }
            }
        }
        candidates.sort { $0.score > $1.score }
        guard let best = candidates.first else { return nil }
        let margin = candidates.count > 1 ? best.score - candidates[1].score : .infinity
        guard margin >= 0.35 else { return nil }
        let isCertain = best.minCount >= 30 && margin >= 0.85
        guard raw == word || isCertain else { return nil }
        return Result(text: best.text, certain: isCertain)
    }
}

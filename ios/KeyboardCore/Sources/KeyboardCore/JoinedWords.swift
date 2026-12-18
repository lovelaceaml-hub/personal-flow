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
            "needto": "need to", "thisis": "this is", "whatabout": "what about", "whatelse": "what else", "whattime": "what time",
            "howabout": "how about", "didyou": "did you", "thanksfor": "thanks for",
            "imgoing": "I'm going", "ivebeen": "I've been", "howsitgoing": "how's it going",
            "whatareyou": "what are you", "whatdoyou": "what do you",
            "thankyouverymuch": "thank you very much", "seeyousoon": "see you soon",
            "imontheway": "I'm on the way",
            "howdoyou": "how do you", "whendoyou": "when do you",
            "whereareyou": "where are you", "wouldyou": "would you",
            "couldyou": "could you", "shouldwe": "should we",
            "thankssomuch": "thanks so much", "haveagoodday": "have a good day",
            "attheend": "at the end", "bytheway": "by the way",
            "asapossible": "as possible", "inanycase": "in any case"
        ]
        for verb in ["am", "would", "will", "want", "need", "think", "love", "have", "hope",
                     "can", "should", "was", "know", "like", "just", "feel", "miss", "agree"] {
            pairs["i" + verb] = "I " + verb
        }
        return pairs
    }()

    // One edit leaves at least one end of a six-letter phrase unchanged.
    // Index once, outside the input path, instead of generating edits for
    // every possible split and then multiplying both halves' candidates.
    private struct PairIndex {
        var byStart = [String: [String: Int]]()
        var byEnd = [String: [String: Int]]()

        init() {
            for (phrase, count) in SwipeContext.counts where count >= 5 && (6...22).contains(phrase.utf8.count) {
                let parts = phrase.split(separator: " ")
                guard parts.count == 2,
                      parts.allSatisfy({ $0.count >= 2 && (TypingLexicon.frequency(String($0)) ?? 0) >= 4.0 })
                else { continue }
                byStart[String(phrase.prefix(2)), default: [:]][phrase] = Int(count)
                byEnd[String(phrase.suffix(2)), default: [:]][phrase] = Int(count)
            }
        }
    }
    private static let index = PairIndex()
    static func prepare() { _ = index }

    /// Correct one spelling edit and one missing space together. Only inspect
    /// plausible word pairs and require independent phrase frequency evidence.
    static func fuzzy(_ source: String, before: String, after: String?,
                      personalWords: Set<String>, level: CorrectionLevel) -> Result? {
        guard (6...20).contains(source.count), TypingLexicon.frequency(source) == nil,
              !personalWords.contains(source), before.suffix(source.count).lowercased() == source,
              source.utf8.allSatisfy({ (97...122).contains($0) }) else { return nil }
        let prefix = before.suffix(180).dropLast(source.count)
        guard prefix.last == nil || prefix.last?.isWhitespace == true else { return nil }
        let line = String(prefix.reversed().prefix(while: { !$0.isNewline }).reversed())
        guard !line.contains(where: { "`{}_=<>/@\\".contains($0) }) else { return nil }
        if let c = after?.first, !c.isWhitespace && !".,!?;:".contains(c) { return nil }
        if after?.hasPrefix(".") == true, after?.dropFirst().first?.isLetter == true { return nil }
        // Curated phrases cover sparse corpus counts. Allow a single insertion,
        // deletion, substitution or adjacent transposition in their joined form.
        let letters = Array(source)
        func oneEdit(_ a: [Character], _ b: [Character]) -> Bool {
            guard abs(a.count - b.count) <= 1 else { return false }
            if a.count == b.count {
                let changed = a.indices.filter { a[$0] != b[$0] }
                if changed.count == 1 { return true }
                return changed.count == 2 && changed[1] == changed[0] + 1
                    && a[changed[0]] == b[changed[1]] && a[changed[1]] == b[changed[0]]
            }
            let longer = a.count > b.count ? a : b
            let shorter = a.count > b.count ? b : a
            let i = shorter.indices.first { longer[$0] != shorter[$0] } ?? shorter.count
            return longer.dropFirst(i + 1).elementsEqual(shorter.dropFirst(i))
        }
        let matches = certain.filter { word, _ in
            abs(word.count - source.count) <= 1 && oneEdit(letters, Array(word))
        }
        if !matches.isEmpty {
            guard matches.count == 1, let match = matches.first else { return nil }
            return Result(text: match.value, certain: level != .conservative)
        }
        var options = [String: Int]()
        for bucket in [index.byStart[String(source.prefix(2))], index.byEnd[String(source.suffix(2))]] {
            guard let bucket else { continue }
            for (phrase, count) in bucket where count >= level.splitMinimum && options[phrase] == nil {
                guard abs(phrase.utf8.count - 1 - letters.count) <= 1,
                      oneEdit(letters, phrase.filter { $0 != " " }.map { $0 }) else { continue }
                options[phrase] = count
            }
        }
        let ranked = options.sorted { $0.value > $1.value }
        guard let best = ranked.first else { return nil }
        let margin = ranked.count > 1 ? log1p(Double(best.value)) - log1p(Double(ranked[1].value)) : .infinity
        guard margin >= 0.35 else { return nil }
        return Result(text: best.key, certain: level != .conservative && margin >= level.automaticMargin)
    }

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
                         personalWords: Set<String>, level: CorrectionLevel = .balanced) -> Result? {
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
        let capitalized = raw == word.prefix(1).uppercased() + word.dropFirst()
        let uppercase = raw == word.uppercased()
        let joinedCase = certain[word] != nil
        guard raw == word || capitalized || uppercase || joinedCase else { return nil }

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
        let isCertain = best.minCount >= level.splitMinimum && margin >= level.automaticMargin
        guard raw == word || isCertain else { return nil }
        return Result(text: best.text, certain: isCertain)
    }
}

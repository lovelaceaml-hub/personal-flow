import Foundation

/// Repairs a missing space only at a confirmed word boundary. All evidence is local.
enum JoinedWords {
    // Common forms whose intended spacing can be obscured by the lexicon or sparse
    // phrase counts. Other splits use dictionary and phrase evidence.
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
    private static func fuzzy(_ source: String, level: CorrectionLevel) -> Result? {
        guard (6...20).contains(source.count) else { return nil }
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
        // Counts cannot tell a slip from a different word, so "cowork" stays as
        // it is unless the changed key is one a finger could have hit.
        let ranked = options.filter { isTapSlip(letters, $0.key.filter { $0 != " " }.map { $0 }) }
            .sorted { $0.value > $1.value }
        guard let best = ranked.first else { return nil }
        let margin = ranked.count > 1 ? log1p(Double(best.value)) - log1p(Double(ranked[1].value)) : .infinity
        guard margin >= 0.35 else { return nil }
        return Result(text: best.key, certain: level != .conservative && margin >= level.automaticMargin)
    }

    /// Whether one edit from `target` to `typed` is a likely finger slip. Any
    /// letter can be missed, but an extra or wrong key has to be a nearby one.
    private static func isTapSlip(_ typed: [Character], _ target: [Character]) -> Bool {
        guard typed.count >= target.count else { return true }
        let i = target.indices.first { typed[$0] != target[$0] } ?? target.count
        if typed.count == target.count {
            return TapCorrection.areKeyboardNeighbors(typed[i], target[i])
                || (i + 1 < typed.count && typed[i] == target[i + 1] && typed[i + 1] == target[i])
        }
        return [i - 1, i + 1].contains { typed.indices.contains($0)
            && (typed[$0] == typed[i] || TapCorrection.areKeyboardNeighbors(typed[$0], typed[i])) }
    }

    struct Result {
        let text: String
        let certain: Bool
        var attested = false
    }

    private static let connectors: Set<String> = [
        "a", "i", "the", "on", "at", "in", "to", "for", "of", "with", "your", "my",
        "our", "this", "that", "after", "before", "and", "is", "are", "it", "we",
        "you", "by", "from", "me", "us", "go", "up"
    ]

    // A dictionary containing both halves is insufficient evidence to
    // automatically break up an unfamiliar noun such as "waterfall".
    private static let timeWords: Set<String> = [
        "today", "tomorrow", "tonight", "yesterday", "early", "later", "soon", "now",
        "morning", "afternoon", "evening", "noon", "week", "month", "year"
    ]
    private static let requestWords: Set<String> = [
        "call", "meet", "send", "get", "read", "check", "give", "find", "bring",
        "please", "leave", "need", "want", "talk", "see", "have", "let", "take"
    ]

    static func hasExplicitSpacing(_ word: String) -> Bool { certain[word] != nil }

    /// Only explore boundaries inside a complete alphabetic token. Protect
    /// ordinary compounds and anything that could be part of a link or code.
    static func candidates(_ source: String, before: String, after: String?,
                           personalWords: Set<String>, level: CorrectionLevel,
                           allowEdits: Bool = true) -> [Result] {
        let bytes = Array(source.utf8)
        guard (3...24).contains(bytes.count), bytes.allSatisfy({ (97...122).contains($0) }),
              !personalWords.contains(source), source == "alot" || TypingLexicon.frequency(source) == nil else { return [] }
        let raw = String(before.suffix(bytes.count))
        guard raw.utf8.count == bytes.count, raw.lowercased() == source else { return [] }
        let prefix = before.suffix(160).dropLast(bytes.count)
        guard prefix.last?.isWhitespace != false,
              !LiteralContext.protects(before: before, after: after) else { return [] }
        if let suffix = after, let c = suffix.first, !c.isWhitespace {
            guard ".,!?;:".contains(c), suffix.dropFirst().first?.isWhitespace != false else { return [] }
        }
        if let phrase = certain[source] { return [Result(text: phrase, certain: true)] }

        // A capital at a new word is a useful hint but can also be an identifier.
        let upper = raw == raw.uppercased()
        let internalCaps = upper ? [] : raw.utf8.enumerated().dropFirst().compactMap {
            (65...90).contains($0.element) ? $0.offset : nil
        }
        guard internalCaps.count <= 2 else { return [] }
        let n = bytes.count
        // Common missing apostrophes can coincide with a missed boundary.
        // The next word must fit the contraction; an arbitrary "im" prefix
        // in a name or unfamiliar word is insufficient.
        if internalCaps.isEmpty, !upper, source.hasPrefix("im") {
            let rest = String(source.dropFirst(2))
            if ["ready", "here", "home", "sorry", "late", "back", "free", "busy", "waiting",
                "working", "coming", "leaving", "trying", "available"].contains(rest) {
                return [Result(text: "I'm " + rest, certain: level != .conservative)]
            }
        }
        let previous = prefix.split(whereSeparator: \.isWhitespace).last.map { $0.lowercased() }
        let following = after?.split(whereSeparator: \.isWhitespace).first.map { $0.lowercased() }
        struct Option {
            let text: String
            let score: Double
            let eligible: Bool
            let attested: Bool
        }
        var options = [String: Option]()
        func frequency(_ part: String) -> Double {
            if part == "a" || part == "i" { return 5 }
            return TypingLexicon.letterFrequency(part) ?? 0
        }
        func part(_ i: Int, _ j: Int) -> String { String(decoding: bytes[i..<j], as: UTF8.self) }
        func add(_ parts: [String], edited: Bool) {
            let boundaries = [parts[0].count, n - parts.last!.count]
            guard internalCaps.allSatisfy(boundaries.contains) else { return }
            let frequencies = parts.map(frequency)
            let minimum = frequencies.min() ?? 0
            guard minimum >= 3.5 else { return }
            let counts = zip(parts, parts.dropFirst()).map { Int(SwipeContext.counts[$0 + " " + $1] ?? 0) }
            let weakest = counts.min() ?? 0
            let observed = weakest >= 3
            // When a pair is missing, use its individual frequencies with a
            // penalty for extra boundaries. Avoid guessing from initials.
            let hasConnector = parts.contains(where: connectors.contains)
            let leading = parts[0], trailing = parts[parts.count - 1]
            let request = requestWords.contains(leading) || trailing == "please"
            let temporal = timeWords.contains(trailing)
            let pluralVerb = leading.hasSuffix("s") && !leading.hasSuffix("ss") &&
                ["work", "look", "need", "make", "seem", "have", "want", "sound"].contains(trailing)
            // Prefer a known longer unit over an unsupported third boundary.
            if parts.count == 3 && !observed &&
                (frequency(leading + parts[1]) > 0 || frequency(parts[1] + trailing) > 0) { return }
            let substantial = parts.filter { $0.count >= 4 }.count
            let lexical = n >= 6 && minimum >= 4.0 &&
                parts.allSatisfy { $0.count >= 3 || connectors.contains($0) } &&
                substantial >= 1
            guard observed || lexical else { return }
            // Inferring an isolated letter without its adjacent phrase turns
            // ordinary repeated-key errors into spurious three-word phrases.
            if parts.contains(where: { $0.count == 1 }) && (edited || !observed) { return }
            let pairSupport = counts.reduce(0.0) { $0 + log1p(Double($1)) } / Double(counts.count)
            let left = previous.map { SwipeContext.count($0 + " " + parts[0]) } ?? 0
            let right = following.map { SwipeContext.count(parts.last! + " " + $0) } ?? 0
            let edge = min(0.9, log1p(Double(left + right)) * 0.16)
            let mean = frequencies.reduce(0, +) / Double(parts.count)
            let cue = hasConnector || request || temporal || pluralVerb
            let score = pairSupport + mean * 0.45 + edge + (cue ? 0.45 : 0)
                - Double(parts.count - 2) * 0.85 - (edited ? 1.0 : 0)
            let longParts = substantial >= 2 && n >= 9 && minimum >= 4.5
            let supported = longParts || (hasConnector && n >= 8 && mean >= 5.1)
            let canInfer = lexical && cue && !edited && supported
            let infer: Bool
            switch level {
            case .conservative: infer = false
            case .balanced: infer = canInfer
            case .aggressive: infer = lexical && cue && (canInfer || (minimum >= 4.3 && (!edited || longParts)))
            }
            let certain = (weakest >= level.splitMinimum && (!edited || level != .conservative)) || infer
            let text = parts.map { $0 == "i" ? "I" : $0 }.joined(separator: " ")
            let candidate = Option(text: text, score: score, eligible: certain && internalCaps.isEmpty,
                                   attested: !edited && weakest >= level.splitMinimum)
            if let old = options[text], old.score >= score { return }
            options[text] = candidate
        }

        // Cache possible edges once. An exact two- or three-word path uses
        // only dictionary edges. A mixed path may repair exactly one gap.
        var starts = [(end: Int, word: String)](), ends = [(start: Int, word: String)]()
        for i in 1..<n {
            let a = part(0, i), b = part(i, n)
            let first = frequency(a) >= 3.5, last = frequency(b) >= 3.5
            if first { starts.append((i, a)) }
            if last { ends.append((i, b)) }
            if first && last { add([a, b], edited: false) }
        }
        for a in starts {
            for b in ends where b.start > a.end {
                let middle = part(a.end, b.start)
                if frequency(middle) >= 3.5 { add([a.word, middle, b.word], edited: false) }
            }
        }

        if options.isEmpty && allowEdits && internalCaps.isEmpty {
            if let supported = fuzzy(source, level: level) {
                return [supported]
            }
            // Leave ambiguous short spellings to the single-word search.
            guard (6...20).contains(n) else { return [] }
            var cache = [String: [String]]()
            func bridge(_ i: Int, _ j: Int, left: [String], right: [String]) {
                guard (3...13).contains(j - i), left.count + right.count <= 2 else { return }
                let gap = part(i, j)
                if cache[gap] == nil {
                    guard cache.count < 8 else { return }
                    let letters = Array(gap)
                    cache[gap] = TypingLexicon.nearby(gap).filter {
                        let repeatAtEnd = $0.count == 2 && gap == $0 + $0.suffix(1)
                        return ($0.count >= 3 || repeatAtEnd) && frequency($0) >= 4.0 && isTapSlip(letters, Array($0))
                    }
                }
                for word in cache[gap] ?? [] { add(left + [word] + right, edited: true) }
            }
            for a in starts.reversed() where a.end >= 2 && frequency(a.word) >= 4 {
                bridge(a.end, n, left: [a.word], right: [])
            }
            for b in ends where n - b.start >= 2 && frequency(b.word) >= 4 {
                bridge(0, b.start, left: [], right: [b.word])
            }
            if n >= 9 {
                for a in starts.reversed() where a.end >= 2 {
                    for b in ends where b.start > a.end && n - b.start >= 2 {
                        bridge(a.end, b.start, left: [a.word], right: [b.word])
                    }
                    for end in ((a.end + 1)..<n).reversed() where end + 3 <= n {
                        let second = part(a.end, end)
                        if frequency(second) >= 4 { bridge(end, n, left: [a.word, second], right: []) }
                    }
                }
                for b in ends where b.start >= 4 {
                    for start in 3..<b.start {
                        let second = part(start, b.start)
                        if frequency(second) >= 4 { bridge(0, start, left: [], right: [second, b.word]) }
                    }
                }
            }
        }
        let ranked = options.values.sorted { $0.score == $1.score ? $0.text < $1.text : $0.score > $1.score }
        guard let best = ranked.first else { return [] }
        let margin = ranked.count > 1 ? best.score - ranked[1].score : .infinity
        return ranked.prefix(3).map {
            Result(text: $0.text, certain: $0.eligible && $0.text == best.text && margin >= level.automaticMargin,
                   attested: $0.attested)
        }
    }
}

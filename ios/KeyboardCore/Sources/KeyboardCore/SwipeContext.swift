import Foundation

/// Bounded, local phrase scoring. An observed sequence can break a close
/// geometric tie but can't manufacture a word missing from the gesture.
enum SwipeContext {
    typealias Candidate = SwipeDecoder.Candidate

    static let counts: [String: UInt16] = {
        guard let url = Bundle.module.url(forResource: "english-context", withExtension: "tsv"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        var result: [String: UInt16] = [:]
        result.reserveCapacity(25_000)
        text.enumerateLines { line, _ in
            guard let tab = line.firstIndex(of: "\t"),
                  let count = UInt16(line[line.index(after: tab)...]) else { return }
            result[String(line[..<tab])] = count
        }
        return result
    }()

    static func prepare() { _ = counts.count }

    /// Exact aggregate frequency for a normalized phrase. Zero means unobserved.
    static func count(_ phrase: String) -> Int {
        Int(counts[tokens(phrase).joined(separator: " ")] ?? 0)
    }

    private static let phrases: [String: Set<String>] = [
        "hello": ["world", "there", "everyone", "again"],
        "good": ["morning", "afternoon", "evening", "night", "luck", "job"],
        "great": ["job", "work", "news", "idea"],
        "thank": ["you"], "thanks": ["again", "for"],
        "see": ["you"], "how": ["are", "much", "many"],
        "happy": ["birthday", "anniversary", "holidays"],
        "sounds": ["great", "good", "like"], "let": ["me", "us"],
        "on my": ["way"], "looking": ["forward"], "talk": ["soon", "later"],
        "call": ["me", "back"], "text": ["me"], "take": ["care"],
        "right": ["now", "away"], "no": ["problem", "worries"],
        "have a": ["great", "nice", "good"], "as soon": ["as"],
        "can you": ["please", "send", "help"], "let me": ["know", "check"],
        "i": ["am", "will", "think", "need", "want"],
        "i'm": ["going", "looking", "sorry"], "could": ["you"],
        "go": ["ahead", "home"], "don't": ["know", "worry", "forget"],
        "you're": ["welcome", "right"], "it's": ["okay", "been", "time"]
    ]

    private static func tokens(_ text: String) -> [String] {
        text.lowercased().replacingOccurrences(of: "’", with: "'")
            .split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }

    static func score(_ prefix: [String], _ next: String) -> Double {
        guard let last = prefix.last else { return 0 }
        let pair = last + " " + next
        let longer = prefix.suffix(2).joined(separator: " ")
        if phrases[last]?.contains(next) == true || phrases[longer]?.contains(next) == true { return 0.43 }
        let bigram = Double(counts[pair] ?? 0)
        let trigram = prefix.count > 1 ? Double(counts[longer + " " + next] ?? 0) : 0
        let common = ["the", "a", "an", "in", "to", "of", "is", "and", "on", "it"].contains(next)
        let short = min(common ? 0.07 : 0.22, log1p(bigram) * 0.053)
        return max(short, min(0.35, log1p(trigram) * 0.095))
    }

    /// Score the complete shortlist before choosing the word and its two alternatives.
    static func ranked(_ candidates: [Candidate], before: String, after: String,
                       protected: Set<String> = []) -> [Candidate] {
        let choices = Array(candidates.prefix(3))
        guard candidates.count > 1, let top = candidates.first,
              !protected.contains(top.word.lowercased()) else { return choices }
        let prefix = tokens(String(before.suffix(48).split(separator: "\n", omittingEmptySubsequences: false).last ?? ""))
        let following = tokens(String(after.prefix(32).prefix(while: { !$0.isNewline }))).first?
            .trimmingCharacters(in: .punctuationCharacters)
        guard !prefix.isEmpty || following != nil else { return choices }
        func value(_ item: Candidate) -> Double {
            let word = item.word.lowercased()
            let left = score(prefix, word)
            let right = following.map { score(prefix + [word], $0) } ?? 0
            return item.score - left - right * 0.85
        }
        var winner = 0
        var best = value(top)
        for (index, item) in candidates.enumerated().dropFirst() where item.score - top.score <= 0.44 {
            let proposed = value(item)
            if proposed + 0.035 < best { best = proposed; winner = index }
        }
        guard winner > 0 else { return choices }
        let preferred = candidates[winner]
        return [preferred] + choices.filter { $0.word != preferred.word }.prefix(2)
    }

    /// Re-open only an automatic, still adjacent swipe. Require a substantial
    /// improvement over the existing phrase and a clear lead over the runner-up.
    static func previousChoice(_ choices: [Candidate], before: String, next: String,
                               protected: Set<String>) -> String? {
        guard choices.count > 1, let first = choices.first, !first.usedRecovery, !first.usedWordBoost,
              !protected.contains(first.word.lowercased()), first.score.isFinite,
              !before.contains(where: { $0 == "@" || $0 == "/" }) else { return nil }
        let left = Array(tokens(String(before.suffix(48))).suffix(2))
        let right = next.lowercased()
        let original = first.word.lowercased()
        let prior = score(left, original)
        let existing = score(left + [original], right)
        guard existing < 0.18 else { return nil }
        var best: (String, Double)?
        var second = 0.0
        for candidate in choices.dropFirst() {
            let word = candidate.word.lowercased()
            let gap = max(0, candidate.score - first.score)
            guard !candidate.usedRecovery, !candidate.usedWordBoost, gap <= 0.32, !protected.contains(word),
                  word.count >= 2, word != original else { continue }
            let support = score(left + [word], right)
            let benefit = support - existing + 0.5 * (score(left, word) - prior) - gap * 0.7
            guard support >= 0.23, benefit >= 0.16 else { continue }
            if benefit > (best?.1 ?? 0) {
                second = best?.1 ?? second
                best = (word, benefit)
            } else { second = max(second, benefit) }
        }
        guard let best, best.1 - second >= 0.08 else { return nil }
        return best.0
    }
}

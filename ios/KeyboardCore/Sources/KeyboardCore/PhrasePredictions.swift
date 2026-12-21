import Foundation

/// Short continuations offered by the suggestion bar. Inputs are local only.
enum PhrasePredictions {
    private static let phrases = [
        "let me know when", "let me know what",
        "looking forward to hearing",
        "thank you so much",
        "have a great day", "have a great weekend", "have a good day",
        "how are you doing", "hope you are well", "hope you are doing well",
        "can you please send", "could you please send", "would you like to",
        "I will be there", "I am going to", "I'm on my way",
        "what time is the", "what do you think", "see you tomorrow",
        "please let me know", "I hope you have", "I need to get"
    ]

    private static func key(_ text: String) -> String { TypingLexicon.normalized(text) }

    private static func words(_ text: String) -> [String] {
        text.split(separator: " ").map(String.init)
    }

    private static func validSuffix(_ text: String, phrases: Bool) -> Bool {
        let tokens = words(text)
        return !tokens.isEmpty && text.count <= 64 && (phrases || tokens.count == 1)
            && tokens.allSatisfy { word in
                word.count <= 16 && word.first?.isLetter == true && word.last?.isLetter == true
                    && word.allSatisfy { $0.isLetter || $0 == "'" || $0 == "’" }
            }
    }

    private struct Continuation {
        let context: [String]
        let suffix: String
        let normalized: String
    }

    // Index the fixed catalog once by the previous word and next prefix.
    private static let indexed: [String: [Continuation]] = {
        var result: [String: [Continuation]] = [:]
        for phrase in phrases {
            let parts = words(phrase)
            for start in 1..<parts.count {
                let suffix = parts.dropFirst(start).joined(separator: " ")
                guard suffix.contains(" ") else { continue }
                let context = parts.prefix(start).map(key)
                let entry = Continuation(context: context, suffix: suffix, normalized: key(suffix))
                result[context.last!, default: []].append(entry)
            }
        }
        return result
    }()

    static func prepare() { _ = indexed.count }

    private static func contextWords(_ text: String) -> [String] {
        let line = text.suffix(120).split(separator: "\n", omittingEmptySubsequences: false).last ?? ""
        let tokens = words(String(line))
        var result = [String]()
        for token in tokens.reversed() {
            guard token.allSatisfy({ $0.isLetter || $0 == "'" || $0 == "’" }) else { break }
            result.append(key(token))
            if result.count == 3 { break }
        }
        return result.reversed()
    }

    private static func matches(_ before: String, prefix: String?, phrases: Bool) -> [String] {
        guard phrases else { return [] }
        let context = contextWords(before)
        guard let last = context.last, let entries = indexed[last] else { return [] }
        let wanted = prefix.map(key)
        var ranked: [(String, Int, Int)] = []
        for (order, entry) in entries.enumerated() {
            guard context.count >= entry.context.count,
                  context.suffix(entry.context.count).elementsEqual(entry.context),
                  wanted.map({ entry.normalized.hasPrefix($0) && entry.normalized != $0 }) ?? true
            else { continue }
            ranked.append((entry.suffix, entry.context.count, order))
        }
        ranked.sort { $0.1 == $1.1 ? $0.2 < $1.2 : $0.1 > $1.1 }
        return ranked.prefix(3).map { $0.0 }
    }

    /// Learned values are already ranked and filtered for the current context.
    static func continuations(before: String, learned: [String], phrases enabled: Bool = true) -> [String] {
        guard before.last == " " else { return [] }
        let results = learned.prefix(12).filter { validSuffix($0, phrases: enabled) }
            + matches(before, prefix: nil, phrases: enabled)
        var seen = Set<String>()
        return Array(results.filter { seen.insert(key($0)).inserted }.prefix(3))
    }

    /// Replace the current word with a candidate beginning with that prefix.
    static func completions(prefix: String, before: String, learned: [String],
                            phrases enabled: Bool = true) -> [String] {
        guard prefix.filter(\.isLetter).count >= 2, before.hasSuffix(prefix) else { return [] }
        let results = learned.prefix(12).filter {
            validSuffix($0, phrases: enabled) && key($0).hasPrefix(key(prefix)) && key($0) != key(prefix)
        } + matches(String(before.dropLast(prefix.count)), prefix: prefix, phrases: enabled)
        var seen = Set<String>()
        return results.filter { seen.insert(key($0)).inserted }.prefix(3).map { phrase in
            if prefix.count > 1 && prefix == prefix.uppercased() { return phrase.uppercased() }
            if prefix.first?.isUppercase == true {
                return phrase.prefix(1).uppercased() + phrase.dropFirst()
            }
            return phrase
        }
    }
}

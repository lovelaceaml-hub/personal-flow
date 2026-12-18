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

    /// Learned values are already ranked and filtered for the current context.
    static func continuations(before: String, learned: [String], phrases enabled: Bool = true) -> [String] {
        guard before.last == " " else { return [] }
        var results = learned.prefix(3).filter { validSuffix($0, phrases: enabled) }
        if enabled {
            let line = before.suffix(120).split(separator: "\n", omittingEmptySubsequences: false).last ?? ""
            let context = words(String(line)).map(key)
            for phrase in self.phrases {
                let parts = words(phrase)
                for length in stride(from: min(context.count, parts.count - 1), through: 1, by: -1) {
                    if Array(context.suffix(length)) == parts.prefix(length).map(key) {
                        let suffix = parts.dropFirst(length).joined(separator: " ")
                        if suffix.contains(" ") { results.append(suffix) }
                        break
                    }
                }
            }
        }
        var seen = Set<String>()
        return results.filter { seen.insert(key($0)).inserted }
    }

    /// Replace the current word with a candidate beginning with that prefix.
    static func completions(prefix: String, before: String, learned: [String],
                            phrases enabled: Bool = true) -> [String] {
        guard prefix.filter(\.isLetter).count >= 2, before.hasSuffix(prefix) else { return [] }
        var results = learned.prefix(3).filter { validSuffix($0, phrases: enabled) && key($0).hasPrefix(key(prefix)) && key($0) != key(prefix) }
        if enabled {
            let line = before.dropLast(prefix.count).suffix(120)
                .split(separator: "\n", omittingEmptySubsequences: false).last ?? ""
            let context = words(String(line)).map(key)
            for phrase in self.phrases {
                let parts = words(phrase)
                let normalized = parts.map(key)
                for length in stride(from: min(context.count, parts.count - 1), through: 1, by: -1) {
                    guard Array(context.suffix(length)) == Array(normalized.prefix(length)),
                          normalized[length].hasPrefix(key(prefix)) else { continue }
                    let suffix = parts.dropFirst(length).joined(separator: " ")
                    if suffix.contains(" ") { results.append(suffix) }
                    break
                }
            }
        }
        var seen = Set<String>()
        return results.filter { seen.insert(key($0)).inserted }.map { phrase in
            if prefix.count > 1 && prefix == prefix.uppercased() { return phrase.uppercased() }
            if prefix.first?.isUppercase == true {
                return phrase.prefix(1).uppercased() + phrase.dropFirst()
            }
            return phrase
        }
    }
}

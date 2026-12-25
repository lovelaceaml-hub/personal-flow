import Foundation

/// Every word the decoder can reach, as a tree of letters, with how common each word is alone and after another
/// word. The spelling checker decides what is a word. This only says how likely one is.
struct WordTree: Sendable {
    /// The children of node n are the nodes `firstChild[n]..<firstChild[n + 1]`.
    private(set) var firstChild: [Int32] = []
    /// The letter that leads to a node, 0 to 25.
    private(set) var letter: [UInt8] = []
    /// The words that end at node n are `firstWord[n]..<firstWord[n + 1]`. "Cant" and "can't" share a node.
    private(set) var firstWord: [Int32] = []
    /// As a person writes them, with the capitals of a name.
    private(set) var words: [String] = []
    /// Natural log of how often a word is written.
    private(set) var common: [Float] = []
    /// The best `common` at or below a node, so that a promising start is kept.
    private(set) var ahead: [Float] = []
    private var pairs: [UInt64: Float] = [:]
    private var follows: [Int32: (total: Float, seen: Float)] = [:]
    private var ids: [String: Int32] = [:]

    static let shared = WordTree(words: TypingLexicon.bundledWords + moreWords + TypingLexicon.everydayWords,
                                 pairs: SwipeContext.counts)

    /// Less common words that the iPhone's checker accepts, and the capital form of the names in the swipe list.
    private static let moreWords: [(String, Double)] = {
        guard let url = Bundle.module.url(forResource: "english-words", withExtension: "tsv"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t")
            return parts.count == 2 ? Double(parts[1]).map { (String(parts[0]), $0) } : nil
        }
    }()

    /// `words` with their Zipf frequency, `pairs` as "first second" with a count.
    init(words list: [(String, Double)], pairs counts: [String: UInt16]) {
        var zipf: [String: Double] = ["i": 7.4, "a": 7.4]
        var written = ["i": "I", "i'm": "I'm", "i'll": "I'll", "i've": "I've", "i'd": "I'd"]
        for (word, frequency) in list where !Self.slips.contains(word) {
            let key = TypingLexicon.normalized(word)
            zipf[key] = max(zipf[key] ?? 0, frequency)
            if word != key { written[key] = word }
        }
        for word in zipf.keys where word.contains("'") {
            let plain = word.replacingOccurrences(of: "'", with: "")
            guard zipf[plain] != nil else { continue }
            if word.hasSuffix("'s"), !Self.contractions.contains(word) {
                // "Day's" would only compete with "days". The contractions in 's stay.
                zipf[word] = nil
            } else if !Self.alsoWords.contains(plain) {
                zipf[plain] = nil
            }
        }
        let entries = zipf.compactMap { word, frequency -> (letters: [UInt8], word: String, common: Float)? in
            guard let letters = Self.letters(word) else { return nil }
            return (letters, word, Float((frequency - 9) * log(10)))
        }.sorted { $0.letters == $1.letters ? $0.word < $1.word : $0.letters.lexicographicallyPrecedes($1.letters) }

        // Level by level, so the children of one node lie next to each other.
        var level = [(entries: 0..<entries.count, depth: 0)], next = 0
        letter = [0]
        while next < level.count {
            var (range, depth) = level[next]
            firstChild.append(Int32(level.count))
            firstWord.append(Int32(words.count))
            while let first = range.first, entries[first].letters.count == depth {
                ids[entries[first].word] = Int32(words.count)
                words.append(written[entries[first].word] ?? entries[first].word)
                common.append(entries[first].common)
                range = range.dropFirst()
            }
            while let first = range.first {
                let key = entries[first].letters[depth]
                let end = range.first { entries[$0].letters[depth] != key } ?? range.upperBound
                level.append((first..<end, depth + 1))
                letter.append(key)
                range = end..<range.upperBound
            }
            next += 1
        }
        firstChild.append(Int32(level.count))
        firstWord.append(Int32(words.count))
        ahead = level.map { $0.entries.reduce(-.infinity) { max($0, entries[$1].common) } }

        for (phrase, count) in counts {
            let parts = phrase.split(separator: " ")
            guard parts.count == 2, let a = ids[String(parts[0])], let b = ids[String(parts[1])] else { continue }
            pairs[Self.pair(a, b)] = Float(count)
            follows[a, default: (0, 0)].seen += Float(count)
        }
        // The pairs come from about 1.6 million words of text.
        for (id, value) in follows {
            follows[id]?.total = max(value.seen * 1.4, 1.6e6 * exp(common[Int(id)]))
        }
    }

    static let contractions: Set<String> = [
        "it's", "that's", "what's", "let's", "he's", "she's", "there's", "here's", "who's", "where's", "how's"
    ]

    /// In the list because many people write them, but never right.
    static let slips: Set<String> = ["alot"]

    /// Words that are right without the apostrophe too. Any other plain form, such as "dont", is a slip.
    private static let alsoWords: Set<String> = [
        "well", "were", "ill", "id", "lets", "wont", "shed", "hell", "shell", "wed", "cant", "its", "whos"
    ]

    /// The keys that type a word, without its apostrophes. Nil when a letter is not on the keyboard's first plane.
    static func letters(_ word: String) -> [UInt8]? {
        var result: [UInt8] = []
        for byte in word.utf8 where byte != 39 {
            guard byte >= 97, byte <= 122 else { return nil }
            result.append(byte - 97)
        }
        return result.isEmpty ? nil : result
    }

    private static func pair(_ a: Int32, _ b: Int32) -> UInt64 { UInt64(UInt32(bitPattern: a)) << 32 | UInt64(UInt32(bitPattern: b)) }

    func id(_ word: String) -> Int32? { ids[word] }

    /// Log of how likely `word` is after `previous`. Without a known previous word only its own frequency counts.
    func likelihood(_ word: Int32, after previous: Int32) -> Float {
        let alone = common[Int(word)]
        guard previous >= 0, let after = follows[previous] else { return alone }
        let together = (pairs[Self.pair(previous, word)] ?? 0) / after.total
        return log(together * 0.75 + exp(alone) * (0.25 + 0.75 * max(0, 1 - after.seen / after.total)))
    }
}

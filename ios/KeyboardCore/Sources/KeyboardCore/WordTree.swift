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
    private(set) var rarest: Float = 0
    /// The best `common` at or below a node, so that a promising start is kept.
    private(set) var ahead: [Float] = []
    /// The pairs that start with word n are `firstPair[n]..<firstPair[n + 1]`, by their second word.
    /// The start of a sentence comes after the last word.
    private var firstPair: [Int32] = []
    private var seconds: [Int32] = []
    /// Natural log of how likely the second word is after the first.
    private var chances: [Float] = []
    /// Added to `common` for a word that has no pair with the word before it.
    private var rest: [Float] = []
    private var ids: [String: Int32] = [:]

    static let shared = WordTree(words: TypingLexicon.bundledWords + moreWords + TypingLexicon.everydayWords,
                                 pairs: text("english-pairs"))

    private static func text(_ name: String) -> String {
        Bundle.module.url(forResource: name, withExtension: "tsv").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    }

    /// Less common words that the iPhone's checker accepts, and the capital form of the names in the swipe list.
    private static var moreWords: [(String, Double)] {
        text("english-words").split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t")
            return parts.count == 2 ? Double(parts[1]).map { (String(parts[0]), $0) } : nil
        }
    }

    /// `words` with their Zipf frequency, `pairs` as in english-pairs.tsv.
    init(words list: [(String, Double)], pairs: String) {
        var zipf: [String: Double] = ["i": 7.4, "a": 7.4]
        var written = ["i": "I", "i'm": "I'm", "i'll": "I'll", "i've": "I've", "i'd": "I'd"]
        for (word, frequency) in list where !Self.slips.contains(word) {
            let key = TypingLexicon.normalized(word)
            zipf[key] = max(zipf[key] ?? 0, frequency)
            if word != key { written[key] = word }
        }
        for word in zipf.keys where word.contains("'") {
            let plain = word.replacingOccurrences(of: "'", with: "")
            guard let common = zipf[plain], let own = zipf[word] else { continue }
            if word.hasSuffix("'s"), !Self.contractions.contains(word) {
                // "Day's" would only compete with "days". The contractions in 's stay.
                zipf[word] = nil
            } else if !Self.alsoWords.contains(plain) {
                // Only one of the two is right: "don't", but "want" and not "wan't".
                zipf[own > common ? plain : word] = nil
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
        rarest = common.min() ?? 0
        ahead = level.map { $0.entries.reduce(-.infinity) { max($0, entries[$1].common) } }

        read(pairs)
    }

    /// Each line is "first second" with the log10 chance of the second word, or a first word alone with how much
    /// rarer its pairs make every other word.
    private mutating func read(_ lines: String) {
        var found: [(first: Int32, second: Int32, chance: Float)] = []
        rest = [Float](repeating: 0, count: words.count + 1)
        for line in lines.split(separator: "\n") {
            let parts = line.split(separator: "\t"), names = parts[0].split(separator: " ")
            guard parts.count == 2, let value = Float(parts[1]),
                  let first = names[0] == "<s>" ? Int32(words.count) : ids[String(names[0])] else { continue }
            if names.count == 1 {
                rest[Int(first)] = value * log(10)
            } else if let second = ids[String(names[1])] {
                found.append((first, second, value * log(10)))
            }
        }
        found.sort { ($0.first, $0.second) < ($1.first, $1.second) }
        seconds = found.map(\.second)
        chances = found.map(\.chance)
        firstPair = [Int32](repeating: 0, count: words.count + 2)
        for pair in found { firstPair[Int(pair.first) + 1] += 1 }
        for n in 1..<firstPair.count { firstPair[n] += firstPair[n - 1] }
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

    func id(_ word: String) -> Int32? { ids[word] }

    /// What stands before the first word of a sentence, and before a word that follows one we do not know.
    static let sentenceStart: Int32 = -1, unknown: Int32 = -2

    /// The word before, as `likelihood` wants it.
    func place(after previous: String?) -> Int32 { previous.map { ids[$0] ?? Self.unknown } ?? Self.sentenceStart }

    /// Log of how likely `word` is after `previous`. After an unknown word only its own frequency counts.
    func likelihood(_ word: Int32, after previous: Int32) -> Float {
        let alone = common[Int(word)]
        guard previous != Self.unknown else { return alone }
        let first = previous == Self.sentenceStart ? words.count : Int(previous)
        var low = Int(firstPair[first]), high = Int(firstPair[first + 1])
        while low < high {
            let middle = (low + high) / 2
            if seconds[middle] == word { return chances[middle] }
            if seconds[middle] < word { low = middle + 1 } else { high = middle }
        }
        return alone + rest[first]
    }
}

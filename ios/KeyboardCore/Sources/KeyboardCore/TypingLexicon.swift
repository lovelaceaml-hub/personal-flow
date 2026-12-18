import Foundation

/// Shared offline English frequencies. Call prepare off the main thread to warm the index.
enum TypingLexicon {
    // Preserve the original swipe entries and their ordering.
    static let bundledWords: [(String, Double)] = {
        guard let url = Bundle.module.url(forResource: "english-swipe-lexicon", withExtension: "tsv"),
              let data = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return data.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t")
            guard parts.count == 2, let frequency = Double(parts[1]) else { return nil }
            return (String(parts[0]), frequency)
        }
    }()

    private struct Index: Sendable {
        let frequencies: [String: Double]
        let words: [String]
        let tree: [Int]
        let base: Int

        init() {
            var frequencies: [String: Double] = [:]
            for (word, frequency) in TypingLexicon.bundledWords {
                let key = TypingLexicon.normalized(word)
                frequencies[key] = max(frequencies[key] ?? -.infinity, frequency)
            }
            // Typing-only additions leave swipe ranking unchanged.
            for word in ["redundancy", "enhancing", "misspelled", "typo", "typos", "obviously", "receiving",
                         "swiped", "swiping", "keyboards", "emoji", "emojis", "dictation",
                         "dictating", "correcting", "autocorrect", "reminders", "shortcut",
                         "shortcuts", "voicemail", "imessage", "macbook", "airtags"] {
                if frequencies[word] == nil { frequencies[word] = 4.6 }
            }
            self.frequencies = frequencies
            let words = frequencies.keys.sorted()
            self.words = words
            var base = 1
            while base < words.count { base *= 2 }
            self.base = base
            // Range maximum tree stores word indices, with lexical ties.
            var tree = Array(repeating: -1, count: base * 2)
            for i in words.indices { tree[base + i] = i }
            if base > 1 {
                for i in stride(from: base - 1, through: 1, by: -1) {
                    tree[i] = Self.better(tree[i * 2], tree[i * 2 + 1], words, frequencies)
                }
            }
            self.tree = tree
        }

        func better(_ a: Int, _ b: Int) -> Int {
            Self.better(a, b, words, frequencies)
        }

        private static func better(_ a: Int, _ b: Int, _ words: [String], _ frequencies: [String: Double]) -> Int {
            if a < 0 { return b }
            if b < 0 { return a }
            let af = frequencies[words[a]] ?? 0
            let bf = frequencies[words[b]] ?? 0
            return af == bf ? min(a, b) : (af > bf ? a : b)
        }

        func lowerBound(_ word: String) -> Int {
            var lo = 0, hi = words.count
            while lo < hi {
                let mid = lo + (hi - lo) / 2
                if words[mid] < word { lo = mid + 1 } else { hi = mid }
            }
            return lo
        }

        func best(_ range: Range<Int>) -> Int {
            var lo = range.lowerBound + base, hi = range.upperBound + base
            var result = -1
            while lo < hi {
                if lo & 1 == 1 { result = better(result, tree[lo]); lo += 1 }
                if hi & 1 == 1 { hi -= 1; result = better(result, tree[hi]) }
                lo /= 2
                hi /= 2
            }
            return result
        }
    }

    private static let index = Index()

    static func normalized(_ word: String) -> String {
        word.lowercased().replacingOccurrences(of: "’", with: "'")
    }

    static func prepare() { _ = index }

    /// Zipf frequency, or nil for words outside the local dictionary.
    static func frequency(_ word: String) -> Double? {
        index.frequencies[normalized(word)]
    }

    /// All dictionary words one insertion, deletion, substitution or adjacent swap away.
    static func nearby(_ word: String) -> [String] {
        let word = normalized(word)
        let bytes = Array(word.utf8)
        guard !bytes.isEmpty, bytes.count <= 64,
              bytes.allSatisfy({ (97...122).contains($0) || $0 == 39 }) else { return [] }
        let frequencies = index.frequencies
        let alphabet = Array(UInt8(97)...UInt8(122)) + [39]
        var result = Set<String>()
        var edit = bytes
        func record() {
            let candidate = String(decoding: edit, as: UTF8.self)
            if candidate != word, frequencies[candidate] != nil { result.insert(candidate) }
        }
        // Reuse one buffer for deletions, substitutions, transpositions and
        // insertions. Restore it after each edit so candidates stay independent.
        edit.reserveCapacity(bytes.count + 1)
        for i in bytes.indices {
            edit.remove(at: i)
            record()
            edit.insert(bytes[i], at: i)
            for letter in alphabet where letter != bytes[i] {
                edit[i] = letter
                record()
            }
            edit[i] = bytes[i]
            if i + 1 < bytes.count, bytes[i] != bytes[i + 1] {
                edit.swapAt(i, i + 1)
                record()
                edit.swapAt(i, i + 1)
            }
        }
        for i in 0...bytes.count {
            for letter in alphabet {
                edit.insert(letter, at: i)
                record()
                edit.remove(at: i)
            }
        }
        return result.sorted()
    }

    /// Highest-frequency prefix matches, using a range index without scanning the prefix.
    static func completions(_ prefix: String, limit: Int) -> [String] {
        let prefix = normalized(prefix)
        guard prefix.utf8.count <= 64, limit > 0,
              prefix.utf8.allSatisfy({ (97...122).contains($0) || $0 == 39 }) else { return [] }
        let index = self.index
        let lo = prefix.isEmpty ? 0 : index.lowerBound(prefix)
        let hi = prefix.isEmpty ? index.words.count : index.lowerBound(prefix + "{")
        guard lo < hi else { return [] }
        var ranges = [lo..<hi]
        var result: [String] = []
        while result.count < min(limit, hi - lo) {
            var best = -1
            var selected = 0
            for (i, range) in ranges.enumerated() {
                let candidate = index.best(range)
                if index.better(candidate, best) == candidate {
                    best = candidate
                    selected = i
                }
            }
            guard best >= 0 else { break }
            result.append(index.words[best])
            let range = ranges.remove(at: selected)
            if range.lowerBound < best { ranges.append(range.lowerBound..<best) }
            if best + 1 < range.upperBound { ranges.append((best + 1)..<range.upperBound) }
        }
        return result
    }
}

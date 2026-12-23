import Foundation

/// A small, local correction map for swipe alternatives. It stores words only,
/// never surrounding text or field identifiers.
struct SwipeLearning: Codable, Sendable, Equatable {
    struct Record: Codable, Sendable, Equatable, Identifiable {
        let intended: String
        let mistaken: String
        let count: Int

        var id: String { "\(mistaken)>\(intended)" }
    }

    static let maximumCorrections = 64
    static let maximumCount = 5
    static let defaultsKey = "personal-flow.keyboard.swipe-learning.v1"
    private static let maximumWordLength = 24
    private static let maximumScoreGap = 0.24
    private static let maximumEncodedSize = 32 * 1024

    private(set) var corrections: [Record]

    init() {
        corrections = []
    }

    init(corrections: [Record]) {
        self.corrections = Array(corrections.suffix(Self.maximumCorrections)).compactMap {
            let intended = $0.intended.lowercased()
            let mistaken = $0.mistaken.lowercased()
            guard Self.isValid(intended), Self.isValid(mistaken),
                  intended != mistaken else { return nil }
            return Record(intended: intended, mistaken: mistaken,
                          count: min(Self.maximumCount, max(1, $0.count)))
        }
        self.corrections = Self.unique(self.corrections)
    }

    static func loadLocal(from defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey: defaultsKey) else { return Self() }
        guard data.count <= maximumEncodedSize,
              let records = try? JSONDecoder().decode([Record].self, from: data) else {
            defaults.removeObject(forKey: defaultsKey)
            return Self()
        }
        return Self(corrections: records)
    }

    func saveLocal(to defaults: UserDefaults = .standard) {
        guard !corrections.isEmpty,
              let data = try? JSONEncoder().encode(Array(corrections.suffix(Self.maximumCorrections))),
              data.count <= Self.maximumEncodedSize else {
            defaults.removeObject(forKey: Self.defaultsKey)
            return
        }
        defaults.set(data, forKey: Self.defaultsKey)
    }

    /// Call only after an explicit correction between words offered for the same swipe.
    mutating func rememberCorrection(_ intended: String, replacing mistaken: String,
                                     isEnglishWord: (String) -> Bool) {
        guard let target = Self.canonical(intended), let wrong = Self.canonical(mistaken),
              target != wrong, isEnglishWord(target), isEnglishWord(wrong) else { return }
        corrections.removeAll { $0.intended == wrong && $0.mistaken == target }
        if let index = corrections.firstIndex(where: { $0.intended == target && $0.mistaken == wrong }) {
            let old = corrections[index]
            corrections[index] = Record(intended: target, mistaken: wrong,
                                         count: min(Self.maximumCount, old.count + 1))
            return
        }
        if corrections.count == Self.maximumCorrections { corrections.removeFirst() }
        corrections.append(Record(intended: target, mistaken: wrong, count: 1))
    }

    mutating func forget(_ intended: String, replacing mistaken: String) {
        guard let target = Self.canonical(intended), let wrong = Self.canonical(mistaken) else { return }
        corrections.removeAll { $0.intended == target && $0.mistaken == wrong }
    }

    mutating func clear(from defaults: UserDefaults = .standard) {
        corrections.removeAll(keepingCapacity: false)
        defaults.removeObject(forKey: Self.defaultsKey)
    }

    /// Swap only a close remembered pair already present in the decoder's top three.
    /// Scores and all unrelated candidates remain untouched.
    func rerank(_ candidates: [SwipeDecoder.Candidate], enabled: Bool) -> [SwipeDecoder.Candidate] {
        guard enabled, candidates.count > 1 else { return candidates }
        let topCount = min(3, candidates.count)
        let top = Array(candidates.prefix(topCount))
        let words = top.map { $0.word.lowercased() }
        var result = top
        var best: (wrong: Int, intended: Int, count: Int)?
        for record in corrections {
            guard let wrong = words.firstIndex(of: record.mistaken),
                  let intended = words.firstIndex(of: record.intended),
                  wrong < intended,
                  abs(result[intended].score - result[wrong].score) <= Self.maximumScoreGap,
                  record.count > (best?.count ?? 0) else { continue }
            best = (wrong, intended, record.count)
        }
        if let best {
            result.swapAt(best.wrong, best.intended)
        }
        result.append(contentsOf: candidates.dropFirst(topCount))
        return result
    }

    private static func canonical(_ value: String) -> String? {
        let word = TypingLexicon.normalized(value)
        return isValid(word) ? word : nil
    }

    private static func isValid(_ word: String) -> Bool {
        // "we're" and "were" share a path, so contractions need learning most.
        word.count <= maximumWordLength && word == word.lowercased()
            && TypingBehavior.isCorrectionWord(word, minimumLength: 2)
    }

    private static func unique(_ records: [Record]) -> [Record] {
        var positions: [String: Int] = [:]
        var result: [Record] = []
        for record in records {
            if let index = positions[record.id] {
                if record.count > result[index].count { result[index] = record }
            } else {
                positions[record.id] = result.count
                result.append(record)
            }
        }
        return result
    }
}

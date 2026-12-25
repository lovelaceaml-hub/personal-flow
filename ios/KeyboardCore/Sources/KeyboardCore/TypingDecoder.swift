import Foundation

/// Finds what a person meant with their taps. One search covers wrong, missed, extra and swapped keys and missed
/// spaces, at any length. It weighs where the taps landed, how common each word is after the word before it, and
/// the reading "exactly what was typed".
struct TypingDecoder: Sendable {
    struct Reading: Sendable, Equatable {
        let words: [String]
        let score: Float
        var text: String { words.joined(separator: " ") }
    }

    let tree: WordTree

    /// Log of how often each slip happens. Assumptions, close to published counts of phone typing.
    enum Slip {
        static let extra = Float(log(0.01)), missed = Float(log(0.008)), swapped = Float(log(0.008))
        /// By habit as well as by accident: one of two equal letters left out, and "ie" for "ei" or the other way.
        static let missedDouble = Float(log(0.05)), swappedIE = missedDouble
        static func swap(_ a: UInt8, _ b: UInt8) -> Float { min(a, b) == 4 && max(a, b) == 8 ? swappedIE : swapped }
        /// Who misses one space, as in "onmyway", probably misses the next one too.
        static let space = Float(log(0.012)), nextSpace = Float(log(0.15))
        /// A letter counts as missed or swapped only when the tap is near enough to the letter that follows.
        static let near: Float = -3.5
    }
    static let width = 60, window: Float = 14

    private struct State {
        var node: Int32
        /// Letters of a swap still owed: the next tap must be `owed`, which leads to `then`.
        var owed: UInt8 = 255
        var then: Int32 = 0
        /// The last letter, for a key that was hit twice. 255 at the start of a word.
        var last: UInt8 = 255
        /// The words before this one, as an index into `history`.
        var past: Int32
        var score: Float
        var key: UInt64 {
            UInt64(UInt32(bitPattern: owed == 255 ? node : then)) | UInt64(UInt32(bitPattern: past)) << 24
                | UInt64(owed & 31) << 48 | UInt64(last & 31) << 53 | (owed == 255 ? 0 : 1 << 58)
        }
    }

    /// Where each state stands in the next step. A plain table, because this runs hundreds of times per key.
    private struct Places {
        private var keys = [UInt64](repeating: 0, count: 4096)
        private var values = [Int32](repeating: 0, count: 4096)
        private var used: [Int] = []

        mutating func clear() {
            for slot in used { keys[slot] = 0 }
            used.removeAll(keepingCapacity: true)
        }

        mutating func index(of key: UInt64, orAdd value: Int) -> Int {
            if used.count * 2 > keys.count { grow() }
            // Zero marks an empty slot.
            let key = key | 1 << 63
            var slot = Int(truncatingIfNeeded: (key &* 0x9E37_79B9_7F4A_7C15) >> 32) & (keys.count - 1)
            while keys[slot] != 0 {
                if keys[slot] == key { return Int(values[slot]) }
                slot = (slot + 1) & (keys.count - 1)
            }
            keys[slot] = key
            values[slot] = Int32(value)
            used.append(slot)
            return value
        }

        private mutating func grow() {
            let old = used.map { (keys[$0], values[$0]) }
            keys = [UInt64](repeating: 0, count: keys.count * 2)
            values = [Int32](repeating: 0, count: keys.count)
            used.removeAll(keepingCapacity: true)
            for (key, value) in old { _ = index(of: key, orAdd: Int(value)) }
        }
    }

    /// The best readings of one run of letters, best first.
    func readings(_ taps: [TouchModel.Tap], after previous: String?, limit: Int = 4) -> [Reading] {
        guard !taps.isEmpty, taps.count <= 48 else { return [] }
        var history: [(word: Int32, before: Int32)] = [(tree.place(after: previous), -1)]
        var states = [State(node: 0, past: 0, score: 0)]
        var next = [(state: State, promise: Float)](), place = Places(), top = -Float.infinity
        next.reserveCapacity(1024)
        let lands = taps.map(TouchModel.likelihoods), spaces = taps.map(TouchModel.space)

        func add(_ state: State) {
            // One that is already too far behind can never win, so it costs nothing more.
            let promise = state.score + tree.ahead[Int(state.owed == 255 ? state.node : state.then)]
            guard promise > top - Self.window else { return }
            top = max(top, promise)
            let i = place.index(of: state.key, orAdd: next.count)
            if i == next.count {
                next.append((state, promise))
            } else if state.score > next[i].state.score {
                next[i] = (state, promise)
            }
        }
        for (n, land) in lands.enumerated() {
            next.removeAll(keepingCapacity: true)
            place.clear()
            top = -.infinity
            // A word may end here without its Space.
            for state in states where state.owed == 255 && state.node != 0 {
                for word in tree.firstWord[Int(state.node)]..<tree.firstWord[Int(state.node) + 1] {
                    history.append((word, state.past))
                    let ended = State(node: 0, past: Int32(history.count - 1),
                                      score: state.score + tree.likelihood(word, after: history[Int(state.past)].word))
                    states.append(ended)
                    states[states.count - 1].score += history[Int(state.past)].before < 0 ? Slip.space : Slip.nextSpace
                    // Or this tap was the Space and landed on a letter.
                    if n + 1 < lands.count {
                        var spaced = ended
                        spaced.score += spaces[n]
                        add(spaced)
                    }
                }
            }
            for state in states {
                if state.owed != 255 {
                    add(State(node: state.then, last: state.owed, past: state.past, score: state.score + land[Int(state.owed)]))
                    continue
                }
                for child in tree.firstChild[Int(state.node)]..<tree.firstChild[Int(state.node) + 1] {
                    let letter = tree.letter[Int(child)]
                    add(State(node: child, last: letter, past: state.past, score: state.score + land[Int(letter)]))
                    for second in tree.firstChild[Int(child)]..<tree.firstChild[Int(child) + 1] {
                        let after = tree.letter[Int(second)], hit = land[Int(after)]
                        guard hit > Slip.near else { continue }
                        add(State(node: second, last: after, past: state.past, score: state.score + (after == letter || letter == state.last ? Slip.missedDouble : Slip.missed) + hit))
                        if n + 1 < lands.count, after != letter {
                            add(State(node: state.node, owed: letter, then: second, last: state.last, past: state.past,
                                      score: state.score + Slip.swap(letter, after) + hit))
                        }
                    }
                }
                if state.last != 255 {
                    var again = state
                    again.score += Slip.extra + max(land[Int(state.last)], TouchModel.stray)
                    add(again)
                }
            }
            next.removeAll { $0.promise <= top - Self.window }
            if next.count > Self.width { next.sort { $0.promise > $1.promise } }
            states = next.prefix(Self.width).map(\.state)
        }

        var best: [[Int32]: Float] = [:]
        for state in states where state.owed == 255 {
            // The last letter may be the missed one.
            let ends = [(state.node, Float(0))] + (tree.firstChild[Int(state.node)]..<tree.firstChild[Int(state.node) + 1])
                .map { ($0, tree.letter[Int($0)] == state.last ? Slip.missedDouble : Slip.missed) }
            for (node, cost) in ends {
                for word in tree.firstWord[Int(node)]..<tree.firstWord[Int(node) + 1] {
                    var line = [word], past = state.past
                    let before = history[Int(past)].word
                    while history[Int(past)].before >= 0 {
                        line.insert(history[Int(past)].word, at: 0)
                        past = history[Int(past)].before
                    }
                    let score = state.score + cost + tree.likelihood(word, after: before)
                    best[line] = max(best[line] ?? -.infinity, score)
                }
            }
        }
        return best.sorted { $0.value == $1.value ? $0.key.lexicographicallyPrecedes($1.key) : $0.value > $1.value }
            .prefix(limit).map { Reading(words: $0.key.map { tree.words[Int($0)] }, score: $0.value) }
    }

    /// How the typed word is known: in the list, to the checker, to the checker with a capital, or not at all.
    enum Kind: Sendable { case listed, accepted, name, unknown }

    /// The score of "exactly what was typed", on the same scale as the readings.
    /// `known`: the checker accepts the word, though no list has it.
    func literal(_ word: String, _ taps: [TouchModel.Tap], after previous: String?, known: Bool = false) -> Float {
        let landed = taps.reduce(Float(0)) { $0 + TouchModel.likelihoods($1)[Int($1.key)] }
        if let id = tree.id(word) { return landed + tree.likelihood(id, after: tree.place(after: previous)) }
        let looks = Self.unseen + Spelling.shared.likelihood(taps.map(\.key), known: known)
        // A word that the checker knows is at least as likely as the rarest one in the list.
        return landed + (known ? max(looks, tree.rarest) : looks)
    }
    /// How often a person writes a word that no list has.
    private static let unseen = Float(log(0.01))

    /// The same for a reading that only adds an apostrophe. "Were", "ill" and "wont" are words themselves, so the word
    /// before must make "I'll" certain, as in "I won't". Otherwise `SentenceCorrection` waits for the next word.
    static func apostropheMargin(_ kind: Kind, _ level: CorrectionLevel) -> Float? {
        if kind == .listed { return level == .conservative ? nil : 5 }
        return level == .conservative ? 0 : -2
    }

    /// How far it must be ahead of the next reading. Between two that are close, the bar asks.
    static let clear: Float = 3.5

    /// How far the best reading must be ahead of what was typed. A word that the checker knows needs far more.
    static func margin(_ kind: Kind, _ level: CorrectionLevel) -> Float? {
        switch (level, kind) {
        case (.conservative, .unknown): 2.5
        case (.conservative, .name): 6
        case (.conservative, _): nil
        case (.balanced, .unknown): 0
        case (.balanced, .name): 3
        case (.balanced, _): 5
        case (.aggressive, .unknown): -0.3
        case (.aggressive, .name): 2
        case (.aggressive, _): 3.5
        }
    }
}

/// How ordinary a run of letters looks, from the letters of the listed words. It lets a name or a new word stand.
final class Spelling: Sendable {
    static let shared = Spelling(WordTree.shared)
    private let triples: [Float]

    init(_ tree: WordTree) {
        // 26 letters, 26 for the edge of a word.
        var counts = [Float](repeating: 0.1, count: 27 * 27 * 27)
        for word in tree.words {
            guard let letters = WordTree.letters(word) else { continue }
            Self.windows(letters) { counts[$0] += 1 }
        }
        for start in stride(from: 0, to: counts.count, by: 27) {
            let total = counts[start..<start + 27].reduce(0, +)
            for i in start..<start + 27 { counts[i] = log(counts[i] / total) }
        }
        triples = counts
    }

    private static func windows(_ letters: [UInt8], _ body: (Int) -> Void) {
        var a = 26, b = 26
        for c in letters.map(Int.init) + [26] {
            body((a * 27 + b) * 27 + c)
            (a, b) = (b, c)
        }
    }

    /// Softened, or a rare name would lose. Past eight letters it counts in full: few unknown words are that long,
    /// and words without their spaces are.
    func likelihood(_ letters: [UInt8], known: Bool = false) -> Float {
        var result: Float = 0, count = 0
        Self.windows(letters) {
            result += triples[$0] * (known || count < 8 ? 0.65 : 1)
            count += 1
        }
        return result
    }
}

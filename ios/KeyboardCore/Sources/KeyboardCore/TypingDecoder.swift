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
        static let extra = Float(log(0.01)), missed = Float(log(0.008)), swapped = Float(log(0.006))
        static let space = Float(log(0.012))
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

    /// The best readings of one run of letters, best first.
    func readings(_ taps: [TouchModel.Tap], after previous: String?, limit: Int = 4) -> [Reading] {
        guard !taps.isEmpty, taps.count <= 48 else { return [] }
        let start = previous.flatMap { tree.id($0) } ?? -1
        var history: [(word: Int32, before: Int32)] = [(start, -1)]
        var states = [State(node: 0, past: 0, score: 0)], next: [State] = [], place: [UInt64: Int] = [:]
        let lands = taps.map(TouchModel.likelihoods), spaces = taps.map(TouchModel.space)

        func add(_ state: State) {
            if let i = place[state.key] {
                if state.score > next[i].score { next[i] = state }
            } else {
                place[state.key] = next.count
                next.append(state)
            }
        }
        for (n, land) in lands.enumerated() {
            next.removeAll(keepingCapacity: true)
            place.removeAll(keepingCapacity: true)
            // A word may end here without its Space.
            for state in states where state.owed == 255 && state.node != 0 {
                for word in tree.firstWord[Int(state.node)]..<tree.firstWord[Int(state.node) + 1] {
                    history.append((word, state.past))
                    let ended = State(node: 0, past: Int32(history.count - 1),
                                      score: state.score + tree.likelihood(word, after: history[Int(state.past)].word))
                    states.append(ended)
                    states[states.count - 1].score += Slip.space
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
                        add(State(node: second, last: after, past: state.past, score: state.score + Slip.missed + hit))
                        if n + 1 < lands.count, after != letter {
                            add(State(node: state.node, owed: letter, then: second, last: state.last, past: state.past,
                                      score: state.score + Slip.swapped + hit))
                        }
                    }
                }
                if state.last != 255 {
                    var again = state
                    again.score += Slip.extra + max(land[Int(state.last)], TouchModel.stray)
                    add(again)
                }
            }
            func promise(_ state: State) -> Float { state.score + tree.ahead[Int(state.owed == 255 ? state.node : state.then)] }
            let ranked = next.map { ($0, promise($0)) }.sorted { $0.1 > $1.1 }
            let floor = (ranked.first?.1 ?? 0) - Self.window
            states = ranked.prefix(Self.width).filter { $0.1 > floor }.map(\.0)
        }

        var best: [[Int32]: Float] = [:]
        for state in states where state.owed == 255 {
            // The last letter may be the missed one.
            let ends = [(state.node, Float(0))] + (tree.firstChild[Int(state.node)]..<tree.firstChild[Int(state.node) + 1])
                .map { ($0, Slip.missed) }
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
    func literal(_ word: String, _ taps: [TouchModel.Tap], after previous: String?) -> Float {
        let landed = taps.reduce(Float(0)) { $0 + TouchModel.likelihoods($1)[Int($1.key)] }
        if let id = tree.id(word) { return landed + tree.likelihood(id, after: previous.flatMap { tree.id($0) } ?? -1) }
        return landed + Self.unseen + 0.65 * Spelling.shared.likelihood(taps.map(\.key))
    }
    /// How often a person writes a word that no list has.
    private static let unseen = Float(log(0.01))

    /// The same for a reading that only adds an apostrophe. "Were" is a word, so "we're" must be the better reading.
    static func apostropheMargin(_ kind: Kind, _ level: CorrectionLevel) -> Float {
        let extra: Float = level == .conservative ? 2 : 0
        return (kind == .listed ? 0 : -2) + extra
    }

    /// How far the best reading must be ahead of what was typed. A word that the checker knows needs far more.
    static func margin(_ kind: Kind, _ level: CorrectionLevel) -> Float? {
        switch (level, kind) {
        case (.conservative, .unknown): 1
        case (.conservative, .name): 6
        case (.conservative, _): nil
        case (.balanced, .unknown): -1
        case (.balanced, .name): 3
        case (.balanced, .accepted): 4
        case (.balanced, .listed): 8
        case (.aggressive, .unknown): -2
        case (.aggressive, .name): 2
        case (.aggressive, .accepted): 3
        case (.aggressive, .listed): 6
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

    func likelihood(_ letters: [UInt8]) -> Float {
        var result: Float = 0
        Self.windows(letters) { result += triples[$0] }
        return result
    }
}

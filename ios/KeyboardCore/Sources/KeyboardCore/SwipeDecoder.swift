import Foundation

/// On-device English swipe matching. Coordinates are measured in key widths and row heights.
struct SwipeDecoder: Sendable {
    struct Candidate: Sendable, Equatable {
        let word: String
        let score: Double
        let usedRecovery: Bool
        let usedWordBoost: Bool

        /// Explicit corrections can teach even a close match, but never a fallback.
        var isCalibrationEligible: Bool { score.isFinite && !usedRecovery && !usedWordBoost }

        init(word: String, score: Double, usedRecovery: Bool = false, usedWordBoost: Bool = false) {
            self.word = word
            self.score = score
            self.usedRecovery = usedRecovery
            self.usedWordBoost = usedWordBoost
        }
    }

    static let minimumLength = 0.7
    private static let finalistCount = 8
    private static let steps = 20
    private static let maxKeys = 24
    static let personalWordLimit = 256

    private struct Entry: Sendable {
        let word: String
        let keys: [UInt8]
        let frequency: Double

        init?(word: String, frequency: Double) {
            var keys: [UInt8] = []
            for letter in word.lowercased().utf8 where letter != 39 {
                guard (97...122).contains(letter) else { return nil }
                let key = letter - 97
                if keys.last != key { keys.append(key) }
            }
            guard (2...SwipeDecoder.maxKeys).contains(keys.count) else { return nil }
            self.word = word
            self.keys = keys
            self.frequency = frequency
        }

        var bucket: Int { Int(keys[0]) * 26 + Int(keys[keys.count - 1]) }
    }

    static let english = SwipeDecoder(words: TypingLexicon.bundledWords + TypingLexicon.everydayWords)

    private let entries: [Int: [Entry]]

    init(words: [(String, Double)]) {
        entries = Dictionary(grouping: words.compactMap { Entry(word: $0.0, frequency: $0.1) }, by: \.bucket)
    }

    /// Limit explicit learning to existing dictionary words without a second index.
    func containsWord(_ word: String) -> Bool {
        guard let lookup = Entry(word: word, frequency: 0) else { return false }
        return entries[lookup.bucket]?.contains { $0.word.lowercased() == word } == true
    }

    /// Rebuild when shared vocabulary changes, never in the gesture handler.
    init(personalWords: [String]) {
        self.init(words: personalWords.prefix(Self.personalWordLimit).map { ($0, 5.5) })
    }

    func candidates(for path: [CGPoint], centers: SwipeKeys, personal: SwipeDecoder? = nil,
                    context: [String] = []) -> [Candidate] {
        var samples: [CGPoint] = []
        var offsets: [Double] = []
        guard centers.isComplete, let start = path.first, let end = path.last,
              let gestureLength = Self.sample(path, into: &samples, offsets: &offsets),
              gestureLength.isFinite, gestureLength >= Self.minimumLength else { return [] }

        let likely = context.map { $0.lowercased() }
        // Keep the usual fast path. A weak, unexpected match may also be
        // a predicted word that narrowly missed the last key.
        var initial: [Candidate] = []
        for recovery in [false, true] {
            let starts = centers.first.indices.filter { Self.distance(start, centers.first[$0]) <= (recovery ? 2.1 : 1.1) }
            let ends = centers.last.indices.filter { Self.distance(end, centers.last[$0]) <= (recovery ? 2.25 : 1.2) }
            guard !starts.isEmpty, !ends.isEmpty else {
                if recovery { return initial }
                continue
            }
            let result = rank(samples: samples, gestureLength: gestureLength, centers: centers,
                              starts: starts, ends: ends, personal: personal, likely: likely,
                              recovery: recovery, offsets: &offsets)
            guard let first = result.first else { continue }
            if recovery {
                if initial.isEmpty { return result }
                // Never replace a plausible first pass with unrelated guesses.
                guard likely.contains(first.word.lowercased()) else { return initial }
                let other = initial.filter { $0.word.lowercased() != first.word.lowercased() }
                return [first] + Array(other.prefix(Self.finalistCount - 1))
            }
            if first.score > 0.95, !likely.contains(first.word.lowercased()),
               likely.contains(where: { word in
                   guard word.count >= 5, let entry = Entry(word: word, frequency: 0),
                         let firstKey = entry.keys.first, let lastKey = entry.keys.last else { return false }
                   let endDistance = Self.distance(end, centers.last[Int(lastKey)])
                   return Self.distance(start, centers.first[Int(firstKey)]) <= 0.8
                       && endDistance > 1.2 && endDistance <= 2.25
               }) {
                initial = result
                continue
            }
            if !first.usedWordBoost, first.score > 0.35,
               personal?.containsWord(first.word.lowercased()) != true,
               let better = broadTurn(than: first, samples: samples, length: gestureLength,
                                      centers: centers, likely: likely, offsets: &offsets) {
                let word = better.word.lowercased()
                let other = result.filter { $0.word.lowercased() != word }
                return [better] + other.prefix(Self.finalistCount - 1)
            }
            return result
        }
        return initial
    }

    /// A broad turn need not pass through the center of a key. For an
    /// uncertain match, try wider arcs only between two unambiguous endpoints.
    private func broadTurn(than first: Candidate, samples: [CGPoint], length: Double, centers: SwipeKeys,
                           likely: [String], offsets: inout [Double]) -> Candidate? {
        func closest(_ point: CGPoint, _ row: [CGPoint]) -> Int? {
            row.indices.min { Self.distance(point, row[$0]) < Self.distance(point, row[$1]) }
        }
        guard let a = closest(samples[0], centers.first), let b = closest(samples[Self.steps], centers.last),
              let group = entries[a * 26 + b] else { return nil }
        let start = Self.distance(centers.first[a], samples[0])
        let end = Self.distance(centers.last[b], samples[Self.steps])
        let drift = start + end
        let margin = 0.35 + 0.5 * drift
        guard max(start, end) < 0.55, first.score > margin else { return nil }
        let choices = group.prefix(96)
        // If the cap excluded the current winner, keep it rather than
        // judging only the competing words on the wider curves.
        guard choices.count == group.count || choices.contains(where: { $0.word == first.word }) else { return nil }

        var route: [CGPoint] = [], aligned: [CGPoint] = []
        var best: Candidate?
        var current = first.score
        // At most two shapes for 96 entries from one bucket. Reuse both buffers.
        for entry in choices where entry.keys.count >= 3 && entry.word.utf8.count <= Self.maxKeys {
            // Repeated letters keep the turn closer to their key. Preserve
            // both copies in this template without enlarging the index.
            let keys = entry.word.utf8.count == entry.keys.count ? entry.keys
                : entry.word.lowercased().utf8.filter { $0 != 39 }.map { $0 - 97 }
            let isCurrent = first.word == entry.word
            let predicted = !likely.isEmpty && likely.contains(entry.word.lowercased())
            for weight in [0.10, 0.16] {
                // Anchor the midpoint of each segment and draw each turn
                // toward its two neighbors in proportion to their distance.
                route.removeAll(keepingCapacity: true)
                var previous = centers.first[a]
                route.append(previous)
                for i in 1..<keys.count {
                    let p = centers.center(keys, i)
                    route.append(CGPoint(x: (previous.x + p.x) * 0.5, y: (previous.y + p.y) * 0.5))
                    if i < keys.count - 1 {
                        let next = centers.center(keys, i + 1)
                        route.append(CGPoint(x: p.x + weight * (previous.x + next.x - 2 * p.x),
                                             y: p.y + weight * (previous.y + next.y - 2 * p.y)))
                    }
                    previous = p
                }
                route.append(previous)
                guard let cost = Self.curveCost(route, samples: samples, length: length,
                                                 aligned: &aligned, offsets: &offsets) else { continue }
                let score = cost + 0.50 * drift - 0.08 * (entry.frequency - 4) - (predicted ? 0.12 : 0.0)
                if isCurrent {
                    current = min(current, score)
                    continue
                }
                guard cost < 0.60, score < (best?.score ?? .infinity) else { continue }
                best = Candidate(word: entry.word, score: score, usedWordBoost: predicted)
            }
        }
        // Compare both words on the same set of curves. A less certain
        // endpoint needs a larger improvement to overturn the first choice.
        guard let best, best.score + margin < current else { return nil }
        return best
    }

    /// Compare the path with each possible set of keys and keep the closest. There is usually only one.
    func bestMatch(for path: [CGPoint], among ways: [SwipeKeys], personal: SwipeDecoder? = nil,
                   context: [String] = []) -> (way: Int, candidates: [Candidate]) {
        var best = (way: 0, candidates: [Candidate]())
        for (way, keys) in ways.enumerated() {
            let found = candidates(for: path, centers: keys, personal: personal, context: context)
            guard let first = found.first else { continue }
            if let leader = best.candidates.first {
                guard first.usedRecovery == leader.usedRecovery ? first.score < leader.score : leader.usedRecovery else { continue }
            }
            best = (way, found)
        }
        return best
    }

    private typealias Match = (entry: Entry, pathCost: Double, peak: Double, score: Double, usedWordBoost: Bool)

    private static func precedes(_ a: Match, _ b: Match) -> Bool {
        if a.score == b.score { return a.entry.word < b.entry.word }
        return a.score < b.score
    }

    /// On a miss, rank a wider set of endpoint buckets by shape instead of
    /// treating the normal distance or length cutoff as a reason to drop a word.
    /// Keep only a small pool for the more expensive curved-path comparison.
    private func rank(samples: [CGPoint], gestureLength: Double, centers: SwipeKeys,
                      starts: [Int], ends: [Int], personal: SwipeDecoder?, likely: [String],
                      recovery: Bool, offsets: inout [Double]) -> [Candidate] {
        let start = samples[0], end = samples[Self.steps]
        var ranked: [Match] = []
        var cutoff = recovery ? Double.infinity : 1.12
        // One scratch buffer per gesture, not a route, distance table and 21 points per word.
        var distances = Array(repeating: 0.0, count: Self.maxKeys)
        for first in starts {
            for last in ends {
                let bucket = first * 26 + last
                let endpointDistance = Self.distance(start, centers.first[first]) + Self.distance(end, centers.last[last])
                let endpointCost = (recovery ? 0.17 : 0.30) * endpointDistance
                for group in [personal?.entries[bucket], entries[bucket]] {
                    guard let group else { continue }
                    for entry in group {
                        let keys = entry.keys
                        for i in 1..<keys.count {
                            distances[i] = distances[i - 1] + Self.distance(
                                centers.center(keys, i - 1), centers.center(keys, i)
                            )
                        }
                        let length = distances[keys.count - 1]
                        guard length > 0 else { continue }
                        let lengthRatio = abs(log(gestureLength / length))
                        guard recovery || lengthRatio < 0.9 else { continue }

                        // Stop when even a perfect match on every remaining point would fail.
                        let limit = (cutoff - endpointCost - 0.26 * lengthRatio) * Double(samples.count)
                        var shape = Self.distance(samples[0], centers.first[first])
                        var peak = shape
                        var segment = 1
                        for i in 1..<Self.steps {
                            if shape > limit { break }
                            let offset = length * Double(i) / Double(Self.steps)
                            while segment < keys.count - 1 && distances[segment] <= offset { segment += 1 }
                            let a = centers.center(keys, segment - 1)
                            let b = centers.center(keys, segment)
                            let t = (offset - distances[segment - 1]) / (distances[segment] - distances[segment - 1])
                            let point = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
                            let deviation = Self.distance(samples[i], point)
                            shape += deviation
                            peak = max(peak, deviation)
                        }
                        guard shape <= limit else { continue }
                        let endDeviation = Self.distance(samples[Self.steps], centers.last[last])
                        shape += endDeviation
                        peak = max(peak, endDeviation)
                        let pathCost = shape / Double(samples.count) + 0.26 * lengthRatio
                        let cost = pathCost + endpointCost
                        guard cost < cutoff else { continue }
                        let predicted = !likely.isEmpty && likely.contains(entry.word.lowercased())
                        let boost = predicted ? (recovery ? 0.40 : 0.12) : 0.0
                        let score = cost + (recovery ? 0.10 : 0.20) * endpointDistance
                            - 0.08 * (entry.frequency - 4) - boost
                        ranked.append((entry, pathCost, peak, score, predicted))
                        if recovery && ranked.count == 16 {
                            ranked.sort(by: Self.precedes)
                            ranked.removeLast(8)
                            // Allow headroom for word frequency and phrase boosts.
                            cutoff = ranked[7].score + 1.0
                        }
                    }
                }
            }
        }

        // A thumb often rounds corners. Compare both paths for the strongest
        // matches only, keeping the geometric filter and the work per lift bounded.
        ranked.sort(by: Self.precedes)
        var curve: [CGPoint] = []
        var rounded: [CGPoint] = []
        var finalists: [Candidate] = []
        finalists.reserveCapacity(min(Self.finalistCount, ranked.count))
        for match in ranked.prefix(Self.finalistCount) {
            // An average alone can hide one missed turn on a long path.
            // The worst deviation changes rank only, never gesture acceptance.
            var pathCost = match.pathCost + 0.4 * match.peak
            if match.entry.keys.count > 2 {
                Self.roundCorners(match.entry.keys, centers: centers, into: &curve)
                if let cost = Self.curveCost(curve, samples: samples, length: gestureLength,
                                             aligned: &rounded, offsets: &offsets) {
                    pathCost = min(pathCost, cost)
                }
            }
            let score = match.score + (pathCost - match.pathCost)
            finalists.append(Candidate(word: match.entry.word, score: score,
                                       usedRecovery: recovery, usedWordBoost: match.usedWordBoost))
        }
        finalists.sort {
            if $0.score == $1.score { return $0.word < $1.word }
            return $0.score < $1.score
        }
        var seen: Set<String> = []
        var unique: [Candidate] = []
        for candidate in finalists where seen.insert(candidate.word.lowercased()).inserted {
            unique.append(candidate)
        }
        return unique
    }

    private static func curveCost(_ curve: [CGPoint], samples: [CGPoint], length: Double,
                                  aligned: inout [CGPoint], offsets: inout [Double]) -> Double? {
        guard let curveLength = sample(curve, into: &aligned, offsets: &offsets) else { return nil }
        var sum = 0.0, peak = 0.0
        for i in samples.indices {
            let delta = distance(samples[i], aligned[i])
            sum += delta
            peak = max(delta, peak)
        }
        return sum / Double(samples.count) + 0.26 * abs(log(length / curveLength)) + 0.40 * peak
    }

    /// Cut each turn by at most 0.55 key spacings and follow a quadratic arc around it.
    private static func roundCorners(_ keys: [UInt8], centers: SwipeKeys, into path: inout [CGPoint]) {
        func center(_ i: Int) -> CGPoint { centers.center(keys, i) }
        func lerp(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint {
            CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
        }
        path.removeAll(keepingCapacity: true)
        path.append(center(0))
        for i in 1..<(keys.count - 1) {
            let middle = center(i)
            func toward(_ neighbor: CGPoint) -> CGPoint {
                lerp(middle, neighbor, min(0.30, 0.55 / distance(middle, neighbor)))
            }
            let a = toward(center(i - 1))
            let b = toward(center(i + 1))
            path.append(a)
            for step in 1...3 {
                let t = CGFloat(step) / 4
                path.append(lerp(lerp(a, middle, t), lerp(middle, b, t), t))
            }
            path.append(b)
        }
        path.append(center(keys.count - 1))
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> Double {
        hypot(a.x - b.x, a.y - b.y)
    }

    /// Resample by distance so a held or unusually fast key crossing doesn't weight a shape.
    /// Reuse the two buffers across all finalists on this lift.
    private static func sample(_ path: [CGPoint], into points: inout [CGPoint],
                               offsets distances: inout [Double]) -> Double? {
        guard let first = path.first else { return nil }
        distances.removeAll(keepingCapacity: true)
        distances.reserveCapacity(path.count)
        distances.append(0)
        for (a, b) in zip(path, path.dropFirst()) {
            distances.append(distances[distances.count - 1] + distance(a, b))
        }
        guard let length = distances.last, length > 0 else { return nil }

        points.removeAll(keepingCapacity: true)
        points.reserveCapacity(steps + 1)
        points.append(first)
        var segment = 1
        for step in 1..<steps {
            let offset = length * Double(step) / Double(steps)
            while distances[segment] <= offset && segment < path.count - 1 { segment += 1 }
            let fraction = (offset - distances[segment - 1]) / (distances[segment] - distances[segment - 1])
            let a = path[segment - 1]
            let b = path[segment]
            points.append(CGPoint(x: a.x + (b.x - a.x) * fraction, y: a.y + (b.y - a.y) * fraction))
        }
        points.append(path[path.count - 1])
        return length
    }
}

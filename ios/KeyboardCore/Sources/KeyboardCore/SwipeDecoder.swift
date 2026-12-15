import Foundation

/// On-device English swipe matching. Coordinates are measured in key widths and row heights.
struct SwipeDecoder: Sendable {
    struct Candidate: Sendable {
        let word: String
        let score: Double
    }

    static let minimumLength = 0.7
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

    static let english: SwipeDecoder = {
        guard let url = Bundle.module.url(forResource: "english-swipe-lexicon", withExtension: "tsv"),
              let data = try? String(contentsOf: url, encoding: .utf8) else {
            return SwipeDecoder(words: [])
        }
        let words: [(String, Double)] = data.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t")
            guard parts.count == 2, let frequency = Double(parts[1]) else { return nil }
            return (String(parts[0]), frequency)
        }
        // Everyday phone vocabulary absent from the bundled frequency sample.
        let extra = ["swiped", "swiping", "keyboards", "emoji", "emojis", "dictation", "dictating",
                     "correcting", "autocorrect", "reminders", "shortcut", "shortcuts", "voicemail",
                     "iMessage", "MacBook", "AirTags"]
        return SwipeDecoder(words: words + extra.map { ($0, 4.2) })
    }()

    private let entries: [Int: [Entry]]

    init(words: [(String, Double)]) {
        entries = Dictionary(grouping: words.compactMap { Entry(word: $0.0, frequency: $0.1) }, by: \.bucket)
    }

    /// Rebuild when shared vocabulary changes, never in the gesture handler.
    init(personalWords: [String]) {
        self.init(words: personalWords.prefix(Self.personalWordLimit).map { ($0, 5.5) })
    }

    func candidates(for path: [CGPoint], centers: [CGPoint], personal: SwipeDecoder? = nil,
                    context: [String] = []) -> [Candidate] {
        guard centers.count == 26, let start = path.first, let end = path.last,
              let gesture = Self.sample(path), gesture.length >= Self.minimumLength else { return [] }

        let likely = context.map { $0.lowercased() }
        let starts = centers.indices.filter { Self.distance(start, centers[$0]) <= 1.1 }
        let ends = centers.indices.filter { Self.distance(end, centers[$0]) <= 1.2 }
        var ranked: [(entry: Entry, pathCost: Double, score: Double)] = []
        // One scratch buffer per gesture, not a route, distance table and 21 points per word.
        var distances = Array(repeating: 0.0, count: Self.maxKeys)
        for first in starts {
            for last in ends {
                let bucket = first * 26 + last
                let endpointDistance = Self.distance(start, centers[first]) + Self.distance(end, centers[last])
                let endpointCost = 0.30 * endpointDistance
                for group in [personal?.entries[bucket], entries[bucket]] {
                    guard let group else { continue }
                    for entry in group {
                        let keys = entry.keys
                        for i in 1..<keys.count {
                            distances[i] = distances[i - 1] + Self.distance(
                                centers[Int(keys[i - 1])], centers[Int(keys[i])]
                            )
                        }
                        let length = distances[keys.count - 1]
                        guard length > 0 else { continue }
                        let lengthRatio = abs(log(gesture.length / length))
                        guard lengthRatio < 0.9 else { continue }

                        // Stop when even a perfect match on every remaining point would fail.
                        let limit = (1.12 - endpointCost - 0.26 * lengthRatio) * Double(gesture.points.count)
                        var shape = Self.distance(gesture.points[0], centers[first])
                        var segment = 1
                        for i in 1..<Self.steps {
                            if shape > limit { break }
                            let offset = length * Double(i) / Double(Self.steps)
                            while segment < keys.count - 1 && distances[segment] <= offset { segment += 1 }
                            let a = centers[Int(keys[segment - 1])]
                            let b = centers[Int(keys[segment])]
                            let t = (offset - distances[segment - 1]) / (distances[segment] - distances[segment - 1])
                            let point = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
                            shape += Self.distance(gesture.points[i], point)
                        }
                        guard shape <= limit else { continue }
                        shape += Self.distance(gesture.points[Self.steps], centers[last])
                        let pathCost = shape / Double(gesture.points.count) + 0.26 * lengthRatio
                        let cost = pathCost + endpointCost
                        // This is the acceptance boundary. Once a path matches, a close
                        // runner-up should be a correction option, not a dropped word.
                        guard cost < 1.12 else { continue }
                        // Context only breaks close calls. A predicted word must
                        // still pass the same geometric filters as any other word.
                        let boost = likely.contains(entry.word) ? 0.09 : 0.0
                        let score = cost + 0.10 * endpointDistance - 0.065 * (entry.frequency - 4) - boost
                        ranked.append((entry, pathCost, score))
                    }
                }
            }
        }

        // A thumb often rounds corners. Compare both paths for the strongest
        // matches only, keeping the geometric filter and the work per lift bounded.
        ranked.sort {
            if $0.score == $1.score { return $0.entry.word < $1.entry.word }
            return $0.score < $1.score
        }
        var curve: [CGPoint] = []
        var finalists: [Candidate] = []
        for match in ranked.prefix(8) {
            var score = match.score
            if match.entry.keys.count > 2 {
                Self.roundCorners(match.entry.keys, centers: centers, into: &curve)
                if let rounded = Self.sample(curve) {
                    var shape = 0.0
                    for i in gesture.points.indices {
                        shape += Self.distance(gesture.points[i], rounded.points[i])
                    }
                    let cost = shape / Double(gesture.points.count)
                        + 0.26 * abs(log(gesture.length / rounded.length))
                    score += min(0, cost - match.pathCost)
                }
            }
            finalists.append(Candidate(word: match.entry.word, score: score))
        }
        finalists.sort {
            if $0.score == $1.score { return $0.word < $1.word }
            return $0.score < $1.score
        }
        var seen: Set<String> = []
        var unique: [Candidate] = []
        for candidate in finalists where seen.insert(candidate.word.lowercased()).inserted {
            unique.append(candidate)
            if unique.count == 3 { break }
        }
        return unique
    }

    /// Cut each turn by at most 0.55 key spacings and follow a quadratic arc around it.
    private static func roundCorners(_ keys: [UInt8], centers: [CGPoint], into path: inout [CGPoint]) {
        func center(_ i: Int) -> CGPoint { centers[Int(keys[i])] }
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
    private static func sample(_ path: [CGPoint]) -> (points: [CGPoint], length: Double)? {
        guard let first = path.first else { return nil }
        var distances: [Double] = [0]
        for (a, b) in zip(path, path.dropFirst()) {
            distances.append(distances[distances.count - 1] + distance(a, b))
        }
        guard let length = distances.last, length > 0 else { return nil }

        var points = [first]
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
        return (points, length)
    }
}

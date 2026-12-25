import Foundation

/// How likely a finger that aims at one key lands at a point. Distances are in key pitches.
/// The spread follows published measurements of phone typing. See bench/typing-benchmark.md.
enum TouchModel {
    struct Tap: Sendable, Equatable {
        /// The letter that was typed, 0 to 25.
        let key: UInt8
        let x: Double, y: Double
    }

    private static let spread = (x: 0.31, y: 0.22)
    private static let peak = -log(2 * .pi * spread.x * spread.y)
    /// A tap that has nothing to do with its key may land on any of about 40 keys.
    static let stray = Float(log(1.0 / 40))
    /// A key hit for a reason other than aim, such as a wrong idea of the spelling.
    private static let wrong = Float(log(0.004)) + stray

    static let places: [(x: Double, y: Double)] = {
        var result = Array(repeating: (x: 0.0, y: 0.0), count: 26)
        for (row, (letters, start)) in [("qwertyuiop", 0.0), ("asdfghjkl", 0.5), ("zxcvbnm", 1.5)].enumerated() {
            for (column, byte) in letters.utf8.enumerated() {
                result[Int(byte) - 97] = (start + Double(column), Double(row))
            }
        }
        return result
    }()

    /// The taps of a word. A letter without a recorded point counts as hit in its middle.
    static func taps(_ letters: [UInt8], evidence: [TouchEvidence]) -> [Tap] {
        let aligned = evidence.count == letters.count && zip(evidence, letters).allSatisfy {
            $0.letter.utf8.first == $1 + 97 && $0.x.isFinite && $0.y.isFinite
        }
        return letters.enumerated().map { i, key in
            let place = places[Int(key)]
            return Tap(key: key, x: place.x + (aligned ? evidence[i].x : 0), y: place.y + (aligned ? evidence[i].y : 0))
        }
    }

    /// Log likelihood of a tap that aims at Space, whose key is about four letters wide below the letters.
    static func space(_ tap: Tap) -> Float {
        let dy = (tap.y - 3) / spread.y, side = max(0, abs(tap.x - 4.5) - 2) / spread.x
        return Float(-log(4 * (2 * .pi).squareRoot() * spread.y) - (dy * dy + side * side) / 2)
    }

    /// "Seperate": a and e are mixed up by habit.
    private static let habit: Float = -6

    /// Log likelihood of a tap for each of the 26 letters.
    static func likelihoods(_ tap: Tap) -> [Float] {
        places.enumerated().map { letter, place in
            let dx = (tap.x - place.x) / spread.x, dy = (tap.y - place.y) / spread.y
            let least = min(letter, Int(tap.key)) == 0 && max(letter, Int(tap.key)) == 4 ? habit : wrong
            return max(Float(peak - (dx * dx + dy * dy) / 2), least)
        }
    }
}

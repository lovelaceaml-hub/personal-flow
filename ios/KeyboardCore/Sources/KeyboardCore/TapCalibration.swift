import CoreGraphics
import Foundation

/// Local, bounded estimates of where a finger lands relative to a letter's center.
/// Only a confirmed literal word should supply evidence. No text or touch paths are saved.
struct TapCalibration: Codable, Equatable, Sendable {
    enum Layout: String, Codable, Sendable {
        case portrait, landscape, split
    }

    struct Evidence: Equatable, Sendable {
        let layout: Layout
        let letter: String
        let x: Double
        let y: Double
        fileprivate var neighbor: String? = nil
        fileprivate var support: Double = 0

        init(layout: Layout, letter: String, x: Double, y: Double) {
            self.layout = layout
            self.letter = letter
            self.x = x
            self.y = y
        }
    }

    private struct Sample: Codable, Equatable, Sendable {
        var count = 0
        var x = 0.0
        var y = 0.0

        mutating func add(_ e: Evidence) -> Bool {
            guard e.x.isFinite, e.y.isFinite, hypot(e.x, e.y) <= 0.38 else { return false }
            if count >= 6 && hypot(e.x - x, e.y - y) > 0.20 { return false }
            let old = self
            // Forget older observations gradually as typing habits change.
            if count >= 32 { count = 16 }
            let n = Double(count + 1)
            x += (e.x - x) / n
            y += (e.y - y) / n
            count += 1
            return old != self
        }

        var valid: Bool {
            (0...32).contains(count) && x.isFinite && y.isFinite && hypot(x, y) <= 0.38
        }
    }

    private static let alphabetIndex: [String: Int] = Dictionary(
        uniqueKeysWithValues: Array("abcdefghijklmnopqrstuvwxyz").enumerated().map { (String($0.element), $0.offset) }
    )
    private var portrait = Array(repeating: Sample(), count: 26)
    private var landscape = Array(repeating: Sample(), count: 26)
    /// Thumbs land differently on two halves, so a split keyboard learns on its own.
    /// Optional because calibration saved before it existed has no entry for it.
    private var split: [Sample]?

    private func samples(for layout: Layout) -> [Sample] {
        switch layout {
        case .portrait: portrait
        case .landscape: landscape
        case .split: split ?? Array(repeating: Sample(), count: 26)
        }
    }

    private static func index(_ letter: String) -> Int? {
        guard letter.utf8.count == 1 else { return nil }
        return alphabetIndex[letter.lowercased()]
    }

    @discardableResult
    mutating func observe(_ evidence: Evidence, intended: String) -> Bool {
        guard evidence.letter.lowercased() == intended.lowercased(),
              let index = Self.index(intended) else { return false }
        switch evidence.layout {
        case .portrait: return portrait[index].add(evidence)
        case .landscape: return landscape[index].add(evidence)
        case .split:
            var learned = samples(for: .split)
            guard learned[index].add(evidence) else { return false }
            split = learned
            return true
        }
    }

    /// Shift candidate centers only after repeated consistent taps. The shift
    /// never exceeds 8% of a key pitch, and only applies near a shared boundary.
    func letter(at point: CGPoint, in grid: KeyboardGrid, layout requestedLayout: Layout? = nil) -> String? {
        guard let touched = grid.letterCell(at: point), let literal = touched.letter else { return nil }
        let face = touched.face
        let pitch = grid.pitch
        guard pitch.width > 0, pitch.height > 0 else { return literal }
        let layout = requestedLayout ?? Self.layout(grid)
        let samples = samples(for: layout)
        guard samples.count == 26 else { return literal }

        // Compare the learned score with the unadjusted score. The grid's
        // literal hit area remains authoritative when the geometry alone
        // favors a neighboring center on a staggered row.
        func distances(_ letter: String, _ frame: CGRect) -> (plain: CGFloat, learned: CGFloat, trained: Bool)? {
            guard let i = Self.index(letter), samples[i].valid else { return nil }
            let sample = samples[i]
            let trained = sample.count >= 6
            let weight = trained ? min(1, Double(sample.count - 5) / 8) : 0
            let magnitude = hypot(sample.x, sample.y)
            let scale = magnitude > 0 ? min(1, 0.08 / magnitude) * weight : 0
            let x = Double((point.x - frame.midX) / pitch.width)
            let y = Double((point.y - frame.midY) / pitch.height)
            let dx = x - sample.x * scale
            let dy = y - sample.y * scale
            return (CGFloat(x*x + y*y), CGFloat(dx*dx + dy*dy), trained)
        }
        guard abs(point.x - face.midX) / pitch.width > 0.33 ||
                abs(point.y - face.midY) / pitch.height > 0.33,
              let baseline = distances(literal, face) else { return literal }
        var best = literal
        var score = baseline.learned
        for cell in grid.letterCells {
            guard let letter = cell.letter, letter != literal else { continue }
            let frame = cell.face
            guard abs(frame.midX - face.midX) <= pitch.width * 1.05,
                  abs(frame.midY - face.midY) <= pitch.height * 1.05,
                  let candidate = distances(letter, frame), baseline.trained || candidate.trained else { continue }
            let learnedAdvantage = baseline.learned - candidate.learned
            let plainAdvantage = baseline.plain - candidate.plain
            // A correction needs positive evidence from a trained local key
            // and a meaningful contribution from the learned offsets.
            guard learnedAdvantage > 0.015, learnedAdvantage - plainAdvantage > 0.015,
                  candidate.learned + 0.015 < score else { continue }
            best = letter
            score = candidate.learned
        }
        return best
    }

    static func layout(_ grid: KeyboardGrid) -> Layout {
        if grid.arrangement == .split { return .split }
        let width = grid.rows.first?.last?.hit.maxX ?? 0
        return width > 600 ? .landscape : .portrait
    }

    /// Capture only normalized offsets and a single unambiguous neighboring key.
    /// This evidence lives with the current word and is never saved as calibration.
    static func touchEvidence(letter: String, point: CGPoint, grid: KeyboardGrid, layout: Layout? = nil) -> Evidence? {
        guard index(letter) != nil, let cell = grid.cell(for: letter, near: point), grid.letter(at: point) != nil,
              grid.pitch.width.isFinite, grid.pitch.height.isFinite,
              grid.pitch.width > 0, grid.pitch.height > 0 else { return nil }
        let face = cell.face, hit = cell.hit
        // A trained key may differ slightly from the literal hit at a boundary.
        guard hit.insetBy(dx: -grid.pitch.width * 0.08, dy: -grid.pitch.height * 0.08).contains(point) else { return nil }
        let x = Double((point.x - face.midX) / grid.pitch.width)
        let y = Double((point.y - face.midY) / grid.pitch.height)
        // The outer keys also take touches in the room beside them.
        guard x.isFinite, y.isFinite, hypot(x, y) <= 1.2 else { return nil }
        var result = Evidence(layout: layout ?? Self.layout(grid), letter: letter, x: x, y: y)
        guard abs(x) >= 0.31 || abs(y) >= 0.31 else { return result }
        let baseline = x*x + y*y
        let nearby = grid.letterCells.compactMap { cell -> (String, Double)? in
            guard let key = cell.letter, key != letter, index(key) != nil else { return nil }
            let frame = cell.face
            let offsetX = Double((frame.midX - face.midX) / grid.pitch.width)
            let offsetY = Double((frame.midY - face.midY) / grid.pitch.height)
            guard hypot(offsetX, offsetY) <= 1.18 else { return nil }
            let dx = x - offsetX
            let dy = y - offsetY
            return (key, dx*dx + dy*dy)
        }.sorted { $0.1 < $1.1 }
        guard let best = nearby.first,
              nearby.count < 2 || nearby[1].1 - best.1 >= 0.14 else { return result }
        let difference = best.1 - baseline
        // Reject taps strongly favoring a different key and taps far from a boundary.
        guard difference >= -0.16, difference < 0.24 else { return result }
        result.neighbor = best.0
        result.support = 0.6 * (1 - max(0, difference) / 0.24)
        return result
    }

    /// Return substitutions supported by a complete, aligned sequence of taps.
    /// More than two uncertain taps makes the word too ambiguous to score.
    static func alternatives(for typed: String, evidence: [Evidence]) -> [String: Double] {
        guard evidence.contains(where: { $0.neighbor != nil }) else { return [:] }
        let letters = Array(typed.lowercased()).map(String.init)
        guard !letters.isEmpty, letters.count <= 64, letters.count == evidence.count,
              let layout = evidence.first?.layout else { return [:] }
        var uncertain: [(Int, String, Double)] = []
        for (i, item) in evidence.enumerated() {
            guard item.layout == layout, item.letter == letters[i], index(item.letter) != nil,
                  item.x.isFinite, item.y.isFinite, hypot(item.x, item.y) <= 0.72 else { return [:] }
            if let neighbor = item.neighbor {
                guard index(neighbor) != nil, neighbor != item.letter,
                      item.support.isFinite, item.support > 0, item.support <= 0.6 else { return [:] }
                uncertain.append((i, neighbor, item.support))
            }
        }
        guard uncertain.count <= 2 else { return [:] }
        var variants: [String: Double] = [:]
        for (position, neighbor, support) in uncertain {
            let prior = variants
            var single = letters
            single[position] = neighbor
            variants[single.joined()] = support
            for (word, score) in prior {
                var combined = Array(word)
                combined[position] = Character(neighbor)
                variants[String(combined)] = min(1.2, score + support)
            }
        }
        return variants
    }

    static let storageKey = "tapCalibration.v1"
    static func loadLocal(defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey: storageKey), data.count < 32_768,
              let value = try? JSONDecoder().decode(Self.self, from: data),
              value.portrait.count == 26, value.landscape.count == 26,
              value.split == nil || value.split?.count == 26, value.all.allSatisfy(\.valid) else { return Self() }
        return value
    }

    func saveLocal(defaults: UserDefaults = .standard) {
        if isEmpty {
            defaults.removeObject(forKey: Self.storageKey)
            return
        }
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }

    private var all: [Sample] { portrait + landscape + (split ?? []) }

    var isEmpty: Bool {
        all.allSatisfy { $0.count == 0 }
    }

    mutating func clear() { self = Self() }
}

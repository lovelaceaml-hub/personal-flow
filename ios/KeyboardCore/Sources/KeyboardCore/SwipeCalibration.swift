import CoreGraphics
import Foundation

/// Small, opt-in per-key adjustments learned from explicit swipe choices.
/// Only bounded numeric aggregates are persisted; input paths are never stored.
struct SwipeCalibration: Codable, Equatable, Sendable {
    enum Layout: String, Codable, CaseIterable, Sendable {
        case portrait
        case landscape
    }

    struct Anchor: Equatable, Sendable {
        let key: Int
        let dx: Double
        let dy: Double
    }

    private struct KeyAggregate: Codable, Equatable, Sendable {
        var weightedX = 0.0
        var weightedY = 0.0
        var totalWeight = 0
        var observations = 0

        var offset: CGPoint {
            guard observations >= Self.minimumObservations, totalWeight > 0 else { return .zero }
            var x = weightedX / Double(totalWeight)
            var y = weightedY / Double(totalWeight)
            let magnitude = hypot(x, y)
            if magnitude > Self.maximumOffset {
                let scale = Self.maximumOffset / magnitude
                x *= scale
                y *= scale
            }
            return CGPoint(x: CGFloat(x), y: CGFloat(y))
        }

        static let minimumObservations = 3
        static let maximumOffset = 0.2
        static let maximumObservations = 64

        mutating func add(dx: Double, dy: Double, weight: Int) -> Bool {
            guard dx.isFinite, dy.isFinite,
                  (1...4).contains(weight), hypot(dx, dy) <= SwipeCalibration.maximumAnchorResidual else {
                return false
            }
            if observations >= Self.minimumObservations {
                let meanX = weightedX / Double(max(1, totalWeight))
                let meanY = weightedY / Double(max(1, totalWeight))
                guard hypot(dx - meanX, dy - meanY) <= SwipeCalibration.maximumOutlierDistance else {
                    return false
                }
            }
            if observations >= Self.maximumObservations {
                weightedX *= 0.5
                weightedY *= 0.5
                totalWeight = max(1, totalWeight / 2)
                observations = max(Self.minimumObservations, observations / 2)
            }
            weightedX += dx * Double(weight)
            weightedY += dy * Double(weight)
            totalWeight += weight
            observations += 1
            return true
        }

        var isValid: Bool {
            weightedX.isFinite && weightedY.isFinite
                && abs(weightedX) <= Double(Self.maximumObservations * 4)
                && abs(weightedY) <= Double(Self.maximumObservations * 4)
                && (0...Self.maximumObservations * 4).contains(totalWeight)
                && (0...Self.maximumObservations).contains(observations)
        }
    }

    private struct LayoutProfile: Codable, Equatable, Sendable {
        var keys = Array(repeating: KeyAggregate(), count: 26)

        var isValid: Bool { keys.count == 26 && keys.allSatisfy(\.isValid) }
    }

    static let defaultsKey = "personal-flow.keyboard.swipe-calibration.v1"
    static let maximumEncodedSize = 16 * 1024
    static let maximumAnchorResidual = 0.50
    static let maximumOutlierDistance = 0.35

    private var portrait = LayoutProfile()
    private var landscape = LayoutProfile()

    /// Resample a normalized route to the decoder's fixed 21 ordered anchors.
    /// Returned points are transient caller-owned data, never calibration state.
    static func sampledPath(_ path: [CGPoint]) -> [CGPoint]? {
        SwipeDecoder.sampledPath(path)
    }

    /// Extract ordered key residuals and collapse repeated letters to one
    /// observation per key for this gesture.
    static func anchors(path: [CGPoint], word: String, centers: [CGPoint]) -> [Anchor]? {
        guard centers.count == 26,
              centers.allSatisfy({ $0.x.isFinite && $0.y.isFinite }),
              let keys = keySequence(for: word),
              path.count >= 2, path.allSatisfy({ $0.x.isFinite && $0.y.isFinite }),
              let total = pathLength(keys: keys, centers: centers), total.isFinite, total > 0 else { return nil }

        // Interpolate against the original segments. Sampling the nearest point
        // on the decoder's coarse grid biases short turns and repeated keys.
        var offsets = [0.0]
        for index in 1..<path.count {
            offsets.append(offsets[index - 1] + distance(path[index - 1], path[index]))
        }
        guard let length = offsets.last, length.isFinite, length > 0 else { return nil }
        var segment = 1
        var cumulative = 0.0
        var byKey: [Int: (x: Double, y: Double, count: Int)] = [:]
        for index in keys.indices {
            if index > 0 {
                cumulative += distance(centers[Int(keys[index - 1])], centers[Int(keys[index])])
            }
            let fraction = cumulative / total
            let position = min(length, max(0, fraction * length))
            while segment < path.count - 1 && offsets[segment] <= position { segment += 1 }
            let a = path[segment - 1], b = path[segment]
            let span = offsets[segment] - offsets[segment - 1]
            let blend = span > 0 ? CGFloat((position - offsets[segment - 1]) / span) : 1
            let observed = CGPoint(x: a.x + (b.x - a.x) * blend, y: a.y + (b.y - a.y) * blend)
            let key = Int(keys[index])
            let center = centers[key]
            let dx = Double(observed.x - center.x)
            let dy = Double(observed.y - center.y)
            let residual = hypot(dx, dy)
            guard dx.isFinite, dy.isFinite, residual <= maximumAnchorResidual else { continue }
            let old = byKey[key] ?? (0, 0, 0)
            byKey[key] = (old.x + dx, old.y + dy, old.count + 1)
        }
        let result = byKey.map { key, value in
            Anchor(key: key, dx: value.x / Double(value.count), dy: value.y / Double(value.count))
        }.sorted { $0.key < $1.key }
        return result.isEmpty ? nil : result
    }

    /// Apply learned key-center shifts only after repeated evidence for that key.
    func adjustedCenters(_ centers: [CGPoint], layout: Layout) -> [CGPoint] {
        guard centers.count == 26 else { return centers }
        let profile = profile(for: layout)
        return centers.indices.map { index in
            let offset = profile.keys[index].offset
            return CGPoint(x: centers[index].x + offset.x, y: centers[index].y + offset.y)
        }
    }

    /// Add explicitly confirmed evidence. Weight 4 is for a deliberate
    /// correction; weight 1 is for a separately confirmed passive acceptance.
    /// Recovery matches and word-boosted or low-margin matches are never learned.
    @discardableResult
    mutating func observe(path: [CGPoint], word: String, centers: [CGPoint], layout: Layout,
                          weight: Int, scoreMargin: Double, usedRecovery: Bool,
                          usedWordBoost: Bool) -> Bool {
        guard !usedRecovery, !usedWordBoost, scoreMargin.isFinite, scoreMargin >= 0,
              let samples = Self.anchors(path: path, word: word, centers: centers),
              !samples.isEmpty else { return false }
        return observe(anchors: samples, layout: layout, weight: weight)
    }

    /// Record already extracted numeric anchors so the caller can discard its
    /// transient 21-point route immediately after matching.
    @discardableResult
    mutating func observe(anchors: [Anchor], layout: Layout, weight: Int) -> Bool {
        guard (1...4).contains(weight), !anchors.isEmpty,
              anchors.count <= 26,
              Set(anchors.map(\.key)).count == anchors.count,
              anchors.allSatisfy({
                  (0..<26).contains($0.key) && $0.dx.isFinite && $0.dy.isFinite
                      && hypot($0.dx, $0.dy) <= Self.maximumAnchorResidual
              }) else { return false }
        switch layout {
        case .portrait:
            return Self.add(anchors, weight: weight, to: &portrait)
        case .landscape:
            return Self.add(anchors, weight: weight, to: &landscape)
        }
    }

    static func loadLocal(from defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey: defaultsKey) else { return Self() }
        guard data.count <= maximumEncodedSize,
              let value = try? JSONDecoder().decode(Self.self, from: data),
              value.isValid else {
            defaults.removeObject(forKey: defaultsKey)
            return Self()
        }
        return value
    }

    func saveLocal(to defaults: UserDefaults = .standard) {
        guard isValid, let data = try? JSONEncoder().encode(self), data.count <= Self.maximumEncodedSize else {
            defaults.removeObject(forKey: Self.defaultsKey)
            return
        }
        defaults.set(data, forKey: Self.defaultsKey)
    }

    mutating func clear(from defaults: UserDefaults = .standard) {
        portrait = LayoutProfile()
        landscape = LayoutProfile()
        defaults.removeObject(forKey: Self.defaultsKey)
    }

    private var isValid: Bool { portrait.isValid && landscape.isValid }

    private func profile(for layout: Layout) -> LayoutProfile {
        switch layout {
        case .portrait: portrait
        case .landscape: landscape
        }
    }

    private static func add(_ anchors: [Anchor], weight: Int, to profile: inout LayoutProfile) -> Bool {
        var updated = false
        for anchor in anchors {
            updated = profile.keys[anchor.key].add(dx: anchor.dx, dy: anchor.dy, weight: weight) || updated
        }
        return updated
    }

    private static func keySequence(for word: String) -> [UInt8]? {
        let bytes = Array(word.lowercased().utf8)
        guard (2...24).contains(bytes.count),
              bytes.allSatisfy({ (97...122).contains($0) }) else { return nil }
        return bytes.map { $0 - 97 }
    }

    private static func pathLength(keys: [UInt8], centers: [CGPoint]) -> Double? {
        guard keys.count > 1 else { return nil }
        return zip(keys, keys.dropFirst()).reduce(0.0) { sum, pair in
            sum + distance(centers[Int(pair.0)], centers[Int(pair.1)])
        }
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> Double {
        hypot(Double(a.x - b.x), Double(a.y - b.y))
    }
}

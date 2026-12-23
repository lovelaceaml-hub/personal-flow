import CoreGraphics
import Foundation
import Testing
@testable import KeyboardCore

struct SwipeCalibrationTests {
    private var centers: [CGPoint] {
        let rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
        let insets: [CGFloat] = [0, 0.5, 1.5]
        return "abcdefghijklmnopqrstuvwxyz".map { letter in
            for (row, letters) in rows.enumerated() {
                if let index = letters.firstIndex(of: letter) {
                    let column = letters.distance(from: letters.startIndex, to: index)
                    return CGPoint(x: CGFloat(column) + insets[row], y: CGFloat(row))
                }
            }
            preconditionFailure("Missing letter center")
        }
    }

    private func path(_ word: String, dx: CGFloat = 0, dy: CGFloat = 0) -> [CGPoint] {
        word.utf8.map { byte in
            let center = centers[Int(byte - 97)]
            return CGPoint(x: center.x + dx, y: center.y + dy)
        }
    }

    private func learn(_ calibration: inout SwipeCalibration, word: String = "hello",
                       dx: CGFloat = 0.08, dy: CGFloat = -0.04,
                       layout: SwipeCalibration.Layout = .portrait, weight: Int = 4) -> Bool {
        let evidence = SwipeEvidence(path: path(word, dx: dx, dy: dy), centers: SwipeKeys(centers), layout: layout,
                                     candidates: [.init(word: word, score: 0.2)], inserted: word, passive: true)
        return evidence?.apply(to: &calibration, correction: weight == 4 ? word : nil) == true
    }

    @Test func anchorsAreOrderedNumericAndRejectInvalidInputs() throws {
        let anchors = try #require(SwipeCalibration.anchors(path: path("hello", dx: 0.1, dy: -0.05),
                                                            word: "hello", centers: SwipeKeys(centers)))
        #expect(anchors.map(\.key) == Array(Set("hello".utf8.map { Int($0 - 97) })).sorted())
        #expect(anchors.allSatisfy { abs($0.dx - 0.1) < 0.01 && abs($0.dy + 0.05) < 0.01 })
        #expect(SwipeCalibration.anchors(path: [], word: "hello", centers: SwipeKeys(centers)) == nil)
        #expect(SwipeCalibration.anchors(path: path("hello"), word: "héllo", centers: SwipeKeys(centers)) == nil)
        #expect(SwipeCalibration.anchors(path: path("hello"), word: "hello", centers: SwipeKeys([])) == nil)
    }

    @Test func offsetsRequireRepeatedEvidenceAndStaySeparateByOrientation() {
        var calibration = SwipeCalibration()
        let initial = calibration.adjustedCenters(centers, layout: .portrait)
        for _ in 0..<2 {
            let accepted = learn(&calibration)
            #expect(accepted)
        }
        #expect(calibration.adjustedCenters(centers, layout: .portrait) == initial)
        let learned = learn(&calibration)
        #expect(learned)
        let adjusted = calibration.adjustedCenters(centers, layout: .portrait)
        #expect(abs(adjusted[7].x - centers[7].x - 0.08) < 0.01) // h
        #expect(abs(adjusted[7].y - centers[7].y + 0.04) < 0.01)
        #expect(calibration.adjustedCenters(centers, layout: .landscape) == centers)
    }

    @Test func weightsOutliersAndMaximumShiftAreBounded() {
        var calibration = SwipeCalibration()
        for _ in 0..<3 {
            let accepted = learn(&calibration, dx: 0.35, dy: 0, weight: 4)
            #expect(accepted)
        }
        let before = calibration.adjustedCenters(centers, layout: .portrait)
        let acceptedOutlier = learn(&calibration, dx: -0.35, dy: 0, weight: 1)
        #expect(!acceptedOutlier)
        let shifted = calibration.adjustedCenters(centers, layout: .portrait)
        #expect(hypot(shifted[7].x - centers[7].x, shifted[7].y - centers[7].y) <= 0.2001)
        #expect(shifted == before)

        var weighted = SwipeCalibration()
        for _ in 0..<3 { _ = learn(&weighted, dx: 0.1, dy: 0, weight: 4) }
        for _ in 0..<3 { _ = learn(&weighted, dx: -0.1, dy: 0, weight: 1) }
        let value = weighted.adjustedCenters(centers, layout: .portrait)[7].x - centers[7].x
        #expect(abs(value - 0.06) < 0.01)
    }

    @Test func recoveryBoostAndBadConfidenceCannotTeachButAmbiguousFirstPassCan() throws {
        typealias Candidate = SwipeDecoder.Candidate
        func evidence(_ candidates: [Candidate]) -> SwipeEvidence? {
            SwipeEvidence(path: path("hello", dx: 0.06), centers: SwipeKeys(centers), layout: .portrait,
                          candidates: candidates, inserted: "hello", passive: true)
        }
        #expect(evidence([.init(word: "hello", score: 0.2, usedRecovery: true)]) == nil)
        #expect(evidence([.init(word: "hello", score: 0.2, usedWordBoost: true)]) == nil)
        #expect(evidence([.init(word: "hello", score: .nan)]) == nil)
        var calibration = SwipeCalibration()
        let best = Candidate(word: "hello", score: 0.2)
        for score in [0.2, Double.infinity, Double.nan] {
            let pending = try #require(evidence([best, .init(word: "help", score: score)]))
            let learned = pending.apply(to: &calibration)
            #expect(!learned)
        }
        #expect(calibration == SwipeCalibration())
        let tied = try #require(evidence([best, .init(word: "help", score: 0.2)]))
        for _ in 0..<3 {
            let accepted = tied.apply(to: &calibration, correction: "hello")
            #expect(accepted)
        }
        #expect(calibration.adjustedCenters(centers, layout: .portrait) != centers)
    }

    @Test func localPersistenceIsBoundedValidatedAndClearResetsBothLayouts() {
        let suite = "SwipeCalibrationTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        var calibration = SwipeCalibration()
        for _ in 0..<3 { _ = learn(&calibration, layout: .landscape) }
        calibration.saveLocal(to: defaults)
        let loaded = SwipeCalibration.loadLocal(from: defaults)
        #expect(loaded == calibration)
        #expect(loaded.adjustedCenters(centers, layout: .landscape) != centers)
        #expect(loaded.adjustedCenters(centers, layout: .portrait) == centers)
        #expect((defaults.data(forKey: SwipeCalibration.defaultsKey)?.count ?? 0) < SwipeCalibration.maximumEncodedSize)

        defaults.set(Data(repeating: 0, count: SwipeCalibration.maximumEncodedSize + 1),
                     forKey: SwipeCalibration.defaultsKey)
        #expect(SwipeCalibration.loadLocal(from: defaults) == SwipeCalibration())
        #expect(defaults.data(forKey: SwipeCalibration.defaultsKey) == nil)

        calibration.clear(from: defaults)
        #expect(calibration.adjustedCenters(centers, layout: .portrait) == centers)
        #expect(calibration.adjustedCenters(centers, layout: .landscape) == centers)
        #expect(defaults.data(forKey: SwipeCalibration.defaultsKey) == nil)
    }
}

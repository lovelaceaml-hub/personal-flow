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
        calibration.observe(path: path(word, dx: dx, dy: dy), word: word, centers: centers,
                            layout: layout, weight: weight, scoreMargin: 0,
                            usedRecovery: false, usedWordBoost: false)
    }

    @Test func anchorsAreOrderedNumericAndRejectInvalidInputs() throws {
        let anchors = try #require(SwipeCalibration.anchors(path: path("hello", dx: 0.1, dy: -0.05),
                                                            word: "hello", centers: centers))
        #expect(anchors.map(\.key) == Array(Set("hello".utf8.map { Int($0 - 97) })).sorted())
        #expect(anchors.allSatisfy { abs($0.dx - 0.1) < 0.01 && abs($0.dy + 0.05) < 0.01 })
        #expect(SwipeCalibration.anchors(path: [], word: "hello", centers: centers) == nil)
        #expect(SwipeCalibration.anchors(path: path("hello"), word: "héllo", centers: centers) == nil)
        #expect(SwipeCalibration.anchors(path: path("hello"), word: "hello", centers: []) == nil)
        #expect(SwipeCalibration.sampledPath(path("hello"))?.count == 21)
    }

    @Test func offsetsRequireRepeatedEvidenceAndStaySeparateByOrientation() {
        var calibration = SwipeCalibration()
        let initial = calibration.adjustedCenters(centers, layout: .portrait)
        let accepted1 = learn(&calibration)
        #expect(accepted1)
        let accepted2 = learn(&calibration)
        #expect(accepted2)
        #expect(calibration.adjustedCenters(centers, layout: .portrait) == initial)
        let accepted3 = learn(&calibration)
        #expect(accepted3)
        let adjusted = calibration.adjustedCenters(centers, layout: .portrait)
        #expect(abs(adjusted[7].x - centers[7].x - 0.08) < 0.01) // h
        #expect(abs(adjusted[7].y - centers[7].y + 0.04) < 0.01)
        #expect(calibration.adjustedCenters(centers, layout: .landscape) == centers)
    }

    @Test func weightsOutliersAndMaximumShiftAreBounded() {
        var calibration = SwipeCalibration()
        for _ in 0..<3 {
            let accepted4 = learn(&calibration, dx: 0.35, dy: 0, weight: 4)
            #expect(accepted4)
        }
        let before = calibration.adjustedCenters(centers, layout: .portrait)
        let accepted5 = !learn(&calibration, dx: -0.35, dy: 0, weight: 1)
        #expect(accepted5)
        let shifted = calibration.adjustedCenters(centers, layout: .portrait)
        #expect(hypot(shifted[7].x - centers[7].x, shifted[7].y - centers[7].y) <= 0.2001)
        #expect(shifted == before)

        var weighted = SwipeCalibration()
        for _ in 0..<3 { _ = learn(&weighted, dx: 0.1, dy: 0, weight: 4) }
        for _ in 0..<3 { _ = learn(&weighted, dx: -0.1, dy: 0, weight: 1) }
        let value = weighted.adjustedCenters(centers, layout: .portrait)[7].x - centers[7].x
        #expect(abs(value - 0.06) < 0.01)
    }

    @Test func recoveryBoostAndBadConfidenceCannotTeachButAmbiguousFirstPassCan() {
        var calibration = SwipeCalibration()
        let accepted6 = !calibration.observe(path: path("hello"), word: "hello", centers: centers,
                                      layout: .portrait, weight: 4, scoreMargin: 0,
                                      usedRecovery: true, usedWordBoost: false)
        #expect(accepted6)
        let accepted7 = !calibration.observe(path: path("hello"), word: "hello", centers: centers,
                                      layout: .portrait, weight: 4, scoreMargin: 0,
                                      usedRecovery: false, usedWordBoost: true)
        #expect(accepted7)
        let accepted8 = !calibration.observe(path: path("hello"), word: "hello", centers: centers,
                                      layout: .portrait, weight: 4, scoreMargin: .infinity,
                                      usedRecovery: false, usedWordBoost: false)
        #expect(accepted8)
        for _ in 0..<3 {
            let accepted9 = calibration.observe(path: path("hello", dx: 0.06), word: "hello", centers: centers,
                                        layout: .portrait, weight: 4, scoreMargin: 0,
                                        usedRecovery: false, usedWordBoost: false)
            #expect(accepted9)
        }
        #expect(calibration.adjustedCenters(centers, layout: .portrait) != centers)

        let plain = SwipeDecoder.Candidate(word: "hello", score: 0.2)
        let recovery = SwipeDecoder.Candidate(word: "hello", score: 0.2, usedRecovery: true)
        let boosted = SwipeDecoder.Candidate(word: "hello", score: 0.2, usedWordBoost: true)
        #expect(plain.isCalibrationEligible(scoreMargin: 0))
        #expect(!recovery.isCalibrationEligible(scoreMargin: 1))
        #expect(!boosted.isCalibrationEligible(scoreMargin: 1))
        #expect(!plain.isCalibrationEligible(scoreMargin: .nan))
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

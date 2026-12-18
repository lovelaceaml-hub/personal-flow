import CoreGraphics
import Foundation
import Testing
@testable import KeyboardCore

struct TapCalibrationTests {
    private func grid(_ width: CGFloat = 390) -> KeyboardGrid {
        KeyboardGrid(layout: .layout(for: .letters, hasGlobeKey: false),
                     size: CGSize(width: width, height: 260))
    }

    private func sample(_ letter: String, x: Double = -0.2, y: Double = 0,
                        layout: TapCalibration.Layout = .portrait) -> TapCalibration.Evidence {
        .init(layout: layout, letter: letter, x: x, y: y)
    }

    @Test func onlyConfirmedLettersTrainAndLayoutsStaySeparate() {
        var profile = TapCalibration()
        #expect(profile.isEmpty)
        let mismatch = profile.observe(sample("f"), intended: "g")
        #expect(!mismatch)
        let numeric = profile.observe(sample("1"), intended: "1")
        #expect(!numeric)
        #expect(profile.isEmpty)
        for _ in 0..<16 {
            let observed = profile.observe(sample("g"), intended: "G")
            #expect(observed)
        }
        #expect(!profile.isEmpty)
        let portrait = grid()
        let wide = grid(800)
        let f = portrait.hitAreas["f"]!
        let edge = CGPoint(x: f.maxX - portrait.pitch.width * 0.015, y: f.midY)
        #expect(profile.letter(at: edge, in: portrait) == "g")
        let wideEdge = CGPoint(x: wide.hitAreas["f"]!.maxX - wide.pitch.width * 0.015,
                               y: wide.hitAreas["f"]!.midY)
        #expect(profile.letter(at: wideEdge, in: wide) == "f")
        #expect(profile.letter(at: CGPoint(x: f.midX, y: f.midY), in: portrait) == "f")
        profile.clear()
        #expect(profile.isEmpty)
        #expect(profile.letter(at: edge, in: portrait) == "f")
    }

    @Test func rejectsOutliersAndInvalidEvidence() {
        var profile = TapCalibration()
        let nonfinite = profile.observe(sample("g", x: .nan), intended: "g")
        #expect(!nonfinite)
        let outOfRange = profile.observe(sample("g", x: 0.8), intended: "g")
        #expect(!outOfRange)
        for _ in 0..<6 { _ = profile.observe(sample("g"), intended: "g") }
        let outlier = profile.observe(sample("g", x: 0.2), intended: "g")
        #expect(!outlier)
        #expect(TapCalibration.evidence(letter: "g", point: .zero, grid: grid()) == nil)
    }

    @Test func requiresRepeatedEvidenceAndKeepsGeometryOutsideKeys() {
        var profile = TapCalibration()
        let grid = grid()
        let f = grid.hitAreas["f"]!
        let edge = CGPoint(x: f.maxX - grid.pitch.width * 0.015, y: f.midY)
        for _ in 0..<5 { _ = profile.observe(sample("g"), intended: "g") }
        #expect(profile.letter(at: edge, in: grid) == "f")
        #expect(profile.letter(at: CGPoint(x: -10, y: 10), in: grid) == nil)
        let face = grid.letters["g"]!
        let evidence = TapCalibration.evidence(letter: "g", point: CGPoint(x: face.midX, y: face.midY), grid: grid)
        #expect(evidence?.x == 0)
        #expect(evidence?.y == 0)
    }

    @Test func aggregatesRemainBoundedAndRoundTrip() throws {
        var profile = TapCalibration()
        for _ in 0..<1000 { _ = profile.observe(sample("g"), intended: "g") }
        let data = try JSONEncoder().encode(profile)
        #expect(data.count < 10_000)
        #expect(try JSONDecoder().decode(TapCalibration.self, from: data) == profile)
        let grid = grid()
        let f = grid.hitAreas["f"]!
        let point = CGPoint(x: f.maxX - grid.pitch.width * 0.015, y: f.midY)
        #expect(profile.letter(at: point, in: grid) == "g")
    }
    @Test func untouchedAndUnbiasedProfilesPreserveEveryGridHit() {
        var neutral = TapCalibration()
        var unrelated = TapCalibration()
        for layout in [TapCalibration.Layout.portrait, .landscape] {
            for letter in "abcdefghijklmnopqrstuvwxyz" {
                for _ in 0..<16 {
                    _ = neutral.observe(sample(String(letter), x: 0, layout: layout), intended: String(letter))
                }
            }
        }
        for _ in 0..<16 { _ = unrelated.observe(sample("z"), intended: "z") }
        for width: CGFloat in [320, 390, 540, 800] {
            let grid = grid(width)
            for layout in [TapCalibration.Layout.portrait, .landscape] {
                var mismatches = 0
                for x in stride(from: CGFloat(0), to: width, by: 4) {
                    for y in stride(from: CGFloat(0), to: CGFloat(195), by: 4) {
                        let point = CGPoint(x: x, y: y)
                        let literal = grid.letter(at: point)
                        if TapCalibration().letter(at: point, in: grid, layout: layout) != literal ||
                            neutral.letter(at: point, in: grid, layout: layout) != literal { mismatches += 1 }
                        // A distant trained key cannot affect this part of the grid.
                        if x > width * 0.3 {
                            if unrelated.letter(at: point, in: grid, layout: layout) != literal { mismatches += 1 }
                        }
                    }
                }
                #expect(mismatches == 0)
            }
        }
    }

    @Test func explicitLayoutOverridesWidthAndUntrainedNeighborDoesNotMove() {
        var profile = TapCalibration()
        for _ in 0..<16 { _ = profile.observe(sample("g", layout: .landscape), intended: "g") }
        let grid = grid()
        let f = grid.hitAreas["f"]!
        let edge = CGPoint(x: f.maxX - grid.pitch.width * 0.015, y: f.midY)
        #expect(profile.letter(at: edge, in: grid, layout: .portrait) == "f")
        #expect(profile.letter(at: edge, in: grid, layout: .landscape) == "g")
        #expect(TapCalibration.evidence(letter: "f", point: edge, grid: grid, layout: .landscape)?.layout == nil)
        let center = CGPoint(x: f.midX, y: f.midY)
        #expect(TapCalibration.evidence(letter: "f", point: center, grid: grid, layout: .landscape)?.layout == .landscape)
    }

}

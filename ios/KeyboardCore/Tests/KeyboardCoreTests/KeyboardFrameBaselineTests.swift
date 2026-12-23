import CoreGraphics
import Foundation
import Testing
@testable import KeyboardCore

/// The digests were recorded from the keyboard as it shipped, before key frames could be split.
/// A changed digest means a key, its touch area or its letter moved on the ordinary keyboard.
@Suite("Ordinary keyboard frames")
struct KeyboardFrameBaselineTests {
    private struct Digest {
        private(set) var value: UInt64 = 0xcbf2_9ce4_8422_2325
        mutating func add(_ text: String) {
            for byte in text.utf8 { value = (value ^ UInt64(byte)) &* 0x100_0000_01b3 }
        }
        mutating func add(_ number: CGFloat) { add(String(format: "%.4f;", Double(number))) }
        mutating func add(_ rect: CGRect) {
            for number in [rect.minX, rect.minY, rect.width, rect.height] { add(number) }
        }
    }

    private static let widths: [CGFloat] = [300, 312, 320, 342, 375, 390, 393, 402, 430, 440, 466, 540,
                                            600, 601, 626, 669, 678, 852, 890, 932, 951]

    @Test("Every key, touch area and letter matches the shipped keyboard")
    func shippedFrames() {
        var frames = Digest(), touches = Digest()
        for width in Self.widths {
            let height = KeyboardGrid.preferredHeight(width: width) - 47
            frames.add(height)
            for plane in KeyboardPlane.allCases {
                for globe in [false, true] {
                    let grid = KeyboardGrid(layout: .layout(for: plane, hasGlobeKey: globe, returnLabel: "send"),
                                            size: CGSize(width: width, height: height))
                    frames.add(grid.pitch.width)
                    frames.add(grid.pitch.height)
                    for cell in grid.rows.joined() {
                        frames.add("\(cell.key)")
                        frames.add(cell.face)
                        frames.add(cell.hit)
                    }
                    guard plane == .letters else { continue }
                    for x in stride(from: CGFloat(-5), to: width + 5, by: 7) {
                        for y in stride(from: CGFloat(-5), to: height + 5, by: 9) {
                            touches.add(grid.letter(at: CGPoint(x: x, y: y)) ?? "-")
                        }
                    }
                }
            }
        }
        #expect(frames.value == 10_473_717_211_831_915_939)
        #expect(touches.value == 7_831_090_529_344_060_297)
    }
}

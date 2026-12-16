import CoreGraphics
import Foundation
import Testing
@testable import KeyboardCore

@Suite("iPhone key geometry")
struct KeyboardGridTests {
    // 300–312pt covers a compact one-handed keyboard on common iPhone widths.
    private let widths: [CGFloat] = [300, 312, 320, 375, 390, 430, 440, 852]

    @Test("Every row covers the available width and leaves gaps only between key faces")
    func coverage() throws {
        for width in widths {
            let height = KeyboardGrid.preferredHeight(width: width) - 47
            for plane in KeyboardPlane.allCases {
                for globe in [false, true] {
                    let layout = KeyboardLayout.layout(for: plane, hasGlobeKey: globe)
                    let grid = KeyboardGrid(layout: layout, size: CGSize(width: width, height: height))
                    #expect(grid.rows.count == 4)
                    var y: CGFloat = 0
                    for row in grid.rows {
                        var x: CGFloat = 0
                        for cell in row {
                            #expect(abs(cell.hit.minX - x) < 0.001)
                            #expect(abs(cell.hit.minY - y) < 0.001)
                            #expect(cell.hit.contains(cell.face))
                            #expect(cell.hit.height >= 44)
                            #expect(cell.face.width > 25)
                            x = cell.hit.maxX
                        }
                        #expect(abs(x - width) < 0.001)
                        let first = try #require(row.first)
                        y = first.hit.maxY
                    }
                    #expect(abs(y - height) < 0.001)
                }
            }
        }
    }

    @Test("Staggered touch and swipe coordinates agree on all 26 letters")
    func stagger() throws {
        let layout = KeyboardLayout.layout(for: .letters, hasGlobeKey: false)
        for width in widths {
            let grid = KeyboardGrid(layout: layout, size: CGSize(width: width, height: 220))
            #expect(grid.letters.count == 26)
            #expect(grid.hitAreas.count == 26)
            let q = try #require(grid.letters["q"])
            let w = try #require(grid.letters["w"])
            let a = try #require(grid.letters["a"])
            let z = try #require(grid.letters["z"])
            let pitch = w.midX - q.midX
            #expect(abs(a.midX - q.midX - pitch / 2) < 0.001)
            #expect(abs(z.midX - q.midX - pitch * 1.5) < 0.001)
            for (letter, frame) in grid.letters {
                #expect(grid.hitAreas[letter]?.contains(frame) == true)
            }
        }
    }

    @Test("A requested globe takes space from the spacebar and keeps Return in place")
    func controls() {
        for width in widths {
            let size = CGSize(width: width, height: 220)
            let standard = KeyboardGrid(layout: .layout(for: .numbers, hasGlobeKey: false), size: size).rows[3]
            let switched = KeyboardGrid(layout: .layout(for: .numbers, hasGlobeKey: true), size: size).rows[3]
            #expect(standard[2].key == .space)
            #expect(switched[3].key == .space)
            #expect(switched[3].face.width < standard[2].face.width)
            #expect(switched[3].face.width > switched[4].face.width)
            #expect(standard[3].face == switched[4].face)
            #expect(abs(standard[2].face.midX - width / 2) < width * 0.005)
        }
    }
}

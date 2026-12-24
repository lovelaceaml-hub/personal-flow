import AppKit
@testable import PersonalFlowMenuBar
import SwiftUI
import Testing

/// Draws the real pill, sized the way its panel sizes it, without putting a window on screen.
@MainActor
struct LiveCaptionPillTests {
    private func spoken(_ count: Int) -> String {
        (1...count).map { "word\($0)" }.joined(separator: " ")
    }

    private func draw(_ words: String) throws -> (size: NSSize, image: NSBitmapImageRep) {
        let model = FlowPillModel()
        model.mode = .recording(isHandsFree: true, appLabel: "Notes", toneName: "", micName: "Microphone",
                                elapsedSeconds: 7, maxSeconds: 60)
        model.liveTranscript = words
        let view = NSHostingView(rootView: FlowPillView(model: model))
        view.sizingOptions = [.minSize, .intrinsicContentSize]
        view.frame.size = view.fittingSize
        view.layoutSubtreeIfNeeded()
        let image = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: image)
        if let folder = ProcessInfo.processInfo.environment["PF_PILL_PREVIEW_DIR"] {
            let name = "mac-\(words.split(separator: " ").count)-words.png"
            try image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name))
        }
        return (view.bounds.size, image)
    }

    @Test func sizeStaysTheSameWhileSpeaking() throws {
        let sizes = try [1, 5, 14, 30, 120, 900].map { try draw(spoken($0)).size }
        #expect(sizes.allSatisfy { $0 == sizes[0] })
    }

    /// The card once claimed one line of height and drew three, which pushed the pill off the panel.
    @Test(arguments: [5, 14, 30, 120]) func nothingIsPushedPastTheEdges(count: Int) throws {
        let image = try draw(spoken(count)).image
        let middle = image.pixelsWide / 2
        for row in [0, image.pixelsHigh - 1] {
            let alpha = try #require(image.colorAt(x: middle, y: row)).alphaComponent
            #expect(alpha < 0.6, "Only shadow reaches the edge")
        }
    }

    @Test(arguments: [3, 30, 120, 600]) func theNewestWordIsDrawn(count: Int) throws {
        let one = try draw(spoken(count) + " apple").image.tiffRepresentation
        let other = try draw(spoken(count) + " grape").image.tiffRepresentation
        #expect(one != other)
    }
}

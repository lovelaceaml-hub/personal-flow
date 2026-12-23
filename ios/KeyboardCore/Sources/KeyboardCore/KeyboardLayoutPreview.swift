#if DEBUG && os(iOS)
import PersonalFlowContracts
import SwiftUI
import UIKit

/// Renders the real keyboard at chosen sizes and arrangements, for comparing layouts.
/// Debug builds only. Synthetic text, no microphone, no provider and nothing saved but the images.
@MainActor
public enum KeyboardLayoutPreview {
    private struct Shot {
        let name: String
        let width: CGFloat
        let arrangement: KeyboardArrangement
        var text = ""
        var action: KeyboardDictation.TestAction?
        var dark = false
    }

    /// The iPhone Duo's inner screen is 951 by 669 points on its side and 669 by 951 upright.
    private static var shots: [Shot] {
        let layouts: [(String, KeyboardArrangement)] = [
            ("today", .full),
            ("a-thumbs", .split(KeyboardSplit())),
            ("b-repeats", .split(KeyboardSplit(repeatsMiddleLetters: true))),
            ("c-wide", .split(KeyboardSplit(reach: 440)))
        ]
        var result = [Shot]()
        for (name, arrangement) in layouts {
            for (size, width) in [("landscape", 951), ("portrait", 669)] as [(String, CGFloat)] {
                for dark in [false, true] {
                    let mode = dark ? "dark" : "light"
                    result.append(Shot(name: "\(name)-\(size)-\(mode)", width: width, arrangement: arrangement,
                                       text: "See you at the ", dark: dark))
                }
            }
            result.append(Shot(name: "\(name)-landscape-numbers", width: 951, arrangement: arrangement, action: .numbers))
        }
        // Panels are not split. These show what each one puts over the hinge.
        for (name, action) in [("settings", .showSettings), ("emoji", .openEmoji)] as [(String, KeyboardDictation.TestAction)] {
            result.append(Shot(name: "panel-\(name)", width: 951, arrangement: .split(KeyboardSplit()), action: action))
        }
        // The ordinary phone sizes, for comparing one revision with another.
        for width in [320, 390, 440, 466, 678] as [CGFloat] {
            result.append(Shot(name: "phone-\(Int(width))", width: width, arrangement: .full, text: "See you at the "))
            result.append(Shot(name: "phone-\(Int(width))-dark-symbols", width: width, arrangement: .full,
                               action: .symbols, dark: true))
        }
        return result
    }

    public static func render(in window: UIWindow, to directory: URL) async -> [String] {
        guard let parent = window.rootViewController else { return [] }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        guard let database = try? FlowDatabase(rootDirectory: root) else { return [] }
        let coordinator = DictationCoordinator(database: database, vault: KeychainVault(readOnly: CloudConfig(openAIKey: "fixture")),
                                               transport: NoNetwork())
        var written = [String]()
        for shot in shots {
            let target = Field(text: shot.text)
            let input = KeyboardDictation(testing: coordinator, target: target)
            input.testArrangement = shot.arrangement
            let host = UIHostingController(rootView: KeyboardRootView(dictation: input, target: target))
            host.overrideUserInterfaceStyle = shot.dark ? .dark : .light
            host.safeAreaRegions = []
            parent.addChild(host)
            host.view.frame = CGRect(x: 0, y: 0, width: shot.width,
                                     height: KeyboardGrid.preferredHeight(width: shot.width, arrangement: shot.arrangement))
            parent.view.addSubview(host.view)
            host.didMove(toParent: parent)
            try? await Task.sleep(for: .milliseconds(400))
            if let action = shot.action {
                input.testAction = action
                try? await Task.sleep(for: .milliseconds(500))
            }
            let format = UIGraphicsImageRendererFormat()
            format.scale = 3
            let image = UIGraphicsImageRenderer(bounds: host.view.bounds, format: format).image { _ in
                host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
            }
            if let data = image.pngData(),
               (try? data.write(to: directory.appendingPathComponent(shot.name + ".png"), options: .atomic)) != nil {
                written.append(shot.name)
            }
            host.willMove(toParent: nil)
            host.view.removeFromSuperview()
            host.removeFromParent()
        }
        return written
    }

    private struct NoNetwork: CloudHTTPTransport {
        func send(_ request: URLRequest) async throws -> HTTPResponse { throw URLError(.notConnectedToInternet) }
    }

    @MainActor
    private final class Field: KeyboardTextTarget {
        private var text: String
        init(text: String) { self.text = text }
        let documentID: UUID? = UUID()
        private(set) var documentRevision = 0
        let needsGlobeKey = false
        let allowsSwipeTyping = true
        let allowsSpellingCorrections = true
        let autocapitalization = TypingBehavior.Autocapitalization.sentences
        let returnKeyLabel = "return"
        let canInsert = true
        let hasSelection = false
        var textBeforeCursor: String? { text }
        var textAfterCursor: String? { "" }
        func insertText(_ added: String) { text += added; documentRevision += 1 }
        func deleteBackward() { text = String(text.dropLast()); documentRevision += 1 }
        func moveCursor(by offset: Int) {}
        func advanceToNextInputMode() {}
        func playClick() {}
    }
}
#endif

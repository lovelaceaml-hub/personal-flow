#if DEBUG && os(iOS)
import PersonalFlowContracts
import SwiftUI
import UIKit

/// Renders the real keyboard at chosen sizes and arrangements, for review.
/// Debug builds only. Synthetic text, no microphone, no provider and nothing saved but the images.
@MainActor
public enum KeyboardLayoutPreview {
    private struct Shot {
        let name: String
        let width: CGFloat
        var split = false
        var opensSideways = false
        var text = ""
        var actions = [KeyboardDictation.TestAction]()
        var phase: KeyboardDictation.Phase?
        var globe = false
        var dark = false
        var caption = "See you at the lake"
        var textSize = UIContentSizeCategory.large
        var style: String?
        /// What the bar says after an automatic insert.
        var notice: String?
    }

    /// Made-up words, numbered so a picture shows which ones are in view.
    private static func spoken(_ count: Int) -> String {
        (1...count).map { "word\($0)" }.joined(separator: " ")
    }

    /// The iPhone Duo's open screen is 951 by 669 points on its side and 669 by 951 upright.
    /// On its side iOS gives the keyboard the middle 800 points, and draws its own background around them.
    private static var shots: [Shot] {
        let draft = "See you at the "
        func open(_ name: String, split: Bool, text: String = "", actions: [KeyboardDictation.TestAction] = [],
                  phase: KeyboardDictation.Phase? = nil, globe: Bool = false, dark: Bool = false) -> Shot {
            Shot(name: name, width: 800, split: split, opensSideways: true, text: text, actions: actions,
                 phase: phase, globe: globe, dark: dark)
        }
        let review = KeyboardDictation.Phase.ready(.init(text: "See you at the lake on Saturday.",
                                                         rawText: "see you at the lake on saturday", mayAutoInsert: false))
        var result = [
            open("split-light", split: true, text: draft),
            open("split-dark", split: true, text: draft, dark: true),
            open("full-light", split: false, text: draft),
            open("full-dark", split: false, text: draft, dark: true),
            open("split-numbers", split: true, text: draft, actions: [.numbers]),
            open("split-symbols-globe", split: true, actions: [.symbols], globe: true),
            open("full-numbers", split: false, actions: [.numbers]),
            open("split-recording", split: true, phase: .recording),
            open("split-review", split: true, phase: review),
            open("split-failed", split: true, text: draft, phase: .failed(DictationFailure(.service, "Could not reach the speech service"))),
            open("split-emoji", split: true, actions: [.openEmoji]),
            open("split-emoji-search", split: true, actions: [.openEmoji, .searchEmoji]),
            open("split-settings", split: true, actions: [.showSettings]),
            open("split-settings-dark", split: true, actions: [.showSettings, .showPrivacy], dark: true),
            open("full-settings", split: false, text: "Bring water. Pack lunch. Call Sam.", actions: [.showSettings]),
            open("split-edit", split: true, text: String(repeating: "Bring the blue notebook. ", count: 8) + "Meet  outside.",
                 actions: [.quickClean]),
            Shot(name: "upright-light", width: 669, split: true, text: draft),
            Shot(name: "upright-dark", width: 669, split: true, text: draft, dark: true)
        ]
        // The ordinary phone sizes, for comparing one revision with another.
        for width in [320, 390, 440, 466, 678] as [CGFloat] {
            result.append(Shot(name: "phone-\(Int(width))", width: width, text: draft))
            result.append(Shot(name: "phone-\(Int(width))-dark-symbols", width: width, actions: [.symbols], dark: true))
            result.append(Shot(name: "phone-\(Int(width))-emoji", width: width, actions: [.openEmoji]))
        }
        // Words that outgrow the recording panel, on every width and at the largest text.
        for width in [320, 390, 440, 466, 678] as [CGFloat] {
            for count in [9, 18, 200] {
                result.append(Shot(name: "phone-\(Int(width))-words-\(count)", width: width, phase: .recording, caption: spoken(count)))
            }
            result.append(Shot(name: "phone-\(Int(width))-words-globe", width: width, phase: .recording, globe: true, caption: spoken(200)))
            result.append(Shot(name: "phone-\(Int(width))-words-large", width: width, phase: .recording, caption: spoken(200),
                               textSize: .accessibilityExtraExtraExtraLarge))
        }
        for split in [true, false] {
            result.append(Shot(name: split ? "split-words" : "full-words", width: 800, split: split, opensSideways: true,
                               phase: .recording, caption: spoken(200)))
        }
        result.append(Shot(name: "split-words-large", width: 800, split: true, opensSideways: true, phase: .recording, globe: true,
                           caption: spoken(200), textSize: .accessibilityExtraExtraExtraLarge))
        result.append(Shot(name: "upright-words", width: 669, phase: .recording, dark: true, caption: spoken(200)))
        // The style in the recording panel, with a long name, and what a refused style says in the bar.
        let refused = KeyboardDictation.Phase.ready(.init(text: "See you at 3.", rawText: "see you at 3", mayAutoInsert: true,
                                                          styleNotice: "Kept your words. Professional changed a number."))
        // Words of distant voices left out, alone and with the longest message about a style.
        let leftOut = "12 distant words left out"
        for width in [320, 390, 440] as [CGFloat] {
            result.append(Shot(name: "phone-\(Int(width))-left-out", width: width, notice: leftOut))
            result.append(Shot(name: "phone-\(Int(width))-left-out-refused", width: width,
                               notice: leftOut + "\nKept your words. Professional was not available."))
        }
        for width in [320, 390, 440] as [CGFloat] {
            for dark in [false, true] {
                let look = dark ? "dark" : "light"
                result.append(Shot(name: "phone-\(Int(width))-style-\(look)", width: width, phase: .recording, dark: dark,
                                   caption: spoken(18), style: "work"))
                result.append(Shot(name: "phone-\(Int(width))-style-refused-\(look)", width: width, phase: refused, dark: dark))
            }
        }
        result.append(Shot(name: "phone-320-style-large", width: 320, phase: .recording, caption: spoken(18),
                           textSize: .accessibilityExtraExtraExtraLarge, style: "work"))
        result.append(Shot(name: "phone-390-style-settings", width: 390, actions: [.showSettings]))
        for dark in [false, true] {
            result.append(Shot(name: "split-style-\(dark ? "dark" : "light")", width: 800, split: true, opensSideways: true,
                               phase: .recording, dark: dark, caption: spoken(60), style: "work"))
        }
        // The bar at rest, the panel behind the three lines, listening, and Clean up and a style from the wand.
        let messy = "hello  team,the hall opens at 9 on Friday.please bring the blue notebook"
        for width in [320, 390, 466] as [CGFloat] {
            for dark in [false, true] {
                let look = "\(Int(width))-\(dark ? "dark" : "light")"
                result += [
                    Shot(name: "bar-\(look)-empty", width: width, dark: dark),
                    Shot(name: "bar-\(look)-words", width: width, text: draft, dark: dark),
                    Shot(name: "bar-\(look)-panel", width: width, text: messy, actions: [.showSettings], dark: dark),
                    Shot(name: "bar-\(look)-listening", width: width, phase: .recording, dark: dark, caption: ""),
                    Shot(name: "wand-\(look)-clean", width: width, text: messy, actions: [.quickClean], dark: dark),
                    Shot(name: "wand-\(look)-result", width: width, text: messy, actions: [.chooseStyle("work")], dark: dark)
                ]
            }
        }
        result += [
            Shot(name: "wand-390-writing", width: 390, text: "please  wait  for me at the hall", actions: [.chooseStyle("work")]),
            Shot(name: "wand-390-large-result", width: 390, text: messy, actions: [.chooseStyle("work")],
                 textSize: .accessibilityExtraExtraExtraLarge),
            Shot(name: "bar-390-large-panel", width: 390, text: messy, actions: [.showSettings], textSize: .accessibilityExtraExtraExtraLarge),
            Shot(name: "bar-upright-words", width: 669, split: true, text: draft)
        ]
        for split in [true, false] {
            let name = split ? "split" : "full"
            result += [
                open("bar-open-\(name)-words", split: split, text: draft),
                open("bar-open-\(name)-listening", split: split, phase: .recording),
                open("wand-open-\(name)-result", split: split, text: messy, actions: [.chooseStyle("work")], dark: !split)
            ]
        }
        return result
    }

    /// What the writing service would answer.
    nonisolated static func written(_ text: String) throws -> HTTPResponse {
        HTTPResponse(statusCode: 200, data: try JSONSerialization.data(withJSONObject: [
            "choices": [["message": ["content": text], "finish_reason": "stop"]]]))
    }

    public static func render(in window: UIWindow, to directory: URL) async -> [String] {
        guard let parent = window.rootViewController else { return [] }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        guard let database = try? FlowDatabase(rootDirectory: root) else { return [] }
        let coordinator = DictationCoordinator(database: database, vault: KeychainVault(readOnly: CloudConfig(openAIKey: "fixture")),
                                               transport: NoNetwork())
        let saved = UserDefaults.standard.object(forKey: KeyboardArrangement.splitKey)
        defer { UserDefaults.standard.set(saved, forKey: KeyboardArrangement.splitKey) }
        var written = [String]()
        // `-pfLayoutNames words` draws only the pictures with that in their name.
        let only = UserDefaults.standard.string(forKey: "pfLayoutNames")
        for shot in shots where only.map({ shot.name.contains($0) }) ?? true {
            UserDefaults.standard.set(shot.split, forKey: KeyboardArrangement.splitKey)
            let target = Field(text: shot.text, globe: shot.globe)
            let input = KeyboardDictation(testing: coordinator, target: target)
            let posture = KeyboardPosture()
            if shot.opensSideways {
                posture.update(keyboardWidth: shot.width, screen: CGSize(width: 951, height: 669), isPhone: true)
            } else if shot.width == 669 {
                posture.update(keyboardWidth: shot.width, screen: CGSize(width: 669, height: 951), isPhone: true)
            }
            let host = UIHostingController(rootView: KeyboardRootView(dictation: input, target: target, posture: posture))
            host.overrideUserInterfaceStyle = shot.dark ? .dark : .light
            host.safeAreaRegions = []
            host.traitOverrides.preferredContentSizeCategory = shot.textSize
            parent.addChild(host)
            let full = posture.openWidth ?? shot.width
            let height = KeyboardRootView.preferredHeight(for: shot.width, posture: posture)
            let canvas = UIView(frame: CGRect(x: 0, y: 0, width: full, height: height))
            canvas.backgroundColor = UIColor(KeyboardPalette.tray(shot.dark ? .dark : .light))
            host.view.backgroundColor = .clear
            host.view.frame = CGRect(x: (full - shot.width) / 2, y: 0, width: shot.width, height: height)
            canvas.addSubview(host.view)
            parent.view.addSubview(canvas)
            host.didMove(toParent: parent)
            try? await Task.sleep(for: .milliseconds(400))
            for action in shot.actions {
                input.testAction = action
                try? await Task.sleep(for: .milliseconds(700))
            }
            if let phase = shot.phase {
                input.preview(phase, seconds: 7, caption: shot.caption, style: shot.style)
                try? await Task.sleep(for: .milliseconds(1200))
            }
            if let notice = shot.notice {
                input.markInserted(text: "See you at 3.", rawText: "see you at 3", styleNotice: notice)
                try? await Task.sleep(for: .milliseconds(1200))
            }
            let format = UIGraphicsImageRendererFormat()
            format.scale = 3
            let image = UIGraphicsImageRenderer(bounds: canvas.bounds, format: format).image { _ in
                canvas.drawHierarchy(in: canvas.bounds, afterScreenUpdates: true)
            }
            if let data = image.pngData(),
               (try? data.write(to: directory.appendingPathComponent(shot.name + ".png"), options: .atomic)) != nil {
                written.append(shot.name)
            }
            // `-pfLayoutHold YES` leaves the first picture on screen, to try its menus by hand.
            if UserDefaults.standard.bool(forKey: "pfLayoutHold") { try? await Task.sleep(for: .seconds(600)) }
            host.willMove(toParent: nil)
            canvas.removeFromSuperview()
            host.removeFromParent()
        }
        return written
    }

    private struct NoNetwork: CloudHTTPTransport {
        func send(_ request: URLRequest) async throws -> HTTPResponse {
            guard request.url?.path.hasSuffix("/chat/completions") == true else { throw URLError(.notConnectedToInternet) }
            // This text never gets an answer, for the picture of the wait.
            if String(decoding: request.httpBody ?? Data(), as: UTF8.self).contains("wait for me") { try await Task.sleep(for: .seconds(60)) }
            return try KeyboardLayoutPreview.written("Good morning team. The hall opens at 9 on Friday. Please bring the blue notebook.")
        }
    }

    @MainActor
    private final class Field: KeyboardTextTarget {
        private var text: String
        init(text: String, globe: Bool) { self.text = text; needsGlobeKey = globe }
        let documentID: UUID? = UUID()
        private(set) var documentRevision = 0
        var editCount: Int { documentRevision }
        let needsGlobeKey: Bool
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

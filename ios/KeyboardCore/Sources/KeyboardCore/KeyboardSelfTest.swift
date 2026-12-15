#if DEBUG && os(iOS)
import PersonalFlowContracts
import SwiftUI
import UIKit

/// Exercises the mounted keyboard against a real text view. Only the provider is stubbed.
@MainActor
public enum KeyboardSelfTest {
    public static func run(in view: UIView) async -> [String: Bool] {
        var checks: [String: Bool] = [:]
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        guard let db = try? FlowDatabase(rootDirectory: root),
              let parent = (view as? UIWindow)?.rootViewController else { return checks }
        let config = CloudConfig(openAIKey: "fixture", realtimeStreamingEnabled: false)
        let coordinator = DictationCoordinator(database: db, vault: KeychainVault(readOnly: config),
                                               transport: OfflineTranscript())
        let target = Field()
        let input = KeyboardDictation(testing: coordinator, target: target)
        let host = UIHostingController(rootView: KeyboardRootView(dictation: input, target: target))
        parent.addChild(host)
        let width = parent.view.bounds.width
        target.field.frame = CGRect(x: 0, y: 80, width: width, height: 140)
        parent.view.addSubview(target.field)
        host.view.frame = CGRect(x: 0, y: 240, width: width,
                                 height: KeyboardRootView.preferredHeight(for: width))
        parent.view.addSubview(host.view)
        host.didMove(toParent: parent)
        input.attachMicHost(host.view)
        defer {
            input.cancelDictation()
            host.willMove(toParent: nil)
            host.view.removeFromSuperview()
            host.removeFromParent()
            target.field.removeFromSuperview()
        }

        func waitFor(_ condition: () -> Bool) async -> Bool {
            for _ in 0..<100 {
                if condition() { return true }
                try? await Task.sleep(for: .milliseconds(40))
            }
            return false
        }
        func record() async -> Bool {
            input.startDictation()
            guard await waitFor({ input.isMicrophoneReady || !input.phase.isBusy }),
                  input.isMicrophoneReady else { return false }
            try? await Task.sleep(for: .milliseconds(1_200))
            input.stopDictation()
            return true
        }

        try? await Task.sleep(for: .milliseconds(350))
        // The local picker must work even without Full Access or a microphone session.
        func preview(_ name: String) {
            guard let container = host.view else { return }
            let renderer = UIGraphicsImageRenderer(bounds: container.bounds)
            let image = renderer.image { _ in
                container.drawHierarchy(in: container.bounds, afterScreenUpdates: true)
            }
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            try? image.pngData()?.write(to: docs.appendingPathComponent(name + ".png"), options: .atomic)
        }
        preview("letters")
        input.testAction = .numbers
        try? await Task.sleep(for: .milliseconds(180))
        preview("numbers")
        input.testAction = .typeDigits
        checks["digits"] = await waitFor { target.field.text == "123" }
        target.field.text = ""
        target.documentRevision += 1
        input.testAction = .symbols
        try? await Task.sleep(for: .milliseconds(180))
        preview("symbols")
        host.overrideUserInterfaceStyle = .dark
        input.testAction = .letters
        try? await Task.sleep(for: .milliseconds(180))
        preview("dark")
        host.overrideUserInterfaceStyle = .unspecified
        checks["keyboardGrid"] = input.testGridSize.width > 300 && input.testGridSize.height >= 175
        // A space replaces a selection without changing the preceding lowercase i.
        target.field.text = "iword"
        target.field.selectedRange = NSRange(location: 1, length: 4)
        target.documentRevision += 1
        input.testAction = .typeSpace
        checks["selectionSpace"] = await waitFor { target.field.text == "i " }
        target.autocapitalization = .none
        target.field.text = "i"
        target.field.selectedRange = NSRange(location: 1, length: 0)
        target.documentRevision += 1
        input.testAction = .typePeriod
        checks["literalPeriod"] = await waitFor { target.field.text == "i." }
        target.autocapitalization = .sentences
        target.field.text = ""
        target.documentRevision += 1
        let priorRecents = UserDefaults.standard.stringArray(forKey: EmojiRecents.key)
        defer { UserDefaults.standard.set(priorRecents, forKey: EmojiRecents.key) }
        input.testAction = .typeLove
        checks["suggestedHeart"] = await waitFor { input.firstEmojiSuggestion == "❤️" && target.field.text == "I love" }
        try? await Task.sleep(for: .milliseconds(150))
        preview("suggestions")
        input.testAction = .chooseHeart
        checks["replacedWord"] = await waitFor { target.field.text == "I ❤️" }
        input.testAction = .typeNext
        checks["spaceAfterEmoji"] = await waitFor { target.field.text == "I ❤️ a" }
        target.field.text = ""
        target.documentRevision += 1
        input.testAction = .clearTest
        UserDefaults.standard.removeObject(forKey: EmojiRecents.key)
        try? await Task.sleep(for: .milliseconds(150))
        input.testAction = .swipe
        checks["swipe"] = await waitFor { target.field.text == "Hello" }
        checks["swipeEmoji"] = await waitFor { input.firstEmojiSuggestion == "👋" }
        guard checks["swipe"] == true, await record() else { return checks }
        checks["autoInsert"] = await waitFor {
            target.field.text == "Hello blue notebook." && input.phase == .warmIdle
        }
        guard checks["autoInsert"] == true else { return checks }
        input.testAction = .undo
        checks["undo"] = await waitFor { target.field.text == "Hello" }
        guard checks["undo"] == true, await record() else { return checks }
        target.moveCursor(by: -1)
        checks["reviewAfterMove"] = await waitFor {
            guard case .ready(let result) = input.phase else { return false }
            return !result.mayAutoInsert && target.field.text == "Hello"
        }
        guard checks["reviewAfterMove"] == true else { return checks }
        input.testAction = .insert
        checks["manualInsert"] = await waitFor {
            target.field.text == "Hell blue notebook. o" && input.phase == .warmIdle
        }
        input.refreshFromHost(hasFullAccess: false)
        input.startDictation()
        checks["accessRevoked"] = input.blocker == .fullAccessOff && !input.phase.isBusy
        checks["twoResults"] = db.listHistory().filter { $0.state == .delivered }.count == 2
        let before = target.field.text
        input.testAction = .openEmoji
        checks["emojiOpens"] = await waitFor { input.emojiPanelReady }
        guard checks["emojiOpens"] == true else { return checks }
        try? await Task.sleep(for: .milliseconds(250))
        preview("emoji")
        input.testAction = .searchEmoji
        checks["emojiSearchLocal"] = await waitFor { input.emojiMatchReady } && target.field.text == before
        try? await Task.sleep(for: .milliseconds(250))
        preview("search")
        input.testAction = .selectEmoji
        checks["emojiInsert"] = await waitFor { target.field.text == "Hell blue notebook. 👍🏽o" }
        input.testAction = .deleteEmoji
        checks["emojiDelete"] = await waitFor { target.field.text == before }
        input.testAction = .closeEmoji
        try? await Task.sleep(for: .milliseconds(150))
        input.testAction = .swipe
        checks["emojiReturn"] = await waitFor { target.field.text.lowercased().contains("hello") }
        return checks
    }

    static func helloTrace(size: CGSize, document: KeyboardDocument) -> (points: [CGPoint], grid: KeyboardGrid) {
        let layout = KeyboardLayout.layout(for: .letters, hasGlobeKey: false)
        let grid = KeyboardGrid(layout: layout, size: size)
        let points = "hello".compactMap { grid.letters[String($0)] }.map { CGPoint(x: $0.midX, y: $0.midY) }
        guard let start = points.first, let hit = grid.hitAreas["h"] else { return ([], grid) }
        var stroke = SwipeStroke(letter: "h", document: document, start: start, hit: hit,
                                 pitch: grid.pitch, overlapped: false)
        for point in points.dropFirst() { stroke.advance(to: point) }
        return (stroke.startedGliding ? stroke.points : [], grid)
    }

    private struct OfflineTranscript: CloudHTTPTransport {
        func send(_ request: URLRequest) async throws -> HTTPResponse {
            guard request.url?.path.hasSuffix("/audio/transcriptions") == true,
                  let data = request.httpBody, data.count > 8_000,
                  data.range(of: Data("RIFF".utf8)) != nil else { throw URLError(.badURL) }
            return HTTPResponse(statusCode: 200, data: Data(#"{"text":"blue notebook."}"#.utf8))
        }
    }

    @MainActor
    private final class Field: KeyboardTextTarget {
        let field = UITextView()
        let documentID = UUID()
        var documentRevision = 0
        let needsGlobeKey = false
        let allowsSwipeTyping = true
        var autocapitalization = TypingBehavior.Autocapitalization.sentences
        let returnKeyLabel = "return"
        var canInsert: Bool { field.window != nil }
        var hasSelection: Bool { field.selectedRange.length > 0 }
        var textBeforeCursor: String? { (field.text as NSString).substring(to: field.selectedRange.location) }
        var textAfterCursor: String? { (field.text as NSString).substring(from: NSMaxRange(field.selectedRange)) }

        func insertText(_ text: String) {
            field.insertText(text)
            documentRevision += 1
        }
        func deleteBackward() {
            field.deleteBackward()
            documentRevision += 1
        }
        func moveCursor(by offset: Int) {
            field.selectedRange = NSRange(location: field.selectedRange.location + offset, length: 0)
            documentRevision += 1
        }
        func advanceToNextInputMode() {}
        func playClick() {}
    }
}
#endif

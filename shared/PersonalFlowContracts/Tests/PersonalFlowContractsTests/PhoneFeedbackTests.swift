import Foundation
import Testing
@testable import PersonalFlowContracts

@Suite("Touch and sound on the iPhone")
struct PhoneFeedbackTests {
    /// The app and the keyboard, each with its own connection, and what the keyboard kept for itself.
    private func withBoth(_ check: (FlowDatabase, FlowDatabase, UserDefaults) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let name = "feedback-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer {
            defaults.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: root)
        }
        try check(FlowDatabase(rootDirectory: root), FlowDatabase(rootDirectory: root), defaults)
    }

    @Test("Both start off, and a change on one side is there on the other")
    func oneValue() throws {
        try withBoth { app, keyboard, _ in
            #expect(!app.hasKeyboardFeedback && !app.hasInteractionSounds)
            try app.setKeyboardFeedback(true)
            try app.setInteractionSounds(true)
            #expect(keyboard.hasKeyboardFeedback && keyboard.hasInteractionSounds)
            try keyboard.setKeyboardFeedback(false)
            #expect(!app.hasKeyboardFeedback && app.hasInteractionSounds)
        }
    }

    @Test("A choice made in the keyboard before moves over once")
    func movesOver() throws {
        try withBoth { app, keyboard, old in
            old.set(true, forKey: "keyboardHaptics")
            keyboard.takeOverKeyboardFeedback(from: old)
            #expect(app.hasKeyboardFeedback)
            #expect(old.object(forKey: "keyboardHaptics") == nil)
            try app.setKeyboardFeedback(false)
            keyboard.takeOverKeyboardFeedback(from: old)
            #expect(!app.hasKeyboardFeedback)
        }
    }

    @Test("The app's newer choice wins over the keyboard's old one")
    func newerWins() throws {
        try withBoth { app, keyboard, old in
            old.set(true, forKey: "keyboardHaptics")
            try app.setKeyboardFeedback(false)
            keyboard.takeOverKeyboardFeedback(from: old)
            #expect(!app.hasKeyboardFeedback)
        }
    }

    /// What happens at a start, in order. "other work" gets its turn only when the start waits for something.
    @MainActor private func start(isOn: Bool?) async throws -> [String] {
        var events: [String] = []
        let sounds = InteractionSounds(play: { events.append("\($0)") }, wait: { events.append("wait"); await Task.yield() })
        if let isOn {
            try withBoth { app, _, _ in
                try app.setInteractionSounds(isOn)
                sounds.load(from: app)
            }
        }
        let other = Task { @MainActor in events.append("other work") }
        await sounds.beforeStart()
        events.append("microphone")
        await other.value
        sounds.afterStop()
        return events
    }

    @MainActor @Test("Off, the microphone opens in the same turn, with no sound and no wait")
    func offChangesNothing() async throws {
        // Never chosen, and switched off.
        #expect(try await start(isOn: nil) == ["microphone", "other work"])
        #expect(try await start(isOn: false) == ["microphone", "other work"])
    }

    @MainActor @Test("On, the sound has ended before the microphone opens, and the other comes after it closed")
    func onWaits() async throws {
        #expect(try await start(isOn: true) == ["start", "wait", "other work", "microphone", "stop"])
    }
}

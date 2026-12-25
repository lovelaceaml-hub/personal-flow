import Foundation
import Testing
@testable import PersonalFlowContracts

/// The app and the keyboards are separate processes, so each side here opens its own database and store.
@Suite("Continuous dictation between the app and the keyboards")
struct ContinuousDictationTests {
    private struct Side {
        let coordinator: DictationCoordinator
        let store: ContinuousDictationStore
        let transport: ScriptedTransport
        var database: FlowDatabase { coordinator.database }
        var uploads: Int { transport.requests.filter { $0.url?.host() == "api.deepgram.com" }.count }
    }

    private static let words = Data(#"{"results":{"channels":[{"alternatives":[{"transcript":"Blue notebook."}]}]}}"#.utf8)

    private func withSides(
        reply: @escaping @Sendable (URLRequest) async throws -> HTTPResponse = { _ in HTTPResponse(statusCode: 200, data: words) },
        _ body: (_ app: Side, _ keyboard: Side) async throws -> Void
    ) async throws {
        let (root, app, keyboard) = try sides(reply)
        defer { try? FileManager.default.removeItem(at: root) }
        try await body(app, keyboard)
    }

    private func withTwoSides(_ body: (_ app: Side, _ keyboard: Side) throws -> Void) throws {
        let (root, app, keyboard) = try sides { _ in HTTPResponse(statusCode: 200, data: Self.words) }
        defer { try? FileManager.default.removeItem(at: root) }
        try body(app, keyboard)
    }

    private func sides(_ reply: @escaping @Sendable (URLRequest) async throws -> HTTPResponse) throws -> (URL, Side, Side) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pf-continuous-\(UUID().uuidString)")
        func side() throws -> Side {
            let database = try FlowDatabase(rootDirectory: root)
            let transport = ScriptedTransport(reply)
            let vault = KeychainVault(backend: FlakyKeychain(CloudConfig(deepgramKey: "d")), accessGroup: nil)
            return Side(coordinator: DictationCoordinator(database: database, vault: vault, transport: transport, polishLimit: { _ in 6 }),
                        store: ContinuousDictationStore(database: database), transport: transport)
        }
        return (root, try side(), try side())
    }

    /// The keyboard asks, and the app opens the microphone and has written `seconds` of audio.
    private func start(_ app: Side, _ keyboard: Side, seconds: Double = 4, at now: Date = Date()) throws -> String {
        let id = try #require(try keyboard.store.request(now: now)).id
        try app.store.begin(try #require(app.store.takeRequest(now: now)), now: now)
        try testWAV(seconds: seconds).write(to: app.coordinator.continuousRecording(id))
        return id
    }

    private func transcribe(_ taken: ContinuousDictation, on side: Side) async throws -> DictationPipelineResult {
        try await side.coordinator.processRecording(
            requestID: taken.id, audioURL: side.coordinator.continuousRecording(taken.id),
            source: .iPhoneKeyboard, durationMS: Int(taken.seconds * 1000))
    }

    // MARK: Starting

    @Test("The app opens the microphone only for one fresh request from a keyboard")
    func requests() async throws {
        try await withSides { app, keyboard in
            #expect(app.store.takeRequest() == nil) // A link from somewhere else.

            let old = Date(timeIntervalSinceNow: -60)
            _ = try keyboard.store.request(now: old)
            #expect(app.store.takeRequest() == nil)
            #expect(app.store.current == nil)

            _ = try keyboard.store.request()
            #expect(app.store.takeRequest() != nil)
            #expect(app.store.takeRequest() == nil) // The same link again.
        }
    }

    @Test("A second dictation cannot start over a running one")
    func oneAtATime() async throws {
        try await withSides { app, keyboard in
            let id = try start(app, keyboard)
            #expect(try keyboard.store.request() == nil)
            // Also when its app is gone, until the speech is saved.
            #expect(try keyboard.store.request(now: Date(timeIntervalSinceNow: 60)) == nil)
            #expect(keyboard.store.current?.id == id)
        }
    }

    @Test("A microphone that cannot start is explained in the keyboard")
    func refused() async throws {
        try await withSides { app, keyboard in
            _ = try keyboard.store.request()
            app.store.refuse(try #require(app.store.takeRequest()))
            let news = try #require(keyboard.store.takeNews())
            #expect(news.ending == .notStarted && !news.isSaved)
        }
    }

    // MARK: Finishing

    @Test("Another app's keyboard finishes it, and the words go to one keyboard once")
    func finishElsewhere() async throws {
        try await withSides { app, keyboard in
            let id = try start(app, keyboard)
            let next = ContinuousDictationStore(database: keyboard.database) // The next app's keyboard.
            #expect(try app.store.report(id, level: 0.4, seconds: 3) == .recording)
            #expect(next.current?.level == 0.4 && next.current?.seconds == 3 && next.current?.isLive == true)

            #expect(next.finish(id, styleID: "formal"))
            #expect(!keyboard.store.finish(id))
            #expect(try app.store.report(id, level: 0.1, seconds: 4) == .finishing)
            #expect(next.claim(id) == nil) // The file is still open.

            #expect(try app.coordinator.keepContinuousDictation(id))
            app.store.end(id, nil, saved: true, seconds: 4)
            let taken = try #require(next.claim(id))
            #expect(taken.styleID == "formal" && taken.isComplete)
            #expect(keyboard.store.claim(id) == nil)
            #expect(keyboard.store.takeNews(now: Date(timeIntervalSinceNow: 30)) == nil)

            let result = try await transcribe(taken, on: keyboard)
            #expect(result.text.contains("lue notebook"))
            let item = try #require(app.database.historyItem(id: id))
            #expect(FlowRequestState.finished.contains(item.state))
            #expect(app.uploads + keyboard.uploads == 1)
        }
    }

    @Test("Many keyboards at the same moment still make one claim")
    func claimRace() async throws {
        try await withSides { app, keyboard in
            for _ in 0..<20 {
                let id = try start(app, keyboard)
                #expect(keyboard.store.finish(id))
                app.store.end(id, nil, saved: true)
                let store = keyboard.store
                let claims = await withTaskGroup(of: Bool.self) { group in
                    for _ in 0..<8 { group.addTask { store.claim(id) != nil } }
                    return await group.reduce(0) { $0 + ($1 ? 1 : 0) }
                }
                #expect(claims == 1)
            }
        }
    }

    @Test("Finish that nobody collects is offered later, never typed")
    func keyboardLeavesAfterFinish() async throws {
        try await withSides { app, keyboard in
            let id = try start(app, keyboard)
            #expect(keyboard.store.finish(id))
            #expect(try app.coordinator.keepContinuousDictation(id))
            app.store.end(id, nil, saved: true)
            #expect(keyboard.store.takeNews() == nil) // The keyboard that asked comes first.
            let news = try #require(keyboard.store.takeNews(now: Date(timeIntervalSinceNow: 10)))
            #expect(news.id == id && news.isSaved)
            #expect(keyboard.store.claim(id) == nil)
            #expect(keyboard.database.historyItem(id: id)?.canRetry == true)
        }
    }

    @Test("Cancel reaches the app, and also takes back a Finish")
    func cancel() async throws {
        try await withSides { app, keyboard in
            let id = try start(app, keyboard)
            #expect(keyboard.store.finish(id))
            #expect(keyboard.store.cancel(id))
            #expect(!keyboard.store.finish(id))
            #expect(try app.store.report(id, level: 0, seconds: 4) == .cancelling)
            app.store.drop(id)
            #expect(keyboard.store.claim(id) == nil && keyboard.store.takeNews() == nil)
        }
    }

    // MARK: Everything else that can end it

    @Test("A call, the time limit or Stop on the Lock Screen keeps the speech and types nothing",
          arguments: [ContinuousDictation.Ending.interrupted, .limit, .stopped])
    func endedOutside(_ ending: ContinuousDictation.Ending) async throws {
        try await withSides { app, keyboard in
            let id = try start(app, keyboard)
            #expect(try app.coordinator.keepContinuousDictation(id))
            app.store.end(id, ending, saved: true, seconds: 4)
            #expect(!keyboard.store.finish(id)) // The app has let go of the microphone.
            #expect(keyboard.store.claim(id) == nil)
            let news = try #require(keyboard.store.takeNews())
            #expect(news.ending?.message(saved: news.isSaved).hasSuffix("Saved in Today.") == true)
            #expect(keyboard.store.takeNews() == nil)
            // Retry sends the saved audio, wherever the cursor is by then.
            #expect(try await keyboard.coordinator.retryFailedItem(id: id).text.contains("lue notebook"))
        }
    }

    @Test("Stop in the app ends a keyboard's recording: it is saved, nothing is typed, and the app may send it")
    func stoppedInTheApp() async throws {
        try await withSides { app, keyboard in
            #expect(app.coordinator.stopContinuousDictation(in: app.store) == nil)
            let id = UUID().uuidString.lowercased()
            #expect(keyboard.store.register(id, styleID: nil))
            try testWAV(seconds: 4).write(to: keyboard.coordinator.continuousRecording(id))
            #expect(app.store.current?.isAway == false) // Its keyboard is on screen and has its own way to stop it.
            keyboard.store.leave(id)
            #expect(app.store.current?.isAway == true)

            let stopped = try #require(app.coordinator.stopContinuousDictation(in: app.store))
            #expect(stopped.id == id && stopped.isOurs)
            #expect(try keyboard.store.report(id, level: 0, seconds: 4) == .finishing)
            #expect(try keyboard.coordinator.keepContinuousDictation(id))
            keyboard.store.end(id, nil, saved: true, seconds: 4)
            #expect(app.store.current?.isAway == false)
            #expect(app.coordinator.stopContinuousDictation(in: app.store) == nil)
            // Another one was just finished in a keyboard, which is about to send it itself.
            let other = UUID().uuidString.lowercased()
            try testWAV(seconds: 4).write(to: keyboard.coordinator.continuousRecording(other))
            #expect(try keyboard.coordinator.keepContinuousDictation(other))
            #expect(app.coordinator.automaticRetryItems(only: id).map(\.id) == [id])
            #expect(app.coordinator.automaticRetryItems().map(\.id) == [other]) // Looking for one did not use up a try of the other.
            // The next keyboard offers it and types nothing by itself.
            #expect(keyboard.store.takeNews(now: Date(timeIntervalSinceNow: 10))?.isSaved == true)
        }
    }

    @Test("Stop just after the check mark leaves the recording to that keyboard")
    func stoppedAfterFinish() throws {
        try withTwoSides { app, keyboard in
            let id = try start(app, keyboard)
            #expect(keyboard.store.finish(id))
            let stopped = try #require(app.coordinator.stopContinuousDictation(in: app.store))
            #expect(stopped.id == id && !stopped.isOurs)
        }
    }

    @Test("Only a switch that somebody turned off ends a recording")
    func switchedOff() throws {
        try withTwoSides { app, keyboard in
            #expect(!ContinuousDictation.isSwitchedOff(in: keyboard.database))
            for (value, isOff) in [("true", false), ("false", true), ("true", false)] {
                try app.database.setSettings([ContinuousDictation.enabledSetting: value])
                #expect(ContinuousDictation.isSwitchedOff(in: keyboard.database) == isOff)
            }
        }
    }

    @Test("A call just after Finish still gives the words to who asked")
    func callAfterFinish() async throws {
        try await withSides { app, keyboard in
            let id = try start(app, keyboard)
            #expect(keyboard.store.finish(id))
            app.store.end(id, .interrupted, saved: true)
            #expect(keyboard.store.claim(id) != nil)
        }
    }

    @Test("A cancel the app could not answer any more is still a cancel: nothing sends it unasked")
    func cancelledWhileTheAppWasGone() throws {
        for (seconds, kept) in [(7.0, true), (2.0, false)] {
            try withTwoSides { app, keyboard in
                let started = Date(timeIntervalSinceNow: -20)
                let id = try start(app, keyboard, seconds: seconds, at: started)
                #expect(try app.store.report(id, level: 0, seconds: seconds, now: started) == .recording)
                #expect(keyboard.store.cancel(id, now: started))
                #expect(keyboard.coordinator.rescueContinuousDictation(in: keyboard.store))
                #expect(keyboard.store.current == nil && keyboard.store.takeNews() == nil)
                #expect(keyboard.database.historyItem(id: id)?.state == (kept ? .cancelled : nil))
                #expect(keyboard.coordinator.automaticRetryItems().isEmpty)
            }
        }
    }

    @Test("A style picked in one app counts in the next, also when a call ends it")
    func styleTravels() throws {
        try withTwoSides { app, keyboard in
            let id = try start(app, keyboard)
            keyboard.store.setStyle("email", for: id)
            #expect(try app.store.report(id, level: 0, seconds: 1) == .recording)
            #expect(app.store.current?.styleID == "email")
            keyboard.store.setStyle(nil, for: id)
            #expect(app.store.current?.styleID == nil)
            keyboard.store.setStyle("email", for: id)
            app.store.end(id, .interrupted, saved: true)
            #expect(keyboard.store.takeNews()?.styleID == "email")
        }
    }

    @Test("An app that was closed mid-sentence loses nothing: the next keyboard saves the unfinished file")
    func appClosed() async throws {
        try await withSides { app, keyboard in
            let started = Date(timeIntervalSinceNow: -8)
            let id = try start(app, keyboard, seconds: 7, at: started)
            // The writer corrects the sizes only when it closes the file. This one never did.
            let url = app.coordinator.continuousRecording(id)
            var bytes = try Data(contentsOf: url)
            bytes.replaceSubrange(40..<44, with: Data(count: 4))
            try bytes.write(to: url)

            #expect(!keyboard.coordinator.rescueContinuousDictation(in: keyboard.store, now: started.addingTimeInterval(4)))
            #expect(keyboard.coordinator.rescueContinuousDictation(in: keyboard.store))
            #expect(!app.coordinator.rescueContinuousDictation(in: app.store, appStarted: true))
            let item = try #require(keyboard.database.historyItem(id: id))
            #expect(item.canRetry && item.source == .iPhoneKeyboard)
            #expect(abs(item.durationMS - 7_000) < 100)
            let news = try #require(keyboard.store.takeNews())
            #expect(news.ending == .appClosed && news.isSaved)
            // A late report from an app that was only stuck tells it to stop.
            #expect(try app.store.report(id, level: 0, seconds: 9) == nil)
            app.store.end(id, nil, saved: true)
            #expect(app.store.current == nil)
        }
    }

    @Test("A keyboard's own recording goes on after it hides, and the app opening does not end it")
    func handedOver() throws {
        try withTwoSides { app, keyboard in
            let id = "in-place"
            let began = Date(timeIntervalSinceNow: -30)
            try testWAV(seconds: 7).write(to: app.coordinator.continuousRecording(id))
            #expect(keyboard.store.register(id, styleID: "email", now: began.addingTimeInterval(-2)))
            #expect(!keyboard.store.register("second", styleID: nil))
            #expect(try keyboard.store.request() == nil) // The Dictate control starts no second one either.
            _ = try keyboard.store.report(id, level: 0.2, seconds: 2, now: began)
            keyboard.store.leave(id, now: began)
            #expect(keyboard.store.current?.byKeyboard == true && keyboard.store.current?.styleID == "email")

            // The numbers for the phone test: 25 seconds away, and sound for 5 of them.
            _ = try keyboard.store.report(id, level: 0.2, seconds: 7, now: began.addingTimeInterval(24))
            keyboard.store.watch(id, now: began.addingTimeInterval(25))
            keyboard.store.watch(id, now: began.addingTimeInterval(26))
            #expect(keyboard.store.hiddenSound == [HiddenSound(at: began, away: 25, sound: 5, ending: nil)])

            #expect(!app.coordinator.rescueContinuousDictation(in: app.store, appStarted: true, now: began.addingTimeInterval(28)))
            #expect(app.store.current?.phase == .recording)

            // It hides again, and iOS ends the keyboard's process: the speech up to then is saved and offered.
            keyboard.store.leave(id, now: began.addingTimeInterval(28))
            #expect(app.coordinator.rescueContinuousDictation(in: app.store))
            let news = try #require(keyboard.store.takeNews())
            #expect(news.id == id && news.ending == .iPhoneStopped && news.isSaved)
            #expect(app.store.hiddenSound.last?.ending == .iPhoneStopped && app.store.hiddenSound.last?.sound == 0)
        }
    }

    @Test("Cancelled in the last moment, before or after it was closed: nothing sends it")
    func cancelledLate() throws {
        for closedFirst in [false, true] {
            try withTwoSides { app, keyboard in
                let id = try start(app, keyboard)
                #expect(keyboard.store.finish(id))
                if !closedFirst { #expect(keyboard.store.cancel(id)) }
                #expect(try app.coordinator.keepContinuousDictation(id))
                #expect(app.store.end(id, nil, saved: true) == !closedFirst)
                if closedFirst {
                    #expect(!keyboard.store.cancel(id))
                    #expect(keyboard.store.claim(id) != nil)
                }
                keyboard.coordinator.dropContinuousDictation(id, seconds: 4, styleID: nil)
                #expect(keyboard.store.current == nil && keyboard.store.takeNews() == nil)
                #expect(keyboard.database.historyItem(id: id)?.state == .cancelled)
                #expect(app.coordinator.automaticRetryItems().isEmpty)
            }
        }
    }

    @Test("The app does not replace a keyboard's recording that began while it was getting ready")
    func noOverwrite() throws {
        try withTwoSides { app, keyboard in
            _ = try keyboard.store.request()
            let request = try #require(app.store.takeRequest())
            #expect(keyboard.store.register("in-place", styleID: nil))
            #expect(throws: ContinuousDictationStore.StoreError.self) { try app.store.begin(request) }
            #expect(app.store.current?.id == "in-place")
        }
    }

    @Test("What the app records leaves no numbers about hidden keyboards")
    func appLeavesNoNumbers() throws {
        try withTwoSides { app, keyboard in
            let id = try start(app, keyboard)
            keyboard.store.leave(id)
            keyboard.store.watch(id)
            app.store.end(id, .limit, saved: true)
            #expect(app.store.hiddenSound.isEmpty)
        }
    }

    @Test("The app opening again saves its old recording at once")
    func appStartsAgain() async throws {
        try await withSides { app, keyboard in
            let id = try start(app, keyboard)
            #expect(!app.coordinator.rescueContinuousDictation(in: app.store))
            #expect(app.coordinator.rescueContinuousDictation(in: app.store, appStarted: true))
            #expect(app.database.historyItem(id: id)?.canRetry == true)
            #expect(try keyboard.store.request() != nil)
        }
    }

    @Test("Without a network the recording stays, and Retry works when it is back")
    func offline() async throws {
        let network = Counter()
        try await withSides(reply: { _ in
            if network.isOff { throw URLError(.notConnectedToInternet) }
            return HTTPResponse(statusCode: 200, data: Self.words)
        }) { app, keyboard in
            let id = try start(app, keyboard)
            #expect(keyboard.store.finish(id))
            #expect(try app.coordinator.keepContinuousDictation(id))
            app.store.end(id, nil, saved: true, seconds: 4)
            let taken = try #require(keyboard.store.claim(id))
            await #expect(throws: (any Error).self) { _ = try await transcribe(taken, on: keyboard) }
            #expect(keyboard.database.historyItem(id: id)?.canRetry == true)
            #expect(FileManager.default.fileExists(atPath: app.coordinator.continuousRecording(id).path))
            network.isOff = false
            #expect(try await keyboard.coordinator.retryFailedItem(id: id).text.contains("lue notebook"))
        }
    }

    @Test("Old news is dropped, and too little audio is not called saved")
    func quietEndings() async throws {
        try await withSides { app, keyboard in
            let id = try start(app, keyboard, seconds: 0.2)
            #expect(try !app.coordinator.keepContinuousDictation(id))
            app.store.end(id, .noSpeech, saved: false)
            #expect(keyboard.store.takeNews(now: Date(timeIntervalSinceNow: 3600)) == nil)
            #expect(keyboard.store.current == nil)
            #expect(ContinuousDictation.Ending.noSpeech.message(saved: false).contains("Saved") == false)
        }
    }

    @Test("The longest dictation fits the time the keyboard waits for its words")
    func limitFits() {
        #expect(DictationCoordinator.timeLimit(durationMS: Int(ContinuousDictation.maxSeconds * 1000)) < 120)
        #expect(ContinuousDictation.maxSeconds < FlowDatabase.orphanRecordingGrace)
        // The warning leaves time to finish, and names the right minute.
        #expect(ContinuousDictation.endsSoon(byKeyboard: false) == "Ends at 5:00")
        #expect(ContinuousDictation.endsSoon(byKeyboard: true) == "Ends at 3:54")
        #expect(ContinuousDictation.isNearEnd(270, byKeyboard: false) && !ContinuousDictation.isNearEnd(269, byKeyboard: false))
        #expect(ContinuousDictation.isNearEnd(204, byKeyboard: true) && !ContinuousDictation.isNearEnd(203, byKeyboard: true))
    }

    @Test("The shared file holds no words")
    func noWords() async throws {
        try await withSides { app, keyboard in
            let id = try start(app, keyboard)
            _ = try app.store.report(id, level: 0.2, seconds: 1)
            let data = try JSONEncoder().encode(app.store.current)
            let keys = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any]).keys
            #expect(Set(keys).isSubset(of: ["id", "phase", "changedAt", "seenAt", "styleID", "level", "seconds",
                                            "ending", "isSaved", "isComplete", "byKeyboard", "away"]))
        }
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var off = true
        var isOff: Bool {
            get { lock.withLock { off } }
            set { lock.withLock { off = newValue } }
        }
    }
}

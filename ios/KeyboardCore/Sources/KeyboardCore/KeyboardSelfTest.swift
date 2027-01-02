#if DEBUG && os(iOS)
import PersonalFlowContracts
import SwiftUI
import UIKit

/// Exercises the mounted keyboard against a real text view. Only the provider is stubbed.
@MainActor
public enum KeyboardSelfTest {
    /// iOS keeps the view of each keyboard it lets go. Nothing of the keyboard may stay in it.
    private static func leavesNothing(in parent: UIViewController, target: Field, coordinator: DictationCoordinator,
                                      waitFor: @MainActor (() -> Bool) async -> Bool) async -> Bool {
        let kept = UIInputView(frame: CGRect(x: 0, y: 240, width: parent.view.bounds.width, height: 260), inputViewStyle: .keyboard)
        parent.view.addSubview(kept)
        defer { kept.removeFromSuperview() }
        let empty = kept.subviews.count
        weak var old: KeyboardDictation?
        func open() async -> Bool {
            let dictation = KeyboardDictation(testing: coordinator, target: target)
            old = dictation
            dictation.attachMicHost(kept)
            let keyboard = KeyboardHost(KeyboardRootView(dictation: dictation, target: target))
            keyboard.controller.view.frame = kept.bounds
            kept.addSubview(keyboard.controller.view)
            try? await Task.sleep(for: .milliseconds(500))
            return withExtendedLifetime(keyboard) { kept.subviews.count == empty + 2 }
        }
        let opened = await open()
        return await waitFor { old == nil && kept.subviews.count == empty } && opened
    }

    // Only the mounted synthetic-field exercise subscribes to this callback.
    static var inspectWords: (([String]) -> Void)?

    /// The app's side is played here with its own store, as the app is another process. No microphone is used.
    private static func continuousChecks(_ input: KeyboardDictation, target: Field, database: FlowDatabase,
                                         coordinator: DictationCoordinator,
                                         waitFor: @MainActor (() -> Bool) async -> Bool) async -> [String: Bool] {
        var checks: [String: Bool] = [:]
        let app = ContinuousDictationStore(database: database)
        let text = target.field.text ?? "", cursor = target.field.selectedRange
        func start() -> String? {
            input.requestContinuousDictation()
            guard let request = app.takeRequest(), (try? app.begin(request)) != nil else { return nil }
            try? toneWAV(seconds: 2).write(to: coordinator.continuousRecording(request.id))
            _ = try? app.report(request.id, level: 0.5, seconds: 2)
            return request.id
        }
        /// As when the keyboard opens: its page is ready before anybody taps the mic.
        func showAgain() async {
            input.refreshFromHost()
            try? await Task.sleep(for: .milliseconds(800))
        }
        func save(_ id: String, _ ending: ContinuousDictation.Ending?) {
            let saved = (try? coordinator.keepContinuousDictation(id)) ?? false
            app.end(id, ending, saved: saved, seconds: 2)
        }
        defer {
            try? database.setSettings([ContinuousDictation.enabledSetting: "false"])
            input.refreshFromHost()
        }

        input.refreshFromHost()
        input.requestContinuousDictation()
        checks["continuousOffByDefault"] = !input.isContinuous && app.current == nil
        try? database.setSettings([ContinuousDictation.enabledSetting: "true"])
        input.refreshFromHost()

        guard let id = start() else { checks["continuousStarts"] = false; return checks }
        let shown = await waitFor { input.phase == .recording }
        checks["continuousStarts"] = shown && input.isMicrophoneReady && input.recordedSeconds == 2 && input.inputLevel == 0.5
        // The person changes apps: the keyboard goes and comes back, and the recording does not notice.
        input.keyboardDidHide()
        let goesOn = input.phase == .warmIdle && app.current?.phase == .recording
        input.refreshFromHost()
        checks["continuousSurvivesAppChange"] = goesOn && input.phase == .recording && input.continuousID == id

        target.moveCursor(by: text.count)
        input.stopDictation()
        let asked = app.current?.phase == .finishing && input.phase == .processing
        save(id, nil)
        let typed = await waitFor { input.phase == .warmIdle }
        let once = (target.field.text ?? "").components(separatedBy: "blue notebook").count
            == text.components(separatedBy: "blue notebook").count + 1
        try? await Task.sleep(for: .milliseconds(700))
        checks["continuousTypedOnce"] = asked && typed && once && app.current == nil && input.phase == .warmIdle

        // Finished in one field, but the cursor has moved: the words wait for a tap.
        if let moved = start(), await waitFor({ input.phase == .recording }) {
            let before = target.field.text
            input.stopDictation()
            target.moveCursor(by: -1)
            save(moved, nil)
            checks["continuousWaitsAfterMove"] = await waitFor {
                if case .ready(let result) = input.phase { !result.mayAutoInsert } else { false }
            } && target.field.text == before
            input.dismissResult()
        }
        // A call ends it: nothing is typed, and Retry has the recording.
        if let called = start(), await waitFor({ input.phase == .recording }) {
            let before = target.field.text
            save(called, .interrupted)
            checks["continuousCallIsSaved"] = await waitFor {
                if case .failed(let failure) = input.phase { failure.retryID == called } else { false }
            } && target.field.text == before
            input.clearFailure()
        }
        if let cancelled = start(), await waitFor({ input.phase == .recording }) {
            input.cancelDictation()
            checks["continuousCancel"] = app.current?.id == cancelled && app.current?.phase == .cancelling
                && input.phase == .warmIdle
            app.drop(cancelled)
        }
        // Finish is tapped, and iOS lets the keyboard go before the app has closed the recording.
        input.keyboardDidHide()
        if let left = start() {
            weak var gone: KeyboardDictation?
            func finishAndGo() -> Bool {
                let keyboard = KeyboardDictation(testing: coordinator, target: target)
                gone = keyboard
                keyboard.refreshFromHost()
                keyboard.stopDictation()
                keyboard.keyboardDidHide()
                return keyboard.phase == .processing && app.current?.phase == .finishing
            }
            let asked = finishAndGo()
            try? await Task.sleep(for: .milliseconds(300))
            save(left, nil)
            let written = await waitFor { database.historyItem(id: left)?.state == .delivered }
            checks["continuousOutlivesKeyboard"] = await waitFor { gone == nil } && asked && written && app.current == nil
        }
        input.refreshFromHost()
        // The keyboard records by itself, hides, and another app's keyboard takes over.
        target.moveCursor(by: target.field.text.count)
        input.startDictation()
        checks["inPlaceStarts"] = await waitFor { input.isMicrophoneReady || !input.phase.isBusy } && input.isMicrophoneReady
            && input.continuousID == nil && app.current?.byKeyboard == true
        try? await Task.sleep(for: .milliseconds(700))
        input.keyboardDidHide()
        let handed = app.current
        checks["inPlaceOutlivesKeyboard"] = input.phase == .warmIdle && handed?.phase == .recording && handed?.byKeyboard == true
        try? await Task.sleep(for: .milliseconds(1_200)) // No keyboard is on screen.
        let next = KeyboardDictation(testing: coordinator, target: target)
        let nextHost = UIView(frame: CGRect(x: 0, y: 0, width: 4, height: 4))
        target.field.superview?.addSubview(nextHost)
        next.attachMicHost(nextHost)
        next.refreshFromHost()
        checks["inPlaceNextKeyboard"] = next.phase == .recording && next.continuousID == handed?.id && next.recordedSeconds > 1.5
        // Nearly all of the time away brought sound.
        let heard = app.hiddenSound.last
        checks["inPlaceNumbers"] = heard.map { $0.away > 1 && $0.sound > $0.away * 0.7 && $0.ending == nil } ?? false
        try? await Task.sleep(for: .milliseconds(400))
        next.stopDictation()
        checks["inPlaceFinishes"] = await waitFor {
            if case .ready(let result) = next.phase { result.mayAutoInsert && result.text.contains("lue notebook") } else { false }
        } && app.current == nil && HiddenCapture.live == nil
            && handed.map { FileManager.default.fileExists(atPath: coordinator.continuousRecording($0.id).path) } == true
        next.cancelDictation()
        next.keyboardDidHide() // Or it goes on watching, and takes the news the checks below look for.
        nextHost.removeFromSuperview()

        // Cancelled by the same keyboard after it was away: the microphone is let go and nothing is offered.
        await showAgain()
        input.startDictation()
        checks["inPlaceCancel"] = false
        if await waitFor({ input.isMicrophoneReady || !input.phase.isBusy }), input.isMicrophoneReady {
            input.keyboardDidHide()
            input.refreshFromHost()
            let back = input.phase == .recording && input.continuousID != nil
            input.cancelDictation()
            checks["inPlaceCancel"] = await waitFor { HiddenCapture.live == nil } && back && app.current == nil && input.phase == .warmIdle
        }
        // From 3 seconds on it stays in Today, and the keyboard offers it once it is saved there.
        await showAgain()
        input.startDictation()
        checks["inPlaceCancelKeeps"] = false
        if await waitFor({ input.isMicrophoneReady || !input.phase.isBusy }), input.isMicrophoneReady, let own = app.current?.id {
            try? await Task.sleep(for: .milliseconds(4_000))
            input.keyboardDidHide()
            input.refreshFromHost()
            try? await Task.sleep(for: .milliseconds(500))
            let shown = input.continuousID == own
            input.cancelKeepingRecording()
            checks["inPlaceCancelKeeps"] = await waitFor {
                if case .failed(let failure) = input.phase { failure.retryID == own } else { false }
            } && shown && app.current == nil && database.historyItem(id: own)?.needsRetry == false
            input.clearFailure()
        }
        // The Dictate control ends the keyboard's own recording, which is saved and offered.
        await showAgain()
        input.startDictation()
        checks["inPlaceControl"] = false
        if await waitFor({ input.isMicrophoneReady || !input.phase.isBusy }), input.isMicrophoneReady, let own = app.current?.id {
            try? await Task.sleep(for: .milliseconds(1_000))
            let asked = app.finish(own)
            checks["inPlaceControl"] = await waitFor {
                if case .failed(let failure) = input.phase { failure.retryID == own } else { false }
            } && asked && app.current == nil
            input.clearFailure()
        }
        // Switched off while no keyboard shows it: the microphone goes off, and nothing is typed.
        await showAgain()
        input.startDictation()
        checks["inPlaceSwitchOff"] = false
        if await waitFor({ input.isMicrophoneReady || !input.phase.isBusy }), input.isMicrophoneReady, let own = app.current?.id {
            try? await Task.sleep(for: .milliseconds(1_000))
            let typed = target.field.text
            input.keyboardDidHide()
            try? await Task.sleep(for: .milliseconds(300)) // It has looked at the switch once and goes on.
            let wentOn = HiddenCapture.live != nil
            try? database.setSettings([ContinuousDictation.enabledSetting: "false"])
            let stopped = await waitFor { HiddenCapture.live == nil }
            checks["inPlaceSwitchOff"] = wentOn && stopped && app.current?.phase == .ended && target.field.text == typed
                && database.historyItem(id: own)?.canRetry == true
            try? database.setSettings([ContinuousDictation.enabledSetting: "true"])
            await showAgain()
            input.clearFailure()
        }
        // Only zeros from the microphone: the app is offered.
        input.testTone(0)
        input.startDictation()
        // Up to 4 seconds each: the page loads and starts, and then 3 seconds of zeros.
        _ = await waitFor { !input.phase.isBusy }
        checks["inPlaceNoSound"] = await waitFor { !input.phase.isBusy } && input.phase == .failed(.noSoundHere)
        input.testTone(440)
        input.clearFailure()

        // The checks after these go on where the cursor was.
        target.field.text = text
        target.field.selectedRange = cursor
        target.documentRevision += 1
        input.hostFieldDidChange()
        return checks
    }

    private static func toneWAV(seconds: Int) -> Data {
        var data = WebMicRecorder.wavHeader(dataBytes: seconds * 32_000)
        for frame in 0..<(seconds * 16_000) {
            withUnsafeBytes(of: Int16(sin(Double(frame) * 0.17) * 9_000).littleEndian) { data.append(contentsOf: $0) }
        }
        return data
    }

    /// How many of these made-up slips the keyboard offers, and how many it corrects.
    public static func spellingReference() -> [String: Int] {
        let probes = [("ssyill", "still"), ("wrold", "world"), ("recieving", "receiving"),
                      ("keyboardswork", "keyboards work"), ("leaveearly", "leave early"),
                      ("sendthefile", "send the file"), ("calltomorow", "call tomorrow"),
                      ("talkaftrlunch", "talk after lunch"), ("thankyuo", "thank you")]
        let spelling = TypingSpelling()
        let id = UUID()
        var ranked = 0, committed = 0
        for (word, intended) in probes {
            let doc = KeyboardDocument(id: id, revision: 1, before: word, after: "", hasSelection: false)
            let result = spelling.ranking(for: word, before: word, document: doc,
                                          automaticInitial: false, evidence: [],
                                          privateTyping: false, protected: [])
            if result?.words.prefix(3).contains(intended) == true { ranked += 1 }
            if result?.confident == true && result?.words.first == intended { committed += 1 }
        }
        return ["fixtures": probes.count, "personalFlowTopThree": ranked, "personalFlowConfident": committed]
    }

    /// What the last run measured: times in whole microseconds, and how many keys the typed paragraph
    /// has. Numbers to compare before and after a change, not limits: the only timing rule is
    /// `warmSwipeUnder100ms`. A time of -1 was not measured.
    public private(set) static var measured: [String: Int] = [:]

    public static func run(in view: UIView) async -> [String: Bool] {
        var checks: [String: Bool] = [:]
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        guard let db = try? FlowDatabase(rootDirectory: root),
              let parent = (view as? UIWindow)?.rootViewController else { return checks }
        let config = CloudConfig(openAIKey: "fixture", realtimeStreamingEnabled: false)
        let offline = OfflineTranscript()
        let coordinator = DictationCoordinator(database: db, vault: KeychainVault(readOnly: config),
                                               transport: offline)
        let defaults = UserDefaults.standard
        let keys = [LearnedVocabulary.storageKey, "smartPunctuation", "continueLists",
                    "swipeTypingEnabled", "phraseSuggestions", "learnFrequentWords", CorrectionPreferences.storageKey, "learnFromUndo",
                    SwipeCalibration.defaultsKey, "adaptiveSwipe", "learnAccepted", "privateTyping",
                    "automaticCorrection", "keyboardAlignment", "predictWords", KeyboardArrangement.splitKey]
        let saved = keys.map { defaults.object(forKey: $0) }
        keys.forEach { defaults.removeObject(forKey: $0) }
        defer { for (key, value) in zip(keys, saved) { defaults.set(value, forKey: key) } }
        let priorLearning = defaults.object(forKey: "learnSwipeCorrections")
        let priorPairs = defaults.object(forKey: SwipeLearning.defaultsKey)
        defaults.set(false, forKey: "learnSwipeCorrections")
        defaults.removeObject(forKey: SwipeLearning.defaultsKey)
        defer {
            defaults.set(priorLearning, forKey: "learnSwipeCorrections")
            defaults.set(priorPairs, forKey: SwipeLearning.defaultsKey)
        }
        let proxy = ProxyFixture()
        let emptyID = KeyboardField.liveDocumentID(proxy)
        let id = UUID()
        proxy.documentIdentifier = id as NSUUID
        let liveID = KeyboardField.liveDocumentID(proxy)
        proxy.documentIdentifier = nil
        checks["detachedProxy"] = emptyID == nil && liveID == id && KeyboardField.liveDocumentID(proxy) == nil
        let target = Field()
        let input = KeyboardDictation(testing: coordinator, target: target)
        target.onHostChange = { [weak input] in input?.hostFieldDidChange() }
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

        /// The host reports that its text changed under the keyboard.
        func hostChanged() {
            target.documentRevision += 1
            input.hostFieldDidChange()
        }
        func clearField() {
            target.field.text = ""
            hostChanged()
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
        let registration = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]]
        let schemes = (registration ?? []).flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
        checks["keyboardAppScheme"] = schemes.contains(KeyboardAppRoute.scheme)
        input.appLaunch.requested(fullAccess: true, delay: .milliseconds(10))
        input.keyboardDidHide()
        try? await Task.sleep(for: .milliseconds(60))
        checks["appLaunchDismissal"] = input.appLaunch.hint == nil
        input.appLaunch.requested(fullAccess: false, delay: .milliseconds(10))
        checks["appLaunchHint"] = await waitFor { input.appLaunch.hint != nil }
        input.appLaunch.reset()
        try? await Task.sleep(for: .milliseconds(120))
        preview("letters")
        // Mounted, synthetic selections use the same action methods as the visible buttons.
        func selectMessage(_ text: String) async {
            target.field.text = text
            target.field.selectedRange = NSRange(location: 0, length: text.utf16.count)
            hostChanged()
            try? await Task.sleep(for: .milliseconds(150))
        }
        /// What the lines of the wand's menu do: Clean up at once, a style shown first, one Undo, and the dictation style.
        /// The menu itself is the system's and is opened by hand (docs/CHECKLISTS.md).
        func checkWand() async {
            let words = "hello  team,teh hall opens at 7:30 PM", clean = "Hello team, the hall opens at 7:30 PM."
            let written = "Good morning team. The hall opens at 7:30 PM."
            offline.rewrite = written
            await selectMessage(words)
            input.testAction = .quickClean
            _ = await waitFor { target.field.text == clean }
            hostChanged()
            try? await Task.sleep(for: .milliseconds(200))
            preview("wand")
            let sentNothing = offline.sent.isEmpty
            input.testAction = .chooseStyle("work")
            let asked = await waitFor { offline.sent.count == 1 }
            try? await Task.sleep(for: .milliseconds(350))
            preview("wand-preview")
            // Shown first. The field still holds the cleaned words.
            checks["styleAfterClean"] = sentNothing && asked && target.field.text == clean
            checks["styleFromOwnWords"] = offline.sent.last?.contains("Hello team, teh hall") == true
            input.testAction = .applyPreview
            checks["styleReplaces"] = await waitFor { target.field.text == written }
            input.testAction = .undoMessage
            checks["styleUndo"] = await waitFor { target.field.text == words }

            // Without Clean up first, on text that was clean already.
            offline.sent = []
            offline.rewrite = "The hall will open at noon."
            await selectMessage("The hall opens at noon.")
            input.testAction = .quickClean
            try? await Task.sleep(for: .milliseconds(400))
            input.testAction = .chooseStyle("work")
            let offered = await waitFor { offline.sent.count == 1 }
            try? await Task.sleep(for: .milliseconds(300))
            checks["styleOnCleanText"] = offered && target.field.text == "The hall opens at noon."
            // The text changed under the preview, so it no longer replaces anything.
            await selectMessage("Another text.")
            input.testAction = .applyPreview
            try? await Task.sleep(for: .milliseconds(150))
            input.testAction = .chooseStyle("work")
            try? await Task.sleep(for: .milliseconds(300))
            checks["styleChangeSafe"] = target.field.text == "Another text." && offline.sent.count == 1
            input.testAction = .closeEditor
            try? await Task.sleep(for: .milliseconds(100))

            // The dictation style is a setting. It leaves the text alone and sends nothing.
            offline.sent = []
            await selectMessage(words)
            let style = input.defaultStyleID
            input.testAction = .pickStyle("email")
            let picked = await waitFor { input.defaultStyleID == "email" && db.defaultStyleID(for: .keyboard) == "email" }
            checks["wandDictationStyle"] = picked && offline.sent.isEmpty && target.field.text == words
            input.testAction = .pickStyle(style)
            _ = await waitFor { input.defaultStyleID == style }

            defaults.set(true, forKey: "privateTyping")
            try? await Task.sleep(for: .milliseconds(150))
            await selectMessage(words)
            input.testAction = .quickClean
            let cleaned = await waitFor { target.field.text == clean }
            input.testAction = .chooseStyle("work")
            try? await Task.sleep(for: .milliseconds(300))
            checks["stylePrivateBlocked"] = cleaned && offline.sent.isEmpty && target.field.text == clean
            defaults.set(false, forKey: "privateTyping")
            input.testAction = .closeEditor
            try? await Task.sleep(for: .milliseconds(150))
        }
        let draft = "hello  team,we meet at 7:30 PM.please bring notes"
        await selectMessage(draft)
        preview("quick-edit")
        input.testAction = .quickClean
        checks["cleanSelection"] = await waitFor { target.field.text == "Hello team, we meet at 7:30 PM. Please bring notes." }
        input.testAction = .undoMessage
        checks["undoMessage"] = await waitFor { target.field.text == draft }
        await selectMessage("Call Sam; Buy milk; Pack bags")
        input.testAction = .showSettings
        try? await Task.sleep(for: .milliseconds(200))
        preview("format")
        input.testAction = .chooseFormat(.numbered)
        checks["formatSelection"] = await waitFor { target.field.text == "1. Call Sam\n2. Buy milk\n3. Pack bags" }
        input.testAction = .undoMessage
        _ = await waitFor { target.field.text == "Call Sam; Buy milk; Pack bags" }
        // A long selection needs a preview. Keep the heading out of the
        // numbering even when recognition left only the last ordinal.
        let update = "Here’s a list of workshop updates. The lights are ready for the opening session in the main hall. The tables are clean and the chairs are in place Third, signs are posted at both doors."
        let numbered = """
        Here’s a list of workshop updates:
        1. The lights are ready for the opening session in the main hall
        2. The tables are clean and the chairs are in place
        3. Signs are posted at both doors
        """
        await selectMessage(update)
        input.testAction = .chooseFormat(.numbered)
        try? await Task.sleep(for: .milliseconds(500))
        let heldUpdate = target.field.text == update
        preview("list-preview")
        input.testAction = .applyPreview
        checks["listPreview"] = await waitFor { target.field.text == numbered } && heldUpdate
        // Long edits can be restored only over the exact selected replacement.
        if target.field.text == numbered { target.select(last: numbered.utf16.count) }
        input.testAction = .undoMessage
        checks["listUndo"] = await waitFor { target.field.text == update }
        await checkWand()
        let lengthy = String(repeating: "Bring the blue notebook. ", count: 8) + "Meet  outside."
        await selectMessage(lengthy)
        input.testAction = .quickClean
        try? await Task.sleep(for: .milliseconds(450))
        let heldLong = target.field.text == lengthy
        preview("edit-preview")
        input.testAction = .applyPreview
        let replacedLong = await waitFor { target.field.text == lengthy.replacingOccurrences(of: "Meet  ", with: "Meet ") }
        checks["longEditPreview"] = heldLong && replacedLong
        input.testAction = .clearTest
        try? await Task.sleep(for: .milliseconds(100))
        await selectMessage(lengthy)
        input.testAction = .quickClean
        try? await Task.sleep(for: .milliseconds(450))
        await selectMessage("New selection")
        input.testAction = .applyPreview
        try? await Task.sleep(for: .milliseconds(160))
        checks["editChangeSafe"] = target.field.text == "New selection"
        input.testAction = .closeEditor
        try? await Task.sleep(for: .milliseconds(120))
        target.field.text = ""
        target.documentRevision += 1
        input.testAction = .clearTest
        try? await Task.sleep(for: .milliseconds(120))

        // Run through the real mounted suggestion bar, including the system
        // completion path, with a synthetic word in the profile database.
        var visibleWords = [String]()
        inspectWords = { visibleWords = $0 }
        try? db.saveLibraryWord("Alderwick")
        input.refreshSwipeWords(enabled: true)
        target.field.text = "a"
        hostChanged()
        checks["ordinarySingleLetter"] = await waitFor {
            visibleWords.map { $0.lowercased() } == ["and", "are"]
        }
        preview("single-letter")
        target.field.text = "alde"
        hostChanged()
        checks["specificPersonalPrefix"] = await waitFor { visibleWords.contains("Alderwick") }
        preview("specific-prefix")
        inspectWords = nil
        if let entry = db.listVocabulary().first(where: { $0.correct == "Alderwick" }) {
            try? db.removeLibraryEntry(entry)
        }
        input.refreshSwipeWords(enabled: true)
        checks["removedPersonalWord"] = !input.protectedWords.contains("alderwick")
        // Exercise the real symbol-key path with a temporary database and literal case.
        try? db.upsertSnippet(SnippetEntry(trigger: "ab", expansion: "Synthetic expansion"))
        input.setTypedSnippetsEnabled(true)
        clearField()
        try? await Task.sleep(for: .milliseconds(100))
        input.testAction = .typeSnippet
        let typedLiteral = await waitFor { target.field.text == ";Ab" }
        input.testAction = .typeSpace
        let expanded = await waitFor { target.field.text == "Synthetic expansion " }
        checks["typedSnippet"] = typedLiteral && expanded
        input.testAction = .undoReplacement
        checks["snippetLiteralUndo"] = await waitFor { target.field.text == ";Ab " }

        // A pasted token and a token from a different field must remain literal.
        target.field.text = ";Ab"
        target.field.selectedRange = NSRange(location: 3, length: 0)
        hostChanged()
        try? await Task.sleep(for: .milliseconds(100))
        input.testAction = .typeSpace
        checks["pastedSnippetUntouched"] = await waitFor { target.field.text == ";Ab " }
        clearField()
        input.testAction = .typeSnippet
        _ = await waitFor { target.field.text == ";Ab" }
        target.documentID = UUID()
        hostChanged()
        try? await Task.sleep(for: .milliseconds(100))
        input.testAction = .typeSpace
        checks["snippetFieldChangeSafe"] = await waitFor { target.field.text == ";Ab " }

        defaults.set(true, forKey: "privateTyping")
        try? await Task.sleep(for: .milliseconds(150))
        clearField()
        input.testAction = .typeSnippet
        _ = await waitFor { target.field.text == ";Ab" }
        input.testAction = .typeSpace
        checks["privateSnippetBlocked"] = await waitFor { target.field.text == ";Ab " }
        defaults.set(false, forKey: "privateTyping")
        target.field.text = ""
        target.field.isSecureTextEntry = true
        hostChanged()
        try? await Task.sleep(for: .milliseconds(150))
        input.testAction = .typeSnippet
        _ = await waitFor { target.field.text == ";Ab" }
        input.testAction = .typeSpace
        checks["secureSnippetBlocked"] = await waitFor { target.field.text == ";Ab " }
        target.field.isSecureTextEntry = false
        clearField()
        try? await Task.sleep(for: .milliseconds(100))

        // Undo must never delete in a different document.
        clearField()
        input.testAction = .typeSnippet
        _ = await waitFor { target.field.text == ";Ab" }
        input.testAction = .typeSpace
        _ = await waitFor { target.field.text == "Synthetic expansion " }
        target.documentID = UUID()
        hostChanged()
        input.testAction = .undoReplacement
        try? await Task.sleep(for: .milliseconds(120))
        checks["snippetUndoFieldSafe"] = target.field.text == "Synthetic expansion "
        input.setTypedSnippetsEnabled(false)
        try? db.upsertSnippet(SnippetEntry(trigger: "brb", expansion: "Be right back", quickText: true))
        clearField()
        input.testAction = .typeQuickText
        let quickTyped = await waitFor { target.field.text == "BrB" }
        input.testAction = .typeSpace
        let quickExpanded = await waitFor { target.field.text == "Be right back " }
        checks["quickTextSpace"] = quickTyped && quickExpanded
        input.testAction = .undoReplacement
        checks["quickTextUndo"] = await waitFor { target.field.text == "BrB " }

        clearField()
        input.testAction = .typeQuickText
        _ = await waitFor { target.field.text == "BrB" }
        input.testAction = .typePeriod
        checks["quickTextPunctuation"] = await waitFor { target.field.text == "Be right back." }

        target.field.text = "BrB"
        target.field.selectedRange = NSRange(location: 3, length: 0)
        hostChanged()
        try? await Task.sleep(for: .milliseconds(100))
        input.testAction = .typeSpace
        checks["quickTextPasteBlocked"] = await waitFor { target.field.text == "BrB " }

        clearField()
        input.testAction = .typeQuickText
        _ = await waitFor { target.field.text == "BrB" }
        target.documentID = UUID()
        hostChanged()
        input.testAction = .typeSpace
        checks["quickTextFieldBlocked"] = await waitFor { target.field.text == "BrB " }

        input.setTypedSnippetsEnabled(false)
        clearField()
        try? await Task.sleep(for: .milliseconds(200))
        input.testAction = .showSettings
        try? await Task.sleep(for: .milliseconds(200))
        preview("settings")
        input.appLaunch.requested(fullAccess: false, delay: .milliseconds(10))
        try? await Task.sleep(for: .milliseconds(140))
        preview("launch-help")
        input.appLaunch.reset()
        input.testAction = .closeSettings
        try? await Task.sleep(for: .milliseconds(180))
        input.testAction = .typeThank
        checks["predictionInput"] = await waitFor { target.field.text == "Thank " }
        try? await Task.sleep(for: .milliseconds(150))
        preview("predictions")
        input.testAction = .chooseYou
        checks["predictionInsert"] = await waitFor { target.field.text == "Thank you " }
        clearField()
        input.testAction = .numbers
        try? await Task.sleep(for: .milliseconds(180))
        preview("numbers")
        input.testAction = .typeDigits
        checks["digits"] = await waitFor { target.field.text == "123" }
        clearField()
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
        target.field.autocorrectionType = .no
        checks["autocorrectionOffSwipe"] = !target.allowsSpellingCorrections && target.allowsSwipeTyping
        // These near-edge swipes include five close decisions where build 9
        // showed the correct word in the bar, then lost it on the next lift.
        let sentence = "hello world good morning thank you for the message how are you doing today swiping works then it misses few words"
        var expected = ""
        var allInserted = true
        for word in sentence.split(separator: " ").map(String.init) {
            let routed = replaySwipe(word, in: host.view, offset: CGPoint(x: 0.30, y: 0.23))
            expected += expected.isEmpty ? "Hello" : " " + word
            if !routed || target.field.text != expected { allInserted = false }
            try? await Task.sleep(for: .milliseconds(45))
        }
        checks["continuousSwipes"] = allInserted && target.field.text == expected

        // A correction replaces only the last word. The next swipe inserts once on lift.
        // Drive callbacks explicitly from here. Otherwise an echo from changing
        // "hello" to "help" can acknowledge "world" in the middle of the lag test.
        target.echoes = 0
        _ = replaySwipe("hello", in: host.view, offset: CGPoint(x: 0.30, y: 0.23))
        hostChanged()
        input.testAction = .correctLastSwipe
        checks["swipeCorrection"] = await waitFor { target.field.text == expected + " help" }
        let swipedAfterChoice = replaySwipe("world", in: host.view)
        checks["swipeAfterChoice"] = await waitFor { target.field.text == expected + " help world" } && swipedAfterChoice
        try? await Task.sleep(for: .milliseconds(120))
        // Some hosts acknowledge the prior edit after the next touch begins.
        // Reproduce a lagging proxy, then a revision-only host refresh.
        let afterChoice = expected + " help world"
        target.laggingBefore = expected + " help"
        let caughtUp = replaySwipe("thank", in: host.view, beforeLift: {
            target.laggingBefore = nil
            hostChanged()
        })
        checks["delayedSwipeContext"] = caughtUp && target.field.text == afterChoice + " thank"
        try? await Task.sleep(for: .milliseconds(45))
        let refreshed = replaySwipe("you", in: host.view, beforeLift: {
            hostChanged()
        })
        checks["refreshedSwipe"] = refreshed && target.field.text == afterChoice + " thank you"
        // The host can still expose the pre-insertion context even on lift.
        target.laggingBefore = afterChoice + " thank"
        let trailing = replaySwipe("world", in: host.view)
        let heldForHost = target.field.text == afterChoice + " thank you"
        try? await Task.sleep(for: .milliseconds(22))
        target.laggingBefore = nil
        checks["postLiftContext"] = await waitFor { target.field.text == afterChoice + " thank you world" }
            && trailing && heldForHost
        // A slow host keeps the word as tappable alternatives. No late
        // automatic insertion or false "No match" should occur on timeout.
        target.laggingBefore = afterChoice + " thank you"
        _ = replaySwipe("good", in: host.view)
        try? await Task.sleep(for: .milliseconds(260))
        let heldAfterTimeout = target.field.text == afterChoice + " thank you world"
        target.laggingBefore = nil
        hostChanged()
        try? await Task.sleep(for: .milliseconds(80))
        input.testAction = .acceptFirstSwipe
        checks["lateTapChoice"] = await waitFor { target.field.text == afterChoice + " thank you world good" }
            && heldAfterTimeout
        let unchanged = target.field.text
        target.laggingBefore = afterChoice + " thank you world"
        _ = replaySwipe("hello", in: host.view)
        target.laggingBefore = nil
        target.moveCursor(by: -1)
        try? await Task.sleep(for: .milliseconds(150))
        checks["postLiftCursorSafe"] = target.field.text == unchanged
        target.moveCursor(by: 1)
        _ = replaySwipe("hello", in: host.view, beforeLift: { target.moveCursor(by: -1) })
        checks["staleSwipeRejected"] = target.field.text == unchanged
        target.echoes = 2
        checks["noImplicitLearning"] = defaults.object(forKey: SwipeLearning.defaultsKey) == nil

        // Repeat the same word. The previous arrow must correct the first occurrence
        // while retaining the latest alternatives, including sentence capitalization.
        target.field.text = ""
        target.documentRevision += 1
        input.testAction = .clearTest
        try? await Task.sleep(for: .milliseconds(150))
        input.testAction = .learnOn
        try? await Task.sleep(for: .milliseconds(100))
        for _ in 0..<2 {
            _ = replaySwipe("hello", in: host.view, offset: CGPoint(x: 0.30, y: 0.23))
            hostChanged()
            try? await Task.sleep(for: .milliseconds(75))
        }
        let repeated = target.field.text == "Hello hello"
        input.testAction = .previousSwipe
        try? await Task.sleep(for: .milliseconds(150))
        preview("previous")
        input.testAction = .correctLastSwipe
        checks["previousSwipe"] = await waitFor { target.field.text == "Help hello" } && repeated
        input.testAction = .undoCorrection
        checks["previousUndo"] = await waitFor {
            target.field.text == "Hello hello" && SwipeLearning.loadLocal().corrections.isEmpty
        }
        input.testAction = .previousSwipe
        try? await Task.sleep(for: .milliseconds(120))
        input.testAction = .correctLastSwipe
        _ = await waitFor { target.field.text == "Help hello" }
        input.testAction = .learnOff
        try? await Task.sleep(for: .milliseconds(100))
        input.testAction = .correctLastSwipe
        checks["twoCorrections"] = await waitFor { target.field.text == "Help help" }
        input.testAction = .undoCorrection
        checks["latestUndo"] = await waitFor { target.field.text == "Help hello" }
        input.testAction = .correctLastSwipe
        _ = await waitFor { target.field.text == "Help help" }
        let learned = SwipeLearning.loadLocal().corrections
        checks["learnCorrection"] = learned.count == 1 && learned.first?.mistaken == "hello"
            && learned.first?.intended == "help" && learned.first?.count == 1

        // The two words have identical key paths. Check the actual decoder,
        // correction, next insertion and paused ranking through the mounted UI.
        input.testAction = .learnOn
        try? await Task.sleep(for: .milliseconds(120))
        _ = replaySwipe("good", in: host.view)
        let baseline = target.field.text == "Help help good"
        input.testAction = .chooseGod
        let chosePair = await waitFor { target.field.text == "Help help god" }
        _ = replaySwipe("good", in: host.view)
        checks["learnedPrediction"] = baseline && chosePair && target.field.text == "Help help god god"
        input.testAction = .learnOff
        try? await Task.sleep(for: .milliseconds(120))
        _ = replaySwipe("good", in: host.view)
        checks["pausedPrediction"] = target.field.text == "Help help god god good"
        target.field.text = ""
        target.documentRevision += 1
        input.testAction = .clearTest
        try? await Task.sleep(for: .milliseconds(150))
        // Allow the next field reset to trigger the same SwiftUI action again.
        input.testAction = nil
        // Phone report: the eighth lift of this sequence gave "No match".
        let repeatedPrompt = "hello world good morning hello world good morning".split(separator: " ")
        var insertedEach = true
        for (index, token) in repeatedPrompt.enumerated() {
            let offset = index == 7 ? CGPoint(x: -1.5, y: 0) : .zero
            let routed = replaySwipe(String(token), in: host.view, liftOffset: offset)
            let words = target.field.text.split(separator: " ")
            if !routed || words.count != index + 1 || (index < 7 && words.last?.lowercased() != String(token)) {
                insertedEach = false
            }
            try? await Task.sleep(for: .milliseconds(45))
        }
        checks["allEightSwipes"] = insertedEach
        checks["lastMorning"] = target.field.text.lowercased().hasSuffix(" morning")
        target.field.text = ""
        target.documentRevision += 1
        input.testAction = .clearTest
        try? await Task.sleep(for: .milliseconds(120))
        checks["letterHitTesting"] = replaySwipe("hello", in: host.view)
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
        // Hiding the keyboard mid-sentence keeps the speech in History and types nothing.
        let beforeHide = target.field.text
        input.startDictation()
        _ = await waitFor { input.isMicrophoneReady || !input.phase.isBusy }
        try? await Task.sleep(for: .milliseconds(1_200))
        input.keyboardDidHide()
        checks["hiddenRecordingSaved"] = db.listRetryableHistory().count == 1
            && input.phase == .warmIdle && target.field.text == beforeHide
        // Cancel keeps 3 seconds or more for Retry, types nothing and does not send it.
        input.startDictation()
        _ = await waitFor { input.isMicrophoneReady || !input.phase.isBusy }
        try? await Task.sleep(for: .milliseconds(3_400))
        input.cancelKeepingRecording()
        let offered: String? = if case .failed(let failure) = input.phase { failure.retryID } else { nil }
        let kept = db.listHistory().filter { $0.state == .cancelled && $0.canRetry && !$0.needsRetry }
        checks["cancelKeepsRecording"] = kept.count == 1 && kept.first?.id == offered && target.field.text == beforeHide
        input.clearFailure()
        checks["twoResults"] = db.listHistory().filter { $0.state == .delivered && $0.selectionOriginal == nil }.count == 2
        // Feed the recognizer's synthetic answer through dictation, local
        // formatting and insertion, including all the line breaks in the field.
        let priorText = target.field.text, priorSelection = target.field.selectedRange
        let priorTranscript = offline.transcript
        for (name, spoken) in [
            ("listCardinals", "Make a list one pack supplies two confirm seats three print tickets"),
            ("listOrdinals", "Make a list first pack supplies second confirm seats third print tickets")
        ] {
            target.field.text = ""
            hostChanged()
            offline.transcript = spoken
            try? await Task.sleep(for: .milliseconds(180))
            let started = await record()
            checks[name] = await waitFor {
                target.field.text == "1. Pack supplies\n2. Confirm seats\n3. Print tickets" && input.phase == .warmIdle
            } && started
        }
        offline.transcript = priorTranscript
        target.field.text = priorText
        target.field.selectedRange = priorSelection
        hostChanged()
        try? await Task.sleep(for: .milliseconds(180))
        for (name, passed) in await continuousChecks(input, target: target, database: db, coordinator: coordinator,
                                                     waitFor: waitFor) { checks[name] = passed }
        checks["leavesNothing"] = await leavesNothing(in: parent, target: target, coordinator: coordinator, waitFor: waitFor)
        input.refreshFromHost(hasFullAccess: false)
        input.startDictation()
        checks["accessRevoked"] = input.blocker == .fullAccessOff && !input.phase.isBusy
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
        target.field.autocorrectionType = .default
        _ = replaySwipe("hello", in: host.view)
        checks["emojiReturn"] = await waitFor { target.field.text.lowercased().contains("hello") }

        // Moving in and out of a panel must not join the next word to a swipe.
        func checkPanel(_ open: KeyboardDictation.TestAction, _ close: KeyboardDictation.TestAction) async -> Bool {
            target.field.text = ""
            target.documentRevision += 1
            input.testAction = .clearTest
            try? await Task.sleep(for: .milliseconds(100))
            guard replaySwipe("hello", in: host.view), target.field.text == "Hello" else { return false }
            input.testAction = open
            try? await Task.sleep(for: .milliseconds(200))
            input.testAction = close
            try? await Task.sleep(for: .milliseconds(180))
            input.testAction = .typeWorld
            return await waitFor { target.field.text == "Hello world" }
        }
        checks["emojiSwipeSpace"] = await checkPanel(.openEmoji, .closeEmoji)
        checks["settingsSwipeSpace"] = await checkPanel(.showSettings, .closeSettings)

        func freshField() async {
            target.field.text = ""
            target.documentRevision += 1
            input.testAction = .clearTest
            try? await Task.sleep(for: .milliseconds(120))
        }
        await freshField()
        input.testAction = .typeTypo
        checks["typedCorrection"] = await waitFor { target.field.text == "the " }
        preview("correction")
        input.testAction = .undoCorrection
        checks["typedUndo"] = await waitFor { target.field.text == "teh " }
        // An undone word stays as typed until the keyboard closes, so each check uses its own.
        await freshField()
        input.testAction = .typeExample("ovbiously ")
        _ = await waitFor { target.field.text == "obviously " }
        try? await Task.sleep(for: .milliseconds(150))
        target.moveCursor(by: -1)
        try? await Task.sleep(for: .milliseconds(60))
        target.moveCursor(by: 1)
        input.testAction = .undoCorrection
        try? await Task.sleep(for: .milliseconds(120))
        checks["undoCursorSafe"] = target.field.text == "obviously "
        // Spacing decisions must outlive the host's own report of the edit, however many it sends.
        var echoesKept = true
        for echoes in [1, 2] {
            target.echoes = echoes
            func afterEcho(_ action: KeyboardDictation.TestAction, gives text: String) async {
                try? await Task.sleep(for: .milliseconds(90))
                input.testAction = action
                if !(await waitFor { target.field.text == text }) {
                    fputs("Host echo check \(echoes): wanted [\(text)] got [\(target.field.text ?? "")]\n", stderr)
                    echoesKept = false
                }
            }
            await freshField()
            await afterEcho(.typeExample("hi "), gives: "hi ")
            await afterEcho(.typeSpace, gives: "hi. ")
            await freshField()
            await afterEcho(.typeLove, gives: "I love")
            _ = await waitFor { input.firstEmojiSuggestion == "❤️" }
            await afterEcho(.chooseHeart, gives: "I ❤️")
            await afterEcho(.typeNext, gives: "I ❤️ a")
            await freshField()
            await afterEcho(.typeThank, gives: "Thank ")
            await afterEcho(.chooseYou, gives: "Thank you ")
            await afterEcho(.typeSpace, gives: "Thank you ")
            await afterEcho(.typePeriod, gives: "Thank you.")
        }
        checks["hostEchoes"] = echoesKept
        await freshField()
        target.field.autocorrectionType = .no
        input.testAction = .typeExample("ovbiously ")
        checks["fieldOptOut"] = await waitFor { target.field.text == "ovbiously " }
        target.field.autocorrectionType = .default

        await freshField()
        input.testAction = .typeExample("ovbiously reducndancy thankyou goodmorning.")
        checks["everydayRepairs"] = await waitFor { target.field.text == "obviously redundancy thank you good morning." }
        input.testAction = .undoCorrection
        checks["splitUndo"] = await waitFor { target.field.text == "obviously redundancy thank you goodmorning." }
        await freshField()
        input.testAction = .typeExample("The light ssyill ")
        checks["combinedCorrection"] = await waitFor { target.field.text == "The light still " }
        input.testAction = .typeExample("\u{8}")
        checks["combinedBackspace"] = await waitFor { target.field.text == "The light ssyill" }
        await freshField()
        input.testAction = .typeExample("Reducndancy here.")
        checks["initialCorrection"] = await waitFor { target.field.text == "Redundancy here." }
        await freshField()
        visibleWords = []
        inspectWords = { visibleWords = $0 }
        input.testAction = .typeExample("The keyboardswork")
        checks["boundaryOffered"] = await waitFor { visibleWords.contains("keyboards work") }
        inspectWords = nil
        preview("boundary")
        input.testAction = .typeSpace
        checks["boundaryAuto"] = await waitFor { target.field.text == "The keyboards work " }
        input.testAction = .typeExample("\u{8}")
        checks["boundaryBackspace"] = await waitFor { target.field.text == "The keyboardswork" }
        await freshField()
        input.testAction = .typeExample("Please backup the ")
        checks["wordFormCorrection"] = await waitFor { target.field.text == "Please back up the " }
        input.testAction = .undoCorrection
        checks["wordFormUndo"] = await waitFor { target.field.text == "Please backup the " }
        await freshField()
        input.testAction = .typeExample("The backup plan ")
        checks["wordFormSafety"] = await waitFor { target.field.text == "The backup plan " }
        await freshField()
        input.testAction = .typeExample("notebook everyday iwould ")
        checks["compoundSafety"] = await waitFor { target.field.text == "notebook everyday I would " }
        await freshField()
        input.testAction = .typeExample("hex\u{8}lo ")
        checks["editedToken"] = await waitFor { target.field.text == "hello " }
        await freshField()
        input.testAction = .typeExample("canyou")
        _ = await waitFor { target.field.text == "canyou" }
        hostChanged()
        try? await Task.sleep(for: .milliseconds(90))
        hostChanged()
        try? await Task.sleep(for: .milliseconds(90))
        input.testAction = .typeSpace
        checks["typedCallbacks"] = await waitFor { target.field.text == "can you " }

        // A busy app shows each letter late. The word is followed until then, and only what the app shows may be replaced.
        func typeSlowly(_ text: String, every pause: Int) async {
            for letter in text {
                input.testAction = .typeExample(String(letter))
                try? await Task.sleep(for: .milliseconds(pause))
            }
        }
        /// What is left after typing in an app that is this late.
        func leftAfter(_ text: String, delay: Int) async -> String {
            await freshField()
            target.showsEditsAfter = .milliseconds(delay)
            await typeSlowly(text, every: 90)
            try? await Task.sleep(for: .milliseconds(900))
            target.showsEditsAfter = nil
            hostChanged()
            return target.field.text
        }
        /// Waits until the app shows exactly this, without losing the moment.
        func shows(_ text: String) async -> Bool {
            for _ in 0..<400 {
                if target.textBeforeCursor == text { return true }
                try? await Task.sleep(for: .milliseconds(5))
            }
            return false
        }
        /// Some cases last a few hundredths of a second. `nil` means a slow machine missed it, which proves nothing.
        func reaching(_ what: String, _ check: @MainActor () async -> Bool?) async -> Bool {
            for _ in 0..<5 {
                if let result = await check() { return result }
                hostChanged()
            }
            fputs("Not reached: \(what)\n", stderr)
            return false
        }
        // However late the letters were, Space corrects the word once the app shows it.
        var lateKept = true
        for delay in [60, 120, 180, 300] {
            await freshField()
            target.showsEditsAfter = .milliseconds(delay)
            await typeSlowly("So reducndancy", every: 90)
            let shown = await shows("So reducndancy")
            input.testAction = .typeSpace
            let fixed = await waitFor { target.field.text == "So redundancy " }
            if !shown || !fixed {
                fputs("Late app \(delay): got [\(target.field.text ?? "")]\n", stderr)
                lateKept = false
            }
            target.showsEditsAfter = nil
            hostChanged()
        }
        checks["lateHostCorrection"] = lateKept
        // Space before the app shows the word leaves it as typed.
        let early = await leftAfter("So reducndancy ovbiously ", delay: 400)
        checks["lateHostTooEarly"] = early == "So reducndancy ovbiously " && target.blindDeletions == 0
        // Short words that start with i are not a lone I, however late the app is.
        let shortWords = await leftAfter("So if it is in ", delay: 150)
        checks["lateHostShortWords"] = shortWords == "So if it is in "
        // An app that is not late clears its field at once, as after Send. The next word is still corrected.
        await freshField()
        await typeSlowly("Ok", every: 90)
        target.rewrite("")
        await typeSlowly("ovbiously ", every: 90)
        checks["sentAndTypedOn"] = await waitFor { target.field.text == "obviously " }
        // Most apps report an edit a moment later. A swipe right after a word that changes must still be typed.
        var swipesKept = true
        for (start, wanted) in [("So i", "So I hello"), ("So reducndancy", "So redundancy hello")] {
            await freshField()
            target.showsEditsAfter = .milliseconds(60)
            await typeSlowly(start, every: 90)
            try? await Task.sleep(for: .milliseconds(250))
            let swiped = replaySwipe("hello", in: host.view)
            let typed = await waitFor { target.field.text == wanted }
            if !swiped || !typed {
                fputs("Swipe after a word: wanted [\(wanted)] got [\(target.field.text ?? "")]\n", stderr)
                swipesKept = false
            }
            target.showsEditsAfter = nil
        }
        checks["swipeAfterCorrection"] = swipesKept
        // A deleted selection says nothing about how late the app is. The next word is corrected at once.
        await freshField()
        await typeSlowly("So this", every: 90)
        target.select(last: 4)
        try? await Task.sleep(for: .milliseconds(150))
        await typeSlowly("\u{8}ovbiously ", every: 30)
        checks["selectionThenCorrection"] = await waitFor { target.field.text == "So obviously " }
        // A field that ignores Return still ends in the word, so a swipe needs its space and no capital.
        await freshField()
        await typeSlowly("So", every: 90)
        target.limit = 2
        await typeSlowly("\n", every: 200)
        target.limit = .max
        _ = replaySwipe("world", in: host.view)
        checks["ignoredReturn"] = await waitFor { target.field.text == "So world" }
        // A message of one corrected word is sent with Return. The first word of the next one is corrected too.
        await freshField()
        await typeSlowly("ovbiously\n", every: 60)
        target.rewrite("")
        await typeSlowly("reducndancy ", every: 60)
        checks["returnAndTypedOn"] = await waitFor { target.field.text?.lowercased() == "redundancy " }
        // Return in a late app. The i it still shows is not the last letter, so nothing may be replaced.
        checks["lateHostReturn"] = await reaching("Space while the app shows the text before Return") {
            await freshField()
            target.showsEditsAfter = .milliseconds(300)
            defer { target.showsEditsAfter = nil }
            await typeSlowly("So if\n", every: 100)
            guard await shows("So i") else { return nil }
            input.testAction = .typeSpace
            try? await Task.sleep(for: .milliseconds(20))
            guard target.textBeforeCursor == "So i" else { return nil }
            try? await Task.sleep(for: .milliseconds(600))
            return target.field.text == "So if\n "
        }
        // A letter deleted before the app showed it leaves its text uncertain, so nothing may be replaced.
        checks["lateHostUnseenDelete"] = await reaching("Space after an unseen delete") {
            await freshField()
            target.showsEditsAfter = .milliseconds(500)
            defer { target.showsEditsAfter = nil }
            await typeSlowly("ifs\u{8}", every: 120)
            guard await shows("i") else { return nil }
            input.testAction = .typeSpace
            try? await Task.sleep(for: .milliseconds(20))
            guard target.textBeforeCursor == "i" else { return nil }
            try? await Task.sleep(for: .milliseconds(900))
            return target.field.text == "if "
        }
        // A second Space is typed even when the text is too uncertain to make it a period.
        checks["lateHostTwoSpaces"] = await reaching("a second Space after an unseen delete") {
            await freshField()
            target.showsEditsAfter = .milliseconds(300)
            defer { target.showsEditsAfter = nil }
            await typeSlowly("So hit\u{8}", every: 100)
            guard await shows("So hit"), await shows("So hi") else { return nil }
            input.testAction = .typeSpace
            try? await Task.sleep(for: .milliseconds(20))
            guard target.textBeforeCursor == "So hi", await shows("So hi ") else { return nil }
            input.testAction = .typeExample(" ")
            try? await Task.sleep(for: .milliseconds(500))
            return ["So hi  ", "So hi. "].contains(target.field.text)
        }
        hostChanged()
        // Reports can cross: the app shows the f, then the text before it again. The i is not a lone I.
        checks["olderTextAgain"] = await reaching("Space while the app shows older text again") {
            await freshField()
            target.showsOlderTextAfter = .milliseconds(120)
            defer { target.showsOlderTextAfter = nil }
            await typeSlowly("So if", every: 90)
            guard await shows("So i") else { return nil }
            input.testAction = .typeSpace
            try? await Task.sleep(for: .milliseconds(300))
            guard target.field.text == "So if " else { return false }
            return target.typedOverOlderText ? true : nil
        }
        // A word may stay as typed in such an app, but no letter may be lost.
        let blindBefore = target.blindDeletions
        var lettersKept = true
        for pause in [60, 90, 150] {
            await freshField()
            target.showsOlderTextAfter = .milliseconds(100)
            await typeSlowly("So if reducndancy ", every: pause)
            try? await Task.sleep(for: .milliseconds(400))
            if !["So if reducndancy ", "So if redundancy "].contains(target.field.text) {
                fputs("Older text again, every \(pause): got [\(target.field.text ?? "")]\n", stderr)
                lettersKept = false
            }
            target.showsOlderTextAfter = nil
        }
        checks["olderTextWords"] = lettersKept && target.blindDeletions == blindBefore
        hostChanged()
        // An app that refuses letters never shows them, so nothing before them may be deleted.
        await freshField()
        target.showsEditsAfter = .milliseconds(60)
        target.limit = 9
        await typeSlowly("So reducndancy ovbiously ", every: 90)
        try? await Task.sleep(for: .milliseconds(1300))
        checks["lateHostRefusal"] = target.field.text == "So reducn"
        target.limit = .max
        target.showsEditsAfter = nil

        await freshField()
        input.testAction = .typeExample("Your going to ")
        checks["contextualCorrection"] = await waitFor { target.field.text == "You're going to " }
        input.testAction = .undoCorrection
        checks["contextualUndo"] = await waitFor { target.field.text == "Your going to " }
        await freshField()
        input.testAction = .typeExample("your welcome gift ")
        checks["contextualAmbiguity"] = await waitFor { target.field.text == "your welcome gift " }
        await freshField()
        target.field.text = "your going "
        target.documentRevision += 1
        input.testAction = .typeExample("to ")
        checks["contextualPasteSafe"] = await waitFor { target.field.text == "your going to " }

        await freshField()
        input.testAction = .typeExample("taht ")
        let fixed = await waitFor { target.field.text == "that " }
        input.testAction = .undoCorrection
        let original = await waitFor { target.field.text == "taht " }
        await freshField()
        input.testAction = .typeExample("taht ")
        let stays = await waitFor { target.field.text == "taht " }
        // One Undo holds until the keyboard closes. Two are remembered.
        checks["repeatedUndo"] = fixed && original && stays && !CorrectionPreferences.loadLocal().suppresses(
            typed: "taht", replacement: "that")
        await freshField()
        input.testAction = .typeExample("taht")
        _ = await waitFor { target.field.text == "taht" }
        input.testAction = .chooseExample("that")
        let accepted = await waitFor { target.field.text == "that " }
        await freshField()
        input.testAction = .typeExample("taht ")
        let resumed = await waitFor { target.field.text == "that " }
        checks["acceptedAgain"] = accepted && resumed

        await freshField()
        _ = replaySwipe("g", in: host.view, beforeLift: { target.documentID = UUID() })
        let heldTapDiscarded = target.field.text.isEmpty
        _ = replaySwipe("g", in: host.view)
        checks["tapFieldChangeSafe"] = heldTapDiscarded && target.field.text.lowercased() == "g"
        input.testAction = .showSettings
        try? await Task.sleep(for: .milliseconds(240))
        input.testAction = .showTyping
        try? await Task.sleep(for: .milliseconds(240))
        preview("typing")
        input.testAction = .showPrivacy
        try? await Task.sleep(for: .milliseconds(240))
        preview("learning")
        input.testAction = .closeSettings
        try? await Task.sleep(for: .milliseconds(240))
        await freshField()
        input.testAction = .typeExample("Whatelse thankyuo goodmornign.")
        checks["mixedRepairs"] = await waitFor { target.field.text == "What else thank you good morning." }
        input.testAction = .typeExample("\u{8}")
        checks["backspaceReversal"] = await waitFor { target.field.text == "What else thank you goodmornign" }
        input.testAction = .typeSpace
        checks["noReapply"] = await waitFor { target.field.text == "What else thank you goodmornign " }
        await freshField()
        // Return must reach the app by itself, even right after a fix.
        input.testAction = .typeExample("recieve\n")
        let returned = await waitFor { target.field.text == "receive\n" } && target.lastInsert == "\n"
        input.testAction = .undoCorrection
        checks["returnAfterCorrection"] = await waitFor { target.field.text == "recieve\n" } && returned
        await freshField()
        input.testAction = .typeExample("Hello ,world!next")
        checks["smartPunctuation"] = await waitFor { target.field.text == "Hello, world! Next" }
        await freshField()
        input.testAction = .typeExample("1. First\nSecond\n")
        checks["numberedReturn"] = await waitFor { target.field.text == "1. First\n2. Second\n3. " }
        input.testAction = .typeExample("\n")
        checks["emptyMarkerExit"] = await waitFor { target.field.text == "1. First\n2. Second\n" }
        await freshField()
        input.testAction = .typeExample("- [x] Call\n")
        checks["checklistReturn"] = await waitFor { target.field.text == "- [x] Call\n- [ ] " }
        await freshField()
        input.testAction = .typeExample("have a ")
        _ = await waitFor { target.field.text == "have a " }
        try? await Task.sleep(for: .milliseconds(100))
        preview("phrases")
        input.testAction = .chooseExample("great day")
        checks["phraseCompletion"] = await waitFor { target.field.text == "have a great day " }
        input.testAction = .undoCorrection
        checks["phraseUndo"] = await waitFor { target.field.text == "have a " }

        let optIn = LearnedVocabulary.loadLocal().isEmpty
        input.testAction = .learnLocalWords(true)
        try? await Task.sleep(for: .milliseconds(160))
        for _ in 0..<3 {
            await freshField()
            input.testAction = .typeExample("blue notebook ")
            _ = await waitFor { target.field.text == "blue notebook " }
        }
        input.adaptation.flush()
        checks["vocabularyLearning"] = optIn && LearnedVocabulary.loadLocal().contains("blue notebook")
        input.testAction = .learnLocalWords(false)
        try? await Task.sleep(for: .milliseconds(160))
        await freshField()
        // Ordinary words through the real key handlers, timed from the request until the field is seen to
        // hold them all. The handlers run in one go, so this is their cost for the paragraph, not the
        // delay somebody feels at one key.
        let paragraph = "the quick brown fox jumps over the lazy dog and then the dog sleeps in the warm sun all day long for a week "
        let typingStart = ProcessInfo.processInfo.systemUptime
        input.testAction = .typeExample(paragraph)
        var typedKeysMicroseconds = -1
        for _ in 0..<1_500 {
            if target.field.text.lowercased() == paragraph {
                typedKeysMicroseconds = Int(1_000_000 * (ProcessInfo.processInfo.systemUptime - typingStart))
                break
            }
            try? await Task.sleep(for: .milliseconds(2))
        }
        await freshField()
        let cycle = ["hello", "world", "good", "morning"]
        var timings: [Double] = []
        var contiguous = true
        var wanted = ""
        for index in 0..<100 {
            let word = cycle[index % cycle.count]
            let start = ProcessInfo.processInfo.systemUptime
            let routed = replaySwipe(word, in: host.view)
            timings.append(1000 * (ProcessInfo.processInfo.systemUptime - start))
            wanted += index == 0 ? "Hello" : " " + word
            if !routed || target.field.text != wanted { contiguous = false }
            try? await Task.sleep(for: .milliseconds(30))
        }
        checks["hundredSwipes"] = contiguous
        let ordered = timings.sorted()
        let p95 = ordered[94]
        checks["warmSwipeUnder100ms"] = p95 < 100
        func microseconds(_ milliseconds: Double) -> Int { Int((milliseconds * 1000).rounded()) }
        measured = ["swipeMedianMicroseconds": microseconds(ordered[ordered.count / 2 - 1]),
                    "swipeP95Microseconds": microseconds(p95),
                    "swipeSlowestMicroseconds": microseconds(ordered.last ?? -0.001),
                    "typedKeys": paragraph.count, "typedKeysMicroseconds": typedKeysMicroseconds]
        let stable = target.field.text
        _ = replaySwipe("world", in: host.view, beforeLift: { target.documentID = nil })
        hostChanged()
        try? await Task.sleep(for: .milliseconds(80))
        input.testAction = .acceptFirstSwipe
        try? await Task.sleep(for: .milliseconds(80))
        checks["detachedField"] = target.field.text == stable
        target.documentID = UUID()
        print("Mounted swipe p95 milliseconds", p95)
        return checks
    }

    /// Replay through the mounted UIKit surface and its production callbacks.
    /// Hit testing checks that SwiftUI actually routes the letter keys to this view.
    private static func replaySwipe(_ word: String, in host: UIView, offset: CGPoint = .zero,
                                    liftOffset: CGPoint = .zero, beforeLift: () -> Void = {}) -> Bool {
        func findSurface(_ view: UIView) -> SwipeTouchSurface.TouchView? {
            if let touch = view as? SwipeTouchSurface.TouchView { return touch }
            for child in view.subviews {
                if let found = findSurface(child) { return found }
            }
            return nil
        }
        guard let surface = findSurface(host), let grid = surface.surface?.grid else { return false }
        let centers = grid.letters.mapValues { CGPoint(x: $0.midX, y: $0.midY) }
        let routed = centers.count == 26 && centers.values.allSatisfy { point in
            host.hitTest(surface.convert(point, to: host), with: nil) === surface
        }
        var points = word.compactMap { centers[String($0)] }.map {
            CGPoint(x: $0.x + grid.pitch.width * offset.x, y: $0.y + grid.pitch.height * offset.y)
        }
        if let end = points.last {
            points[points.count - 1] = CGPoint(x: end.x + grid.pitch.width * liftOffset.x,
                                               y: end.y + grid.pitch.height * liftOffset.y)
        }
        guard let start = points.first, let end = points.last,
              var stroke = surface.beginStroke(at: start) else { return false }
        for point in points.dropFirst() { stroke.advance(to: point) }
        beforeLift()
        surface.finishStroke(stroke, at: end)
        return routed && stroke.startedGliding
    }

    /// Answers from memory and keeps what it was asked. Nothing leaves the simulator.
    final class OfflineTranscript: CloudHTTPTransport, @unchecked Sendable {
        private let lock = NSLock()
        private var bodies = [String](), answer = "", spoken = "blue notebook."
        var transcript: String {
            get { lock.withLock { spoken } }
            set { lock.withLock { spoken = newValue } }
        }
        var sent: [String] {
            get { lock.withLock { bodies } }
            set { lock.withLock { bodies = newValue } }
        }
        var rewrite: String {
            get { lock.withLock { answer } }
            set { lock.withLock { answer = newValue } }
        }

        func send(_ request: URLRequest) async throws -> HTTPResponse {
            if request.url?.path.hasSuffix("/chat/completions") == true {
                sent.append(String(decoding: request.httpBody ?? Data(), as: UTF8.self))
                return try KeyboardLayoutPreview.written(rewrite)
            }
            guard request.url?.path.hasSuffix("/audio/transcriptions") == true,
                  let data = request.httpBody, data.count > 8_000,
                  data.range(of: Data("RIFF".utf8)) != nil else { throw URLError(.badURL) }
            return HTTPResponse(statusCode: 200, data: try JSONEncoder().encode(["text": transcript]))
        }
    }

    @MainActor
    private final class ProxyFixture: NSObject {
        @objc dynamic var documentIdentifier: NSUUID?
    }

    @MainActor
    final class Field: KeyboardTextTarget {
        let field = UITextView()
        var documentID: UUID? = UUID()
        var documentRevision = 0
        private(set) var editCount = 0
        let needsGlobeKey = false
        var allowsSwipeTyping: Bool { KeyboardField.allowsSwipe(field) }
        var allowsSpellingCorrections: Bool { field.autocorrectionType != .no }
        var autocapitalization = TypingBehavior.Autocapitalization.sentences
        let returnKeyLabel = "return"
        var canInsert: Bool { field.window != nil }
        var hasSelection: Bool { field.selectedRange.length > 0 }
        var selectedText: String? {
            hasSelection ? (field.text as NSString).substring(with: field.selectedRange) : nil
        }
        var laggingBefore: String?
        /// A busy app shows each edit only this long after it. Until then it shows older text.
        var showsEditsAfter: Duration? {
            didSet {
                shown = showsEditsAfter == nil ? nil : (field.text, "")
                reports += 1
            }
        }
        /// Reports cross in this app: each edit shows at once, and this long after it the text from before it again
        /// for a moment.
        var showsOlderTextAfter: Duration? {
            didSet {
                shown = nil
                reports += 1
            }
        }
        /// Whether the app showed older text when the last text was typed.
        private(set) var typedOverOlderText = false
        private var textBeforeEdit = (before: "", after: "")
        /// Reports from before the last change of these settings are dropped.
        private var reports = 0
        private var shown: (before: String, after: String)?
        var textBeforeCursor: String? {
            laggingBefore ?? shown?.before ?? (field.text as NSString).substring(to: field.selectedRange.location)
        }
        var textAfterCursor: String? {
            shown?.after ?? (field.text as NSString).substring(from: NSMaxRange(field.selectedRange))
        }

        /// Like a real host, report every edit on a later run loop: the text, then the selection.
        var onHostChange: (() -> Void)?
        var echoes = 2
        private var text: (before: String, after: String) {
            let all = field.text as NSString
            return (all.substring(to: field.selectedRange.location), all.substring(from: NSMaxRange(field.selectedRange)))
        }
        private func edited() {
            documentRevision += 1
            if let showsOlderTextAfter {
                shown = nil
                let mine = reports, older = textBeforeEdit
                Task { [weak self] in
                    for text in [older, nil] {
                        try? await Task.sleep(for: text == nil ? .milliseconds(60) : showsOlderTextAfter)
                        guard let self, self.reports == mine else { return }
                        self.shown = text
                        self.documentRevision += 1
                        self.onHostChange?()
                    }
                }
                return
            }
            if let showsEditsAfter {
                let mine = reports, text = text
                Task { [weak self] in
                    try? await Task.sleep(for: showsEditsAfter)
                    guard let self, self.reports == mine else { return }
                    self.shown = text
                    self.documentRevision += 1
                    self.onHostChange?()
                }
                return
            }
            Task { [weak self] in
                for _ in 0..<(self?.echoes ?? 0) {
                    self?.documentRevision += 1
                    self?.onHostChange?()
                    await Task.yield()
                }
            }
        }

        private(set) var lastInsert = ""
        /// An app may refuse more text than this.
        var limit = Int.max
        func insertText(_ text: String) {
            lastInsert = text
            textBeforeEdit = self.text
            typedOverOlderText = shown.map { $0.before != textBeforeEdit.before } ?? false
            editCount += 1
            isDeleting = false
            if field.text.count + text.count <= limit { field.insertText(text) }
            edited()
        }
        /// Deletions that began while the keyboard still saw older text. There must never be one.
        private(set) var blindDeletions = 0
        private var isDeleting = false
        func deleteBackward() {
            if !isDeleting, let shown, shown.before != (field.text as NSString).substring(to: field.selectedRange.location) {
                blindDeletions += 1
            }
            isDeleting = true
            editCount += 1
            textBeforeEdit = text
            field.deleteBackward()
            edited()
        }
        /// The app changes the text itself, and reports that as late as everything else.
        func rewrite(_ text: String) {
            field.text = text
            edited()
        }
        /// The person selects the last letters.
        func select(last count: Int) {
            field.selectedRange = NSRange(location: field.text.utf16.count - count, length: count)
            edited()
        }
        func moveCursor(by offset: Int) {
            editCount += 1
            field.selectedRange = NSRange(location: field.selectedRange.location + offset, length: 0)
            edited()
        }
        func advanceToNextInputMode() {}
        func playClick() {}
    }
}
#endif

#if os(iOS)
import Foundation
import PersonalFlowContracts

/// A keyboard's recording that goes on after its keyboard has hidden, while Continuous dictation is on.
///
/// It belongs to the process and not to one keyboard, because iOS makes a new keyboard for each app. It meets
/// the keyboards in `ContinuousDictationStore`, just as the app does for a recording of its own, so any keyboard
/// can show it and finish it. If iOS stops this process, the next keyboard saves what is in the file.
@MainActor
final class HiddenCapture {
    /// At most one. A keyboard starts no other recording while it is live.
    private(set) static var live: HiddenCapture?

    let id: String
    let recorder: WebMicRecorder
    private let coordinator: DictationCoordinator
    private let store: ContinuousDictationStore
    /// Signalled when iOS may stop this process.
    private var timeEnds: DispatchSemaphore?

    /// Takes over a recording its keyboard has registered. False when that is no longer the live one.
    static func adopt(_ recorder: WebMicRecorder, id: String, coordinator: DictationCoordinator) -> Bool {
        let store = ContinuousDictationStore(database: coordinator.database)
        guard live == nil, !ContinuousDictation.isSwitchedOff(in: coordinator.database),
              (try? store.report(id, level: 0, seconds: recorder.capturedSeconds)) == .recording else { return false }
        store.leave(id)
        let capture = HiddenCapture(recorder, id: id, coordinator: coordinator, store: store)
        live = capture
        Task { await capture.follow() }
        return true
    }

    private init(_ recorder: WebMicRecorder, id: String, coordinator: DictationCoordinator, store: ContinuousDictationStore) {
        self.recorder = recorder
        self.id = id
        self.coordinator = coordinator
        self.store = store
        recorder.stopStreaming()
        askForTime()
    }

    private func follow() async {
        var rounds = 0
        while true {
            // A file that is busy or cannot be written must not keep the microphone on.
            var phase: ContinuousDictation.Phase? = .recording
            do { phase = try store.report(id, level: recorder.inputLevel, seconds: recorder.capturedSeconds) } catch {}
            // Whoever switches it off takes the microphone to be off. The app asks for the end too, but its word can get lost.
            if rounds % 10 == 0, phase == .recording, ContinuousDictation.isSwitchedOff(in: coordinator.database) { phase = .finishing }
            rounds += 1
            switch WebMicDecisions.hiddenStep(phase: phase, seconds: recorder.secondsInUse, silent: recorder.secondsSinceAudio,
                                              soundless: recorder.secondsSinceSound, interrupted: recorder.cannotGoOn) {
            case .goOn: break
            case .finish: return close(await recorder.finish(), nil)
            case .end(let ending): return close(recorder.finishNow(), ending)
            case .cancel:
                let summary = recorder.finishNow()
                let styleID = store.current?.styleID
                store.drop(id)
                coordinator.dropContinuousDictation(id, seconds: summary?.seconds ?? 0, styleID: styleID)
                return letGo()
            case .letGo:
                // Whoever took its place has saved it. This does nothing then.
                if recorder.finishNow() != nil { _ = try? coordinator.keepContinuousDictation(id) }
                return letGo()
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    /// The audio is saved first, and only then do the keyboards hear about it.
    private func close(_ summary: WebMicRecorder.CaptureSummary?, _ ending: ContinuousDictation.Ending?) {
        defer { letGo() }
        guard let summary else {
            store.end(id, .interrupted, saved: false)
            return
        }
        guard WebMicDecisions.hasSpeech(seconds: summary.seconds, speechSeconds: summary.speechSeconds) else {
            try? FileManager.default.removeItem(at: summary.url)
            store.end(id, .noSpeech, saved: false, seconds: summary.seconds)
            return
        }
        let styleID = store.current?.styleID
        let saved = (try? coordinator.keepContinuousDictation(id, styleID: styleID)) ?? false
        // With a hole in it, the words wait for a look.
        let whole = summary.complete && !summary.interrupted && recorder.missingSeconds < 1
        if store.end(id, saved ? ending : .notSaved, saved: saved, complete: whole, seconds: summary.seconds) {
            coordinator.dropContinuousDictation(id, seconds: summary.seconds, styleID: styleID)
        }
    }

    private func letGo() {
        Self.live = nil
        timeEnds?.signal()
        Task { [recorder] in
            try? await Task.sleep(for: .seconds(1)) // The page may still be closing the microphone.
            recorder.detach()
        }
    }

    /// Asks iOS not to stop this process at once, each time a keyboard hides. It decides how long that lasts.
    func askForTime() {
        timeEnds?.signal()
        let timeEnds = DispatchSemaphore(value: 0)
        self.timeEnds = timeEnds
        ProcessInfo.processInfo.performExpiringActivity(withReason: "Finish a dictation") { expired in
            // iOS takes the end of this block as the end of the work, so it waits here, on a thread of its own.
            // Called a second time, the time is up. The file already holds everything up to then.
            if expired { timeEnds.signal() } else { timeEnds.wait() }
        }
    }
}
#endif

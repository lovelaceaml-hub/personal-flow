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
    private let timeEnds = DispatchSemaphore(value: 0)

    /// False when another dictation is live. The caller keeps the recording then.
    static func adopt(_ recorder: WebMicRecorder, id: String, styleID: String?, coordinator: DictationCoordinator) -> Bool {
        let store = ContinuousDictationStore(database: coordinator.database)
        guard live == nil, store.handOver(id, styleID: styleID, seconds: recorder.capturedSeconds) else { return false }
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
        while true {
            let seconds = recorder.capturedSeconds
            do {
                let phase = try store.report(id, level: recorder.inputLevel, seconds: seconds)
                switch WebMicDecisions.hiddenStep(phase: phase, seconds: seconds, silent: recorder.secondsSinceAudio,
                                                  soundless: recorder.secondsSinceSound, interrupted: recorder.wasInterrupted) {
                case .goOn: break
                case .finish: return close(await recorder.finish(), nil)
                case .end(let ending): return close(recorder.finishNow(), ending)
                case .cancel: return drop(recorder.finishNow())
                case .letGo:
                    _ = recorder.finishNow() // Keeps the file, which is in Records now.
                    return letGo()
                }
            } catch {} // A busy file is over in a moment. Nothing is decided without it.
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    /// The audio goes to Records first, and only then do the keyboards hear about it.
    private func close(_ summary: WebMicRecorder.CaptureSummary?, _ ending: ContinuousDictation.Ending?) {
        // Cancelled while the last sound was still being written.
        if let current = store.current, current.id == id, current.phase == .cancelling { return drop(summary) }
        defer { letGo() }
        guard let summary else { return store.end(id, .interrupted, saved: false) }
        guard WebMicDecisions.hasSpeech(seconds: summary.seconds, speechSeconds: summary.speechSeconds) else {
            try? FileManager.default.removeItem(at: summary.url)
            return store.end(id, .noSpeech, saved: false, seconds: summary.seconds)
        }
        let saved = (try? coordinator.keepContinuousDictation(id, styleID: store.current?.styleID)) ?? false
        store.end(id, saved ? ending : .notSaved, saved: saved, complete: summary.complete && !summary.interrupted,
                  seconds: summary.seconds)
    }

    private func drop(_ summary: WebMicRecorder.CaptureSummary?) {
        coordinator.dropContinuousDictation(id, seconds: summary?.seconds ?? 0, styleID: store.current?.styleID)
        store.drop(id)
        letGo()
    }

    private func letGo() {
        Self.live = nil
        timeEnds.signal()
    }

    /// Asks iOS not to stop this process at once. It decides how long that lasts.
    private func askForTime() {
        ProcessInfo.processInfo.performExpiringActivity(withReason: "Finish a dictation") { [timeEnds] expired in
            // iOS takes the end of this block as the end of the work, so it waits here, on a thread of its own.
            // Called a second time, the time is up. The file already holds everything up to then.
            if expired { timeEnds.signal() } else { timeEnds.wait() }
        }
    }
}
#endif

import Foundation
import PersonalFlowContracts
import Testing
@testable import KeyboardCore

// Round 2 review fixes for the keyboard capture. The pure decisions are tested here on the Mac;
// the WebMicRecorder itself is iOS-only and is covered by the simulator suites.

@Suite("Round 2: keyboard recording cap")
struct RecordingCapTests {

    @Test("the cap is reached at 234 s and not before")
    func capBoundary() {
        #expect(DictationLimits.reachedCap(elapsed: 234.0))
        #expect(!DictationLimits.reachedCap(elapsed: 233.9))
        #expect(!DictationLimits.reachedCap(elapsed: 0))
    }
}

@Suite("Round 2: WebMic capture decisions")
struct WebMicDecisionTests {

    @Test("a 700 ms mute interrupts the capture, so a dropped negation is never pasted silently")
    func subSecondMuteInterrupts() {
        // A sub-second mute is not a failure, but it blocks auto-paste (manual Insert).
        #expect(!WebMicDecisions.muteInterrupts(durationMS: 700))
        #expect(WebMicDecisions.muteNeedsReview(durationMS: 700))
        #expect(WebMicDecisions.muteNeedsReview(durationMS: 100))
        #expect(!WebMicDecisions.muteNeedsReview(durationMS: 99))
        #expect(WebMicDecisions.muteInterrupts(durationMS: 1000))
    }

    @Test("a cut-short capture is kept only when it holds speech")
    func keepsSpeech() {
        #expect(WebMicDecisions.hasSpeech(seconds: 1.2, speechSeconds: 0.6))
        #expect(!WebMicDecisions.hasSpeech(seconds: 30, speechSeconds: 0.1))
        #expect(!WebMicDecisions.hasSpeech(seconds: 0.2, speechSeconds: 0.2))
    }

    @Test("a recording whose keyboard is hidden ends by itself, and does what a keyboard asks first")
    func hidden() {
        func step(_ phase: ContinuousDictation.Phase? = .recording, seconds: Double = 20, silent: Double = 0.1,
                  soundless: Double = 0.1, interrupted: Bool = false) -> WebMicDecisions.HiddenStep {
            WebMicDecisions.hiddenStep(phase: phase, seconds: seconds, silent: silent, soundless: soundless, interrupted: interrupted)
        }
        #expect(step() == .goOn)
        #expect(step(seconds: 233) == .goOn)
        #expect(step(seconds: DictationLimits.maximumRecordingSeconds) == .end(.limit))
        // Sound that stops arriving never leaves a recording that only looks alive.
        #expect(step(silent: 2) == .end(.iPhoneStopped))
        #expect(step(soundless: 9) == .goOn && step(soundless: 10) == .end(.iPhoneStopped))
        #expect(step(interrupted: true) == .end(.interrupted))
        #expect(step(.finishing, seconds: 300, silent: 9, interrupted: true) == .finish)
        #expect(step(.cancelling, seconds: 300) == .cancel)
        #expect(step(nil) == .letGo)
    }

    @Test("a mic page that failed to load or start is loaded again, without a loop")
    func pageReload() {
        func reloads(_ event: WebMicDecisions.PageEvent, ready: Bool = false, loading: Bool = false, failed: Int = 0) -> Bool {
            WebMicDecisions.reloadsPage(after: event, ready: ready, loading: loading, failedLoads: failed)
        }
        #expect(reloads(.loadFailed, failed: 1))
        #expect(!reloads(.loadFailed, failed: 2))
        #expect(reloads(.startRequested, failed: 2))
        #expect(!reloads(.startRequested, loading: true))
        #expect(!reloads(.startRequested, ready: true))
        #expect(reloads(.startTimedOut, ready: true))
        #expect(!reloads(.startTimedOut, loading: true))
    }
}

@Suite("Noise-relative speech detection")
struct SpeechDetectionTests {
    @Test("Silence and steady room noise count as no speech")
    func silence() {
        #expect(WebMicDecisions.speechSeconds(chunkRMS: Array(repeating: 0.0008, count: 50)).seconds < 0.25)
        #expect(WebMicDecisions.speechSeconds(chunkRMS: Array(repeating: 0.003, count: 50)).seconds < 0.25)
    }

    @Test("Quiet speech on a low-gain mic is still speech (device 2026-11-30: peak ~0.05)")
    func quietSpeech() {
        let rms = (0..<720).map { i in i % 5 == 0 ? 0.0007 : 0.004 }
        #expect(WebMicDecisions.speechSeconds(chunkRMS: rms).seconds > 50)
    }

    @Test("A short recording that is speech from the first chunk is kept")
    func allSpeechShort() {
        #expect(WebMicDecisions.speechSeconds(chunkRMS: Array(repeating: 0.007, count: 8)).seconds >= 0.25)
    }
}

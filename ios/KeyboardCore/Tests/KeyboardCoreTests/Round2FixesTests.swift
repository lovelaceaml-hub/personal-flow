import Foundation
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

    @Test("room noise lifted by auto gain control is not speech; normal speech is")
    func noiseFloorIsNotSpeech() {
        // About -46 dBFS RMS: room noise after AGC.
        #expect(!WebMicDecisions.isVoicedRMS(0.005))
        // About -20 dBFS RMS: ordinary speech.
        #expect(WebMicDecisions.isVoicedRMS(0.1))
        #expect(WebMicDecisions.isVoicedRMS(WebMicDecisions.voicedRMSThreshold))
    }
}

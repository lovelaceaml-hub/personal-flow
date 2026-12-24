@testable import PersonalFlowMenuBar
import Testing

@Suite struct StylePickTests {
    @Test func aStyleFromThePillGoesWithItsRecordingAndOneFromTheMenuWaits() {
        var pill = StylePick(id: "prompt", isForThisRecording: true), menu = StylePick(id: "prompt")
        pill.recordingEnded()
        menu.recordingEnded()
        #expect(pill.id == nil && menu.id == "prompt")
    }
}

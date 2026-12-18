import XCTest
@testable import PersonalFlowContracts

final class MeetingTranscriptionTests: XCTestCase {
    func testSilenceDoesNotBlockMeetingAndOtherErrorsPropagate() async throws {
        let silence = CloudError(code: "no_speech", message: "No speech", retryable: false)
        let empty = try await meetingTranscriptionResult { throw silence }
        XCTAssertEqual(empty, "")
        let speech = try await meetingTranscriptionResult { "Hello" }
        XCTAssertEqual(speech, "Hello")
        let failure = CloudError(code: "network", message: "Offline", retryable: true)
        do {
            _ = try await meetingTranscriptionResult { throw failure }
            XCTFail("Expected provider failure")
        } catch let error as CloudError {
            XCTAssertEqual(error, failure)
        }
    }
}

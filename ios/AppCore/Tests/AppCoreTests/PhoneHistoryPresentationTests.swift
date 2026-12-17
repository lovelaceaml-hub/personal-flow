import PersonalFlowContracts
import Testing
@testable import AppCore

@Suite("Phone history presentation")
struct PhoneHistoryPresentationTests {
    @Test func recoveryIncludesUncertainDeliveryAndRetryableFailures() {
        var item = HistoryItem(source: .iPhoneApp, state: .failedRetryable)
        #expect(PhoneHistoryPresentation.needsRecovery(item))
        item.state = .insertionUncertain
        #expect(PhoneHistoryPresentation.needsRecovery(item))
        item.state = .delivered
        #expect(!PhoneHistoryPresentation.needsRecovery(item))
        item.state = .cancelled
        #expect(!PhoneHistoryPresentation.needsRecovery(item))
    }

    @Test func editorPreservesRawTextWhenDeliveryIsMissing() {
        var item = HistoryItem(source: .iPhoneKeyboard, rawText: "Original words")
        #expect(PhoneHistoryPresentation.editableText(item) == "Original words")
        item.deliveredText = "Original words."
        #expect(PhoneHistoryPresentation.editableText(item) == "Original words.")
    }
}

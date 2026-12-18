import PersonalFlowContracts

/// Shared display decisions for recovery and the history editor.
enum PhoneHistoryPresentation {
    static func needsRecovery(_ item: HistoryItem) -> Bool {
        item.state == .failedRetryable || item.state == .insertionUncertain
    }

    static func editableText(_ item: HistoryItem) -> String {
        item.deliveredText.isEmpty ? item.rawText : item.deliveredText
    }
}

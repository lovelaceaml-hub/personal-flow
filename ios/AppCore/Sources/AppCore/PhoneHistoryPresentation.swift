import Foundation
import PersonalFlowContracts
import SwiftUI

/// Shared display decisions for recovery and the history editor.
enum PhoneHistoryPresentation {
    static func needsRecovery(_ item: HistoryItem) -> Bool {
        item.state == .failedRetryable || item.state == .insertionUncertain
    }

    /// Why an item needs attention, in the words saved with it.
    static func problem(_ item: HistoryItem) -> String? {
        if item.state == .insertionUncertain { return "This may not have reached the text field." }
        guard item.state == .failedRetryable || (item.state == .cancelled && item.errorCode != nil) else { return nil }
        if let message = item.errorMessage, !message.isEmpty { return message }
        return item.state == .failedRetryable ? "Not transcribed yet" : nil
    }

    /// Silence and a dictation cancelled on purpose keep their reason and Retry, but are not problems.
    static func needsAttention(_ item: HistoryItem) -> Bool { needsRecovery(item) || item.needsRetry }

    static func problemStyle(_ item: HistoryItem) -> AnyShapeStyle {
        needsAttention(item) ? AnyShapeStyle(FlowTheme.attention) : AnyShapeStyle(.secondary)
    }

    static func editableText(_ item: HistoryItem) -> String {
        item.deliveredText.isEmpty ? item.rawText : item.deliveredText
    }
}

/// The text of a Quick Note while it is being edited.
struct NoteDraft: Equatable {
    var title = ""
    var body = ""

    var canSave: Bool { !(title + body).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    func isChanged(from note: QuickNote) -> Bool { title != note.title || body != note.body }

    /// A blank title takes the first line of the note.
    func applied(to note: QuickNote, now: Date = Date()) -> QuickNote {
        var edited = note
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        edited.body = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let firstLine = edited.body.split(separator: "\n", maxSplits: 1).first ?? ""
        edited.title = title.isEmpty ? String(firstLine.prefix(60)) : title
        edited.updatedAt = now
        return edited
    }
}

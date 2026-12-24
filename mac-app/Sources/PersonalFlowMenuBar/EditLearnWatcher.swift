import ApplicationServices
import Foundation
import PersonalFlowContracts

@MainActor
final class EditLearnWatcher {
    /// Reads the text of the field that had the keyboard when the watch began.
    typealias FieldText = @MainActor () -> String?

    private var watchTask: Task<Void, Never>?
    private let settle: Duration
    private let window: Duration
    private let focusedField: @MainActor () -> FieldText?

    /// Tests pass short times and a stand-in for the focused field.
    init(settle: Duration = .milliseconds(350), window: Duration = .seconds(7),
         focusedField: @escaping @MainActor () -> FieldText? = EditLearnWatcher.fieldOnScreen) {
        self.settle = settle
        self.window = window
        self.focusedField = focusedField
    }

    private static func fieldOnScreen() -> FieldText? {
        guard let element = AXFocus.current() else { return nil }
        return { AXFocus.string(element, kAXValueAttribute) }
    }

    /// Waits until the watch has ended, for tests.
    func finished() async { await watchTask?.value }

    func cancel() {
        watchTask?.cancel()
        watchTask = nil
    }

    /// `mayRead` is asked before each look at the field, so turning Context Awareness off also stops a
    /// watch that is already running.
    func watchAfterPaste(
        pastedText: String,
        mayRead: @escaping @MainActor () -> Bool,
        onCorrection: @escaping @MainActor (String, String) -> Void
    ) {
        cancel()
        let trimmedPasted = pastedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedPasted.count >= 4, trimmedPasted.count <= 320, mayRead() else { return }

        watchTask = Task {
            // Let the target app finish committing the Cmd+V paste.
            try? await Task.sleep(for: settle)
            guard !Task.isCancelled, mayRead() else { return }

            guard let field = focusedField(), let baselineValue = field() else {
                return
            }

            // Leave time for a quick manual spelling fix.
            try? await Task.sleep(for: window)
            guard !Task.isCancelled, mayRead() else { return }

            guard let currentValue = field(),
                  currentValue != baselineValue else {
                return
            }

            let candidateEdited = Self.extractEditedSegment(
                pasted: trimmedPasted,
                baseline: baselineValue,
                current: currentValue
            )
            guard let candidateEdited,
                  let correction = TextPipeline.detectSingleWordCorrection(
                      pasted: trimmedPasted,
                      edited: candidateEdited
                  ) else {
                return
            }

            onCorrection(correction.wrong, correction.correct)
        }
    }

    private static func extractEditedSegment(pasted: String, baseline: String, current: String) -> String? {
        if baseline == pasted || baseline.trimmingCharacters(in: .whitespacesAndNewlines) == pasted {
            return current.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let range = baseline.range(of: pasted) else { return nil }
        let prefix = String(baseline[..<range.lowerBound])
        let suffix = String(baseline[range.upperBound...])
        guard current.hasPrefix(prefix), current.hasSuffix(suffix),
              current.count >= prefix.count + suffix.count else {
            return nil
        }
        let start = current.index(current.startIndex, offsetBy: prefix.count)
        let end = current.index(current.endIndex, offsetBy: -suffix.count)
        guard start <= end else { return nil }
        return String(current[start..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

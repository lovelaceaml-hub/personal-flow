import ApplicationServices
import Foundation
import PersonalFlowContracts

@MainActor
final class EditLearnWatcher {
    private var watchTask: Task<Void, Never>?

    func cancel() {
        watchTask?.cancel()
        watchTask = nil
    }

    func watchAfterPaste(
        pastedText: String,
        onCorrection: @escaping @MainActor (String, String) -> Void
    ) {
        cancel()
        let trimmedPasted = pastedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedPasted.count >= 4, trimmedPasted.count <= 320 else { return }

        watchTask = Task {
            // Let the target app finish committing the Cmd+V paste.
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }

            guard let element = AXFocus.current(),
                  let baselineValue = AXFocus.string(element, kAXValueAttribute) else {
                return
            }

            // Watch for 7 seconds for a quick manual spelling fix.
            try? await Task.sleep(nanoseconds: 7_000_000_000)
            guard !Task.isCancelled else { return }

            guard let currentValue = AXFocus.string(element, kAXValueAttribute),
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

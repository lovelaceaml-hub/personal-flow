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

        watchTask = Task { [weak self] in
            // Let the target app finish committing the Cmd+V paste.
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }

            guard let element = Self.focusedElement(),
                  let baselineValue = Self.readStringValue(element) else {
                return
            }

            // Watch for 7 seconds for a quick manual spelling fix.
            try? await Task.sleep(nanoseconds: 7_000_000_000)
            guard !Task.isCancelled, let self else { return }

            guard let currentValue = Self.readStringValue(element),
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

            _ = self
            onCorrection(correction.wrong, correction.correct)
        }
    }

    private static func focusedElement() -> AXUIElement? {
        let sys = AXUIElementCreateSystemWide()
        var ref: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(sys, kAXFocusedUIElementAttribute as CFString, &ref)
        guard err == .success, let ref else { return nil }
        return unsafeDowncast(ref, to: AXUIElement.self)
    }

    private static func readStringValue(_ element: AXUIElement) -> String? {
        var ref: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &ref)
        guard err == .success else { return nil }
        return ref as? String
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

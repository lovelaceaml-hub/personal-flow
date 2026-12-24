import AppKit
import PersonalFlowContracts

/// Clean up on the Mac: the shared rules with the Mac's own spelling correction. Nothing leaves this Mac.
@MainActor
enum MacCleanup {
    static func clean(_ text: String, protected: Set<String>) -> String {
        if LocalCleanup.isInAnotherLanguage(text) { return LocalCleanup.clean(text) }
        let checker = NSSpellChecker.shared
        let tag = NSSpellChecker.uniqueSpellDocumentTag()
        defer { checker.closeSpellDocument(withTag: tag) }
        return LocalCleanup.clean(text) { word, _, _ in
            // Only plain lowercase words. A capital may be a name.
            guard word == word.lowercased(), !protected.contains(word) else { return nil }
            let range = NSRange(location: 0, length: word.utf16.count)
            guard checker.checkSpelling(of: word, startingAt: 0, language: "en", wrap: false, inSpellDocumentWithTag: tag, wordCount: nil).length > 0 else { return nil }
            return checker.correction(forWordRange: range, in: word, language: "en", inSpellDocumentWithTag: tag)
        }
    }
}

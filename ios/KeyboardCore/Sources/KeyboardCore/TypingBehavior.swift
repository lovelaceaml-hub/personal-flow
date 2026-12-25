import Foundation
import PersonalFlowContracts
#if canImport(UIKit)
import UIKit

extension UITextInputTraits {
    /// The host's field cannot hold a line break. Message boxes with a Send key hold several lines, and
    /// Done and Next appear on both kinds, so those do not count.
    @MainActor var isSingleLineField: Bool {
        switch returnKeyType ?? .default {
        case .go, .google, .join, .route, .search, .yahoo: return true
        default: break
        }
        switch keyboardType ?? .default {
        case .URL, .webSearch: return true
        default: return false
        }
    }

    /// The field takes messages or longer text. A title or a form asks for Done, Next or Continue.
    @MainActor var isForSentences: Bool {
        !isSingleLineField && [.default, .send].contains(returnKeyType ?? .default)
    }
}
#endif

/// The small habits that decide whether a keyboard feels like a keyboard.
///
/// Auto-capitalising the first word of a sentence and turning a double space into a full
/// stop are two of the handful of things every iOS user has in their fingers without ever
/// having been told. Getting them wrong is not a missing feature — it is a keyboard that
/// feels broken. They are pure functions here, with tests, rather than conditions buried in
/// a view, because they are decided from the text around the cursor and that is exactly the
/// kind of logic that rots quietly.
public enum TypingBehavior {

    /// Mirrors `UITextAutocapitalizationType` without importing UIKit, so this file still
    /// builds and tests on the Mac.
    public enum Autocapitalization: Sendable, Equatable {
        case none, words, sentences, allCharacters
    }

    /// Whether shift should be on for the next character.
    ///
    /// `before` is the document text preceding the cursor, which is all a keyboard
    /// extension gets — and it can be `nil` (an empty field) or truncated by the system, so
    /// the rules only ever look at its tail.
    static func shouldCapitalizeNext(
        before: String?,
        mode: Autocapitalization
    ) -> Bool {
        switch mode {
        case .none:
            return false
        case .words:
            return before?.last?.isWhitespace ?? true
        case .allCharacters:
            return true
        case .sentences:
            break
        }

        return SmartPunctuation.capitalizes(before: before)
    }

    /// iOS's window for the double-space shortcut. Two spaces a minute apart are two
    /// spaces; two spaces in the same breath are a full stop.
    static let doubleSpaceWindow: TimeInterval = 1.0

    /// Whether this space should become ". " — replacing the space already typed.
    ///
    /// Refused after anything that is not a word: a double space following a full stop, an
    /// existing space, or the start of the field would produce "..", " ." or a leading
    /// stop, all of which are worse than the extra space he asked for.
    static func completesSentence(
        before: String?,
        secondsSincePreviousSpace: TimeInterval
    ) -> Bool {
        guard secondsSincePreviousSpace <= doubleSpaceWindow else { return false }
        guard let before, before.hasSuffix(" ") else { return false }
        let withoutSpace = before.dropLast()
        guard let previous = withoutSpace.last else { return false }
        return previous.isLetter || previous.isNumber || ")]}\"'".contains(previous)
    }

    /// "i" and its contractions are always written with a capital.
    static func capitalizingI(_ word: String) -> String {
        ["i", "i'm", "i'll", "i've", "i'd"].contains(word.replacingOccurrences(of: "’", with: "'"))
            ? "I" + word.dropFirst() : word
    }

    /// The lowercase "i" or contraction to capitalize once `boundary` follows it.
    /// "i." waits for the next space, because it may be the start of "i.e.".
    static func lowercaseI(before: String?, boundary: String) -> String? {
        guard let before else { return nil }
        let token = before.suffix(8).split(omittingEmptySubsequences: false, whereSeparator: \.isWhitespace).last ?? ""
        let word = String(token.drop(while: { "([\"“'‘".contains($0) }))
        if word == "i." {
            // A line that starts with "i." is an outline marker.
            let line = before.reversed().prefix(while: { !$0.isNewline })
            return ".,!?".contains(boundary) || line.dropFirst(2).allSatisfy(\.isWhitespace) ? nil : word
        }
        if word == "i" && boundary == "." { return nil }
        return capitalizingI(word) == word ? nil : word
    }

    /// Suggestions may replace a word ending at the cursor, with punctuation left intact.
    static func suggestionWord(before: String?, after: String?) -> String? {
        func isWordCharacter(_ character: Character) -> Bool {
            character.isLetter || character == "'" || character == "’"
        }
        if let first = after?.first, isWordCharacter(first) || first.isNumber { return nil }
        guard let before, before.last?.isLetter == true else { return nil }
        let suffix = before.reversed().prefix(while: isWordCharacter)
        guard (2...24).contains(suffix.count), suffix.last?.isLetter == true else { return nil }
        let word = String(suffix.reversed())
        return word
    }

    /// A quote or bracket that ends a word, as Apple's keyboard corrects there too. Not in a call such as "run(it)".
    static func closesWord(_ mark: String, after before: String?) -> Bool {
        guard [")", "\"", "”"].contains(mark), let before, before.last?.isLetter == true else { return false }
        let run = before.suffix(160).reversed().prefix(while: { !$0.isWhitespace }).reversed()
        guard let open = run.lastIndex(of: "("), open > run.startIndex else { return true }
        return !run[run.index(before: open)].isLetter && !run[run.index(before: open)].isNumber
    }

    /// ASCII word shape used by the conservative tap-correction engine. Keep
    /// this separate from prediction prefixes, which intentionally allow one
    /// letter and Unicode input.
    static func isCorrectionWord(_ word: String, minimumLength: Int = 3) -> Bool {
        guard (minimumLength...24).contains(word.count), word.first?.isLetter == true,
              word.last?.isLetter == true else { return false }
        var previousWasApostrophe = false
        for scalar in word.unicodeScalars {
            if (65...90).contains(scalar.value) || (97...122).contains(scalar.value) {
                previousWasApostrophe = false
            } else if (scalar.value == 39 || scalar.value == 0x2019), !previousWasApostrophe {
                previousWasApostrophe = true
            } else {
                return false
            }
        }
        return true
    }

    static func suggestionInsertion(_ word: String, after: String) -> String {
        after.isEmpty ? word + " " : word
    }

    /// Adds a leading space when inserting dictated text right after a word/punctuation without trailing space.
    /// A list gets a line of its own instead.
    static func smartInsertionText(_ text: String, before: String?, after: String?, isSingleLine: Bool = false) -> String {
        var result = SmartFormatting.placed(text, before: before, after: after, isSingleLine: isSingleLine)
        if let before, let last = before.last, !last.isWhitespace && !last.isNewline && !"([\"'“".contains(last) {
            if !result.hasPrefix(" ") && !result.hasPrefix("\n") {
                result = " " + result
            }
        }
        if let after, let first = after.first, first.isLetter || first.isNumber {
            if !result.hasSuffix(" ") && !result.hasSuffix("\n") {
                result += " "
            }
        }
        return result
    }
}

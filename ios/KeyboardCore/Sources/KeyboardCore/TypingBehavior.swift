import Foundation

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

        guard let before, !before.isEmpty else { return true }   // start of the field
        // Trailing spaces do not end a sentence, they follow one. A single trailing space
        // after "Hi." still means the next word starts a sentence.
        var tail = Substring(before)
        while let last = tail.last, last == " " || last == "\u{00A0}" { tail = tail.dropLast() }
        guard let last = tail.last else { return true }           // nothing but spaces
        if last.isNewline { return true }
        guard ".!?".contains(last) else { return false }
        // A sentence-ending mark only starts a new sentence once it has been followed by a
        // space. "Hi." with the cursor right after the stop is still mid-word territory.
        return before.hasSuffix(" ") || before.hasSuffix("\u{00A0}")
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

    /// Standalone lowercase "i" preceded by whitespace or start of field -> "I" when space/punctuation follows.
    static func shouldCapitalizeStandaloneI(before: String?) -> Bool {
        guard let before, before.hasSuffix("i") else { return false }
        let prefix = before.dropLast()
        guard let prev = prefix.last else { return true }
        return prev.isWhitespace || prev.isNewline || "([\"'".contains(prev)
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

    /// The bar has room for two words. Ask the system for completions only
    /// when spelling guesses alone did not fill both positions.
    static func suggestionWords(for typed: String, guesses: [String],
                                completions: () -> [String]) -> [String] {
        var words: [String] = []
        for candidate in guesses where candidate != typed && !words.contains(candidate) {
            words.append(candidate)
            if words.count == 2 { return words }
        }
        for candidate in completions() where candidate != typed && !words.contains(candidate) {
            words.append(candidate)
            if words.count == 2 { break }
        }
        return words
    }

    static func suggestionInsertion(_ word: String, after: String) -> String {
        after.isEmpty ? word + " " : word
    }

    /// Adds a leading space when inserting dictated text right after a word/punctuation without trailing space.
    static func smartInsertionText(_ text: String, before: String?, after: String?) -> String {
        var result = text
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

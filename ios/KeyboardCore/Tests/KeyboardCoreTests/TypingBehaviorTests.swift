import Foundation
import Testing
@testable import KeyboardCore

@Suite("Auto-capitalisation follows the sentence, not the keystroke")
struct AutoCapitalizationTests {

    private func capitalises(_ before: String?, _ mode: TypingBehavior.Autocapitalization = .sentences) -> Bool {
        TypingBehavior.shouldCapitalizeNext(before: before, mode: mode)
    }

    @Test("an empty field starts capitalised")
    func emptyField() {
        #expect(capitalises(nil))
        #expect(capitalises(""))
        #expect(capitalises("   "))
    }

    @Test("mid-sentence stays lower case")
    func midSentence() {
        #expect(!capitalises("Hello there"))
        #expect(!capitalises("Hello "))
        #expect(!capitalises("we met on tuesday,"))
    }

    @Test("after a finished sentence and a space, capitalise")
    func afterSentence() {
        #expect(capitalises("Hello there. "))
        #expect(capitalises("Really! "))
        #expect(capitalises("Did you? "))
        #expect(capitalises("Hello there.  "))     // two spaces still ends a sentence
    }

    @Test("a full stop with the cursor right after it does not capitalise yet")
    func stopWithoutSpace() {
        // "3.14" and "e.g." are the cases this protects: capitalising straight after a dot
        // turns a decimal into "3.14" → "3.1" + "4"… and an abbreviation into nonsense.
        #expect(!capitalises("Hello there."))
        #expect(!capitalises("3."))
    }

    @Test("a new line starts a sentence")
    func afterNewline() {
        #expect(capitalises("Shopping list:\n"))
        #expect(capitalises("one\n"))
    }

    @Test("the field's own setting wins")
    func respectsFieldMode() {
        // A username or URL field asks for no capitalisation and must get none, however
        // sentence-like the text looks.
        #expect(!capitalises("Hello. ", .none))
        #expect(!capitalises("", .none))
        #expect(capitalises("hello", .allCharacters))
        #expect(capitalises("hello. ", .words))
        #expect(!capitalises("hello", .words))
        #expect(capitalises(nil, .words))
    }
}

@Suite("Double space becomes a full stop, but only where it should")
struct DoubleSpaceTests {

    private func completes(_ before: String?, _ elapsed: TimeInterval = 0.2) -> Bool {
        TypingBehavior.completesSentence(before: before, secondsSincePreviousSpace: elapsed)
    }

    @Test("two quick spaces after a word become a full stop")
    func afterWord() {
        #expect(completes("see you at seven "))
        #expect(completes("room 7 "))
        #expect(completes("(as agreed) "))
        #expect(completes("\"quoted\" "))
    }

    @Test("two spaces far apart are just two spaces")
    func outsideTheWindow() {
        // He paused, came back, and hit space again. Turning that into a full stop would be
        // the keyboard inventing punctuation he never asked for.
        #expect(!completes("see you at seven ", 5))
        #expect(!completes("see you at seven ", TypingBehavior.doubleSpaceWindow + 0.01))
    }

    @Test("never after punctuation, another space, or nothing at all")
    func refusesWhereItWouldBeWrong() {
        #expect(!completes("done. "))          // would produce ".."
        #expect(!completes("done ! "))
        #expect(!completes("word  "))          // already two spaces
        #expect(!completes(" "))               // start of the field
        #expect(!completes(""))
        #expect(!completes(nil))
    }

    @Test("a space that has not been typed yet is not a double space")
    func requiresATrailingSpace() {
        #expect(!completes("hello"))
    }
}

@Suite("Suggestion work")
struct SuggestionWorkTests {
    @Test func skipCompletionsWhenRepairsFillBothPositions() {
        var reads = 0
        let result = KeyboardPredictions.suggestionWords(
            for: "sen", before: "sen", capitalized: false, index: nil, corrections: [],
            correctionsForPrefix: { ["sen", "send", "send", "sent"] }) {
            reads += 1
            return ["sense"]
        }
        #expect(result == ["send", "sent"])
        #expect(reads == 0)
    }

    @Test func completionsOnlyFillRemainingUniquePositions() {
        var reads = 0
        let result = KeyboardPredictions.suggestionWords(
            for: "sen", before: "sen", capitalized: false, index: nil, corrections: [],
            correctionsForPrefix: { ["send", "sen"] }) {
            reads += 1
            return ["send", "sen", "sense", "sent"]
        }
        #expect(result == ["send", "sense"])
        #expect(reads == 1)
    }
}

@Suite("Tap correction token guards")
struct CorrectionWordTests {
    @Test func acceptsWordsAndContractionsButRejectsUnsafeTokens() {
        #expect(TypingBehavior.isCorrectionWord("hello"))
        #expect(TypingBehavior.isCorrectionWord("don't"))
        #expect(TypingBehavior.isCorrectionWord("don’t"))
        #expect(!TypingBehavior.isCorrectionWord("a"))
        #expect(!TypingBehavior.isCorrectionWord("3.14"))
        #expect(!TypingBehavior.isCorrectionWord("can't'"))
        #expect(!TypingBehavior.isCorrectionWord("hello-world"))
    }
}

@Suite("Capital I")
struct CapitalITests {
    @Test func contractionsAndTheWordAlone() {
        for (word, expected) in [("i", "I"), ("i'm", "I'm"), ("i’ll", "I’ll"), ("i've", "I've"), ("i'd", "I'd")] {
            #expect(TypingBehavior.capitalizingI(word) == expected)
            #expect(TypingBehavior.lowercaseI(before: "so " + word, boundary: " ") == word)
            #expect(TypingBehavior.lowercaseI(before: "(" + word, boundary: ",") == word)
        }
        for word in ["it", "ill", "id", "in", "I'm", "hi", "wifi"] {
            #expect(TypingBehavior.capitalizingI(word) == word)
            #expect(TypingBehavior.lowercaseI(before: "so " + word, boundary: " ") == nil)
        }
    }

    @Test func aPeriodWaitsBecauseItMayStartAnAbbreviation() {
        #expect(TypingBehavior.lowercaseI(before: "big cats, i", boundary: ".") == nil)
        #expect(TypingBehavior.lowercaseI(before: "big cats, i.e", boundary: ".") == nil)
        #expect(TypingBehavior.lowercaseI(before: "so am i.", boundary: " ") == "i.")
        #expect(TypingBehavior.lowercaseI(before: "so am i.", boundary: "\n") == "i.")
        #expect(TypingBehavior.lowercaseI(before: "i.", boundary: " ") == nil)
        #expect(TypingBehavior.lowercaseI(before: "i ", boundary: " ") == nil)
        #expect(TypingBehavior.lowercaseI(before: nil, boundary: " ") == nil)
    }
}

@Suite("Inserting dictation at the cursor")
struct DictationInsertionTests {
    @Test func listsGetTheirOwnLinesAndSentencesGetSpaces() {
        let list = "- Milk\n- Eggs"
        for (text, before, after, expected) in [
            (list, "Buy", nil, "\n" + list), (list, "Buy ", "now", "\n" + list + "\n"), (list, "Hi.\n", nil, list), (list, nil, nil, list),
            ("Buy milk.", "Hi.", nil, " Buy milk."), ("Buy milk", "Hi. ", "now", "Buy milk "), ("milk", "(", nil, "milk"),
        ] as [(String, String?, String?, String)] {
            #expect(TypingBehavior.smartInsertionText(text, before: before, after: after) == expected)
        }
        #expect(TypingBehavior.smartInsertionText("- Milk", before: "Buy", after: "now", isSingleLine: true) == " - Milk ")
    }

    @Test("Undo and Use Raw remove exactly what was inserted", arguments: [("Buy", "now"), ("Buy ", ""), ("Hi.\n", "\nBye"), ("", "now")])
    func undoRemovesTheInsertion(before: String, after: String) {
        let field = KeyboardDocument(id: UUID(), revision: 1, before: before, after: after, hasSelection: false)
        let inserted = TypingBehavior.smartInsertionText("- Milk\n- Eggs", before: before, after: after)
        let raw = TypingBehavior.smartInsertionText("bullet point milk bullet point eggs", before: before, after: after)
        let live = before + inserted
        let now = KeyboardDocument(id: field.id, revision: 2, before: live, after: after, hasSelection: false)
        #expect(KeyboardEditReceipt(field.afterInserting(inserted, revision: 2)).isCurrent(at: now))
        #expect(live.hasSuffix(inserted))
        #expect(String(live.dropLast(inserted.count)) == before)
        #expect(!raw.contains("\n"), "The words as spoken are a sentence, so they get a space.")
    }
}

#if canImport(UIKit)
import UIKit

@MainActor @Suite("One-line fields")
struct SingleLineFieldTests {
    @Test func searchAndAddressFieldsHoldOneLine() {
        let field = UITextField()
        for key in [UIReturnKeyType.search, .go, .google, .yahoo, .route, .join] {
            field.returnKeyType = key
            #expect(field.isSingleLineField)
        }
        for key in [UIReturnKeyType.default, .send, .done, .next, .continue] {
            field.returnKeyType = key
            #expect(!field.isSingleLineField)
        }
        for keyboard in [UIKeyboardType.URL, .webSearch] {
            field.keyboardType = keyboard
            #expect(field.isSingleLineField)
        }
    }

    /// Clean up ends a message with a period, but not a title, a name or a search.
    @Test func onlyMessageFieldsAreForSentences() {
        let field = UITextField()
        for key in [UIReturnKeyType.default, .send, .done, .next, .continue, .search] {
            field.returnKeyType = key
            #expect(field.isForSentences == [.default, .send].contains(key))
        }
    }
}
#endif

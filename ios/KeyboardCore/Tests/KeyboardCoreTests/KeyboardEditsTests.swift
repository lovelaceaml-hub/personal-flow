import Foundation
import Testing
@testable import KeyboardCore

struct KeyboardEditsTests {
    private let id = UUID()

    private func field(_ revision: Int = 1, selected: Bool = false, before: String = "The ") -> KeyboardDocument {
        KeyboardDocument(id: id, revision: revision, before: before, after: "next", hasSelection: selected)
    }

    @Test func undoRejectsAnyOtherTextFieldOrSelectionAndHasAnExactDeadline() {
        let undo = CorrectionUndo(receipt: KeyboardEditReceipt(field()), remove: "The ", restore: "Teh ", expires: 10)
        let returned = undo.followed(by: "\n", revision: 9)
        #expect(returned.remove == "The \n" && returned.restore == "Teh \n" && returned.expires == 10)
        #expect(returned.receipt.document.before == undo.receipt.document.before + "\n")
        #expect(undo.isValid(at: field(), beforeCursor: "The ", now: 9.99))
        #expect(!undo.isValid(at: field(), beforeCursor: "The ", now: 10))
        #expect(!undo.isValid(at: field(), beforeCursor: "the ", now: 9))
        #expect(!undo.isValid(at: field(2, before: "The x"), beforeCursor: "The ", now: 9))
        #expect(!undo.isValid(at: field(selected: true), beforeCursor: "The ", now: 9))
        let other = KeyboardDocument(id: UUID(), revision: 1, before: "The ", after: "next", hasSelection: false)
        #expect(!undo.isValid(at: other, beforeCursor: "The ", now: 9))
        // The host's report of the edit, once or twice, changes nothing.
        #expect(undo.isValid(at: field(2), beforeCursor: "The ", now: 9))
        #expect(undo.isValid(at: field(3), beforeCursor: "The ", now: 9))
    }

    @Test func evidenceRejectsWeakAutomaticInsertionAndBoosts() throws {
        let centers = (0..<26).map { CGPoint(x: Double($0), y: 0) }
        let path = [CGPoint(x: 0.1, y: 0), CGPoint(x: 1.1, y: 0)]
        func evidence(_ score: Double, _ next: Double, _ recovery: Bool = false, _ boost: Bool = false) -> SwipeEvidence? {
            SwipeEvidence(path: path, centers: SwipeKeys(centers), layout: .portrait, candidates: [
                .init(word: "ab", score: score, usedRecovery: recovery, usedWordBoost: boost),
                .init(word: "abb", score: next)
            ], inserted: "Ab", passive: true)
        }
        var profile = SwipeCalibration()
        #expect(evidence(0.05, 0.8, true) == nil)
        #expect(evidence(0.05, 0.8, false, true) == nil)
        let ambiguous = try #require(evidence(0.1, 0.15))
        let accepted4 = !ambiguous.apply(to: &profile)
        #expect(accepted4)
        let accepted5 = ambiguous.apply(to: &profile, correction: "Abb")
        #expect(accepted5)
        let poor = try #require(evidence(0.7, 1.4))
        let accepted6 = !poor.apply(to: &profile)
        #expect(accepted6)
        let strong = try #require(evidence(0.05, 0.8))
        let accepted7 = strong.apply(to: &profile)
        #expect(accepted7)
    }
}

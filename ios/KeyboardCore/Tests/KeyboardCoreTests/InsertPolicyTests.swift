import Foundation
import PersonalFlowContracts
import Testing
@testable import KeyboardCore

/// Auto-insert is the one place where a bug types text into the wrong app. Every branch of
/// the identity check gets a test, and the default for anything unproven is "ask", never "type".
@Suite("Auto-insert requires request + instance + generation + expiry to all match")
struct InsertPolicyTests {

    private let instanceID = UUID()
    private let requestID = UUID()
    private let generation = 4
    private let now = Date(timeIntervalSince1970: 1_785_000_000)

    private func result(
        state: String = "done",
        text: String? = "Hello there.",
        requestID: UUID? = nil,
        ownerInstance: UUID? = nil,
        ownerGeneration: Int? = nil,
        expiresIn: TimeInterval = 300,
        errorCode: String? = nil
    ) -> Envelope<ResultPayload> {
        Envelope(
            kind: .result,
            requestID: requestID ?? self.requestID,
            createdAt: now,
            expiresAt: now.addingTimeInterval(expiresIn),
            owner: Owner(
                keyboardInstanceID: ownerInstance ?? instanceID,
                generation: ownerGeneration ?? generation
            ),
            payload: ResultPayload(
                state: state, text: text, isPolished: true,
                source: "iphone_keyboard", errorCode: errorCode
            )
        )
    }

    private var liveIdentity: KeyboardIdentity {
        KeyboardIdentity(instanceID: instanceID, generation: generation, awaitingRequestID: requestID)
    }

    @Test("everything matches → auto-insert")
    func happyPath() {
        #expect(InsertPolicy.decide(result: result(), identity: liveIdentity, now: now) == .autoInsert("Hello there."))
    }

    @Test("a different request id → Insert button, not a silent paste")
    func requestMismatch() {
        let decision = InsertPolicy.decide(result: result(requestID: UUID()), identity: liveIdentity, now: now)
        #expect(decision == .offerButton("Hello there.", reason: .requestMismatch))
    }

    @Test("a result addressed to an older keyboard instance → Insert button")
    func instanceMismatch() {
        // iOS creates a new extension instance per host app; text meant for Notes must not
        // land in Messages just because both used the same keyboard.
        let decision = InsertPolicy.decide(result: result(ownerInstance: UUID()), identity: liveIdentity, now: now)
        #expect(decision == .offerButton("Hello there.", reason: .instanceMismatch))
    }

    @Test("a stale generation → Insert button")
    func generationMismatch() {
        let decision = InsertPolicy.decide(result: result(ownerGeneration: generation - 1), identity: liveIdentity, now: now)
        #expect(decision == .offerButton("Hello there.", reason: .generationMismatch))
    }

    @Test("an expired envelope → Insert button, even when identity is perfect")
    func expired() {
        let decision = InsertPolicy.decide(result: result(), identity: liveIdentity, now: now.addingTimeInterval(301))
        #expect(decision == .offerButton("Hello there.", reason: .expired))
    }

    @Test("expiry is checked before identity so the reason names the real cause")
    func expiryReportedFirst() {
        let decision = InsertPolicy.decide(
            result: result(requestID: UUID()), identity: liveIdentity, now: now.addingTimeInterval(301)
        )
        #expect(decision == .offerButton("Hello there.", reason: .expired))
    }

    @Test("no awaited request at all → Insert button")
    func notAwaiting() {
        let identity = KeyboardIdentity(instanceID: instanceID, generation: generation, awaitingRequestID: nil)
        #expect(InsertPolicy.decide(result: result(), identity: identity, now: now)
                == .offerButton("Hello there.", reason: .requestMismatch))
    }

    @Test("non-terminal and failed states never insert", arguments: [
        ("recording", InsertDecision.Reason.notReady),
        ("queued", .notReady),
        ("cancelled", .failed),
        ("session_dead", .failed),
        ("expired", .failed),
        ("failed", .failed)
    ])
    func nonInsertableStates(state: String, reason: InsertDecision.Reason) {
        let decision = InsertPolicy.decide(result: result(state: state), identity: liveIdentity, now: now)
        #expect(decision == .none(reason: reason))
        #expect(decision.text == nil)
    }

    @Test("done with empty or missing text never inserts", arguments: [nil, ""])
    func emptyText(text: String?) {
        let decision = InsertPolicy.decide(result: result(text: text), identity: liveIdentity, now: now)
        #expect(decision == .none(reason: .emptyText))
    }
}

@Suite("QWERTY layout and shift")
struct LayoutTests {

    @Test("letter rows are the real QWERTY rows")
    func letterRows() {
        let layout = KeyboardLayout.layout(for: .letters, hasGlobeKey: true)
        #expect(layout.rows.count == 4)
        #expect(layout.rows[0] == "qwertyuiop".map { .character(String($0)) })
        #expect(layout.rows[1].count == 9)
        #expect(layout.rows[2].first == .shift)
        #expect(layout.rows[2].last == .backspace)
    }

    @Test("the globe key appears only when another keyboard exists")
    func globeKey() {
        let with = KeyboardLayout.layout(for: .letters, hasGlobeKey: true)
        let without = KeyboardLayout.layout(for: .letters, hasGlobeKey: false)
        #expect(with.rows[3].contains(.globe))
        #expect(!without.rows[3].contains(.globe))
    }

    @Test("the bottom row is 123 · (globe) · space · return, and nothing else")
    func bottomRowIsTheReferenceLayout() {
        // Phase 3B moved dictation out of the key rows and onto the Start pill above them,
        // and dropped the `,`/`.` keys with it. This test is here so that layout is a
        // decision with a name on it rather than something a later edit can drift back.
        #expect(KeyboardLayout.layout(for: .letters, hasGlobeKey: false).rows[3]
            == [.plane(.numbers, label: "123"), .space, .return("return")])
        #expect(KeyboardLayout.layout(for: .letters, hasGlobeKey: true, returnLabel: "send").rows[3]
            == [.plane(.numbers, label: "123"), .globe, .space, .return("send")])
    }

    @Test("every plane is reachable and can get back to letters")
    func planesReachable() {
        let letters = KeyboardLayout.layout(for: .letters, hasGlobeKey: false)
        #expect(letters.rows[3].contains(.plane(.numbers, label: "123")))
        let numbers = KeyboardLayout.layout(for: .numbers, hasGlobeKey: false)
        #expect(numbers.rows[2].contains(.plane(.symbols, label: "#+=")))
        #expect(numbers.rows[3].contains(.plane(.letters, label: "ABC")))
        let symbols = KeyboardLayout.layout(for: .symbols, hasGlobeKey: false)
        #expect(symbols.rows[3].contains(.plane(.letters, label: "ABC")))
    }

    @Test("shift: tap capitalises one letter, double-tap locks, tap again unlocks")
    func shift() {
        var shift = ShiftState.off

        shift.tapped(withinDoubleTapWindow: false)
        #expect(shift == .oneShot)
        #expect(shift.producesUppercase)
        shift.consumedByCharacter()
        #expect(shift == .off, "one-shot shift must fall away after a single character")

        shift.tapped(withinDoubleTapWindow: false)
        shift.tapped(withinDoubleTapWindow: true)
        #expect(shift == .locked)
        shift.consumedByCharacter()
        #expect(shift == .locked, "caps lock must survive typing")

        shift.tapped(withinDoubleTapWindow: false)
        #expect(shift == .off)
        #expect(!shift.producesUppercase)
    }
}

// MARK: - Regressions from the Phase 3 independent review

@Suite("Phase 3 review regressions")
struct Phase3ReviewRegressionTests {

    private func result(
        requestID: UUID, owner: Owner, text: String = "hello", expiresIn: TimeInterval = 300
    ) -> Envelope<ResultPayload> {
        let now = Date()
        return Envelope(
            kind: .result, requestID: requestID, createdAt: now,
            expiresAt: now.addingTimeInterval(expiresIn), owner: owner,
            payload: ResultPayload(state: "done", text: text, isPolished: true,
                                   source: "iphone_keyboard", errorCode: nil)
        )
    }

    @Test("a failure does not disable the mic key")
    func failureDoesNotBrickTheKey() {
        // The state he most wants to retry from is the one that just failed. `.failed` used
        // to be treated as blocking, and nothing ever cleared it, so one unreachable-Mac
        // dictation killed the key for the life of that keyboard instance.
        #expect(KeyboardSession.Status.failed("Can't reach the Mac — it's saved").allowsDictation)
        #expect(KeyboardSession.Status.deadSession.allowsDictation)
        #expect(KeyboardSession.Status.idle.allowsDictation)

        // The two that genuinely make the key useless: nothing the keyboard does can reach
        // the app without them.
        #expect(!KeyboardSession.Status.noFullAccess.allowsDictation)
        #expect(!KeyboardSession.Status.appGroupUnavailable("x").allowsDictation)

        // And a dictation already in flight still refuses a second one.
        #expect(!KeyboardSession.Status.recording.allowsDictation)
        #expect(!KeyboardSession.Status.uploading.allowsDictation)
        #expect(!KeyboardSession.Status.waitingForHost.allowsDictation)
    }

    @Test("moving to another field in the same app offers a button instead of typing")
    func fieldChangeBlocksAutoInsert() {
        // iOS makes one extension instance per host APP, so instance + generation cannot
        // see a move from a note's title to its body. The User Manual promises fields.
        let instance = UUID()
        let requestID = UUID()
        let owner = Owner(keyboardInstanceID: instance, generation: 3)

        let sameField = InsertPolicy.decide(
            result: result(requestID: requestID, owner: owner),
            identity: KeyboardIdentity(instanceID: instance, generation: 3,
                                       awaitingRequestID: requestID,
                                       documentRevision: 7, awaitingDocumentRevision: 7)
        )
        #expect(sameField == .autoInsert("hello"))

        let movedOn = InsertPolicy.decide(
            result: result(requestID: requestID, owner: owner),
            identity: KeyboardIdentity(instanceID: instance, generation: 3,
                                       awaitingRequestID: requestID,
                                       documentRevision: 8, awaitingDocumentRevision: 7)
        )
        #expect(movedOn == .offerButton("hello", reason: .fieldChanged))
    }

    @Test("the field check runs last, so a clearer cause still wins the message")
    func fieldChangeDoesNotMaskOtherCauses() {
        // If the request id is wrong AND he moved, the reason shown should be the request
        // mismatch — the more fundamental fact.
        let instance = UUID()
        let owner = Owner(keyboardInstanceID: instance, generation: 1)
        let decision = InsertPolicy.decide(
            result: result(requestID: UUID(), owner: owner),
            identity: KeyboardIdentity(instanceID: instance, generation: 1,
                                       awaitingRequestID: UUID(),
                                       documentRevision: 2, awaitingDocumentRevision: 1)
        )
        #expect(decision == .offerButton("hello", reason: .requestMismatch))
    }

    /// This test used to assert the opposite, and the reversal is deliberate, not drift.
    ///
    /// The Phase 3 review added `.` and `,` to the letters plane because there were none.
    /// The Phase 3B plan removes them again — Anthony's instruction, following his
    /// reference keyboard, whose bottom row is `123 · space · return` and nothing else.
    /// Recorded here rather than silently deleted so the next reader knows the cost: the
    /// double-space shortcut produces a full stop, never a comma, so a comma now means a
    /// trip to the 123 plane. One line in `KeyboardLayout` puts them back.
    @Test("punctuation lives on the 123 plane, not around the space bar")
    func lettersPlaneHasNoPunctuationKeys() {
        let letters = KeyboardLayout.layout(for: .letters, hasGlobeKey: false).rows.flatMap { $0 }
        #expect(!letters.contains(.character(".")))
        #expect(!letters.contains(.character(",")))
        // …and it is genuinely reachable there, which is what makes the removal survivable.
        let numbers = KeyboardLayout.layout(for: .numbers, hasGlobeKey: false).rows.flatMap { $0 }
        #expect(numbers.contains(.character(".")))
        #expect(numbers.contains(.character(",")))
    }
}

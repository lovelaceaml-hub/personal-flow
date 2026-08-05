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
        // The dictate key is ours and is always present.
        #expect(with.rows[3].contains(.dictate))
        #expect(without.rows[3].contains(.dictate))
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

import Foundation
import PersonalFlowContracts

/// Whether a result may be typed into Anthony's text field without him asking again.
///
/// The contract is deliberately strict: *"Auto-insert only when request ID + keyboard
/// instance ID + generation + expiry all match; else an 'Insert' button."* Getting this
/// wrong means text landing in the wrong app, or in the wrong field, after he has moved on
/// — so it is a pure function with its own tests rather than logic buried in a view.
public enum InsertDecision: Sendable, Equatable {
    /// Every identity check passed: insert it.
    case autoInsert(String)
    /// The text is real but ownership is not provable — show an explicit "Insert" button.
    case offerButton(String, reason: Reason)
    /// Nothing to insert.
    case none(reason: Reason)

    public enum Reason: String, Sendable {
        case requestMismatch = "request_mismatch"
        case instanceMismatch = "instance_mismatch"
        case generationMismatch = "generation_mismatch"
        case expired
        case fieldChanged = "field_changed"
        case notReady = "not_ready"
        case emptyText = "empty_text"
        case failed
    }

    public var text: String? {
        switch self {
        case .autoInsert(let text): return text
        case .offerButton(let text, _): return text
        case .none: return nil
        }
    }
}

public struct KeyboardIdentity: Sendable, Equatable {
    public let instanceID: UUID
    public let generation: Int
    public let awaitingRequestID: UUID?
    /// The document revision now, and the one this dictation started in. iOS creates a new
    /// extension instance per host APP, so the instance id alone cannot tell that he moved
    /// from a note's title to its body, or tapped elsewhere in the same message — and the
    /// User Manual promises fields, not only apps. (Added by the Phase 3 review.)
    public let documentRevision: Int
    public let awaitingDocumentRevision: Int

    public init(
        instanceID: UUID, generation: Int, awaitingRequestID: UUID?,
        documentRevision: Int = 0, awaitingDocumentRevision: Int = 0
    ) {
        self.instanceID = instanceID
        self.generation = generation
        self.awaitingRequestID = awaitingRequestID
        self.documentRevision = documentRevision
        self.awaitingDocumentRevision = awaitingDocumentRevision
    }
}

public enum InsertPolicy {
    public static func decide(
        result: Envelope<ResultPayload>,
        identity: KeyboardIdentity,
        now: Date = Date()
    ) -> InsertDecision {
        let payload = result.payload

        // Terminal non-success states carry no text to insert.
        switch payload.state {
        case "done": break
        case "cancelled", "expired", "session_dead", "failed":
            return .none(reason: .failed)
        default:
            return .none(reason: .notReady)
        }

        guard let text = payload.text, !text.isEmpty else {
            return .none(reason: .emptyText)
        }

        // Order matters: report the FIRST thing that is wrong, so the reason shown to
        // Anthony (and written to the log) names the actual cause.
        if result.isExpired(now: now) {
            return .offerButton(text, reason: .expired)
        }
        guard let awaiting = identity.awaitingRequestID, awaiting == result.requestID else {
            return .offerButton(text, reason: .requestMismatch)
        }
        guard result.owner.keyboardInstanceID == identity.instanceID else {
            return .offerButton(text, reason: .instanceMismatch)
        }
        guard result.owner.generation == identity.generation else {
            return .offerButton(text, reason: .generationMismatch)
        }
        guard identity.documentRevision == identity.awaitingDocumentRevision else {
            return .offerButton(text, reason: .fieldChanged)
        }
        return .autoInsert(text)
    }
}

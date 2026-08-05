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

    public init(instanceID: UUID, generation: Int, awaitingRequestID: UUID?) {
        self.instanceID = instanceID
        self.generation = generation
        self.awaitingRequestID = awaitingRequestID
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
        return .autoInsert(text)
    }
}

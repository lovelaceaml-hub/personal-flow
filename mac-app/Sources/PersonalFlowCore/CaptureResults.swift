import Foundation

/// Dictation output used by the Mac hotkey state machine.
public struct DictateResponse: Sendable, Equatable {
    public let requestID: UUID
    public let text: String
    public let rawText: String
    public let polished: Bool

    public init(requestID: UUID, text: String, rawText: String, polished: Bool) {
        self.requestID = requestID
        self.text = text
        self.rawText = rawText
        self.polished = polished
    }
}

/// Selection rewrite output used by the Mac hotkey state machine.
public struct CommandResponse: Sendable, Equatable {
    public let requestID: UUID
    public let rewrittenText: String
    public let unchanged: Bool

    public init(requestID: UUID, rewrittenText: String, unchanged: Bool) {
        self.requestID = requestID
        self.rewrittenText = rewrittenText
        self.unchanged = unchanged
    }
}

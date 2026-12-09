import Foundation

public struct CommandResponse: Codable, Sendable, Equatable {
    public let requestID: UUID
    /// What replaces the selection. The client pastes this or nothing — there is no
    /// half-measure, because a partial rewrite would overwrite text that was already fine.
    public let rewrittenText: String
    /// What the daemon heard the instruction to be. Shown back to him after the fact, so a
    /// misheard instruction explains a surprising rewrite.
    public let instructionText: String
    /// The model returned the selection unchanged — a legitimate answer to an instruction
    /// it could not apply. The Mac does NOT paste in this case; replacing text with itself
    /// costs an undo step and teaches nothing.
    public let unchanged: Bool
    public let model: String?
    public let command: CommandIdentity
    public let timingsMS: CommandTimings
    /// Null when history is turned off — the rewrite still arrives, it simply leaves no trace.
    public let historyID: Int?

    public init(
        requestID: UUID,
        rewrittenText: String,
        instructionText: String,
        unchanged: Bool,
        model: String?,
        command: CommandIdentity,
        timingsMS: CommandTimings,
        historyID: Int?
    ) {
        self.requestID = requestID
        self.rewrittenText = rewrittenText
        self.instructionText = instructionText
        self.unchanged = unchanged
        self.model = model
        self.command = command
        self.timingsMS = timingsMS
        self.historyID = historyID
    }

    enum CodingKeys: String, CodingKey {
        case requestID = "request_id"
        case rewrittenText = "rewritten_text"
        case instructionText = "instruction_text"
        case unchanged
        case model
        case command
        case timingsMS = "timings_ms"
        case historyID = "history_id"
    }
}

/// Which command ran. Phase 4 always sends `adhoc`; B3's saved commands send their own.
public struct CommandIdentity: Codable, Sendable, Equatable {
    public let slug: String
    public let name: String

    public init(slug: String, name: String) {
        self.slug = slug
        self.name = name
    }
}

public struct CommandTimings: Codable, Sendable, Equatable {
    public let queueWait: Int
    public let asr: Int
    public let vocab: Int
    /// Generation only — the part that scales with the selection's length.
    public let command: Int
    public let total: Int

    public init(queueWait: Int, asr: Int, vocab: Int, command: Int, total: Int) {
        self.queueWait = queueWait
        self.asr = asr
        self.vocab = vocab
        self.command = command
        self.total = total
    }

    enum CodingKeys: String, CodingKey {
        case queueWait = "queue_wait"
        case asr
        case vocab
        case command
        case total
    }
}

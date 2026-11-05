import Foundation

/// Swift mirror of `POST /api/command` (Phase 4) from docs/CONTRACTS.md.
///
/// The `command` object is not decoration. `docs/WISPR-GAP-ANALYSIS.md` item B3 adds saved,
/// named commands on top of this route; today the daemon fills it with `adhoc` / "Spoken
/// instruction", and a client that already renders it needs no change when a saved command
/// starts filling it in with its own name.
public struct CommandRequest: Sendable, Equatable {
    public var requestID: UUID
    /// The wav holding the spoken instruction — written and CLOSED before this is built.
    public var audioURL: URL
    /// Exactly what Anthony had highlighted. Sent verbatim: leading spaces, line breaks and
    /// all, because the rewrite replaces this text character for character.
    public var selectionText: String
    public var source: String

    public init(requestID: UUID, audioURL: URL, selectionText: String, source: String = "mac") {
        self.requestID = requestID
        self.audioURL = audioURL
        self.selectionText = selectionText
        self.source = source
    }
}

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

// MARK: - Multipart

public extension MultipartBody {
    /// `POST /api/command`, built by hand for the same reason `/api/dictate` is.
    ///
    /// The selection goes in as a plain UTF-8 field. It is not escaped, quoted or trimmed —
    /// a multipart part's body is opaque bytes, and any tidying here would mean the daemon
    /// rewrote text that differs from what is actually on screen.
    static func encode(_ request: CommandRequest, audio: Data, boundary: String) -> Data {
        var body = Data()

        func field(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\n".utf8))
            body.append(Data("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".utf8))
            body.append(Data(value.utf8))
            body.append(Data("\r\n".utf8))
        }

        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data(
            "Content-Disposition: form-data; name=\"instruction_audio\"; filename=\"\(request.requestID.uuidString).wav\"\r\n".utf8
        ))
        body.append(Data("Content-Type: audio/wav\r\n\r\n".utf8))
        body.append(audio)
        body.append(Data("\r\n".utf8))

        field("request_id", request.requestID.uuidString)
        field("source", request.source)
        field("selection_text", request.selectionText)

        body.append(Data("--\(boundary)--\r\n".utf8))
        return body
    }
}

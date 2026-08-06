import Foundation

/// The `POST /api/dictate` request, exactly as docs/CONTRACTS.md defines it.
public struct DictateRequest: Sendable, Equatable {
    public var requestID: UUID
    public var audioURL: URL
    /// `mac` for this app. The contract's other values belong to the phone and web clients.
    public var source: String
    /// `auto` (default, tier by length) | `off`. Omitted from the body when nil.
    public var polish: String?
    /// Overrides the settings default. Omitted when nil. Measured by the daemon from
    /// `raw_ready`, not from the POST — so a long dictation still gets polished.
    public var polishDeadlineMS: Int?

    public init(
        requestID: UUID,
        audioURL: URL,
        source: String = "mac",
        polish: String? = nil,
        polishDeadlineMS: Int? = nil
    ) {
        self.requestID = requestID
        self.audioURL = audioURL
        self.source = source
        self.polish = polish
        self.polishDeadlineMS = polishDeadlineMS
    }
}

/// Builds `multipart/form-data` by hand.
///
/// Hand-rolled rather than pulled from a dependency because the body is four short fields
/// and one file, and because a wrong boundary is the kind of bug that only shows up at
/// Anthony's keyboard. Pure and byte-exact, so the tests can read the body back.
public enum MultipartBody {

    public static func boundary() -> String {
        "PersonalFlowBoundary-\(UUID().uuidString)"
    }

    public static func contentType(boundary: String) -> String {
        "multipart/form-data; boundary=\(boundary)"
    }

    /// - Parameter audio: the wav bytes, already fully written and closed on disk.
    public static func encode(_ request: DictateRequest, audio: Data, boundary: String) -> Data {
        var body = Data()

        func field(_ name: String, _ value: String) {
            body.append("--\(boundary)\r\n")
            body.append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n")
            body.append(value)
            body.append("\r\n")
        }

        // The file goes first so a daemon that streams the body sees the audio early.
        body.append("--\(boundary)\r\n")
        body.append("Content-Disposition: form-data; name=\"audio\"; filename=\"\(request.requestID.uuidString).wav\"\r\n")
        body.append("Content-Type: audio/wav\r\n\r\n")
        body.append(audio)
        body.append("\r\n")

        field("request_id", request.requestID.uuidString)
        field("source", request.source)
        // Optional fields are OMITTED, never sent as an empty string: the contract says the
        // daemon applies its own default, and "" is not one of the allowed values.
        if let polish = request.polish { field("polish", polish) }
        if let deadline = request.polishDeadlineMS { field("polish_deadline_ms", String(deadline)) }

        body.append("--\(boundary)--\r\n")
        return body
    }
}

private extension Data {
    mutating func append(_ string: String) {
        // The body is ASCII apart from the audio bytes; UTF-8 encoding cannot fail here.
        append(Data(string.utf8))
    }
}

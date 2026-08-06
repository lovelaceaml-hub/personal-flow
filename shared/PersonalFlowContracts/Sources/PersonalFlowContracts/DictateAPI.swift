import Foundation

/// The daemon's HTTP surface as the iPhone sees it — `POST /api/dictate`,
/// `POST /api/pairing/claim`, and the frozen error body.
///
/// Golden examples: `contracts/fixtures/dictate_response_ok.json`,
/// `dictate_response_fallback.json`, `dictate_response_error.json`. Those files are the
/// canon; these types exist to match them, never the other way round.
///
/// Only the *types* and the multipart encoder live here. The client that actually performs
/// the request lives in `ios/AppCore`, because the keyboard extension links this package
/// and the keyboard must never own a network call (PLAN.md, Phase 3:
/// "Keyboard extension never loads ML, never owns network retries").

// MARK: - Source

/// `source` on `POST /api/dictate`. The daemon's `VALID_SOURCES` is the authority; these
/// are the two an iPhone may legitimately send.
public enum DictateSource: String, Codable, Sendable {
    /// Dictated from the container app's own screen.
    case iPhoneApp = "iphone_app"
    /// Dictated by tapping the mic on the Personal Flow keyboard.
    case iPhoneKeyboard = "iphone_keyboard"
}

// MARK: - Response

public struct DictateResponse: Codable, Sendable, Equatable {
    public struct Timings: Codable, Sendable, Equatable {
        public let queueWait: Int
        public let asr: Int
        public let vocab: Int
        public let polish: Int
        public let total: Int

        public init(queueWait: Int, asr: Int, vocab: Int, polish: Int, total: Int) {
            self.queueWait = queueWait
            self.asr = asr
            self.vocab = vocab
            self.polish = polish
            self.total = total
        }

        enum CodingKeys: String, CodingKey {
            case queueWait = "queue_wait"
            case asr, vocab, polish, total
        }
    }

    public let requestID: UUID
    /// What the client pastes/inserts. Already the fallback text when `polished` is false.
    public let text: String
    public let rawText: String
    public let polished: Bool
    /// `null | deadline | disabled | too_short | worker_error`
    public let polishSkippedReason: String?
    public let asrModel: String
    public let polishModel: String?
    public let timings: Timings
    public let historyID: Int

    public init(
        requestID: UUID, text: String, rawText: String, polished: Bool,
        polishSkippedReason: String?, asrModel: String, polishModel: String?,
        timings: Timings, historyID: Int
    ) {
        self.requestID = requestID
        self.text = text
        self.rawText = rawText
        self.polished = polished
        self.polishSkippedReason = polishSkippedReason
        self.asrModel = asrModel
        self.polishModel = polishModel
        self.timings = timings
        self.historyID = historyID
    }

    enum CodingKeys: String, CodingKey {
        case requestID = "request_id"
        case text
        case rawText = "raw_text"
        case polished
        case polishSkippedReason = "polish_skipped_reason"
        case asrModel = "asr_model"
        case polishModel = "polish_model"
        case timings = "timings_ms"
        case historyID = "history_id"
    }
}

// MARK: - Errors

/// The frozen error body: `{"error": {code, message, request_id, retryable, user_action}}`.
public struct APIErrorBody: Codable, Sendable, Equatable {
    public struct Detail: Codable, Sendable, Equatable {
        public let code: String
        public let message: String
        public let requestID: String?
        public let retryable: Bool
        public let userAction: String?

        public init(code: String, message: String, requestID: String?, retryable: Bool, userAction: String?) {
            self.code = code
            self.message = message
            self.requestID = requestID
            self.retryable = retryable
            self.userAction = userAction
        }

        enum CodingKeys: String, CodingKey {
            case code, message
            case requestID = "request_id"
            case retryable
            case userAction = "user_action"
        }
    }

    public let error: Detail

    public init(error: Detail) { self.error = error }
}

/// Every way a dictation request can fail, mapped onto the frozen error taxonomy.
///
/// The rule from docs/CONTRACTS.md is absolute: *any* non-200, malformed body, or client
/// timeout means the client shows an error and NEVER inserts. So this type carries a code
/// from the taxonomy in every case, including the ones the daemon never sends.
public struct DictateError: Error, Sendable, Equatable {
    public let code: String
    public let message: String
    public let retryable: Bool
    public let userAction: String?
    public let httpStatus: Int?

    public init(code: String, message: String, retryable: Bool, userAction: String? = nil, httpStatus: Int? = nil) {
        self.code = code
        self.message = message
        self.retryable = retryable
        self.userAction = userAction
        self.httpStatus = httpStatus
    }

    /// A 200 whose body will not parse. Client-generated only — the daemon never sends it.
    public static func invalidResponse(_ detail: String) -> DictateError {
        DictateError(
            code: "invalid_response",
            message: "The Mac answered with something this app could not read. \(detail)",
            retryable: true,
            userAction: "Try sending it again — the recording was kept."
        )
    }

    /// A hard client timeout. Phase 1 chose `busy_timeout` for this; docs/DEFERRED.md
    /// records that a dedicated code would be better.
    public static let timedOut = DictateError(
        code: "busy_timeout",
        message: "The Mac did not answer in time.",
        retryable: true,
        userAction: "Try again — the recording was kept."
    )

    public static func unreachable(_ detail: String) -> DictateError {
        DictateError(
            code: "daemon_unreachable",
            message: "Could not reach the Mac. \(detail)",
            retryable: true,
            userAction: "Check that the Mac is awake and Tailscale is on."
        )
    }

    public static let notPaired = DictateError(
        code: "unauthorized",
        message: "This iPhone is not paired with the Mac yet.",
        retryable: false,
        userAction: "Open Personal Flow and pair with the code from the Mac."
    )

    public static func fromBody(_ body: APIErrorBody, httpStatus: Int) -> DictateError {
        DictateError(
            code: body.error.code,
            message: body.error.message,
            retryable: body.error.retryable,
            userAction: body.error.userAction,
            httpStatus: httpStatus
        )
    }
}

// MARK: - Pairing

public struct PairingClaimRequest: Codable, Sendable, Equatable {
    public let code: String
    public let deviceName: String

    public init(code: String, deviceName: String) {
        self.code = code
        self.deviceName = deviceName
    }

    enum CodingKeys: String, CodingKey {
        case code
        case deviceName = "device_name"
    }
}

public struct PairingClaimResponse: Codable, Sendable, Equatable {
    /// Returned exactly once, ever. The daemon stores only its SHA-256.
    public let token: String
    public let deviceID: Int
    public let deviceName: String

    public init(token: String, deviceID: Int, deviceName: String) {
        self.token = token
        self.deviceID = deviceID
        self.deviceName = deviceName
    }

    enum CodingKeys: String, CodingKey {
        case token
        case deviceID = "device_id"
        case deviceName = "device_name"
    }
}

// MARK: - Multipart

/// The `multipart/form-data` body for `POST /api/dictate`.
///
/// Built by hand rather than with a dependency, and built in memory on purpose: a
/// dictation is seconds of 16 kHz mono PCM16 — a 60-second one is under 2 MB, and the
/// audio is already safely on disk before this is ever called.
public struct MultipartFormData: Sendable {
    public let boundary: String
    private var parts: [Data] = []

    public init(boundary: String = "pf-\(UUID().uuidString)") {
        self.boundary = boundary
    }

    public var contentType: String { "multipart/form-data; boundary=\(boundary)" }

    public mutating func addField(name: String, value: String) {
        var part = Data()
        part.append(Data("--\(boundary)\r\n".utf8))
        part.append(Data("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".utf8))
        part.append(Data(value.utf8))
        part.append(Data("\r\n".utf8))
        parts.append(part)
    }

    public mutating func addFile(name: String, filename: String, mimeType: String, data: Data) {
        var part = Data()
        part.append(Data("--\(boundary)\r\n".utf8))
        part.append(Data(
            "Content-Disposition: form-data; name=\"\(name)\"; filename=\"\(filename)\"\r\n".utf8
        ))
        part.append(Data("Content-Type: \(mimeType)\r\n\r\n".utf8))
        part.append(data)
        part.append(Data("\r\n".utf8))
        parts.append(part)
    }

    public func encoded() -> Data {
        var body = Data()
        parts.forEach { body.append($0) }
        body.append(Data("--\(boundary)--\r\n".utf8))
        return body
    }
}

// MARK: - Request description

/// Everything needed to send one dictation, in a form that can be written to disk and
/// replayed after the app has been killed. The `requestID` is stable across retries, which
/// is what makes `/api/dictate`'s idempotency return the original instead of duplicating.
public struct DictateRequest: Codable, Sendable, Equatable {
    public let requestID: UUID
    public let source: DictateSource
    /// Filename only — the directory is resolved at load time, so a container path
    /// changing between app launches (it does) cannot orphan a spooled recording.
    public let audioFilename: String
    public let createdAt: Date
    /// `0` means "wait for it" — the phone default, because there is no cursor blinking
    /// on a phone the way there is under a Mac paste.
    public let polishDeadlineMS: Int
    /// Present once the audio has been transcribed on-device because the Mac was
    /// unreachable. Such a dictation is delivered immediately, unpolished, and re-sent
    /// later so the Mac's history and polish catch up.
    public let offlineText: String?

    public init(
        requestID: UUID,
        source: DictateSource,
        audioFilename: String,
        createdAt: Date,
        polishDeadlineMS: Int = 0,
        offlineText: String? = nil
    ) {
        self.requestID = requestID
        self.source = source
        self.audioFilename = audioFilename
        self.createdAt = createdAt
        self.polishDeadlineMS = polishDeadlineMS
        self.offlineText = offlineText
    }

    enum CodingKeys: String, CodingKey {
        case requestID = "request_id"
        case source
        case audioFilename = "audio_filename"
        case createdAt = "created_at"
        case polishDeadlineMS = "polish_deadline_ms"
        case offlineText = "offline_text"
    }

    public func multipart(audio: Data) -> MultipartFormData {
        var form = MultipartFormData()
        form.addFile(
            name: "audio",
            filename: audioFilename,
            mimeType: Self.mimeType(for: audioFilename),
            data: audio
        )
        form.addField(name: "request_id", value: requestID.uuidString.lowercased())
        form.addField(name: "source", value: source.rawValue)
        form.addField(name: "polish", value: "auto")
        form.addField(name: "polish_deadline_ms", value: String(polishDeadlineMS))
        return form
    }

    /// The daemon routes on the file EXTENSION (`daemon/app/audio.py` keeps the suffix and
    /// hands anything that is not already 16 kHz mono PCM16 WAV to ffmpeg), so the mime
    /// type is courtesy — but a wrong one here would still be a lie in the request.
    static func mimeType(for filename: String) -> String {
        switch (filename as NSString).pathExtension.lowercased() {
        case "wav": return "audio/wav"
        case "m4a", "mp4": return "audio/mp4"
        case "caf": return "audio/x-caf"
        default: return "application/octet-stream"
        }
    }
}

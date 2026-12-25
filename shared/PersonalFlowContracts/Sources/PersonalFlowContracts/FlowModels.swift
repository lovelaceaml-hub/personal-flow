import Foundation

public enum AudioSourceKind: String, Codable, Sendable, CaseIterable {
    case macDictation = "mac"
    case macCommand = "mac_command"
    case macNote = "mac_note"
    case iPhoneApp = "iphone_app"
    case iPhoneKeyboard = "iphone_keyboard"
    case iPhoneNote = "iphone_note"

    public var isMac: Bool {
        switch self {
        case .macDictation, .macCommand, .macNote: return true
        case .iPhoneApp, .iPhoneKeyboard, .iPhoneNote: return false
        }
    }

    /// Whose default style a recording from here uses.
    var stylePlace: StylePlace { isMac ? .mac : self == .iPhoneNote ? .notes : .keyboard }

    public var displayLabel: String {
        switch self {
        case .macDictation: return "Mac"
        case .macCommand: return "Mac Edit"
        case .macNote: return "Mac Note"
        case .iPhoneApp: return "iPhone"
        case .iPhoneKeyboard: return "Keyboard"
        case .iPhoneNote: return "iPhone Note"
        }
    }
}

public enum FlowRequestState: String, Codable, Sendable {
    case recording
    case saved
    case transcribing
    case polishing
    case delivered
    case savedToNotes = "saved_to_notes"
    case insertionUncertain = "insertion_uncertain"
    case failedRetryable = "failed_retryable"
    case cancelled

    /// The words are stored. Nothing needs to be transcribed again.
    static let finished: Set<FlowRequestState> = [.delivered, .savedToNotes, .insertionUncertain]
    /// The app or the keyboard is working on it now, or stopped before it could say otherwise.
    static let inProgress: Set<FlowRequestState> = [.transcribing, .polishing]
}

public struct FieldContext: Codable, Sendable, Equatable {
    public let appName: String
    public let bundleID: String
    public let windowTitle: String
    public let surroundingText: String
    public let isEditableField: Bool
    /// The field cannot hold a line break, such as a search box.
    public let isSingleLine: Bool

    public init(
        appName: String = "",
        bundleID: String = "",
        windowTitle: String = "",
        surroundingText: String = "",
        isEditableField: Bool = true,
        isSingleLine: Bool = false
    ) {
        self.appName = appName
        self.bundleID = bundleID
        self.windowTitle = windowTitle
        self.surroundingText = String(surroundingText.prefix(600))
        self.isEditableField = isEditableField
        self.isSingleLine = isSingleLine
    }
}

public struct HistoryItem: Codable, Sendable, Identifiable, Equatable {
    public let id: String
    public var source: AudioSourceKind
    public var state: FlowRequestState
    public var rawText: String
    public var polishedText: String
    public var deliveredText: String
    public var selectionOriginal: String?
    public var audioRelPath: String?
    public var appBundleID: String?
    public var appName: String?
    public var toneID: String?
    public var asrModel: String?
    public var polishModel: String?
    public var polishSkippedReason: String?
    public var semanticGuardTriggered: Bool
    public var errorCode: String?
    public var errorMessage: String?
    public var durationMS: Int
    public var asrMS: Int
    public var polishMS: Int
    public var wordCount: Int
    public var pinned: Bool
    public var createdAt: Date
    public var updatedAt: Date
    public var deletedAt: Date?

    public init(
        id: String = UUID().uuidString.lowercased(),
        source: AudioSourceKind,
        state: FlowRequestState = .saved,
        rawText: String = "",
        polishedText: String = "",
        deliveredText: String = "",
        selectionOriginal: String? = nil,
        audioRelPath: String? = nil,
        appBundleID: String? = nil,
        appName: String? = nil,
        toneID: String? = nil,
        asrModel: String? = nil,
        polishModel: String? = nil,
        polishSkippedReason: String? = nil,
        semanticGuardTriggered: Bool = false,
        errorCode: String? = nil,
        errorMessage: String? = nil,
        durationMS: Int = 0,
        asrMS: Int = 0,
        polishMS: Int = 0,
        wordCount: Int = 0,
        pinned: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        deletedAt: Date? = nil
    ) {
        self.id = id
        self.source = source
        self.state = state
        self.rawText = rawText
        self.polishedText = polishedText
        self.deliveredText = deliveredText
        self.selectionOriginal = selectionOriginal
        self.audioRelPath = audioRelPath
        self.appBundleID = appBundleID
        self.appName = appName
        self.toneID = toneID
        self.asrModel = asrModel
        self.polishModel = polishModel
        self.polishSkippedReason = polishSkippedReason
        self.semanticGuardTriggered = semanticGuardTriggered
        self.errorCode = errorCode
        self.errorMessage = errorMessage
        self.durationMS = durationMS
        self.asrMS = asrMS
        self.polishMS = polishMS
        self.wordCount = wordCount
        self.pinned = pinned
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
    }

    /// The words in this dictation, without repeats, to pick a misheard one from.
    public var teachableWords: [String] {
        var seen: Set<String> = []
        let edges = CharacterSet.punctuationCharacters.union(.whitespacesAndNewlines)
        return Array("\(rawText) \(deliveredText)".split(whereSeparator: \.isWhitespace)
            .map { $0.trimmingCharacters(in: edges) }
            .filter { $0.count >= 2 && seen.insert($0.lowercased()).inserted }
            .prefix(20))
    }

    /// The code of a dictation or note that was cancelled with its recording kept.
    static let cancelledCode = "cancelled"

    /// Its raw text is what somebody said. An edit of selected text keeps its instruction there, on either device.
    var isSpoken: Bool { source != .macCommand && selectionOriginal == nil }

    /// Saved audio can be transcribed again after any failure, or after a cancel that kept it. A keyboard dictation
    /// under 3 seconds, cancelled while it was being transcribed, has no error code and is never offered.
    public var canRetry: Bool {
        guard deletedAt == nil, audioRelPath != nil else { return false }
        return state == .failedRetryable || (state == .cancelled && errorCode != nil)
    }

    /// How many words of distant voices the live service heard and the text leaves out. The number is part of
    /// the model's name ("+near12").
    public var leftOutWords: Int {
        (asrModel ?? "").split(separator: "+").lazy.compactMap { $0.hasPrefix("near") ? Int($0.dropFirst(4)) : nil }.first ?? 0
    }

    /// Says so, short enough for the bar of a small keyboard, or nil when every word is there.
    var leftOutNotice: String? {
        switch leftOutWords {
        case 0: nil
        case 1: "1 distant word left out"
        default: "\(leftOutWords) distant words left out"
        }
    }

    /// The text is still what the app wrote for the recording. The wand's own instructions, Clean up and styles for
    /// finished text change only what is delivered. After a refused style this says no, so nothing is written over.
    var isAsWritten: Bool {
        deliveredText.trimmingCharacters(in: .whitespacesAndNewlines) == polishedText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Its recording can be transcribed again to get the left-out words back.
    public var canRetryWithEveryVoice: Bool {
        deletedAt == nil && audioRelPath != nil && leftOutWords > 0 && isSpoken && FlowRequestState.finished.contains(state)
    }

    /// Silence and a cancelled dictation can be retried too, but they are not failures that need attention.
    public var needsRetry: Bool { canRetry && errorCode != "no_speech" && errorCode != Self.cancelledCode }
}

public struct VocabEntry: Codable, Sendable, Identifiable, Equatable {
    public let id: String
    public var wrong: String
    public var correct: String
    public var phoneticHint: String
    public var starred: Bool
    public var updatedAt: Date
    public var deletedAt: Date?

    public init(
        id: String = UUID().uuidString.lowercased(),
        wrong: String,
        correct: String,
        phoneticHint: String = "",
        starred: Bool = false,
        updatedAt: Date = Date(),
        deletedAt: Date? = nil
    ) {
        self.id = id
        self.wrong = wrong
        self.correct = correct
        self.phoneticHint = phoneticHint
        self.starred = starred
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
    }
}

public struct SnippetEntry: Codable, Sendable, Identifiable, Equatable {
    public let id: String
    public var trigger: String
    public var expansion: String
    public var starred: Bool
    public var updatedAt: Date
    public var deletedAt: Date?
    // Optional for compatibility with earlier synced snapshots.
    public var sensitive: Bool?
    public var templatesEnabled: Bool?
    public var quickText: Bool?

    public init(
        id: String = UUID().uuidString.lowercased(),
        trigger: String,
        expansion: String,
        starred: Bool = false,
        updatedAt: Date = Date(),
        deletedAt: Date? = nil,
        sensitive: Bool = false,
        templatesEnabled: Bool = false,
        quickText: Bool = false
    ) {
        self.id = id
        self.trigger = trigger
        self.expansion = expansion
        self.starred = starred
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
        self.sensitive = sensitive
        self.templatesEnabled = templatesEnabled
        self.quickText = quickText
    }
}

/// A cleanup style: how dictated words are written. Stored and synced as "tones", the name it had before
/// styles also took over cleanup strength and transforms. See `CleanupStyle.swift`.
public struct ToneProfile: Codable, Sendable, Identifiable, Equatable, Hashable {
    public let id: String
    public var name: String
    public var instructions: String
    public var isBuiltIn: Bool
    public var updatedAt: Date
    public var deletedAt: Date?
    // Optional for compatibility with earlier synced snapshots. Nil means "not said", never "cleared".
    public var summary: String?
    public var freedom: StyleFreedom?
    public var exampleBefore: String?
    public var exampleAfter: String?
    public var position: Double?
    public var isHidden: Bool?
    /// For text that is already written. Never offered while speaking.
    public var isForSelections: Bool?
    /// The kind of app Automatic is used in right now, as the id of the style that suits it. Never stored.
    public internal(set) var tuning: String?

    private enum CodingKeys: String, CodingKey {
        case id, name, instructions, isBuiltIn, updatedAt, deletedAt
        case summary, freedom, exampleBefore, exampleAfter, position, isHidden, isForSelections
    }

    public init(
        id: String = UUID().uuidString.lowercased(),
        name: String,
        instructions: String,
        isBuiltIn: Bool = false,
        updatedAt: Date = Date(),
        deletedAt: Date? = nil,
        summary: String? = nil,
        freedom: StyleFreedom? = nil,
        exampleBefore: String? = nil,
        exampleAfter: String? = nil,
        position: Double? = nil,
        isHidden: Bool? = nil,
        isForSelections: Bool? = nil
    ) {
        self.id = id
        self.name = name
        self.instructions = instructions
        self.isBuiltIn = isBuiltIn
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
        self.summary = summary
        self.freedom = freedom
        self.exampleBefore = exampleBefore
        self.exampleAfter = exampleAfter
        self.position = position
        self.isHidden = isHidden
        self.isForSelections = isForSelections
    }
}

/// Where a style stands and whether menus show it. It has a time stamp of its own, so moving or hiding a
/// style never outranks an edit or a delete of its text, and never sends built-in text to an older version.
public struct StyleArrangement: Codable, Sendable, Equatable {
    public let id: String
    public var position: Double?
    public var isHidden: Bool?
    public var updatedAt = Date()
}

public struct AppToneMapping: Codable, Sendable, Identifiable, Equatable {
    public var id: String { bundleID }
    public var bundleID: String
    public var appName: String
    public var toneID: String
    public var updatedAt: Date
    public var deletedAt: Date?

    public init(
        bundleID: String,
        appName: String,
        toneID: String,
        updatedAt: Date = Date(),
        deletedAt: Date? = nil
    ) {
        self.bundleID = bundleID
        self.appName = appName
        self.toneID = toneID
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
    }

    /// Whether this entry came with the app and nobody chose it. Such an app uses Automatic.
    public var isShipped: Bool { Self.builtInDefaults.contains(self) }

    public static let builtInDefaults: [AppToneMapping] = [
        AppToneMapping(bundleID: "com.apple.MobileSMS", appName: "Messages", toneID: "casual", updatedAt: Date(timeIntervalSince1970: 1)),
        AppToneMapping(bundleID: "com.tinyspeck.slackmacgap", appName: "Slack", toneID: "casual", updatedAt: Date(timeIntervalSince1970: 1)),
        AppToneMapping(bundleID: "net.whatsapp.WhatsApp", appName: "WhatsApp", toneID: "casual", updatedAt: Date(timeIntervalSince1970: 1)),
        AppToneMapping(bundleID: "com.hnc.Discord", appName: "Discord", toneID: "casual", updatedAt: Date(timeIntervalSince1970: 1)),
        AppToneMapping(bundleID: "com.apple.mail", appName: "Mail", toneID: "email", updatedAt: Date(timeIntervalSince1970: 1)),
        AppToneMapping(bundleID: "com.microsoft.Outlook", appName: "Outlook", toneID: "email", updatedAt: Date(timeIntervalSince1970: 1)),
        AppToneMapping(bundleID: "com.microsoft.teams2", appName: "Microsoft Teams", toneID: "work", updatedAt: Date(timeIntervalSince1970: 1)),
        AppToneMapping(bundleID: "com.todesktop.230313mzl4w4u92", appName: "Cursor", toneID: "technical", updatedAt: Date(timeIntervalSince1970: 1)),
        AppToneMapping(bundleID: "com.apple.dt.Xcode", appName: "Xcode", toneID: "technical", updatedAt: Date(timeIntervalSince1970: 1)),
        AppToneMapping(bundleID: "com.microsoft.VSCode", appName: "VS Code", toneID: "technical", updatedAt: Date(timeIntervalSince1970: 1)),
        AppToneMapping(bundleID: "com.apple.Terminal", appName: "Terminal", toneID: "technical", updatedAt: Date(timeIntervalSince1970: 1)),
        AppToneMapping(bundleID: "com.googlecode.iterm2", appName: "iTerm2", toneID: "technical", updatedAt: Date(timeIntervalSince1970: 1)),
        AppToneMapping(bundleID: "dev.warp.Warp-Stable", appName: "Warp", toneID: "technical", updatedAt: Date(timeIntervalSince1970: 1)),
    ]
}

/// From before styles. Kept so an older version on the other device can still sync; see `ToneProfile(adopting:)`.
public struct TransformSpec: Codable, Sendable, Identifiable, Equatable {
    public let id: String
    public var name: String
    public var instruction: String
    public var isExpanding: Bool
    public var isBuiltIn: Bool
    public var updatedAt: Date
    public var deletedAt: Date?

    public init(
        id: String = UUID().uuidString.lowercased(),
        name: String,
        instruction: String,
        isExpanding: Bool = false,
        isBuiltIn: Bool = false,
        updatedAt: Date = Date(),
        deletedAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.instruction = instruction
        self.isExpanding = isExpanding
        self.isBuiltIn = isBuiltIn
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
    }

    /// One of the four built-in ones as the app itself put it there: same text, and the date they all shipped with.
    /// One that a person saved again carries a newer date, and may have to win over an edit on another device.
    var isUntouchedBuiltIn: Bool {
        deletedAt == nil && Self.builtInDefaults.contains {
            $0.id == id && $0.name == name && $0.instruction == instruction && $0.isExpanding == isExpanding
                && updatedAt <= $0.updatedAt
        }
    }

    public static let builtInDefaults: [TransformSpec] = [
        TransformSpec(
            id: "prompt-engineer",
            name: "Prompt Engineer",
            instruction: "Turn this rough spoken idea into a clear, structured, high-signal AI prompt with Goal, Context, Constraints, and Output Format sections.",
            isExpanding: true,
            isBuiltIn: true,
            updatedAt: Date(timeIntervalSince1970: 1)
        ),
        TransformSpec(
            id: "executive-tighten",
            name: "Executive Tighten",
            instruction: "Tighten this text by ~40% so it is crisp, direct, and executive-ready while keeping every fact, date, name, and number.",
            isExpanding: false,
            isBuiltIn: true,
            updatedAt: Date(timeIntervalSince1970: 1)
        ),
        TransformSpec(
            id: "fix-grammar",
            name: "Fix Grammar Only",
            instruction: "Fix only grammar, spelling, and punctuation while keeping the original wording and voice intact.",
            isExpanding: false,
            isBuiltIn: true,
            updatedAt: Date(timeIntervalSince1970: 1)
        ),
        TransformSpec(
            id: "action-bullets",
            name: "Action Bullets",
            instruction: "Convert this text into a concise bulleted list of clear action items.",
            isExpanding: false,
            isBuiltIn: true,
            updatedAt: Date(timeIntervalSince1970: 1)
        ),
    ]
}

public struct QuickNote: Codable, Sendable, Identifiable, Equatable {
    public let id: String
    public var title: String
    public var body: String
    public var pinned: Bool
    public var createdAt: Date
    public var updatedAt: Date
    public var deletedAt: Date?

    public init(
        id: String = UUID().uuidString.lowercased(),
        title: String,
        body: String,
        pinned: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        deletedAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.body = body
        self.pinned = pinned
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
    }

    /// A deleted note is only a marker for other devices. Its words are gone.
    func withoutDeletedText() -> QuickNote {
        guard deletedAt != nil else { return self }
        var copy = self
        copy.title = ""
        copy.body = ""
        return copy
    }
}

extension QuickNote {
    /// Search only the visible notes in memory, retaining the existing pin and date order.
    public static func matching(_ query: String, in notes: [QuickNote]) -> [QuickNote] {
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !terms.isEmpty else { return notes }
        return notes.filter { note in
            terms.allSatisfy { note.title.localizedStandardContains($0) || note.body.localizedStandardContains($0) }
        }
    }
}

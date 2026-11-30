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
}

public struct FieldContext: Codable, Sendable, Equatable {
    public let appName: String
    public let bundleID: String
    public let windowTitle: String
    public let surroundingText: String
    public let isEditableField: Bool

    public init(
        appName: String = "",
        bundleID: String = "",
        windowTitle: String = "",
        surroundingText: String = "",
        isEditableField: Bool = true
    ) {
        self.appName = appName
        self.bundleID = bundleID
        self.windowTitle = windowTitle
        self.surroundingText = String(surroundingText.prefix(600))
        self.isEditableField = isEditableField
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

    public init(
        id: String = UUID().uuidString.lowercased(),
        trigger: String,
        expansion: String,
        starred: Bool = false,
        updatedAt: Date = Date(),
        deletedAt: Date? = nil
    ) {
        self.id = id
        self.trigger = trigger
        self.expansion = expansion
        self.starred = starred
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
    }
}

public struct ToneProfile: Codable, Sendable, Identifiable, Equatable {
    public let id: String
    public var name: String
    public var instructions: String
    public var isBuiltIn: Bool
    public var updatedAt: Date
    public var deletedAt: Date?

    public init(
        id: String = UUID().uuidString.lowercased(),
        name: String,
        instructions: String,
        isBuiltIn: Bool = false,
        updatedAt: Date = Date(),
        deletedAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.instructions = instructions
        self.isBuiltIn = isBuiltIn
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
    }

    public static let builtInDefaults: [ToneProfile] = [
        ToneProfile(id: "auto", name: "Smart Auto", instructions: "Match the natural tone of the speaker and surrounding context.", isBuiltIn: true, updatedAt: Date(timeIntervalSince1970: 1)),
        ToneProfile(id: "personal", name: "Personal", instructions: "Keep a natural, warm, conversational tone with clean punctuation.", isBuiltIn: true, updatedAt: Date(timeIntervalSince1970: 1)),
        ToneProfile(id: "work", name: "Work & Direct", instructions: "Write clearly, concisely, and professionally without unnecessary fluff.", isBuiltIn: true, updatedAt: Date(timeIntervalSince1970: 1)),
        ToneProfile(id: "email", name: "Email", instructions: "Format as polished email prose with clear paragraph breaks.", isBuiltIn: true, updatedAt: Date(timeIntervalSince1970: 1)),
        ToneProfile(id: "technical", name: "Technical", instructions: "Preserve technical terms, identifiers, camelCase/snake_case symbols, CLI flags, and file paths verbatim.", isBuiltIn: true, updatedAt: Date(timeIntervalSince1970: 1)),
        ToneProfile(id: "casual", name: "Casual", instructions: "Keep it relaxed and natural for quick texting; light punctuation.", isBuiltIn: true, updatedAt: Date(timeIntervalSince1970: 1)),
    ]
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
}

public struct DictationStats: Sendable, Equatable {
    public let totalDictations: Int
    public let totalWords: Int
    public let averageWPM: Int
    public let estimatedMinutesSaved: Int
    public let streakDays: Int
    public let topApps: [(name: String, count: Int)]

    public init(
        totalDictations: Int = 0,
        totalWords: Int = 0,
        averageWPM: Int = 0,
        estimatedMinutesSaved: Int = 0,
        streakDays: Int = 0,
        topApps: [(name: String, count: Int)] = []
    ) {
        self.totalDictations = totalDictations
        self.totalWords = totalWords
        self.averageWPM = averageWPM
        self.estimatedMinutesSaved = estimatedMinutesSaved
        self.streakDays = streakDays
        self.topApps = topApps
    }

    public static func == (lhs: DictationStats, rhs: DictationStats) -> Bool {
        lhs.totalDictations == rhs.totalDictations
            && lhs.totalWords == rhs.totalWords
            && lhs.averageWPM == rhs.averageWPM
            && lhs.estimatedMinutesSaved == rhs.estimatedMinutesSaved
            && lhs.streakDays == rhs.streakDays
            && lhs.topApps.count == rhs.topApps.count
    }
}

/// Shared App Group state for the iOS 1-hour Flow Session + Live Activity.
public struct KeyboardSessionSnapshot: Codable, Sendable, Equatable {
    public enum Phase: String, Codable, Sendable {
        case asleep
        case warmIdle = "warm_idle"
        case recording
        case processing
        case ready
        case failed
    }

    public var phase: Phase
    public var requestID: String?
    public var activeToneID: String
    public var inputLevel: Float
    public var elapsedSeconds: Double
    public var sessionExpiresAt: Date?
    public var resultText: String?
    public var rawText: String?
    public var partialTranscript: String?
    public var errorMessage: String?
    public var updatedAt: Date

    public init(
        phase: Phase = .asleep,
        requestID: String? = nil,
        activeToneID: String = "auto",
        inputLevel: Float = 0,
        elapsedSeconds: Double = 0,
        sessionExpiresAt: Date? = nil,
        resultText: String? = nil,
        rawText: String? = nil,
        partialTranscript: String? = nil,
        errorMessage: String? = nil,
        updatedAt: Date = Date()
    ) {
        self.phase = phase
        self.requestID = requestID
        self.activeToneID = activeToneID
        self.inputLevel = inputLevel
        self.elapsedSeconds = elapsedSeconds
        self.sessionExpiresAt = sessionExpiresAt
        self.resultText = resultText
        self.rawText = rawText
        self.partialTranscript = partialTranscript
        self.errorMessage = errorMessage
        self.updatedAt = updatedAt
    }

    public var isSessionWarm: Bool {
        guard let exp = sessionExpiresAt, exp > Date() else { return false }
        return phase != .asleep
    }
}

public struct KeyboardCommandEnvelope: Codable, Sendable, Equatable {
    public enum Action: String, Codable, Sendable {
        case startRecording
        case stopRecording
        case cancelRecording
        case setTone
    }

    public let id: String
    public let action: Action
    public let requestID: String?
    public let toneID: String?
    public let createdAt: Date

    public init(
        id: String = UUID().uuidString.lowercased(),
        action: Action,
        requestID: String? = nil,
        toneID: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.action = action
        self.requestID = requestID
        self.toneID = toneID
        self.createdAt = createdAt
    }
}

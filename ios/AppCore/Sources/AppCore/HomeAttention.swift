import Foundation
import PersonalFlowContracts

/// Something on Home that the person has to act on. Nothing is listed when all is well.
struct HomeAttention: Identifiable, Equatable {
    enum Fix: Equatable {
        case settings(SettingsPage)
        case microphone
        case sync
        case retry(String)
        case showRecordings
    }

    let id: String
    let text: String
    var fix: Fix?

    var button: String? {
        switch fix {
        case .settings, .microphone: "Fix"
        case .sync, .retry: "Retry"
        case .showRecordings: "Show"
        case nil: nil
        }
    }

    struct State {
        var keysUnavailable = false
        var canTranscribe = true
        var isFamilyPhone = false
        var microphoneDenied = false
        var keyboardConnected = true
        var syncError: String?
        var appExpires: Date?
        var waiting: [HistoryItem] = []
    }

    static func items(_ state: State, now: Date = Date()) -> [HomeAttention] {
        var items: [HomeAttention] = []
        if state.keysUnavailable {
            items.append(.init(id: "keys", text: "Your saved keys can’t be read right now. Close Personal Flow and open it again."))
        } else if !state.canTranscribe {
            items.append(state.isFamilyPhone
                ? .init(id: "keys", text: "Scan the family code on the Mac to start dictating.", fix: .settings(.family))
                : .init(id: "keys", text: "Dictation needs a provider key.", fix: .settings(.provider(.openAI))))
        }
        if state.microphoneDenied {
            items.append(.init(id: "microphone", text: "Personal Flow can’t use the microphone.", fix: .microphone))
        }
        if !state.keyboardConnected {
            items.append(.init(id: "keyboard", text: "The keyboard can’t reach the app.", fix: .settings(.keyboard)))
        }
        if state.waiting.count == 1, let item = state.waiting.first {
            items.append(item.canRetry
                ? .init(id: "waiting", text: "1 recording is not transcribed yet.", fix: .retry(item.id))
                : .init(id: "waiting", text: "1 dictation may not have arrived.", fix: .showRecordings))
        } else if !state.waiting.isEmpty {
            items.append(.init(id: "waiting", text: "\(state.waiting.count) recordings need attention.", fix: .showRecordings))
        }
        if let error = state.syncError { items.append(.init(id: "sync", text: error, fix: .sync)) }
        let mac = state.isFamilyPhone ? "the family’s Mac" : "your Mac"
        if let expires = state.appExpires, expires.timeIntervalSince(now) < 48 * 3600 {
            items.append(.init(id: "renewal", text: expires > now
                ? "Personal Flow stops working \(expires.formatted(.relative(presentation: .named))) unless it renews. Keep it near \(mac) on the same Wi-Fi."
                : "Personal Flow needs renewing. Keep it near \(mac) on the same Wi-Fi."))
        }
        return items
    }
}

/// The pages inside Settings.
enum SettingsPage: Hashable, Sendable {
    case keyboard, microphone, practice, sync, family
    case provider(ProviderKey)
}

enum ProviderKey: String, CaseIterable, Identifiable, Sendable {
    case openAI = "OpenAI"
    case anthropic = "Anthropic"
    case groq = "Groq"
    case deepgram = "Deepgram"

    var id: Self { self }

    var keyPath: WritableKeyPath<CloudConfig, String> {
        switch self {
        case .openAI: \.openAIKey
        case .anthropic: \.anthropicKey
        case .groq: \.groqKey
        case .deepgram: \.deepgramKey
        }
    }

    func isSaved(in config: CloudConfig) -> Bool {
        switch self {
        case .openAI: config.hasASRKey
        case .anthropic: config.hasAnthropicKey
        case .groq: config.hasGroqKey
        case .deepgram: config.hasDeepgramKey
        }
    }

    var purpose: String {
        switch self {
        case .openAI: "Transcription and cleanup"
        case .anthropic: "Cleanup"
        case .groq: "Faster transcription and cleanup"
        case .deepgram: "Live transcription"
        }
    }
}

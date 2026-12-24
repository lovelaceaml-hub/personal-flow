import Foundation
import PersonalFlowContracts

/// Something on the Mac's Home that the person has to act on. Nothing is listed when all is well.
public struct HubAttention: Identifiable, Equatable, Sendable {
    public enum Fix: Equatable, Sendable {
        case globeKey
        case resumeHotkeys
        case pauseHotkeys
        case providers
        case retry(String)
        case showRecordings
        case sync
        case devices
    }

    public let id: String
    public let text: String
    public var fix: Fix?

    public var button: String? {
        switch fix {
        case .globeKey, .providers: "Fix"
        case .resumeHotkeys: "Resume"
        case .pauseHotkeys: "Pause Hotkeys"
        case .retry, .sync: "Retry"
        case .showRecordings: "Show"
        case .devices: "Renew"
        case nil: nil
        }
    }

    public struct State: Sendable {
        public var hotkeysPaused = false
        /// Tapping Globe opens Emoji & Symbols, and Globe is the dictation key.
        public var globeOpensEmoji = false
        public var otherDictationAppRunning = false
        public var canTranscribe = true
        public var waiting: [HistoryItem] = []
        public var syncError: String?
        public var iPhoneAppExpires: Date?

        public init() {}
    }

    public static func items(_ state: State, now: Date = Date()) -> [HubAttention] {
        var items: [HubAttention] = []
        if state.hotkeysPaused {
            items.append(.init(id: "paused", text: "Hotkeys are paused, so the dictation key does nothing.", fix: .resumeHotkeys))
        }
        if !state.canTranscribe {
            items.append(.init(id: "keys", text: "Dictation needs a provider key.", fix: .providers))
        }
        if state.globeOpensEmoji {
            items.append(.init(id: "globe", text: "Tapping Globe opens Emoji & Symbols, which interrupts dictation.", fix: .globeKey))
        }
        if state.otherDictationAppRunning, !state.hotkeysPaused {
            items.append(.init(id: "other-app", text: "Wispr Flow is also running and may use the same keys.", fix: .pauseHotkeys))
        }
        if state.waiting.count == 1, let item = state.waiting.first {
            items.append(item.canRetry
                ? .init(id: "waiting", text: "1 recording is not transcribed yet.", fix: .retry(item.id))
                : .init(id: "waiting", text: "1 dictation may not have arrived.", fix: .showRecordings))
        } else if !state.waiting.isEmpty {
            items.append(.init(id: "waiting", text: "\(state.waiting.count) recordings need attention.", fix: .showRecordings))
        }
        if let error = state.syncError { items.append(.init(id: "sync", text: error, fix: .sync)) }
        if let expires = state.iPhoneAppExpires, expires.timeIntervalSince(now) < 48 * 3600 {
            items.append(.init(id: "renewal", text: expires > now
                ? "The iPhone app stops working \(expires.formatted(.relative(presentation: .named))) unless it renews."
                : "The iPhone app needs renewing.", fix: .devices))
        }
        return items
    }

    /// One line for the window's sidebar and the top of the menu: "Ready · synced 2 min ago".
    public static func statusLine(paused: Bool, needsAttention: Bool, syncs: Bool, isSyncing: Bool = false,
                                  syncFailed: Bool = false, lastSync: String, now: Date = Date()) -> String {
        let state = paused ? "Paused" : needsAttention ? "Needs attention" : "Ready"
        guard syncs else { return state }
        if isSyncing { return "\(state) · syncing" }
        if syncFailed { return "\(state) · sync did not finish" }
        let age = FlowWords.syncAge(lastSync, now: now)
        return age == "Never" ? "\(state) · not synced yet" : "\(state) · synced \(age.lowercased())"
    }
}

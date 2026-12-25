import Foundation
import KeyboardCore
import PersonalFlowContracts

/// The four places in the bar.
enum AppTab: Hashable, Sendable, CaseIterable {
    case notetaker, today, myVoice, scratchpad

    /// The kind of record that lives here.
    var records: RecordFilter? {
        switch self {
        case .notetaker: .meetings
        case .today: .dictations
        case .scratchpad: .notes
        case .myVoice: nil
        }
    }

    init(_ record: FlowRecord.ID) {
        self = switch record {
        case .meeting: .notetaker
        case .dictation: .today
        case .note: .scratchpad
        }
    }
}

/// The pages behind the three lines.
enum SidePage: String, Hashable, Sendable, CaseIterable {
    case insights = "Insights", settings = "Settings"
}

/// Where a `personalflow://` link goes. Home, Records, Library and the kinds of record were places of
/// their own once, and their links still work.
enum AppPlace: Equatable, Sendable {
    /// `fromTop` closes what is open there and clears the search.
    case tab(AppTab, fromTop: Bool = false)
    case side(SidePage)

    init?(name: String) {
        switch name.lowercased() {
        case "home", "today": self = .tab(.today)
        case "records", "history", "dictations": self = .tab(.today, fromTop: true)
        case "meetings", "notetaker": self = .tab(.notetaker, fromTop: true)
        case "notes", "scratchpad": self = .tab(.scratchpad, fromTop: true)
        case "library", "voice": self = .tab(.myVoice)
        case "insights": self = .side(.insights)
        case "settings", "setup": self = .side(.settings)
        default: return nil
        }
    }

    static func keyboardDestination(for url: URL) -> AppPlace? {
        KeyboardAppRoute(url: url).flatMap { AppPlace(name: $0.rawValue) }
    }
}

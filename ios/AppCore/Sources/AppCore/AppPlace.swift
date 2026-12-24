import PersonalFlowContracts

/// Where a `personalflow://` link goes. Notes, history and meetings were places of their own once, so
/// their links open Records with that filter.
struct AppPlace: Equatable, Sendable {
    let tab: AppTab
    var filter: RecordFilter?

    init?(name: String) {
        switch name.lowercased() {
        case "home": tab = .home
        case "records": (tab, filter) = (.records, .all)
        case "notes": (tab, filter) = (.records, .notes)
        case "history", "dictations": (tab, filter) = (.records, .dictations)
        case "meetings": (tab, filter) = (.records, .meetings)
        case "library": tab = .library
        case "insights": tab = .insights
        case "settings", "setup": tab = .settings
        default: return nil
        }
    }
}

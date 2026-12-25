import Foundation

/// Which note gets the words of a recording, until they are in it. Kept on this phone, so Retry still knows
/// it after the app was closed. Holds ids only.
struct NoteTargets {
    private static let key = "noteTargets"
    private let store: UserDefaults

    init(store: UserDefaults = .standard) { self.store = store }

    private var all: [String: String] { store.dictionary(forKey: Self.key) as? [String: String] ?? [:] }

    func note(for recording: String) -> String? { all[recording] }

    /// Also forgets the recordings that no longer exist.
    func set(_ note: String, for recording: String, keeping exists: (String) -> Bool) {
        var kept = all.filter { exists($0.key) }
        kept[recording] = note
        store.set(kept, forKey: Self.key)
    }

    /// The words go in once.
    func take(_ recording: String) -> String? {
        var left = all
        guard let note = left.removeValue(forKey: recording) else { return nil }
        store.set(left, forKey: Self.key)
        return note
    }
}

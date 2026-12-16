import Foundation

/// Deliberately added words in the keyboard extension's own defaults domain.
/// This is the fallback library while Full Access is off.
public struct KeyboardDictionary: Equatable, Sendable {
    public static let maximumWordCount = 128
    public static let defaultsKey = "personalFlowKeyboardDictionary_v1"
    private static let maximumStorageBytes = 16_384

    public private(set) var words: [String]

    public init(words: [String] = []) {
        self.words = Self.normalized(words)
    }

    /// Accept only one bounded alphabetic word. Case and surrounding whitespace
    /// are normalized before storage, so variants cannot fill the local list.
    public static func canAdd(_ word: String) -> Bool {
        let value = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (2...24).contains(value.count) else { return false }
        return value.unicodeScalars.allSatisfy { scalar in
            (65...90).contains(scalar.value) || (97...122).contains(scalar.value)
        }
    }

    public mutating func add(_ word: String) {
        let value = word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard Self.canAdd(value), !words.contains(where: { $0.caseInsensitiveCompare(value) == .orderedSame }) else {
            return
        }
        words.insert(value, at: 0)
        if words.count > Self.maximumWordCount {
            words.removeLast(words.count - Self.maximumWordCount)
        }
    }

    public mutating func remove(_ word: String) {
        let value = word.trimmingCharacters(in: .whitespacesAndNewlines)
        words.removeAll { $0.caseInsensitiveCompare(value) == .orderedSame }
    }

    public func saveLocal(defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(words), data.count <= Self.maximumStorageBytes else { return }
        defaults.set(data, forKey: Self.defaultsKey)
    }

    public static func loadLocal(defaults: UserDefaults = .standard) -> KeyboardDictionary {
        guard let data = defaults.data(forKey: defaultsKey), data.count <= maximumStorageBytes,
              let saved = try? JSONDecoder().decode([String].self, from: data) else {
            return KeyboardDictionary()
        }
        return KeyboardDictionary(words: saved)
    }

    /// The profile store must treat duplicate and previously deleted words as resolved.
    /// A failed write leaves that word and the rest of the local queue available for retry.
    static func migrateLocal(defaults: UserDefaults = .standard, resolve: (String) throws -> Void) throws {
        var pending = loadLocal(defaults: defaults)
        guard !pending.words.isEmpty else { return }
        defer { pending.saveLocal(defaults: defaults) }
        for word in pending.words {
            try resolve(word)
            pending.remove(word)
        }
    }

    private static func normalized(_ words: [String]) -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        for word in words {
            let value = word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard canAdd(value), seen.insert(value).inserted else { continue }
            result.append(value)
            if result.count == maximumWordCount { break }
        }
        return result
    }
}

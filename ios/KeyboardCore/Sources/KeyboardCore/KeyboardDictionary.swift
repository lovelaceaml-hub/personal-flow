import Foundation

/// A small on-device vocabulary for words the user types often.
/// It uses the keyboard extension's own defaults domain and never needs Full Access.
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

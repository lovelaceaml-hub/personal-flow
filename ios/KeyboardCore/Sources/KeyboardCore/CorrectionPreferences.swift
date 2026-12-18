import Foundation
import CryptoKit

/// Local feedback for exact automatic corrections. Only keyed digests are stored.
struct CorrectionPreferences {
    static let storageKey = "keyboard.correctionPreferences.v1"
    private static let capacity = 128

    private struct Entry: Codable {
        var digest: Data
        var undos: Int
    }

    private struct Storage: Codable {
        var version: Int
        var salt: Data
        var entries: [Entry]
    }

    private var salt: Data
    private var entries: [Entry]

    init() {
        salt = withUnsafeBytes(of: UUID().uuid) { Data($0) }
        entries = []
    }

    var isEmpty: Bool { entries.isEmpty }

    private func digest(typed: String, replacement: String) -> Data? {
        func normalize(_ text: String) -> String {
            text.precomposedStringWithCanonicalMapping
                .replacingOccurrences(of: "’", with: "'")
                .lowercased()
        }
        let a = normalize(typed)
        let b = normalize(replacement)
        guard !a.isEmpty, !b.isEmpty, a != b, a.utf8.count <= 128,
              b.utf8.count <= 128, !a.utf8.contains(0), !b.utf8.contains(0) else { return nil }
        let payload = Data(a.utf8) + Data([0]) + Data(b.utf8)
        return Data(HMAC<SHA256>.authenticationCode(for: payload, using: SymmetricKey(data: salt)))
    }

    mutating func recordUndo(typed: String, replacement: String) {
        guard let key = digest(typed: typed, replacement: replacement) else { return }
        let count = min(2, (entries.first { $0.digest == key }?.undos ?? 0) + 1)
        entries.removeAll { $0.digest == key }
        entries.append(Entry(digest: key, undos: count))
        if entries.count > Self.capacity { entries.removeFirst(entries.count - Self.capacity) }
    }

    @discardableResult
    mutating func accept(typed: String, replacement: String) -> Bool {
        guard let key = digest(typed: typed, replacement: replacement),
              let i = entries.firstIndex(where: { $0.digest == key }) else { return false }
        entries.remove(at: i)
        return true
    }

    func suppresses(typed: String, replacement: String) -> Bool {
        guard !entries.isEmpty, let key = digest(typed: typed, replacement: replacement) else { return false }
        return entries.contains { $0.digest == key && $0.undos >= 2 }
    }

    mutating func clear() {
        self = Self()
    }

    static func loadLocal(defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey: storageKey), data.count <= 32_768,
              let stored = try? JSONDecoder().decode(Storage.self, from: data),
              stored.version == 1, stored.salt.count == 16,
              stored.entries.count <= capacity else { return Self() }
        var result = Self()
        result.salt = stored.salt
        var seen = Set<Data>()
        result.entries = stored.entries.filter {
            $0.digest.count == 32 && (1...2).contains($0.undos) && seen.insert($0.digest).inserted
        }
        return result
    }

    func saveLocal(defaults: UserDefaults = .standard) {
        guard !entries.isEmpty else {
            defaults.removeObject(forKey: Self.storageKey)
            return
        }
        if let data = try? JSONEncoder().encode(Storage(version: 1, salt: salt, entries: entries)) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }
}

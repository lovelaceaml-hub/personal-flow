import Foundation

/// Local, opt-in vocabulary. Only repeated, validated words are persisted.
/// The short-lived observation cache is deliberately never serialized.
struct LearnedVocabulary {
    static let storageKey = "keyboard.learnedVocabulary.v1"
    private struct Entry: Codable { var text: String; var count: Int; var order: Int }
    private struct Archive: Codable { var version: Int; var entries: [Entry] }
    private var saved: [String: Entry] = [:]
    private static let pendingLimit = 512
    private var pending: [String: Entry] = [:]
    private var sequence = 0
    private var indexed: [String: [String]] = [:]
    private static let excluded: Set<String> = ["http", "https", "www", "com", "gmail", "swift", "true", "false", "null", "nil", "todo", "api", "url", "id", "password", "token", "secret", "email", "brb", "lol"]
    private static func normalized(_ word: String) -> String? {
        guard (2...24).contains(word.count), word.allSatisfy({ $0.isASCII && $0.isLetter }),
              !excluded.contains(word.lowercased()),
              word == word.lowercased() || (word.first?.isUppercase == true && word.dropFirst() == word.dropFirst().lowercased()) else { return nil }
        let lower = word.lowercased()
        guard Set(lower).count >= 2, lower.contains(where: { "aeiouy".contains($0) }) else { return nil }
        return lower
    }
    private static func phrase(_ words: [String]) -> String? {
        guard (1...3).contains(words.count) else { return nil }
        let parts = words.compactMap { word -> String? in
            if words.count > 1 && ["a", "i"].contains(word.lowercased()) { return word.lowercased() }
            return normalized(word)
        }
        guard parts.count == words.count else { return nil }
        return parts.joined(separator: " ")
    }
    /// Whether a word left as typed is worth remembering. An unclear spelling
    /// counts only as a name or after its correction was rejected.
    static func shouldObserve(_ word: String, automaticInitial: Bool, ranking: TapCorrection.Ranking?) -> Bool {
        guard let ranking, !ranking.confident else { return true }
        return word.first?.isUppercase == true && !automaticInitial
    }

    /// Keep a typed capital unless the same word also appears without one.
    private static func display(_ words: [String], like previous: String?) -> String {
        let old = previous?.split(separator: " ").map(String.init) ?? words
        return zip(words, old).map { word, old in
            let lower = word.lowercased()
            if lower == "i" { return "I" }
            return word == lower || old == lower ? lower : word
        }.joined(separator: " ")
    }

    var entries: [String] {
        saved.values.sorted { $0.count == $1.count ? $0.order > $1.order : $0.count > $1.count }.map(\.text)
    }
    private static func indexKeys(_ entry: String) -> [String] {
        let words = entry.split(separator: " ")
        var keys = [String]()
        for i in words.indices {
            keys.append(String(words[i...].joined(separator: " ").prefix(3)))
            if i > 0 { keys.append("@" + words[..<i].joined(separator: " ")) }
        }
        return Array(Set(keys))
    }

    private mutating func rebuildIndex() {
        indexed = [:]
        for entry in saved.keys { insertIndex(entry) }
    }

    private mutating func insertIndex(_ entry: String) {
        for key in Self.indexKeys(entry) { indexed[key, default: []].append(entry) }
    }

    private mutating func removeIndex(_ entry: String) {
        for key in Self.indexKeys(entry) {
            indexed[key]?.removeAll { $0 == entry }
            if indexed[key]?.isEmpty == true { indexed.removeValue(forKey: key) }
        }
    }
    var isEmpty: Bool { saved.isEmpty && pending.isEmpty }
    func contains(_ word: String) -> Bool {
        guard let key = Self.phrase(word.split(separator: " ").map(String.init)) else { return false }
        return saved[key] != nil
    }
    /// Call once per trusted completed tap word, never for pasted or secure text.
    @discardableResult
    mutating func observe(_ words: [String]) -> Bool {
        guard (1...3).contains(words.count) else { return false }
        var changed = false
        for length in 1...words.count {
            let part = Array(words.suffix(length))
            guard let key = Self.phrase(part) else { continue }
            // Common words are already suggested and never corrected.
            if length == 1, (TypingLexicon.frequency(key) ?? 0) >= 4 { continue }
            changed = record(key, typed: part) || changed
        }
        return changed
    }

    private mutating func record(_ key: String, typed: [String]) -> Bool {
        sequence = min(sequence + 1, 1_000_000_000)
        if var entry = saved[key] {
            // Saturate counts and persist only meaningful ranking changes.
            // The index contains membership, so count updates need no rebuild.
            guard entry.count < 100 else { return false }
            entry.count += 1
            entry.order = sequence
            entry.text = Self.display(typed, like: entry.text)
            saved[key] = entry
            return true
        }
        let entry = Entry(text: Self.display(typed, like: pending[key]?.text),
                          count: (pending[key]?.count ?? 0) + 1, order: sequence)
        if entry.count < 3 {
            // Forget the word seen longest ago, not everything at once.
            if pending.count >= Self.pendingLimit && pending[key] == nil,
               let oldest = pending.min(by: { $0.value.order < $1.value.order })?.key {
                pending.removeValue(forKey: oldest)
            }
            pending[key] = entry
            return false
        }
        pending.removeValue(forKey: key)
        if saved.count >= 256, let oldest = saved.min(by: { $0.value.count == $1.value.count ? $0.value.order < $1.value.order : $0.value.count < $1.value.count })?.key {
            saved.removeValue(forKey: oldest)
            removeIndex(oldest)
        }
        saved[key] = entry
        insertIndex(key)
        return true
    }
    /// Return complete replacements for the active prefix, or continuations at a space.
    func suggestions(before: String, prefix: String, phrases: Bool) -> [String] {
        let p = prefix.lowercased()
        if !p.isEmpty && p.count < 3 { return [] }
        let tail = String(before.suffix(96))
        let line = tail.split(omittingEmptySubsequences: false, whereSeparator: { $0.isNewline || ".!?;:".contains($0) }).last ?? ""
        let prior = line.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        let context = p.isEmpty ? prior : Array(prior.dropLast(prior.last == p ? 1 : 0))
        let matches: [String]
        if p.isEmpty {
            // Only inspect phrases whose leading words match the recent context.
            let keys = (1...max(1, min(2, context.count))).map {
                "@" + context.suffix($0).joined(separator: " ")
            }
            matches = keys.flatMap { indexed[$0] ?? [] }
        } else {
            matches = indexed[String(p.prefix(3))] ?? []
        }
        var candidates: [(text: String, specificity: Int, count: Int, order: Int)] = []
        var seenEntries = Set<String>()
        for entry in matches where seenEntries.insert(entry).inserted {
            guard let stats = saved[entry] else { continue }
            let words = entry.split(separator: " ").map(String.init)
            let typed = stats.text.split(separator: " ")
            if !phrases && words.count != 1 { continue }
            for start in 0..<words.count {
                if p.isEmpty && start == 0 { continue }
                let preceding = Array(words.prefix(start))
                guard preceding.count <= context.count,
                      Array(context.suffix(preceding.count)) == preceding else { continue }
                let suffix = words.dropFirst(start).joined(separator: " ")
                guard suffix.hasPrefix(p), suffix != p else { continue }
                let shown = typed.dropFirst(start).joined(separator: " ")
                let styled = prefix.first?.isUppercase == true ? shown.prefix(1).uppercased() + shown.dropFirst() : shown
                candidates.append((styled, preceding.count, stats.count, stats.order))
            }
        }
        candidates.sort {
            if $0.specificity != $1.specificity { return $0.specificity > $1.specificity }
            if $0.count != $1.count { return $0.count > $1.count }
            return $0.order == $1.order ? $0.text < $1.text : $0.order > $1.order
        }
        var out = [String]()
        for candidate in candidates where !out.contains(candidate.text) {
            out.append(candidate.text)
            if out.count == 3 { break }
        }
        return out
    }
    mutating func forget(_ entry: String) {
        guard let key = Self.phrase(entry.split(separator: " ").map(String.init)) else { return }
        saved.removeValue(forKey: key)
        pending.removeValue(forKey: key)
        removeIndex(key)
    }
    mutating func discardPending() { pending.removeAll(keepingCapacity: false) }
    mutating func clear() { self = Self() }
    static func loadLocal(defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey: storageKey), data.count < 100_000,
              let archive = try? JSONDecoder().decode(Archive.self, from: data),
              archive.version == 1, archive.entries.count <= 256 else { return Self() }
        var result = Self()
        for entry in archive.entries {
            let words = entry.text.split(separator: " ").map(String.init)
            guard let normalized = phrase(words), normalized == entry.text.lowercased(), (3...100).contains(entry.count),
                  (0...1_000_000_000).contains(entry.order) else { continue }
            result.saved[normalized] = Entry(text: display(words, like: nil), count: entry.count, order: entry.order)
            result.sequence = max(result.sequence, entry.order)
        }
        result.rebuildIndex()
        return result
    }
    func saveLocal(defaults: UserDefaults = .standard) {
        if saved.isEmpty { defaults.removeObject(forKey: Self.storageKey); return }
        let archive = Archive(version: 1, entries: Array(saved.values))
        if let data = try? JSONEncoder().encode(archive) { defaults.set(data, forKey: Self.storageKey) }
    }
}

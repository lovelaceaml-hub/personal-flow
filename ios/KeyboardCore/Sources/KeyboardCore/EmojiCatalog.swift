import Foundation

enum EmojiGroup: Int, CaseIterable, Sendable {
    case recent = -1, faces, people, nature, food, travel, activities, objects, symbols, flags

    var name: String {
        switch self {
        case .recent: "Recent"
        case .faces: "Smileys & emotion"
        case .people: "People & body"
        case .nature: "Animals & nature"
        case .food: "Food & drink"
        case .travel: "Travel & places"
        case .activities: "Activities"
        case .objects: "Objects"
        case .symbols: "Symbols"
        case .flags: "Flags"
        }
    }

    var icon: String {
        switch self {
        case .recent: "clock"
        case .faces: "face.smiling"
        case .people: "hand.wave"
        case .nature: "pawprint"
        case .food: "fork.knife"
        case .travel: "car"
        case .activities: "soccerball"
        case .objects: "lightbulb"
        case .symbols: "heart"
        case .flags: "flag"
        }
    }
}

struct EmojiEntry: Identifiable, Sendable {
    let id: String
    let name: String
    // Generated keywords are space-separated ASCII. Compare prefixes without building
    // a new search string or running a localized substring search for every row.
    let keywords: [UInt8]
    let variants: [String]

    func matches(_ term: [UInt8]) -> Bool {
        guard let first = term.first else { return false }
        for i in keywords.indices where keywords[i] == first {
            if (i == 0 || keywords[i - 1] == 32) && keywords[i...].starts(with: term) {
                return true
            }
        }
        return false
    }

    /// Tone zero is the neutral form. Never manufacture a sequence by appending modifiers.
    func glyph(tone: Int, partner: Int? = nil) -> String {
        guard (1...5).contains(tone) else { return id }
        switch variants.count {
        case 5: return variants[tone - 1]
        case 25:
            let second = partner.flatMap { (1...5).contains($0) ? $0 : nil } ?? tone
            return variants[(tone - 1) * 5 + second - 1]
        default: return id
        }
    }
}

struct EmojiCatalog: Sendable {
    // No parsing at extension startup. The picker and suggestions share one worker-loaded catalog.
    static let bundled: Self = {
        guard let url = Bundle.module.url(forResource: "emoji", withExtension: "tsv"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return Self("", include17: false) }
        if #available(iOS 26.4, *) { return Self(text, include17: true) }
        return Self(text, include17: false)
    }()

    private(set) var groups: [EmojiGroup: [EmojiEntry]] = [:]
    private(set) var entries: [EmojiEntry] = []
    private var labels: [String: String] = [:]

    init(_ data: String, include17: Bool) {
        for line in data.split(separator: "\n") {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard fields.count == 6, let index = Int(fields[0]), let group = EmojiGroup(rawValue: index),
                  group != .recent, include17 || fields[4] != "new" else { continue }
            let hasVariants = fields[5] != "-" && (include17 || fields[4] != "tones")
            let variants = hasVariants ? fields[5].split(separator: " ").map(String.init) : []
            let entry = EmojiEntry(id: String(fields[1]), name: String(fields[2]),
                                   keywords: Array(fields[3].utf8), variants: variants)
            entries.append(entry)
            groups[group, default: []].append(entry)
            labels[entry.id] = entry.name
            for variant in variants { labels[variant] = entry.name }
        }
    }

    func recentEntries(_ recent: [String]) -> [EmojiEntry] {
        recent.compactMap { glyph in
            labels[glyph].map { EmojiEntry(id: glyph, name: $0, keywords: [], variants: []) }
        }
    }

    func search(_ text: String) -> [EmojiEntry] {
        let terms = text.lowercased().split(whereSeparator: \.isWhitespace).map { Array($0.utf8) }
        guard !terms.isEmpty else { return [] }
        var starts: [EmojiEntry] = []
        var other: [EmojiEntry] = []
        for item in entries {
            if terms.allSatisfy(item.matches) {
                if item.keywords.starts(with: terms[0]) { starts.append(item) }
                else { other.append(item) }
            }
        }
        return starts + other
    }
}

enum EmojiRecents {
    static let limit = 32
    static let key = "emojiRecentSelections"

    @discardableResult
    static func record(_ glyph: String, defaults: UserDefaults = .standard) -> [String] {
        let saved = defaults.stringArray(forKey: key) ?? []
        let updated = adding(glyph, to: saved)
        if saved != updated { defaults.set(updated, forKey: key) }
        return updated
    }

    static func adding(_ emoji: String, to items: [String]) -> [String] {
        [emoji] + Array(items.lazy.filter { $0 != emoji }.prefix(limit - 1))
    }
}

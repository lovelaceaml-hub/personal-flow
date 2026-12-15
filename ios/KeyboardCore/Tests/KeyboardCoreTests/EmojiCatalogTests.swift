import Foundation
import Testing
@testable import KeyboardCore

@Suite("Offline emoji keyboard")
struct EmojiCatalogTests {
    @Test func completeCatalog() {
        let catalog = EmojiCatalog.bundled
        let all = catalog.entries.flatMap { [$0.id] + $0.variants }
        #expect(catalog.entries.count == 1_914)
        #expect(all.count == 3_944)
        #expect(Set(all).count == all.count)
        #expect(all.allSatisfy { $0.count == 1 })
        for group in EmojiGroup.allCases where group != .recent {
            #expect(catalog.groups[group]?.isEmpty == false)
        }
    }

    @Test func findsKeywordsAndSequences() {
        let catalog = EmojiCatalog.bundled
        #expect(catalog.search(" ThUMbs UP ").first?.id == "👍")
        #expect(catalog.search("pray").contains { $0.id == "🙏" })
        #expect(catalog.search("usa").contains { $0.id == "🇺🇸" })
        #expect(catalog.search("red heart").contains { $0.id == "❤️" })
        #expect(catalog.search("family").contains { $0.id.unicodeScalars.contains("\u{200D}") || $0.id == "👪" })
        #expect(catalog.search("    ").isEmpty)
        #expect(catalog.search("xyzzy").isEmpty)
    }

    @Test func optimizedSearchPreservesKeywordBoundariesAndRanking() {
        let catalog = EmojiCatalog.bundled
        let reference = catalog.entries.map { entry in
            (entry.id, String(decoding: entry.keywords, as: UTF8.self).split(separator: " "))
        }
        // Independent word-by-word matching. Primary name prefixes come before alias matches.
        for phrase in ["thumbs up", "family", "red heart", "korea", "dog", "star", "prayer", "usa",
                       "smile", "hand", "thank", "food", "a", "rainbow", "zzzzz"] {
            for length in 1...phrase.count {
                let query = String(phrase.prefix(length))
                let terms = query.split(separator: " ")
                let hits = reference.filter { row in
                    terms.allSatisfy { term in row.1.contains { $0.hasPrefix(term) } }
                }
                let primary = hits.filter { $0.1.first?.hasPrefix(terms[0]) == true }
                let alias = hits.filter { $0.1.first?.hasPrefix(terms[0]) != true }
                let expected = (primary + alias).map { $0.0 }
                #expect(catalog.search(query).map(\.id) == expected, "Result order for \(query)")
            }
        }
    }

    @Test func validSkinTonesOnly() throws {
        let catalog = EmojiCatalog.bundled
        let wave = try #require(catalog.entries.first { $0.id == "👋" })
        #expect(wave.glyph(tone: 3) == "👋🏽")
        #expect(wave.glyph(tone: 99) == "👋")
        let hands = try #require(catalog.entries.first { $0.id == "🤝" })
        #expect(hands.glyph(tone: 1, partner: 5) == "🫱🏻‍🫲🏿")
        #expect(hands.glyph(tone: 2) == "🤝🏼")
        let heart = try #require(catalog.entries.first { $0.id == "❤️" })
        #expect(heart.glyph(tone: 2) == "❤️")
        #expect(catalog.recentEntries(["👋🏽", "ignored", "🇺🇸"]).map(\.id) == ["👋🏽", "🇺🇸"])
    }

    @Test func recentsAreBoundedAndUnique() {
        var items: [String] = []
        for emoji in EmojiCatalog.bundled.entries.prefix(60) {
            items = EmojiRecents.adding(emoji.id, to: items)
        }
        let selected = items[4]
        items = EmojiRecents.adding(selected, to: items)
        #expect(items.first == selected)
        #expect(items.count == EmojiRecents.limit)
        #expect(Set(items).count == items.count)
    }

    @Test func hidesUnsupportedNewCharactersAndTones() {
        let fixture = "0\t😀\tface\tface\tnew\t-\n1\t👋\twave\twave\ttones\t👋🏻 👋🏼 👋🏽 👋🏾 👋🏿"
        let legacy = EmojiCatalog(fixture, include17: false)
        #expect(legacy.entries.map(\.id) == ["👋"])
        #expect(legacy.entries.first?.glyph(tone: 2) == "👋")
    }
}

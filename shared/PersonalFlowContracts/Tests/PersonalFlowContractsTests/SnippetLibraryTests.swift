import Foundation
import Testing
@testable import PersonalFlowContracts

struct SnippetLibraryTests {
    @Test func typedExpansionRequiresOptInAndExplicitPrefix() {
        let entry = SnippetEntry(trigger: "x", expansion: "On {{date}}", templatesEnabled: true)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let date = Date(timeIntervalSince1970: 0)
        #expect(SnippetExpansion.render(entry, now: date, calendar: calendar) == "On 1970-01-01")
        #expect(SnippetExpansion.typedMatch(in: "x ", snippets: [entry], enabled: true) == nil)
        #expect(SnippetExpansion.typedMatch(in: ";x ", snippets: [entry], enabled: false) == nil)
        #expect(SnippetExpansion.typedMatch(in: "🙂 ;x ", snippets: [entry], enabled: true)?.range == NSRange(location: 3, length: 3))
        #expect(SnippetExpansion.typedMatch(in: ";x ", snippets: [entry, entry], enabled: true) == nil)
        let literal = SnippetEntry(trigger: "plain", expansion: "{{date}} {{unknown}}")
        #expect(SnippetExpansion.render(literal, now: date) == "{{date}} {{unknown}}")
    }

    @Test func voiceTemplatesAreExplicitAndShielded() {
        let literal = SnippetEntry(trigger: "literal", expansion: "{{date}}")
        let dynamic = SnippetEntry(trigger: "stamp", expansion: "{{date}}", templatesEnabled: true)
        let shielded = TextPipeline.shieldSnippets("literal stamp stamp", snippets: [literal, dynamic])
        #expect(shielded.tokens.count == 3)
        #expect(shielded.tokens.first?.expansion == "{{date}}")
        #expect(shielded.tokens.last?.expansion != "{{date}}")
        #expect(Set(shielded.tokens.dropFirst().map(\.expansion)).count == 1)
        #expect(!shielded.text.contains("{{date}}"))
    }

    @Test func csvHandlesQuotesConflictsAndDuplicates() throws {
        let prior = SnippetEntry(trigger: "hello", expansion: "Old", sensitive: true)
        let csv = "trigger,expansion\r\nHello,New\r\nhello,Other\r\nquoted,\"One, \"\"two\"\"\nthree\"\r\nempty,\r\n"
        let rows = try SnippetCSV.preview(csv, existing: [prior])
        #expect(rows.map(\.status) == [.conflict, .duplicate, .add, .invalid])
        #expect(rows[0].entry?.id == prior.id)
        #expect(rows[0].entry?.sensitive == true)
        #expect(rows[2].entry?.expansion == "One, \"two\"\nthree")
        #expect(throws: SnippetCSV.Failure.self) { try SnippetCSV.preview("trigger,expansion\nx,\"oops", existing: []) }
    }

    @Test func atomicImportIsIdempotentAndRejectsStalePreview() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try FlowDatabase(rootDirectory: root.appendingPathComponent("one"))
        let other = try FlowDatabase(rootDirectory: root.appendingPathComponent("two"))
        let csv = "trigger,expansion\nhello,World\nbye,Later"
        let initial = try SnippetCSV.preview(csv, existing: [])
        try db.importSnippets(initial.compactMap(\.entry), expected: [])
        #expect(other.listSnippets().isEmpty)
        let current = db.listSnippets()
        #expect(current.count == 2)
        let repeatRows = try SnippetCSV.preview(csv, existing: current)
        #expect(repeatRows.allSatisfy { $0.status == .unchanged })
        #expect(throws: FlowDatabaseError.self) {
            try db.importSnippets([SnippetEntry(trigger: "new", expansion: "Text")], expected: [])
        }
        #expect(db.listSnippets() == current)
        let privateEntry = SnippetEntry(trigger: "secret", expansion: "Private", starred: true, sensitive: true, templatesEnabled: true)
        try db.upsertSnippet(privateEntry)
        let stored = try #require(db.listSnippets().first { $0.id == privateEntry.id })
        #expect(stored.sensitive == true && stored.templatesEnabled == true && stored.starred)
    }
}

extension SnippetLibraryTests {
    @Test func quickTextRequiresOptInAndStandaloneToken() throws {
        let entry = SnippetEntry(trigger: "brb", expansion: "Be right back", quickText: true)
        let match = try #require(SnippetExpansion.quickMatch(in: "🙂 BRB,", snippets: [entry]))
        #expect(match.range == NSRange(location: 3, length: 4))
        #expect(match.replacement == "Be right back,")
        for input in ["xbrb ", "name@brb ", "https://brb ", "brb", ";brb "] {
            #expect(SnippetExpansion.quickMatch(in: input, snippets: [entry]) == nil)
        }
        var disabled = entry
        disabled.quickText = false
        #expect(SnippetExpansion.quickMatch(in: "brb ", snippets: [disabled]) == nil)
        #expect(SnippetExpansion.quickMatch(in: "brb ", snippets: [entry, disabled]) == nil)
        #expect(!SnippetExpansion.isQuickTextTrigger("x"))
        #expect(!SnippetExpansion.isQuickTextTrigger("two words"))
    }

    @Test func quickTextRoundTripAndCSVConflict() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try FlowDatabase(rootDirectory: root)
        let entry = SnippetEntry(trigger: "brb", expansion: "Be right back", quickText: true)
        try db.upsertSnippet(entry)
        let stored = try #require(db.listSnippets().first)
        #expect(stored.quickText == true)
        let rows = try SnippetCSV.preview("trigger,expansion\nbrb,Changed", existing: [stored])
        #expect(rows.first?.status == .conflict)
        #expect(rows.first?.entry?.quickText == false)
    }
}

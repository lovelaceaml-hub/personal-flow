import Foundation
import Testing
@testable import PersonalFlowContracts

@Suite("Flow insights")
struct FlowInsightsTests {
    @Test func scopedMetricsExcludeNotesAndFailures() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try FlowDatabase(rootDirectory: root)
        let now = Date()
        try db.upsertHistory(HistoryItem(source: .macDictation, state: .delivered,
            deliveredText: "one two three", appName: "Editor", durationMS: 1000,
            asrMS: 200, polishMS: 100, wordCount: 0, createdAt: now))
        try db.upsertHistory(HistoryItem(source: .iPhoneKeyboard, state: .delivered,
            durationMS: 59000, wordCount: 117, createdAt: now.addingTimeInterval(-86400)))
        try db.upsertHistory(HistoryItem(source: .macNote, state: .savedToNotes,
            deliveredText: "private note", wordCount: 2, createdAt: now))
        try db.upsertHistory(HistoryItem(source: .macDictation, state: .failedRetryable,
            wordCount: 500, createdAt: now))
        let today = try db.insights(days: 1, now: now)
        #expect(today.dictations == 1)
        #expect(today.words == 3)
        #expect(today.notes == 1)
        #expect(today.failures == 1)
        #expect(today.speechWPM == 180)
        #expect(today.averageProcessingSeconds == 0.3)
        #expect(today.streak == 2)
        #expect(today.days.count == 1)
        let week = try db.insights(days: 7, now: now)
        #expect(week.dictations == 2)
        #expect(week.words == 120)
        #expect(week.speechWPM == 120)
        #expect(week.estimatedMinutesSaved(typingWPM: 60) == 1)
        #expect(week.estimatedMinutesSaved(typingWPM: 0) == nil)
    }

    @Test func editsAndAncientHistoryDoNotInflateDictationMetrics() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try FlowDatabase(rootDirectory: root)
        let now = Date()
        try db.upsertHistory(HistoryItem(source: .macCommand, state: .delivered,
            durationMS: 1000, wordCount: 100, createdAt: now))
        try db.upsertHistory(HistoryItem(source: .macDictation, state: .delivered,
            durationMS: 60000, wordCount: 100, createdAt: Date(timeIntervalSince1970: 0)))
        let current = try db.insights(days: 90, now: now)
        #expect(current.days.count == 90)
        #expect(current.edits == 1)
        #expect(current.dictations == 0)
        #expect(current.speechWPM == nil)
        #expect(current.streak == 0)
        let retained = db.computeStats()
        #expect(retained.totalDictations == 1)
        #expect(retained.totalWords == 100)
        #expect(retained.averageWPM == 100)
    }

    @Test func earlierDaysAreTheSameSpanJustBeforeAndStopWhereHistoryDoes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try FlowDatabase(rootDirectory: root)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        // Noon, so "up to the same time of day" has a morning before it and an afternoon after it.
        let now = calendar.startOfDay(for: Date()).addingTimeInterval(12 * 3600)
        func add(daysAgo: Double, hour: Double, words: Int) throws {
            let date = calendar.startOfDay(for: now).addingTimeInterval(-daysAgo * 86400 + hour * 3600)
            try db.upsertHistory(HistoryItem(source: .macDictation, state: .delivered, durationMS: 1000, wordCount: words, createdAt: date))
        }
        try add(daysAgo: 0, hour: 9, words: 10)   // this week
        try add(daysAgo: 7, hour: 9, words: 20)   // the week before, before noon on its last day
        try add(daysAgo: 7, hour: 15, words: 40)  // later that day than now is today, so it is left out
        try add(daysAgo: 13, hour: 1, words: 5)   // the first day of the week before
        try add(daysAgo: 14, hour: 23, words: 80) // a day too early
        #expect(try db.insights(days: 7, now: now, calendar: calendar).words == 10)
        let before = try #require(try db.earlierInsights(days: 7, now: now, calendar: calendar))
        #expect(before.words == 25)
        #expect(before.dictations == 2)
        // Thirty days back from thirty days ago is older than the history that is kept.
        #expect(try db.earlierInsights(days: 30, now: now, calendar: calendar) == nil)
        #expect(try db.earlierInsights(days: 0, now: now, calendar: calendar) == nil)
    }

    @Test func missingTimingIsUnavailable() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try FlowDatabase(rootDirectory: root)
        try db.upsertHistory(HistoryItem(source: .macDictation, state: .delivered, wordCount: 4))
        let stats = try db.insights(days: 7)
        #expect(stats.speechWPM == nil)
        #expect(stats.estimatedMinutesSaved(typingWPM: 55) == nil)
        #expect(stats.averageProcessingSeconds == nil)
    }
}

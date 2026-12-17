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

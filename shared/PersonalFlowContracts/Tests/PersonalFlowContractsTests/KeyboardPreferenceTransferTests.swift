import Foundation
import Testing
@testable import PersonalFlowContracts

struct KeyboardPreferenceTransferTests {
    private struct Fixture {
        let container: URL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let domain = "KeyboardPreferenceTransferTests.\(UUID().uuidString)"
        var defaults: UserDefaults { UserDefaults(suiteName: domain)! }
        var pending: URL { container.appendingPathComponent(KeyboardPreferenceTransfer.pendingFilename) }
        var receipt: URL {
            container.appendingPathComponent("Library").appendingPathComponent(KeyboardPreferenceTransfer.receiptFilename)
        }

        func stage(_ payload: [String: Any]) throws {
            try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: payload, format: .binary, options: 0)
                .write(to: pending, options: .atomic)
        }

        func consume() throws -> KeyboardPreferenceTransfer.Receipt? {
            try KeyboardPreferenceTransfer.consume(in: container, defaults: defaults, domain: domain)
        }

        func clean() {
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: container)
        }
    }

    @Test func importsEstablishedSettingsOnceAndKeepsTargetChoices() throws {
        let fixture = Fixture()
        defer { fixture.clean() }
        fixture.defaults.set(false, forKey: "predictWords")
        fixture.defaults.set(["🪴"], forKey: "emojiRecentSelections")
        fixture.defaults.register(defaults: ["swipeTypingEnabled": true])
        try fixture.stage([
            "predictWords": true, "swipeTypingEnabled": false, "keyboardAlignment": -1, "emojiTone": 5,
            "learnSwipeCorrections": true, "emojiRecentSelections": ["📝", "🪴"], "unrelatedFlag": "fixture",
        ])
        let result = try #require(try fixture.consume())
        #expect(result.imported == 5)
        #expect(result.skipped == 2)
        #expect(!result.calibrationVerified)
        #expect(!fixture.defaults.bool(forKey: "predictWords"))
        #expect(!fixture.defaults.bool(forKey: "swipeTypingEnabled"))
        #expect(fixture.defaults.integer(forKey: "keyboardAlignment") == -1)
        #expect(fixture.defaults.integer(forKey: "emojiTone") == 5)
        #expect(fixture.defaults.stringArray(forKey: "emojiRecentSelections") == ["🪴", "📝"])
        #expect(fixture.defaults.object(forKey: "unrelatedFlag") == nil)
        #expect(!FileManager.default.fileExists(atPath: fixture.pending.path))
        let savedReceipt = try Data(contentsOf: fixture.receipt)
        #expect(try JSONDecoder().decode(KeyboardPreferenceTransfer.Receipt.self, from: savedReceipt) == result)
        #expect(String(decoding: savedReceipt, as: UTF8.self).contains("unrelatedFlag") == false)

        try fixture.stage(["autoCapitalize": false])
        #expect(try fixture.consume() == nil)
        #expect(fixture.defaults.object(forKey: "autoCapitalize") == nil)
    }

    @Test func excludesFamilyAndWaitsForFullAccess() throws {
        let fixture = Fixture()
        defer { fixture.clean() }
        try fixture.stage(["adaptiveSwipe": true])
        #expect(try KeyboardPreferenceTransfer.consume(
            in: fixture.container, keyboardBundleID: "com.example.fixture.family.keyboard",
            hasFullAccess: true, defaults: fixture.defaults
        ) == nil)
        #expect(try KeyboardPreferenceTransfer.consume(
            in: fixture.container, keyboardBundleID: KeyboardPreferenceTransfer.ownerKeyboardBundleID,
            hasFullAccess: false, defaults: fixture.defaults
        ) == nil)
        #expect(FileManager.default.fileExists(atPath: fixture.pending.path))
        #expect(!FileManager.default.fileExists(atPath: fixture.receipt.path))
        #expect(fixture.defaults.object(forKey: "adaptiveSwipe") == nil)
    }

    @Test func invalidValueLeavesPayloadAndDefaultsIntact() throws {
        let fixture = Fixture()
        defer { fixture.clean() }
        fixture.defaults.set(false, forKey: "predictWords")
        try fixture.stage(["predictWords": true, "autoCapitalize": 1])
        #expect(throws: (any Error).self) { try fixture.consume() }
        #expect(!fixture.defaults.bool(forKey: "predictWords"))
        #expect(fixture.defaults.object(forKey: "autoCapitalize") == nil)
        #expect(FileManager.default.fileExists(atPath: fixture.pending.path))
        #expect(!FileManager.default.fileExists(atPath: fixture.receipt.path))
    }

    @Test func preservesStrongerCalibrationForEachKeyAndVerifiesReadback() throws {
        let fixture = Fixture()
        defer { fixture.clean() }
        let key = "personal-flow.keyboard.swipe-calibration.v1"
        fixture.defaults.set(try calibration(portrait: [8, 2], landscape: [7, 0]), forKey: key)
        try fixture.stage([key: try calibration(portrait: [5, 6], landscape: [7, 3])])
        let result = try #require(try fixture.consume())
        #expect(result.calibrationVerified)
        #expect(result.calibrationKeysImported == 2)
        let stored = try #require(fixture.defaults.data(forKey: key))
        let layouts = try #require(JSONSerialization.jsonObject(with: stored) as? [String: [String: [[String: Double]]]])
        #expect(layouts["portrait"]?["keys"]?.prefix(2).map { $0["observations"] } == [8, 6])
        #expect(layouts["landscape"]?["keys"]?.prefix(2).map { $0["observations"] } == [7, 3])
    }

    @Test func keepsSwipesLearnedOnTheSplitKeyboard() throws {
        let key = "personal-flow.keyboard.swipe-calibration.v1"
        for (saved, incoming, expected) in [([9, 1], nil, [9, 1]), (nil, [4, 2], [4, 2]), ([9, 1], [4, 2], [9, 2]),
                                            (nil, nil, nil)] as [([Int]?, [Int]?, [Double]?)] {
            let fixture = Fixture()
            defer { fixture.clean() }
            fixture.defaults.set(try calibration(portrait: [8], landscape: [7], split: saved), forKey: key)
            try fixture.stage([key: try calibration(portrait: [5], landscape: [3], split: incoming)])
            #expect(try #require(try fixture.consume()).calibrationVerified)
            let stored = try #require(fixture.defaults.data(forKey: key))
            let layouts = try #require(JSONSerialization.jsonObject(with: stored) as? [String: [String: [[String: Double]]]])
            #expect(layouts["split"]?["keys"]?.prefix(2).map { $0["observations"] ?? -1 } == expected)
        }
    }

    @Test func mergesCorrectionEvidenceAndImportsOnlyPracticeAggregates() throws {
        let fixture = Fixture()
        defer { fixture.clean() }
        let learning = "personal-flow.keyboard.swipe-learning.v1"
        let practice = "swipePracticeAggregateHistory"
        fixture.defaults.set(Data("""
            [{"intended":"fern","mistaken":"term","count":4}]
            """.utf8), forKey: learning)
        try fixture.stage([
            learning: Data("""
                [{"intended":"term","mistaken":"fern","count":5},
                 {"intended":"fern","mistaken":"term","count":2},
                 {"intended":"leaf","mistaken":"loaf","count":3}]
                """.utf8),
            practice: Data("""
                {"runs":[{"id":"00000000-0000-4000-8000-000000000001","keyboard":"personalFlow",
                 "size":"eightWords","promptCount":1,"expectedWords":8,"matchedWords":8,
                 "missingWords":0,"changedWords":0,"extraWords":0,"elapsedMilliseconds":2000,
                 "completedAt":1000,"unrecognizedText":"synthetic fixture"}]}
                """.utf8),
        ])
        let result = try #require(try fixture.consume())
        #expect(result.imported == 2)
        let stored = try #require(fixture.defaults.data(forKey: learning))
        let records = try #require(JSONSerialization.jsonObject(with: stored) as? [[String: Any]])
        #expect(records.map { $0["intended"] as? String } == ["leaf", "fern"])
        #expect(records.map { $0["count"] as? Int } == [3, 4])
        let aggregates = try #require(fixture.defaults.data(forKey: practice))
        #expect(!String(decoding: aggregates, as: UTF8.self).contains("synthetic fixture"))
    }

    private func calibration(portrait: [Int], landscape: [Int], split: [Int]? = nil) throws -> Data {
        func layout(_ evidence: [Int]) -> [String: [[String: Any]]] {
            let padded = evidence + Array(repeating: 0, count: 26 - evidence.count)
            return ["keys": padded.map { ["weightedX": Double($0) * 0.05, "weightedY": 0,
                                          "totalWeight": $0, "observations": $0] }]
        }
        var layouts = ["portrait": layout(portrait), "landscape": layout(landscape)]
        layouts["split"] = split.map(layout)
        return try JSONSerialization.data(withJSONObject: layouts)
    }
}

import CoreFoundation
import Darwin
import Foundation

/// A one-time bridge from the owner's staged keyboard plist into extension-local defaults.
public enum KeyboardPreferenceTransfer {
    public static let pendingFilename = "PFKeyboardTransfer-v1.plist"
    public static let receiptFilename = "PFKeyboardTransfer-v1-receipt.json"
    public static let ownerKeyboardBundleID = "com.anthony.personalflow.keyboard"

    public struct Receipt: Codable, Equatable, Sendable {
        public let version: Int
        public let imported: Int
        public let skipped: Int
        public let calibrationVerified: Bool
        public let calibrationKeysImported: Int
    }

    private enum TransferError: Error {
        case invalidPayload
        case invalidPreference
        case readbackFailed
    }

    private static let booleanKeys: Set<String> = [
        "suggestEmoji", "swipeTypingEnabled", "predictWords", "autoInsertSwipe", "deleteSwipeWord",
        "privateTyping", "adaptiveSwipe", "learnAccepted", "correctPreviousSwipe", "automaticCorrection",
        "correctionUndoEnabled", "keyboardHaptics", "phraseSuggestions", "autoCapitalize",
        "doubleSpacePeriod", "learnSwipeCorrections",
    ]
    private static let recentsKey = "emojiRecentSelections"
    private static let learningKey = "personal-flow.keyboard.swipe-learning.v1"
    private static let calibrationKey = "personal-flow.keyboard.swipe-calibration.v1"
    private static let practiceKey = "swipePracticeAggregateHistory"
    private static let maximumPayloadSize = 256 * 1024

    /// Returns a receipt only when this invocation applied a validated transfer.
    /// The destination domain is explicit so registered defaults cannot mask a missing user choice.
    public static func consume(
        in container: URL,
        keyboardBundleID: String,
        hasFullAccess: Bool,
        defaults: UserDefaults = .standard
    ) throws -> Receipt? {
        guard hasFullAccess, keyboardBundleID == ownerKeyboardBundleID else { return nil }
        return try consume(in: container, defaults: defaults, domain: keyboardBundleID)
    }

    static func consume(in container: URL, defaults: UserDefaults, domain: String) throws -> Receipt? {
        let files = FileManager.default
        let payloadURL = container.appendingPathComponent(pendingFilename)
        let library = container.appendingPathComponent("Library", isDirectory: true)
        let receiptURL = library.appendingPathComponent(receiptFilename)
        guard !files.fileExists(atPath: receiptURL.path), files.fileExists(atPath: payloadURL.path) else { return nil }
        let attributes = try payloadURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard attributes.isRegularFile == true, attributes.isSymbolicLink != true,
              let size = attributes.fileSize, (1...maximumPayloadSize).contains(size) else {
            throw TransferError.invalidPayload
        }
        let handle = try FileHandle(forReadingFrom: payloadURL)
        defer { try? handle.close() }
        guard flock(handle.fileDescriptor, LOCK_EX | LOCK_NB) == 0,
              !files.fileExists(atPath: receiptURL.path) else { return nil }
        guard let data = try handle.read(upToCount: maximumPayloadSize + 1), data.count <= maximumPayloadSize,
              let payload = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw TransferError.invalidPayload
        }

        let current = defaults.persistentDomain(forName: domain) ?? [:]
        var planned: [String: NSObject] = [:]
        var verifiedCalibration: Data?
        var calibrationKeysImported = 0
        // Validate and prepare all entries before applying any of them.
        for (key, value) in payload {
            let existing = current[key]
            if booleanKeys.contains(key) {
                guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
                    throw TransferError.invalidPreference
                }
                if existing == nil { planned[key] = number }
                continue
            }
            switch key {
            case "emojiTone", "keyboardAlignment":
                let allowed = key == "emojiTone" ? 0...5 : -1...1
                guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                      allowed.contains(number.intValue), number.doubleValue == Double(number.intValue) else {
                    throw TransferError.invalidPreference
                }
                if existing == nil { planned[key] = number }
            case recentsKey:
                guard let incoming = value as? [String], incoming.count <= 32,
                      incoming.allSatisfy(isEmoji) else { throw TransferError.invalidPreference }
                let saved = (existing as? [String] ?? []).filter(isEmoji)
                var seen = Set<String>()
                let merged = Array((saved + incoming).filter { seen.insert($0).inserted }.prefix(32))
                if merged != saved { planned[key] = merged as NSArray }
            case learningKey:
                let incoming = try corrections(value)
                let saved = (try? corrections(existing)) ?? []
                let merged = mergeCorrections(saved, incoming)
                if merged != saved { planned[key] = try JSONEncoder().encode(merged) as NSData }
            case calibrationKey:
                let incoming = try calibration(value)
                let saved = try? calibration(existing)
                let result = mergeCalibration(saved, incoming)
                calibrationKeysImported = result.count
                if result.count > 0 || saved == nil {
                    let encoded = try JSONEncoder().encode(result.data)
                    verifiedCalibration = encoded
                    planned[key] = encoded as NSData
                } else {
                    verifiedCalibration = existing as? Data
                }
            case practiceKey:
                let incoming = try practice(value)
                let saved = (try? practice(existing)) ?? PracticeHistory(runs: [])
                var seen = Set<UUID>()
                let unique = (saved.runs + incoming.runs).filter { seen.insert($0.id).inserted }
                let retained = saved.runs + unique.dropFirst(saved.runs.count).sorted { $0.completedAt > $1.completedAt }
                let merged = PracticeHistory(runs: Array(retained.prefix(30)))
                if merged != saved { planned[key] = try JSONEncoder().encode(merged) as NSData }
            default:
                continue
            }
        }

        let receipt = Receipt(
            version: 1, imported: planned.count, skipped: payload.count - planned.count,
            calibrationVerified: verifiedCalibration != nil, calibrationKeysImported: calibrationKeysImported
        )
        try files.createDirectory(at: library, withIntermediateDirectories: true)
        do {
            for (key, value) in planned { defaults.set(value, forKey: key) }
            guard defaults.synchronize() else { throw TransferError.readbackFailed }
            let saved = defaults.persistentDomain(forName: domain) ?? [:]
            guard planned.allSatisfy({ (saved[$0.key] as? NSObject)?.isEqual($0.value) == true }) else {
                throw TransferError.readbackFailed
            }
            if let verifiedCalibration {
                guard let stored = saved[calibrationKey] as? Data, stored == verifiedCalibration else {
                    throw TransferError.readbackFailed
                }
                _ = try calibration(stored)
            }
            try JSONEncoder().encode(receipt).write(to: receiptURL, options: .atomic)
        } catch {
            for key in planned.keys { defaults.set(current[key], forKey: key) }
            defaults.synchronize()
            throw error
        }
        // An already-written receipt prevents reapplying even if cleanup fails.
        try? files.removeItem(at: payloadURL)
        return receipt
    }

    private static func isEmoji(_ value: String) -> Bool {
        value.count == 1 && value.utf8.count <= 64 &&
            value.unicodeScalars.contains { $0.properties.isEmoji } &&
            value.unicodeScalars.contains { !$0.isASCII }
    }

    private struct Correction: Codable, Equatable {
        var intended: String
        var mistaken: String
        var count: Int
        var pair: String { mistaken + ">" + intended }
        var reversePair: String { intended + ">" + mistaken }

        var isValid: Bool {
            (1...5).contains(count) && intended != mistaken &&
                [intended, mistaken].allSatisfy { word in
                    (2...24).contains(word.utf8.count) && word.utf8.allSatisfy { (97...122).contains($0) }
                }
        }
    }

    private static func corrections(_ value: Any?) throws -> [Correction] {
        let items: [Correction] = try decode(value, upTo: 32 * 1024)
        guard items.count <= 64, items.allSatisfy(\.isValid),
              Set(items.map(\.pair)).count == items.count else { throw TransferError.invalidPreference }
        return items
    }

    private static func mergeCorrections(_ saved: [Correction], _ incoming: [Correction]) -> [Correction] {
        var retained = saved
        var extras: [Correction] = []
        for record in incoming {
            if let index = retained.firstIndex(where: { $0.pair == record.pair }) {
                retained[index].count = max(retained[index].count, record.count)
            } else if !retained.contains(where: { $0.pair == record.reversePair }) {
                extras.append(record)
            }
        }
        // Swipe learning keeps the newest records last.
        return Array(extras.suffix(64 - retained.count)) + retained
    }

    private struct Calibration: Codable, Sendable {
        struct Layout: Codable, Sendable {
            struct Key: Codable, Sendable {
                var weightedX: Double
                var weightedY: Double
                var totalWeight: Int
                var observations: Int

                var isValid: Bool {
                    weightedX.isFinite && weightedY.isFinite && abs(weightedX) <= 256 &&
                        abs(weightedY) <= 256 && (0...256).contains(totalWeight) && (0...64).contains(observations)
                }

                static let empty = Self(weightedX: 0, weightedY: 0, totalWeight: 0, observations: 0)
            }

            var keys: [Key]
            static let empty = Self(keys: Array(repeating: .empty, count: 26))
            var isValid: Bool { keys.count == 26 && keys.allSatisfy(\.isValid) }
        }

        var portrait: Layout
        var landscape: Layout
        /// Missing until a phone has used the split keyboard.
        var split: Layout?
    }

    private static func calibration(_ value: Any?) throws -> Calibration {
        let profile: Calibration = try decode(value, upTo: 16 * 1024)
        guard profile.portrait.isValid, profile.landscape.isValid, profile.split?.isValid != false else { throw TransferError.invalidPreference }
        return profile
    }

    private static func mergeCalibration(_ saved: Calibration?, _ incoming: Calibration) -> (data: Calibration, count: Int) {
        var count = 0
        func choose(_ current: Calibration.Layout, _ source: Calibration.Layout) -> Calibration.Layout {
            Calibration.Layout(keys: zip(current.keys, source.keys).map { current, source in
                guard source.observations > current.observations else { return current }
                count += 1
                return source
            })
        }
        let portrait = choose(saved?.portrait ?? .empty, incoming.portrait)
        let landscape = choose(saved?.landscape ?? .empty, incoming.landscape)
        let split = saved?.split == nil && incoming.split == nil
            ? nil : choose(saved?.split ?? .empty, incoming.split ?? .empty)
        return (Calibration(portrait: portrait, landscape: landscape, split: split), count)
    }

    private struct PracticeHistory: Codable, Equatable {
        struct Run: Codable, Equatable {
            enum Keyboard: String, Codable { case apple, personalFlow, preUpgradeBaseline }
            enum Size: String, Codable { case eightWords, hundredWords }

            var id: UUID
            var keyboard: Keyboard
            var size: Size
            var promptCount: Int
            var expectedWords: Int
            var matchedWords: Int
            var missingWords: Int
            var changedWords: Int
            var extraWords: Int
            var manualCorrections: Int?
            var elapsedMilliseconds: Int
            var completedAt: Date

            var isValid: Bool {
                [promptCount, expectedWords, matchedWords, missingWords, changedWords, extraWords,
                 manualCorrections ?? 0].allSatisfy { (0...1_000_000).contains($0) } &&
                    (0...Int(Int32.max)).contains(elapsedMilliseconds) && completedAt.timeIntervalSince1970.isFinite
            }
        }

        var runs: [Run]
    }

    private static func practice(_ value: Any?) throws -> PracticeHistory {
        let history: PracticeHistory = try decode(value, upTo: 64 * 1024)
        guard history.runs.count <= 30, history.runs.allSatisfy(\.isValid),
              Set(history.runs.map(\.id)).count == history.runs.count else {
            throw TransferError.invalidPreference
        }
        return history
    }

    private static func decode<T: Decodable>(_ value: Any?, upTo limit: Int) throws -> T {
        guard let data = value as? Data, data.count <= limit else { throw TransferError.invalidPreference }
        return try JSONDecoder().decode(T.self, from: data)
    }
}

import Foundation
import CryptoKit
import SQLite3
import Darwin
#if os(iOS)
import SwiftUI
import UIKit
#endif

private let files = FileManager.default
private let groupID = "group.com.anthony.personalflow"
private let ownerID = "com.anthony.personalflow"
private let databaseName = "personal-flow.db"
private let practice = "swipePracticeAggregateHistory"
private let payloadName = "PFKeyboardTransfer-v1.plist"
private typealias Manifest = [String: String]

private enum Failure: String, Error {
    case mode, unsafePath, invalidManifest, invalidDatabase, missingAudio
    case targetChanged, inspectFirst, alreadyStaged, preferences, verifyFirst, recoveryRequired
}

private func require(_ condition: Bool, _ issue: Failure) throws {
    if !condition { throw issue }
}

private func exists(_ url: URL) -> Bool {
    files.fileExists(atPath: url.path)
}

private func checkPath(_ url: URL, directory: Bool) throws {
    let info = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey])
    try require(info.isSymbolicLink == false &&
                (directory ? info.isDirectory == true : info.isRegularFile == true), .unsafePath)
}

private func makeFolder(_ url: URL) throws {
    if !exists(url) { try files.createDirectory(at: url, withIntermediateDirectories: false) }
    try checkPath(url, directory: true)
    #if os(iOS)
    var mutable = url
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try mutable.setResourceValues(values)
    try files.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
    #endif
}

private func children(_ url: URL) throws -> [URL] {
    try checkPath(url, directory: true)
    return try files.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
}

private func hex(_ digest: SHA256.Digest) -> String {
    digest.map { String(format: "%02x", $0) }.joined()
}

private func hash(_ url: URL) throws -> String {
    try checkPath(url, directory: false)
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    var digest = SHA256()
    while let block = try handle.read(upToCount: 1 << 20), !block.isEmpty {
        digest.update(data: block)
    }
    return hex(digest.finalize())
}

private func encode<T: Encodable>(_ value: T) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return try encoder.encode(value)
}

private func read<T: Decodable>(_ type: T.Type, _ url: URL) throws -> T {
    try checkPath(url, directory: false)
    return try JSONDecoder().decode(type, from: Data(contentsOf: url))
}

// Include the live WAL in the change detector. The SQLite shared-memory index is transient.
private func dataFiles(_ root: URL, live: Bool) throws -> Manifest {
    var result = Manifest()
    if !exists(root) { return result }
    for file in try children(root) {
        let name = file.lastPathComponent
        if name == "recordings" {
            for audio in try children(file) {
                result["recordings/" + audio.lastPathComponent] = try hash(audio)
            }
        } else if live && name == databaseName + "-shm" {
            try checkPath(file, directory: false)
        } else {
            try require(name == databaseName || (live && name == databaseName + "-wal"), .unsafePath)
            result[name] = try hash(file)
        }
    }
    return result
}

private final class Database {
    let connection: OpaquePointer

    init(_ url: URL, create: Bool = false) throws {
        var db: OpaquePointer?
        let flags = create ? SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE : SQLITE_OPEN_READONLY
        guard sqlite3_open_v2(url.path, &db, flags, nil) == SQLITE_OK, let db else {
            sqlite3_close(db)
            throw Failure.invalidDatabase
        }
        connection = db
        sqlite3_busy_timeout(db, 1500)
        try execute("PRAGMA trusted_schema=OFF")
    }

    deinit { sqlite3_close(connection) }

    func execute(_ sql: String) throws {
        try require(sqlite3_exec(connection, sql, nil, nil, nil) == SQLITE_OK, .invalidDatabase)
    }

    func strings(_ sql: String) throws -> [String] {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        try require(sqlite3_prepare_v2(connection, sql, -1, &statement, nil) == SQLITE_OK, .invalidDatabase)
        var results: [String] = []
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { return results }
            guard step == SQLITE_ROW, let value = sqlite3_column_text(statement, 0) else {
                throw Failure.invalidDatabase
            }
            results.append(String(cString: value))
        }
    }

    func snapshot(to url: URL) throws {
        try writeBackup(to: url)
        // A WAL source can leave an empty WAL and a transient SHM at the
        // destination even after conversion. Only touch this new closed copy.
        let wal = URL(fileURLWithPath: url.path + "-wal")
        let shm = URL(fileURLWithPath: url.path + "-shm")
        if exists(wal) {
            try require(try wal.resourceValues(forKeys: [.fileSizeKey]).fileSize == 0, .invalidDatabase)
            try files.removeItem(at: wal)
        }
        if exists(shm) { try files.removeItem(at: shm) }
    }

    private func writeBackup(to url: URL) throws {
        let copy = try Database(url, create: true)
        guard let backup = sqlite3_backup_init(copy.connection, "main", connection, "main") else {
            throw Failure.invalidDatabase
        }
        let step = sqlite3_backup_step(backup, -1)
        let finish = sqlite3_backup_finish(backup)
        try require(step == SQLITE_DONE && finish == SQLITE_OK, .invalidDatabase)
        try require(try copy.strings("PRAGMA journal_mode=DELETE") == ["delete"], .invalidDatabase)
    }

    // Only the coordinator merges data. Reject an input that drops existing rows,
    // resurrects older versions, or forgets target-only settings.
    func checkMerge(against snapshot: URL) throws {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        try require(sqlite3_prepare_v2(connection, "ATTACH DATABASE ? AS previous", -1,
                                       &statement, nil) == SQLITE_OK, .invalidDatabase)
        let result = snapshot.path.withCString { path -> Int32 in
            guard sqlite3_bind_text(statement, 1, path, -1, nil) == SQLITE_OK else { return SQLITE_ERROR }
            return sqlite3_step(statement)
        }
        try require(result == SQLITE_DONE, .invalidDatabase)
        for table in ["history_items", "quick_notes", "vocabulary_items", "snippet_items",
                      "tone_profiles", "app_tone_mappings", "transform_specs", "kv_settings"] {
            let key: String
            switch table {
            case "kv_settings": key = "key"
            case "app_tone_mappings": key = "bundle_id"
            default: key = "id"
            }
            let version = table == "kv_settings" ? "" : " OR merged.updated_at < old.updated_at"
            let sql = "SELECT 1 FROM previous." + table + " old LEFT JOIN main." + table
                + " merged USING (" + key + ") WHERE merged." + key + " IS NULL" + version + " LIMIT 1"
            try require(try strings(sql).isEmpty, .targetChanged)
        }
    }

    func counts(_ audio: Set<String>, strict: Bool) throws -> [String: Int] {
        try require(try strings("PRAGMA integrity_check") == ["ok"], .invalidDatabase)
        let tables = ["history_items", "quick_notes", "vocabulary_items", "snippet_items",
                      "tone_profiles", "app_tone_mappings", "transform_specs", "kv_settings"]
        let found = try strings("SELECT name FROM sqlite_master WHERE type='table'")
        try require(Set(tables).isSubset(of: found), .invalidDatabase)
        var result = ["recordings": audio.count]
        for table in tables {
            result[table] = Int(try strings("SELECT count(*) FROM " + table)[0])
        }
        let refs = try strings("SELECT audio_rel_path FROM history_items WHERE audio_rel_path IS NOT NULL")
        let missing = Set(refs).subtracting(audio)
        result["missingAudio"] = missing.count
        result["unlinkedAudio"] = audio.subtracting(refs).count
        result["audioReferences"] = refs.count
        if strict { try require(missing.isEmpty, .missingAudio) }
        return result
    }
}

private struct Receipt: Codable {
    var mode: String
    var status = "running"
    var counts: [String: Int] = [:]
    var databaseSHA256: String?
    var recordingsSHA256: String?
    var manifestSHA256: String?
    var keyboardSHA256: String?
    var practicePresent = false
}

private func evidence(_ root: URL, mode: String, strict: Bool) throws -> Receipt {
    let manifest = try dataFiles(root, live: false)
    let audio = manifest.filter { $0.key.hasPrefix("recordings/") }
    var receipt = Receipt(mode: mode)
    receipt.databaseSHA256 = manifest[databaseName]
    receipt.recordingsSHA256 = hex(SHA256.hash(data: try encode(audio)))
    receipt.counts["recordings"] = audio.count
    if manifest[databaseName] != nil {
        let db = try Database(root.appendingPathComponent(databaseName))
        let names = Set(audio.keys.map { String($0.dropFirst("recordings/".count)) })
        receipt.counts = try db.counts(names, strict: strict)
    } else if strict {
        throw Failure.invalidDatabase
    }
    return receipt
}

private func plist(_ url: URL) throws -> [String: Any] {
    try checkPath(url, directory: false)
    let data = try Data(contentsOf: url)
    guard data.count <= 4_194_304,
          let result = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    else { throw Failure.preferences }
    return result
}

private func keyboardData(_ input: URL) throws -> Data {
    let allowed: Set<String> = [
        "suggestEmoji", "emojiTone", "swipeTypingEnabled", "predictWords", "autoInsertSwipe",
        "deleteSwipeWord", "privateTyping", "adaptiveSwipe", "learnAccepted", "correctPreviousSwipe",
        "automaticCorrection", "correctionUndoEnabled", "keyboardHaptics", "phraseSuggestions",
        "keyboardAlignment", "autoCapitalize", "doubleSpacePeriod", "learnSwipeCorrections",
        "personalFlowKeyboardDictionary_v1", "personal-flow.keyboard.swipe-learning.v1",
        "personal-flow.keyboard.swipe-calibration.v1", "emojiRecentSelections"
    ]
    let filtered = try plist(input).filter { allowed.contains($0.key) }
    return try PropertyListSerialization.data(fromPropertyList: filtered, format: .binary, options: 0)
}

private func swap(_ first: URL, _ second: URL, exchange: Bool) throws {
    let flags = UInt32(exchange ? RENAME_SWAP : RENAME_EXCL)
    try require(renamex_np(first.path, second.path, flags) == 0, .targetChanged)
}

private struct Baseline: Codable {
    var present: Bool
    var hashes: Manifest

    init(_ root: URL) throws {
        present = exists(root)
        hashes = try dataFiles(root, live: true)
    }

    func check(_ root: URL) throws {
        try require(present == exists(root) && hashes == (try dataFiles(root, live: true)), .targetChanged)
    }
}

private struct Committed: Codable {
    var hashes: Manifest
    var keyboard: String
    var practiceHash: String?
    var manifest: String
}

private struct Transfer {
    let documents: URL
    let group: URL
    let defaults: UserDefaults
    let shared: UserDefaults
    var work: URL { documents.appendingPathComponent("PFTransfer") }
    var snapshot: URL { work.appendingPathComponent("snapshot") }
    var incoming: URL { work.appendingPathComponent("incoming") }
    var current: URL { group.appendingPathComponent("flow-data") }
    var state: URL { group.appendingPathComponent("PFTransferState-v1") }
    var baseline: URL { state.appendingPathComponent("baseline.json") }
    var committed: URL { state.appendingPathComponent("committed.json") }
    var verified: URL { state.appendingPathComponent("verified.json") }
    var parked: URL { state.appendingPathComponent("swap") }
    var keyboard: URL { group.appendingPathComponent(payloadName) }

    // A closed WAL database may need a writable directory and transient
    // sidecars to open. Recover only a private copy, never the live store.
    func snapshotDatabase(to output: URL, baseline: Baseline) throws {
        let scratch = work.appendingPathComponent("sqlite-copy")
        if exists(scratch) { try files.removeItem(at: scratch) }
        try makeFolder(scratch)
        defer { try? files.removeItem(at: scratch) }
        for name in [databaseName, databaseName + "-wal"] where baseline.hashes[name] != nil {
            let copy = scratch.appendingPathComponent(name)
            try files.copyItem(at: current.appendingPathComponent(name), to: copy)
            try require(try hash(copy) == baseline.hashes[name], .targetChanged)
        }
        try baseline.check(current)
        let database = try Database(scratch.appendingPathComponent(databaseName), create: true)
        try database.snapshot(to: output)
    }

    func inspect() throws -> Receipt {
        try require(!exists(parked) && !exists(committed) && !exists(keyboard), .alreadyStaged)
        let before = try Baseline(current)
        let temp = work.appendingPathComponent("inspecting")
        if exists(temp) { try files.removeItem(at: temp) }
        try makeFolder(temp)
        let target = temp.appendingPathComponent("flow-data")
        try files.createDirectory(at: target, withIntermediateDirectories: false)
        if before.hashes[databaseName] != nil {
            try snapshotDatabase(to: target.appendingPathComponent(databaseName), baseline: before)
        }
        let audio = current.appendingPathComponent("recordings")
        let copy = target.appendingPathComponent("recordings")
        if exists(audio) {
            try files.copyItem(at: audio, to: copy)
        } else {
            try files.createDirectory(at: copy, withIntermediateDirectories: false)
        }
        var receipt = try evidence(target, mode: "inspect", strict: false)
        var manifest = Manifest()
        for (path, digest) in try dataFiles(target, live: false) {
            if path != databaseName { try require(before.hashes[path] == digest, .targetChanged) }
            manifest["flow-data/" + path] = digest
        }
        for (store, domain, name) in [(defaults, ownerID, "Companion.plist"), (shared, groupID, "App Group.plist")] {
            let values = store.persistentDomain(forName: domain) ?? [:]
            let url = temp.appendingPathComponent(name)
            try PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0)
                .write(to: url, options: .atomic)
            manifest[name] = try hash(url)
        }
        try before.check(current)
        let encoded = try encode(manifest)
        try encoded.write(to: temp.appendingPathComponent("Checksums.json"), options: .atomic)
        receipt.manifestSHA256 = hex(SHA256.hash(data: encoded))
        receipt.practicePresent = defaults.object(forKey: practice) != nil
        try makeFolder(state)
        // A fresh inspection invalidates the caller's previous merge.
        try require(!exists(incoming), .alreadyStaged)
        if exists(snapshot) { try files.removeItem(at: snapshot) }
        try files.moveItem(at: temp, to: snapshot)
        try encode(before).write(to: baseline, options: .atomic)
        return receipt
    }

    func importData() throws -> Receipt {
        try require(exists(baseline), .inspectFirst)
        try checkPath(state, directory: true)
        try require(!exists(parked) && !exists(committed) && !exists(keyboard), .alreadyStaged)
        let original = try read(Baseline.self, baseline)
        try original.check(current)
        try checkPath(incoming, directory: true)
        let input = incoming.appendingPathComponent("flow-data")
        let expected = try read(Manifest.self, incoming.appendingPathComponent("Checksums.json"))
        let staged = state.appendingPathComponent("preparing")
        if exists(staged) { try files.removeItem(at: staged) }
        _ = try dataFiles(input, live: false)
        try checkPath(input.appendingPathComponent("recordings"), directory: true)
        try files.copyItem(at: input, to: staged)
        defer { try? files.removeItem(at: staged) }
        let hashes = try dataFiles(staged, live: false)
        var actual = Manifest()
        for (name, digest) in hashes { actual["flow-data/" + name] = digest }
        for name in ["Keyboard.plist", "Companion.plist", "App Group.plist"] {
            actual[name] = try hash(incoming.appendingPathComponent(name))
        }
        try require(actual == expected, .invalidManifest)
        for (path, digest) in original.hashes where path.hasPrefix("recordings/") {
            try require(hashes[path] == digest, .missingAudio)
        }
        _ = try evidence(staged, mode: "import", strict: true)
        if original.hashes[databaseName] != nil {
            // Compare against a fresh standalone copy of the unchanged live database.
            let old = state.appendingPathComponent("compare.db")
            if exists(old) { try files.removeItem(at: old) }
            defer { try? files.removeItem(at: old) }
            try snapshotDatabase(to: old, baseline: original)
            try Database(staged.appendingPathComponent(databaseName)).checkMerge(against: old)
        }
        try require(try dataFiles(staged, live: false) == hashes, .invalidDatabase)
        let companion = try plist(incoming.appendingPathComponent("Companion.plist"))
        // The shared domain currently has no project-owned portable defaults.
        _ = try plist(incoming.appendingPathComponent("App Group.plist"))
        let payload = try keyboardData(incoming.appendingPathComponent("Keyboard.plist"))
        let pending = state.appendingPathComponent("keyboard.pending")
        try payload.write(to: pending, options: .atomic)
        for name in ["Keyboard.plist", "Companion.plist", "App Group.plist"] {
            try require(try hash(incoming.appendingPathComponent(name)) == expected[name], .invalidManifest)
        }
        let oldPractice = defaults.object(forKey: practice)
        let newPractice = oldPractice == nil ? companion[practice] as? Data : nil
        if oldPractice == nil && companion[practice] != nil && newPractice == nil {
            throw Failure.preferences
        }
        if let value = newPractice {
            guard let object = try JSONSerialization.jsonObject(with: value) as? [String: Any],
                  object["runs"] is [[String: Any]] else { throw Failure.preferences }
        }
        let expectedPractice = (oldPractice as? Data) ?? newPractice
        let record = Committed(hashes: hashes, keyboard: try hash(pending),
                               practiceHash: expectedPractice.map { hex(SHA256.hash(data: $0)) },
                               manifest: hex(SHA256.hash(data: try encode(actual))))
        try files.moveItem(at: staged, to: parked)
        var swapped = false
        var placed = false
        var addedPractice = false
        do {
            try original.check(current)
            try swap(parked, current, exchange: original.present)
            swapped = true
            if original.present { try original.check(parked) }
            try swap(pending, keyboard, exchange: false)
            placed = true
            if let value = newPractice {
                try require(defaults.object(forKey: practice) == nil, .targetChanged)
                defaults.set(value, forKey: practice)
                addedPractice = true
                try require(defaults.synchronize(), .preferences)
            }
            let receipt = try validate(record, mode: "import")
            try encode(record).write(to: committed, options: .atomic)
            return receipt
        } catch {
            if addedPractice && defaults.data(forKey: practice) == newPractice {
                defaults.removeObject(forKey: practice)
                _ = defaults.synchronize()
            }
            if placed && (try? hash(keyboard)) == record.keyboard { try? files.removeItem(at: keyboard) }
            if swapped {
                guard (try? dataFiles(current, live: true)) == hashes else { throw Failure.recoveryRequired }
                try swap(current, parked, exchange: original.present)
            }
            try files.removeItem(at: parked)
            throw error
        }
    }

    func validate(_ record: Committed, mode: String) throws -> Receipt {
        try require(try dataFiles(current, live: true) == record.hashes, .targetChanged)
        try require(try hash(keyboard) == record.keyboard, .preferences)
        let practiceHash = defaults.data(forKey: practice).map { hex(SHA256.hash(data: $0)) }
        try require(practiceHash == record.practiceHash, .preferences)
        var receipt = try evidence(current, mode: mode, strict: true)
        receipt.practicePresent = practiceHash != nil
        receipt.keyboardSHA256 = record.keyboard
        receipt.manifestSHA256 = record.manifest
        return receipt
    }

    func run(_ mode: String) throws -> Receipt {
        try makeFolder(work)
        if exists(state) { try checkPath(state, directory: true) }
        switch mode {
        case "inspect": return try inspect()
        case "import": return try importData()
        case "verify":
            let record = try read(Committed.self, committed)
            let receipt = try validate(record, mode: mode)
            try encode(record).write(to: verified, options: .atomic)
            return receipt
        case "cleanup":
            try require(exists(verified), .verifyFirst)
            let record = try read(Committed.self, verified)
            let receipt = try validate(record, mode: mode)
            let original = try read(Baseline.self, baseline)
            if exists(parked) { try original.check(parked) }
            for folder in [snapshot, incoming, state] where exists(folder) {
                try files.removeItem(at: folder)
            }
            return receipt
        default: throw Failure.mode
        }
    }
}

#if os(iOS)
private func isDuo() -> Bool {
    #if targetEnvironment(simulator) || targetEnvironment(macCatalyst)
    return false
    #else
    var info = utsname()
    guard uname(&info) == 0 else { return false }
    return withUnsafeBytes(of: &info.machine) {
        String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) == "iPhone19,4"
    }
    #endif
}

@main
struct TransferMain: App {
    @State private var started = false

    var body: some Scene {
        WindowGroup {
            Color.clear.task {
                guard !started, UIDevice.current.userInterfaceIdiom == .phone, isDuo(),
                      Bundle.main.bundleIdentifier == ownerID else { return }
                started = true
                await Task.detached { performTransfer() }.value
            }
        }
    }
}

private func performTransfer() {
    let flags = CommandLine.arguments.filter { $0.hasPrefix("--pf-") }
    guard flags.count == 1, let flag = flags.first,
          let documents = files.urls(for: .documentDirectory, in: .userDomainMask).first,
          let group = files.containerURL(forSecurityApplicationGroupIdentifier: groupID),
          let shared = UserDefaults(suiteName: groupID) else { return }
    let mode = String(flag.dropFirst(5))
    guard ["inspect", "import", "verify", "cleanup"].contains(mode) else { return }
    let transfer = Transfer(documents: documents, group: group, defaults: .standard, shared: shared)
    let output = transfer.work.appendingPathComponent("receipt.json")
    var receipt = Receipt(mode: mode)
    do {
        try makeFolder(transfer.work)
        try encode(receipt).write(to: output, options: .atomic)
        receipt = try transfer.run(mode)
        receipt.status = "ok"
    } catch {
        receipt.status = (error as? Failure)?.rawValue ?? "ioError"
    }
    try? encode(receipt).write(to: output, options: .atomic)
}
#endif

import Foundation
import Testing
@testable import PersonalFlowContracts

/// The table from before styles is kept and read, and no longer filled or sent with what the app put there itself.
@Suite("Transforms from before styles")
struct OldTransformsTests {
    private func withRoot(isolation: isolated (any Actor)? = #isolation, _ body: (URL) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pf-transforms-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try await body(root)
    }

    private let own = TransformSpec(id: "for-the-board", name: "For the board", instruction: "Make it formal and short.")

    @Test("A new database holds none, and sends none")
    func nothingIsSeededOrSent() async throws {
        try await withRoot { root in
            let db = try FlowDatabase(rootDirectory: root)
            #expect(db.listTransforms(includeDeleted: true).isEmpty)
            #expect(EncryptedGistSync().exportLocalSnapshot(from: db).transforms.isEmpty)
            // Opening it again does not fill the table either.
            #expect(try FlowDatabase(rootDirectory: root).listTransforms(includeDeleted: true).isEmpty)
        }
    }

    @Test("A device that holds the four keeps them and all its styles when a list without them arrives")
    func anEmptyListChangesNothing() async throws {
        try await withRoot { root in
            let db = try FlowDatabase(rootDirectory: root)
            // As every version until now put them there.
            for spec in TransformSpec.builtInDefaults { try db.upsertTransform(spec) }
            let styles = db.listTones(includeDeleted: true)
            #expect(!styles.isEmpty)
            try db.importSnapshot(SyncSnapshot(transforms: []))
            #expect(db.listTones(includeDeleted: true) == styles)
            #expect(db.listTransforms(includeDeleted: true).map(\.id).sorted() == TransformSpec.builtInDefaults.map(\.id).sorted())
            let again = try FlowDatabase(rootDirectory: root)
            #expect(again.listTones(includeDeleted: true) == styles)
        }
    }

    @Test("The four are not sent as shipped. One a person changed, removed or wrote is")
    func onlyWhatAPersonDidIsSent() async throws {
        try await withRoot { root in
            let db = try FlowDatabase(rootDirectory: root)
            for spec in TransformSpec.builtInDefaults { try db.upsertTransform(spec) }
            #expect(EncryptedGistSync().exportLocalSnapshot(from: db).transforms.isEmpty)

            var changed = TransformSpec.builtInDefaults[0]
            (changed.instruction, changed.updatedAt) = ("Write it as three short lines.", Date())
            var removed = TransformSpec.builtInDefaults[1]
            (removed.updatedAt, removed.deletedAt) = (Date(), Date())
            for spec in [changed, removed, own] { try db.upsertTransform(spec) }
            let sent = EncryptedGistSync().exportLocalSnapshot(from: db).transforms
            #expect(sent.map(\.id).sorted() == [changed.id, removed.id, own.id].sorted())
            #expect(sent.first { $0.id == changed.id }?.instruction == "Write it as three short lines.")
            #expect(sent.first { $0.id == removed.id }?.deletedAt != nil)
        }
    }

    @Test("Two devices on different versions agree on the shared file, so neither rewrites it at every sync")
    func theSharedFileStaysStill() {
        // What earlier versions stored, and what a device on such a version still sends.
        let stored = SyncSnapshot(transforms: TransformSpec.builtInDefaults + [own])
        let fromThisVersion = EncryptedGistSync.merge(local: SyncSnapshot(transforms: [own]), remote: stored)
        let fromAnEarlierVersion = EncryptedGistSync.merge(local: stored, remote: stored)
        #expect(fromThisVersion.contentEquals(stored))
        #expect(fromAnEarlierVersion.contentEquals(stored))
    }

    @Test("A built-in one that was saved again, even unchanged, is a person's doing and is sent")
    func aResavedBuiltInIsSent() async throws {
        try await withRoot { root in
            let db = try FlowDatabase(rootDirectory: root)
            var saved = TransformSpec.builtInDefaults[0]
            saved.updatedAt = Date()
            try db.upsertTransform(saved)
            #expect(EncryptedGistSync().exportLocalSnapshot(from: db).transforms.map(\.id) == [saved.id])
        }
    }

    @Test("One a person wrote before styles still becomes a style, at the start and when it arrives")
    func whatAPersonWroteIsStillConverted() async throws {
        try await withRoot { root in
            let db = try FlowDatabase(rootDirectory: root)
            try db.upsertTransform(own)
            let again = try FlowDatabase(rootDirectory: root)
            #expect(again.listTones().first { $0.id == own.id }?.instructions == own.instruction)

            let other = try FlowDatabase(rootDirectory: root.appendingPathComponent("other"))
            try other.importSnapshot(SyncSnapshot(transforms: [own]))
            #expect(other.listTones().first { $0.id == own.id }?.instructions == own.instruction)
        }
    }
}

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

    @Test("The four leave the shared file, where earlier versions put them. A removed one and a person's own stay")
    func theSharedFileLosesTheFour() {
        var removed = TransformSpec.builtInDefaults[1]
        (removed.updatedAt, removed.deletedAt) = (Date(), Date())
        let stored = SyncSnapshot(transforms: TransformSpec.builtInDefaults + [own])
        let merged = EncryptedGistSync.merge(local: SyncSnapshot(transforms: [removed]), remote: stored)
        #expect(merged.transforms.map(\.id).sorted() == [removed.id, own.id].sorted())
        #expect(merged.transforms.first { $0.id == removed.id }?.deletedAt != nil)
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

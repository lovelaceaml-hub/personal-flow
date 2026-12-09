import Foundation
import Testing
@testable import PersonalFlowCore

@Suite("Recording store")
struct RecordingStoreTests {

    private func temporaryStore() throws -> RecordingStore {
        let root = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("pf-recordings-\(UUID().uuidString)", isDirectory: true)
        let store = RecordingStore(root: root)
        try store.prepareDirectories()
        return store
    }

    @Test("runtime audio never lands inside the git tree")
    func defaultRootIsOutsideTheRepo() {
        let root = RecordingStore.defaultRoot(environment: [:])
        #expect(root.path == NSHomeDirectory() + "/.personal-flow")
        #expect(root.path.contains("/Projects/personal-flow") == false)
    }

    @Test("PF_DATA_DIR wins, and a tilde is expanded")
    func dataDirOverride() {
        #expect(RecordingStore.defaultRoot(environment: ["PF_DATA_DIR": "/tmp/pf-test"]).path == "/tmp/pf-test")
        #expect(RecordingStore.defaultRoot(environment: ["PF_DATA_DIR": ""]).path == NSHomeDirectory() + "/.personal-flow")
        #expect(
            RecordingStore.defaultRoot(environment: ["PF_DATA_DIR": "~/pf"]).path == NSHomeDirectory() + "/pf"
        )
    }

    @Test("a recording is addressed by its request id")
    func filenameIsTheRequestID() throws {
        let store = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.root) }
        let id = UUID()
        #expect(store.url(for: id).lastPathComponent == "\(id.uuidString).wav")
        #expect(store.url(for: id).deletingLastPathComponent() == store.recordingsDirectory)
    }

    @Test("write, read back, delete — and deleting twice is not an error")
    func lifecycle() throws {
        let store = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.root) }
        let id = UUID()

        #expect(store.exists(id) == false)
        try Data("RIFF".utf8).write(to: store.url(for: id))
        #expect(store.exists(id))
        #expect(store.size(of: id) == 4)
        #expect(try store.read(id) == Data("RIFF".utf8))

        store.delete(id)
        #expect(store.exists(id) == false)
        store.delete(id) // deleting something already gone is not worth reporting
    }

    @Test("cleanup preserves database-owned audio and removes a distinct capture copy")
    func removesOnlyDuplicateCapture() throws {
        let store = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.root) }
        let requestID = UUID()
        let capture = store.url(for: requestID)
        try Data("RIFF".utf8).write(to: capture)
        store.removeCaptureCopy(requestID, persistedAt: capture)
        #expect(store.exists(requestID))

        let persisted = store.root.appendingPathComponent("persisted.wav")
        try FileManager.default.copyItem(at: capture, to: persisted)
        store.removeCaptureCopy(requestID, persistedAt: persisted)
        #expect(!store.exists(requestID))
        #expect(try Data(contentsOf: persisted) == Data("RIFF".utf8))
    }
}

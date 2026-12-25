import Foundation
import Testing
@testable import PersonalFlowContracts

/// The app and the keyboard are two processes with one database file, so each side here opens its own.
@Suite("Retry from the app and the keyboard")
struct SharedRetryTests {
    private static let reply = Data(#"{"results":{"channels":[{"alternatives":[{"transcript":"Hello there."}]}]}}"#.utf8)
    private let noWords = HTTPResponse(statusCode: 200, data: SharedRetryTests.reply)

    private struct Side {
        let coordinator: DictationCoordinator
        let database: FlowDatabase
        let transport: ScriptedTransport
        /// Uploads of the recording, not cleanup requests.
        var uploads: Int { transport.requests.filter { $0.url?.host() == "api.deepgram.com" }.count }
    }

    private func withBothSides(
        claimWait: Duration = .seconds(10),
        reply: @escaping @Sendable (URLRequest) async throws -> HTTPResponse,
        _ body: (Side, Side) async throws -> Void
    ) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pf-shared-retry-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        func side() throws -> Side {
            let database = try FlowDatabase(rootDirectory: root)
            let transport = ScriptedTransport(reply)
            let vault = KeychainVault(backend: FlakyKeychain(CloudConfig(deepgramKey: "d")), accessGroup: nil)
            return Side(coordinator: DictationCoordinator(database: database, vault: vault, transport: transport,
                                                          polishLimit: { _ in 6 }, claimWait: claimWait),
                        database: database, transport: transport)
        }
        let app = try side(), keyboard = try side()
        try testWAV(seconds: 2).write(to: app.database.recordingsDirectory.appendingPathComponent("r.wav"))
        try app.database.upsertHistory(HistoryItem(id: "r", source: .iPhoneKeyboard, state: .failedRetryable, audioRelPath: "r.wav",
                                                   errorCode: "network_unreachable", errorMessage: "Offline", durationMS: 2000))
        try await body(app, keyboard)
    }

    @Test("An item the app already delivered gives the keyboard its words without another upload")
    func deliveredItemReturnsItsText() async throws {
        try await withBothSides(reply: { _ in noWords }) { app, keyboard in
            let first = try await app.coordinator.retryFailedItem(id: "r")
            // Old audio is cleaned up, and the words are still there to insert.
            try FileManager.default.removeItem(at: app.database.recordingsDirectory.appendingPathComponent("r.wav"))
            let second = try await keyboard.coordinator.retryFailedItem(id: "r")
            #expect(!first.text.isEmpty)
            #expect(second.text == first.text)
            #expect(second.rawText == first.rawText)
            #expect(app.uploads == 1)
            #expect(keyboard.uploads == 0)
        }
    }

    @Test("A voice note for another note is not saved as a note of its own by Retry")
    func retryForAnotherNote() async throws {
        try await withBothSides(reply: { _ in noWords }) { app, _ in
            var item = try #require(app.database.historyItem(id: "r"))
            item.source = .iPhoneNote
            try app.database.upsertHistory(item)
            let done = try await app.coordinator.retryFailedItem(id: "r", savesNote: false)
            #expect(!done.text.isEmpty && app.database.listNotes().isEmpty)
        }
    }

    @Test("Two retries at the same moment make one upload and both get the words")
    func simultaneousRetries() async throws {
        try await withBothSides(reply: { _ in
            try await Task.sleep(for: .milliseconds(300))
            return noWords
        }) { app, keyboard in
            async let one = app.coordinator.retryFailedItem(id: "r")
            async let two = keyboard.coordinator.retryFailedItem(id: "r")
            async let three = app.coordinator.retryFailedItem(id: "r")
            let texts = try await [one.text, two.text, three.text]
            #expect(Set(texts).count == 1 && texts[0].isEmpty == false)
            #expect(app.uploads + keyboard.uploads == 1)
        }
    }

    @Test("When the attempt being waited for fails, its reason is reported and Retry stays")
    func waitingForAFailure() async throws {
        try await withBothSides(reply: { _ in
            try await Task.sleep(for: .milliseconds(300))
            return HTTPResponse(statusCode: 400, data: Data())
        }) { app, keyboard in
            let first = Task { try await app.coordinator.retryFailedItem(id: "r") }
            while keyboard.database.historyItem(id: "r")?.state != .transcribing { try await Task.sleep(for: .milliseconds(5)) }
            await #expect(throws: CloudError.self) { try await keyboard.coordinator.retryFailedItem(id: "r") }
            _ = await first.result
            #expect(keyboard.uploads == 0)
            #expect(keyboard.database.historyItem(id: "r")?.canRetry == true)
        }
    }

    @Test("Giving up on a wait neither stops nor spoils the attempt in the other process")
    func givingUpWhileWaiting() async throws {
        try await withBothSides(claimWait: .milliseconds(50), reply: { _ in
            try await Task.sleep(for: .milliseconds(600))
            return noWords
        }) { app, keyboard in
            let first = Task { try await app.coordinator.retryFailedItem(id: "r") }
            while keyboard.database.historyItem(id: "r")?.state != .transcribing { try await Task.sleep(for: .milliseconds(5)) }
            await #expect(throws: CloudError.self) { try await keyboard.coordinator.retryFailedItem(id: "r") }
            keyboard.coordinator.interrupt(requestID: "r")
            #expect(app.database.historyItem(id: "r")?.state == .transcribing)
            #expect(try await first.value.item.state == .delivered)
            #expect(keyboard.uploads == 0)
        }
    }

    @Test("A late failure cannot replace words that already arrived")
    func lateFailureKeepsWords() async throws {
        try await withBothSides(reply: { _ in noWords }) { app, keyboard in
            let delivered = try await app.coordinator.retryFailedItem(id: "r")
            var late = delivered.item
            late.state = .failedRetryable
            late.deliveredText = ""
            #expect(throws: CancellationError.self) { try keyboard.database.savePipelineHistory(late) }
            #expect(app.database.historyItem(id: "r")?.deliveredText == delivered.text)
        }
    }
}

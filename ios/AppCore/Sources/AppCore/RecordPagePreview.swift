#if DEBUG && os(iOS)
import KeyboardCore
import PersonalFlowContracts
import SwiftUI

/// `-pfRecordPage note` or `-pfRecordPage dictation` opens a real record page over made-up records, to try the wand by hand.
/// Nothing is sent: the writing service is a sentence in this file.
public struct RecordPagePreview: View {
    @State private var model: RecordsModel

    public static var isRequested: Bool { UserDefaults.standard.string(forKey: "pfRecordPage") != nil }

    public init?() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        guard let db = try? FlowDatabase(rootDirectory: root) else { return nil }
        let words = "hello  team,the hall opens at 9 on Friday.please bring the blue notebook"
        let spoken = "hello team the hall opens at 9 on Friday  please bring the blue notebook"
        try? db.upsertHistory(HistoryItem(id: "d", source: .iPhoneKeyboard, state: .delivered, rawText: spoken, polishedText: spoken,
                                          deliveredText: spoken, durationMS: 5200, wordCount: 13))
        try? db.upsertNote(QuickNote(id: "n", title: "Friday", body: words))
        let coordinator = DictationCoordinator(database: db, vault: KeychainVault(readOnly: CloudConfig(openAIKey: "fixture")),
                                               transport: Sentence())
        let model = RecordsModel(coordinator: coordinator, archive: MeetingArchive(directory: root, profileID: UUID()))
        model.cleaner = { KeyboardCleanup.clean($0, protected: $1) }
        model.reload()
        model.open(UserDefaults.standard.string(forKey: "pfRecordPage") == "note" ? .note("n") : .dictation("d"))
        _model = State(initialValue: model)
    }

    public var body: some View {
        NavigationStack {
            RecordDetailView(model: model, page: model.page, config: CloudConfig(openAIKey: "fixture"))
                .navigationTitle("Records")
                .navigationBarTitleDisplayMode(.inline)
        }
        .flowTint()
    }

    private struct Sentence: CloudHTTPTransport {
        func send(_ request: URLRequest) async throws -> HTTPResponse {
            guard request.url?.path.hasSuffix("/chat/completions") == true else { throw URLError(.notConnectedToInternet) }
            let text = "Good morning team. The hall opens at 9 on Friday. Please bring the blue notebook."
            return HTTPResponse(statusCode: 200, data: try JSONSerialization.data(withJSONObject: [
                "choices": [["message": ["content": text], "finish_reason": "stop"]]]))
        }
    }
}
#endif

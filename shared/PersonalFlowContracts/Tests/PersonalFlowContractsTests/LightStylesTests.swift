import Foundation
import Testing
@testable import PersonalFlowContracts

/// Selected text is live, so a style that came with the app may change its words and not what it holds.
@Suite("Selected text in a light style", .noStylesReleased) struct LightStylesTests {
    private func rewrite(_ said: String, _ wrote: String, status: Int = 200) async throws -> (result: Result<CommandPipelineResult, any Error>, stored: HistoryItem?) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = ScriptedTransport { _ in
            HTTPResponse(statusCode: status, data: try JSONSerialization.data(withJSONObject: ["content": [["type": "text", "text": wrote]], "stop_reason": "end_turn"]))
        }
        let database = try FlowDatabase(rootDirectory: root)
        let coordinator = DictationCoordinator(database: database, vault: KeychainVault(readOnly: CloudConfig(anthropicKey: "a")), transport: transport)
        let result: Result<CommandPipelineResult, any Error>
        do { result = .success(try await coordinator.rewriteSelection(selection: said, style: ToneProfile.original(id: "work"))) } catch { result = .failure(error) }
        return (result, database.listHistory().first)
    }

    private static let paragraph = "The spring fair takes place in the main hall. Doors open at 9 and the first talk begins at 10. We expect about 200 visitors, and the café serves lunch from noon. Please report to Priya at the front desk. The hall has to be empty by 6, because the choir rehearses there on Friday nights. "

    @Test("A good rewrite is offered", arguments: [
        ("Ann said no, Joan said yes, and the hall is booked for Friday.", "Ann said no, but Joan said yes, and the hall is booked for Friday."),
        // The app used to crash on a text that ends like these.
        ("Lena knows about it, please tell her", "Lena knows about it. Please tell her."), ("Lena is in the garden. Please ask her", "Lena is in the garden. Please ask her."),
        ("I paid mine and Tom will pay his", "I paid mine, and Tom will pay his."),
        // Written text, which looks different from a dictation.
        ("# Plan\n\nWe start on Monday.\n\n## Costs\n\nThe hall costs 400 dollars and the band 250.", "# Plan\n\nWe start on Monday.\n\n## Costs\n\nThe hall costs $400, and the band costs $250."),
        ("The docs are at https://example.com/docs. Mail help@example.com if it breaks", "The docs are at https://example.com/docs. Please email help@example.com if it breaks."),
        ("```\nlet total = 3 + 4\nprint(total)\n```\nthis prints 7", "```\nlet total = 3 + 4\nprint(total)\n```\nThis prints 7."),
        ("| Item | Price |\n|---|---|\n| Pen | 2 |\n| Pad | 5 |", "| Item | Price |\n|---|---|\n| Pen | 2 |\n| Pad | 5 |"),
        ("1. Open the lid\n2. Pour in 300 ml of water\n3. Press start", "1. Open the lid.\n2. Pour in 300 ml of water.\n3. Press Start."),
        (String(repeating: paragraph, count: 4), String(repeating: paragraph, count: 4).replacingOccurrences(of: "We expect about", with: "We are expecting about")),
    ])
    func good(said: String, wrote: String) async throws {
        let (answer, stored) = try await rewrite(said, wrote), result = try answer.get()
        #expect(result.verdict.ok && result.rewrittenText.trimmingCharacters(in: .whitespaces) == wrote.trimmingCharacters(in: .whitespaces), "\(result.verdict)")
        #expect(stored?.selectionOriginal == said)
    }

    @Test("Text that lost or changed a fact is not offered, and the selection stays", arguments: [
        ("The hall costs 400 dollars.", "The hall costs $500."), ("Ask Priya about the van.", "Ask Maria about the van."), ("The visit is on Tuesday.", "The visit is on Thursday."),
        ("Do not ship the blue boxes yet, please.", "Please ship the blue boxes."), ("Run `make clean` first.", "Run `make all` first."),
        ("Look at https://example.com/plan before the call", "Look at https://example.com/plans before the call."),
        ("The keys are under the blue pot and the code is on the fridge.", "Las llaves están debajo de la maceta azul y el código está en la nevera."),
    ])
    func wrong(said: String, wrote: String) async throws {
        let (answer, stored) = try await rewrite(said, wrote), result = try answer.get()
        #expect(!result.verdict.ok && result.rewrittenText == said && result.verdict.message != nil)
        #expect(stored?.deliveredText.isEmpty == true && stored?.selectionOriginal == said)
    }

    @Test("When the service fails, there is nothing to replace the selection with")
    func failure() async throws {
        let (result, stored) = try await rewrite("Ask Priya about the van.", "Please ask Priya about the van.", status: 400)
        #expect(throws: (any Error).self) { try result.get() }
        #expect(stored?.deliveredText.isEmpty == true && stored?.selectionOriginal == "Ask Priya about the van.")
    }
}

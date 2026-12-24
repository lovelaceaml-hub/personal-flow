import Foundation
import Testing
@testable import PersonalFlowContracts

/// What light styles may do to selected text did not change when the styles that rewrite came.
@Suite("Light styles keep their check", .stylesAsShipped) struct LightStylesTests {
    private struct Pair: Decodable { let said, wrote: String }
    private struct Known: Decodable {
        /// Pairs that a check for rewrites judges differently.
        let pairs: [Pair]
        /// What this check said on December 24, 2026, before it learned from rewrites (commit fe8d58d). Empty means the rewrite may be offered.
        let verdicts: [String: [String]]
    }

    private static func read<T: Decodable>(_ name: String, as type: T.Type) throws -> T {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("StyleRewrites")
        return try JSONDecoder().decode(type, from: Data(contentsOf: folder.appendingPathComponent(name + ".json")))
    }

    @Test("Every made-up pair gets the verdict it always got", arguments: ["own", "pairs", "review", "measured", "measured2", "unseen", "unseen2", "rewrites"])
    func verdicts(_ file: String) throws {
        let known = try Self.read("light", as: Known.self)
        let pairs = file == "own" ? known.pairs : try Self.read(file, as: [Pair].self), verdicts = try #require(known.verdicts[file])
        #expect(pairs.count == verdicts.count)
        for id in file == "own" ? ["personal", "work", "email", "casual", "technical"] : ["work"] {
            let style = try #require(ToneProfile.original(id: id))
            #expect(style.allowedFreedom == .light)
            for (pair, verdict) in zip(pairs, verdicts) {
                let found = StyleGuard.refusal(source: pair.said, candidate: pair.wrote, freedom: style.allowedFreedom, structured: FormattedDocument(layout: pair.said).hasLayout,
                                               cuts: style.cutsLeadIns, mayOrder: style.makesTasks)?.rawValue ?? ""
                #expect(found == verdict, "\(id): \(pair.said) -> \(pair.wrote)")
            }
        }
    }

    @Test("Selected text that lost a fact is not offered, and a good rewrite is")
    func selectedText() async throws {
        for (said, wrote, isOffered) in [("Bake it for 30 minutes, wait 10 minutes, then cut it.", "Bake it for 10 minutes, then cut it.", false),
                                         ("The job went to Emil. Sorry Tove, we had many good people.", "The job went to Tove. We had many good people.", false),
                                         ("Ann said no, Joan said yes, and the hall is booked for Friday.", "Ann said no, but Joan said yes, and the hall is booked for Friday.", true),
                                         // The app used to crash on a text that ends like this.
                                         ("Lena knows about it, please tell her", "Lena knows about it. Please tell her.", true),
                                         ("I paid mine and Tom will pay his", "I paid mine, and Tom will pay his.", true)] {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let transport = ScriptedTransport { _ in
                HTTPResponse(statusCode: 200, data: try JSONSerialization.data(withJSONObject: ["content": [["type": "text", "text": wrote]], "stop_reason": "end_turn"]))
            }
            let coordinator = DictationCoordinator(database: try FlowDatabase(rootDirectory: root), vault: KeychainVault(readOnly: CloudConfig(anthropicKey: "a")), transport: transport)
            let result = try await coordinator.rewriteSelection(selection: said, style: ToneProfile.original(id: "work"))
            #expect(result.verdict.ok == isOffered && result.rewrittenText == (isOffered ? wrote : said), "\(said)")
        }
    }
}

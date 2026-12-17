import Foundation
import Testing
import CryptoKit
@testable import PersonalFlowContracts

struct OwnerQuickTextTests {
    @Test func oneTimeImportIsScopedVerifiedAndConflictSafe() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try FlowDatabase(rootDirectory: folder.appendingPathComponent("profile"))
        let another = try FlowDatabase(rootDirectory: folder.appendingPathComponent("other"))
        let input = folder.appendingPathComponent("PFQuickText.json")
        let request = OwnerQuickText.Request(id: UUID(), trigger: "brb", expansion: "Be right back")
        let payload = try JSONEncoder().encode(request)
        try payload.write(to: input)
        let digest = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
        let flag = "--pf-import-quick-text"
        #expect(try !OwnerQuickText.consumeIfRequested(in: db, directory: folder, arguments: []))
        #expect(throws: OwnerQuickText.ImportError.self) {
            try OwnerQuickText.consumeIfRequested(in: db, directory: folder, arguments: [flag, "wrong"])
        }
        #expect(db.listSnippets().isEmpty)
        #expect(try OwnerQuickText.consumeIfRequested(in: db, directory: folder, arguments: [flag, digest]))
        #expect(!FileManager.default.fileExists(atPath: input.path))
        #expect(try !OwnerQuickText.install(request, in: db))
        #expect(SnippetExpansion.quickMatch(in: "BrB ", snippets: db.listSnippets())?.replacement == "Be right back ")
        #expect(throws: OwnerQuickText.ImportError.self) {
            try OwnerQuickText.install(.init(id: UUID(), trigger: "BRB", expansion: "Changed"), in: db)
        }
        #expect(db.listSnippets().count == 1)
        #expect(another.listSnippets().isEmpty)
    }
}

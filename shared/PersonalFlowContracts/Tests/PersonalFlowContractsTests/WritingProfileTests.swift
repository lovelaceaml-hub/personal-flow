import Foundation
import Testing
@testable import PersonalFlowContracts

private struct PrivateRewriteTransport: CloudHTTPTransport {
    func send(_ request: URLRequest) async throws -> HTTPResponse {
        let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
        #expect(!body.contains("SecretSpelling"))
        return HTTPResponse(statusCode: 200, data: Data(#"{"choices":[{"message":{"content":"Dada"},"finish_reason":"stop"}]}"#.utf8))
    }
}

@Suite("Writing profiles")
struct WritingProfileTests {
    @Test func keyboardRewriteOmitsDictionaryHints() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let database = try FlowDatabase(rootDirectory: root)
        try database.importVocabulary([VocabEntry(wrong: "Dada", correct: "SecretSpelling")])
        #expect(!TextPipeline.relevantVocabularyHint(database.listVocabulary(), in: "Dada").isEmpty)
        let coordinator = DictationCoordinator(database: database,
            vault: KeychainVault(readOnly: CloudConfig(openAIKey: "fixture")), transport: PrivateRewriteTransport())
        let result = try await coordinator.rewriteSelection(selection: "Dada", instruction: "Correct punctuation",
                                                            source: .iPhoneKeyboard, includeVocabularyHint: false)
        #expect(result.verdict.ok)
    }

    @Test func inheritanceAndReset() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let database = try FlowDatabase(rootDirectory: root)
        #expect(database.resolveWritingProfile(forBundleID: "com.example") == WritingProfile())
        let global = WritingProfile(strength: .light, structurePrompts: true)
        let app = WritingProfile(strength: .verbatim)
        try database.setWritingProfile(global)
        try database.setWritingProfile(app, forBundleID: "com.example")
        #expect(database.resolveWritingProfile(forBundleID: "COM.EXAMPLE") == app)
        #expect(database.resolveWritingProfile(forBundleID: "other") == global)
        try database.setWritingProfile(nil, forBundleID: "com.example")
        #expect(database.writingProfileOverride(forBundleID: "com.example") == nil)
        #expect(database.resolveWritingProfile(forBundleID: "com.example") == global)
    }

    @Test func literalsAndQualificationsSurvive() {
        let source = "Maybe do not run `buildCache` with --dry-run at /tmp/cache."
        #expect(TextPipeline.protectedWritingLiteralsIntact(source: source, candidate: source))
        #expect(!TextPipeline.protectedWritingLiteralsIntact(source: source, candidate: source.replacingOccurrences(of: "not ", with: "")))
        #expect(!TextPipeline.protectedWritingLiteralsIntact(source: source, candidate: source.replacingOccurrences(of: "buildCache", with: "buildcache")))
        #expect(!TextPipeline.protectedWritingLiteralsIntact(source: source, candidate: source.replacingOccurrences(of: "--dry-run", with: "--force")))
        #expect(!TextPipeline.protectedWritingLiteralsIntact(source: source, candidate: source.replacingOccurrences(of: "Maybe ", with: "")))
    }

    @Test func presetsHaveDistinctStableInstructions() {
        let specs = WritingTransformPreset.allCases.map(\.spec)
        #expect(Set(specs.map(\.id)).count == specs.count)
        #expect(specs.allSatisfy { !$0.instruction.isEmpty })
        #expect(WritingTransformPreset.structuredPrompt.spec.isExpanding)
    }

    @Test func snippetExpansionsAreLiteralAndNonrecursive() {
        let tokens = [
            TextPipeline.ShieldToken(token: "[[PF_SNIP_0]]", expansion: "Keep [[PF_SNIP_1]] exactly"),
            TextPipeline.ShieldToken(token: "[[PF_SNIP_1]]", expansion: "second")
        ]
        #expect(TextPipeline.restoreSnippets("[[PF_SNIP_0]] [[PF_SNIP_1]]", tokens: tokens)
                == "Keep [[PF_SNIP_1]] exactly second")
    }

    @Test func explicitExpansionStillRejectsInventedNumbers() {
        let source = "structure prompt: explain the build and its constraints clearly"
        let expanded = Array(repeating: "Explain the build and its constraints clearly.", count: 5).joined(separator: " ")
        #expect(TextPipeline.evaluateSemanticInvariant(rawDeterministic: source, polishedCandidate: expanded).triggered)
        #expect(!TextPipeline.evaluateSemanticInvariant(rawDeterministic: source, polishedCandidate: expanded, allowExpansion: true).triggered)
        #expect(TextPipeline.evaluateSemanticInvariant(rawDeterministic: source, polishedCandidate: expanded + " Use 42.", allowExpansion: true).triggered)
        #expect(TextPipeline.protectedValuesIntact(source: "Review 42 items", candidate: "1. Review 42 items"))
        #expect(!TextPipeline.protectedValuesIntact(source: "Review 42 items", candidate: "Review 43 items"))
    }

    @Test func aChangeInTheAppKeepsWhatTheKeyboardChoseMeanwhile() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let app = try FlowDatabase(rootDirectory: root), keyboard = try FlowDatabase(rootDirectory: root)
        try app.updateWritingProfile { $0.strength = .light }
        try keyboard.updateWritingProfile { $0.strength = .verbatim }
        try app.updateWritingProfile { $0.structurePrompts = true }
        let now = keyboard.resolveWritingProfile(forBundleID: nil)
        #expect(now.strength == .verbatim && now.structurePrompts)
    }
}

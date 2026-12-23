import PersonalFlowContracts
import PersonalFlowCore
import Testing

@Suite("Settings key fields")
struct ConfigDraftTests {
    @Test("Keys that load after Settings opened are never saved as blanks")
    func lateKeys() {
        let stored = CloudConfig(openAIKey: "openai", groqKey: "groq", githubToken: "token")
        var draft = ConfigDraft()
        draft.typed.anthropicKey = " new "
        var first = stored
        draft.apply(ConfigDraft.apiKeys, to: &first)
        #expect(first.openAIKey == "openai" && first.anthropicKey == "new")

        draft.follow(first)
        #expect(draft.typed.openAIKey == "openai")
        var second = first
        draft.apply(ConfigDraft.apiKeys + ConfigDraft.sync, to: &second)
        #expect(second == first)
    }

    @Test("A cleared key is removed, and an unsaved edit survives a reload")
    func edits() {
        var draft = ConfigDraft(CloudConfig(openAIKey: "openai", groqKey: "groq"))
        draft.typed.openAIKey = ""
        draft.typed.groqKey = "typing"
        draft.follow(CloudConfig(openAIKey: "openai", groqKey: "groq", gistID: "gist"))
        #expect(draft.typed.groqKey == "typing" && draft.typed.gistID == "gist")
        var config = CloudConfig(openAIKey: "openai", groqKey: "groq")
        draft.apply([\.openAIKey], to: &config)
        #expect(config.openAIKey.isEmpty && config.groqKey == "groq")
    }
}

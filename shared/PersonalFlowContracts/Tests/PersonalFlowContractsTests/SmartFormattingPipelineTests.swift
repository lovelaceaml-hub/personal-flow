import Foundation
import Testing
@testable import PersonalFlowContracts

struct SmartFormattingPipelineTests {
    @Test func oldProfilesEnableFormattingAndPreserveChoices() throws {
        let data = Data(#"{"strength":"light","structurePrompts":true}"#.utf8)
        let profile = try JSONDecoder().decode(WritingProfile.self, from: data)
        #expect(profile.strength == .light)
        #expect(profile.structurePrompts)
        #expect(profile.smartFormatting)
        let disabled = WritingProfile(strength: .concise, smartFormatting: false)
        #expect(try JSONDecoder().decode(WritingProfile.self, from: JSONEncoder().encode(disabled)) == disabled)
    }
}

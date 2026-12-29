import Foundation
import Testing
@testable import MailCore
@testable import MailUI

@MainActor
struct SkillTests {
    @Test func aSkillFileGivesItsNameAndText() {
        let skill = AISkill.parse("---\nname: \"Plain Words\"\ndescription: x\n---\n\nWrite plainly.\n", fallbackName: "file")
        #expect(skill.name == "Plain Words" && skill.trigger == "plain-words" && skill.instructions == "Write plainly.")
        #expect(AISkill.parse("Just text", fallbackName: "notes").name == "notes")
    }

    @Test func settingsSavedBeforeSkillsStillLoad() throws {
        let old = Data(#"{"model":"m","effort":"low","monthlyLimit":7,"writeModel":"w","writeEffort":"high"}"#.utf8)
        let settings = try JSONDecoder().decode(AISettings.self, from: old)
        #expect(settings.writeModel == "w" && settings.monthlyLimit == 7 && settings.skills.isEmpty && settings.writePrompt.isEmpty)
    }

    @Test func aWishNamesASkillAndCarriesTheRest() {
        var settings = AISettings()
        settings.skills = [AISkill(name: "humanize", instructions: "Sound like a person.")]
        settings.writePrompt = "Be brief."
        let asked = AIClient.asked("/humanize keep the dates", settings)
        #expect(asked.wish == "keep the dates")
        #expect(asked.instructions.contains("Be brief.") && asked.instructions.contains("Sound like a person."))
        #expect(settings.skill(in: "/unknown") == nil && settings.skill(in: "say /humanize") == nil)
    }

    @Test func importingTheSameNameReplacesTheSkill() throws {
        let h = try Harness()
        h.model.importSkill("one", fallbackName: "tone")
        h.model.importSkill("two", fallbackName: "tone")
        #expect(h.model.aiSettings.skills.map(\.instructions) == ["two"])
        h.model.removeSkill()
        #expect(h.model.aiSettings.skills.isEmpty)
    }
}

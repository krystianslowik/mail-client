import MailCore

/// The skills as the settings edit them.
extension MailModel {
    public var shownSkill: AISkill? { aiSettings.skills.first { $0.id == editedSkill } }

    public func editSkill(_ id: String?) {
        editedSkill = id
        onChange()
    }

    public func addSkill(_ skill: AISkill? = nil) {
        let skill = skill ?? AISkill(name: text.skillNewName, instructions: "")
        editedSkill = skill.id
        // One skill per name: what is imported again takes the place of the old one.
        updateAI { settings in
            settings.skills.removeAll { $0.trigger == skill.trigger }
            settings.skills.append(skill)
        }
    }

    public func importSkill(_ markdown: String, fallbackName: String) {
        addSkill(AISkill.parse(markdown, fallbackName: fallbackName))
    }

    /// Typed text: kept without rebuilding the page under the caret.
    public func updateSkill(_ id: String, name: String? = nil, instructions: String? = nil) {
        updateAI(quiet: true) { settings in
            guard let index = settings.skills.firstIndex(where: { $0.id == id }) else { return }
            if let name { settings.skills[index].name = name }
            if let instructions { settings.skills[index].instructions = String(instructions.prefix(AISkill.limit)) }
        }
    }

    public func removeSkill() {
        guard let id = editedSkill else { return }
        editedSkill = nil
        updateAI { $0.skills.removeAll { $0.id == id } }
    }
}

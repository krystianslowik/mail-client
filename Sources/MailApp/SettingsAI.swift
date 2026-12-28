import AppKit
import MailCore
import MailUI

extension SettingsView {
    func aiPage(_ column: Column) {
        let text = model.text, settings = model.aiSettings
        let accounts = model.accounts.map { account in
            let toggle = Segmented.make([text.on, text.off], selected: account.ai ? 0 : 1) { [model] index in
                model.update(account: account.id) { $0.ai = index == 0 }
            }
            return row(model.displayName(account), sub: account.email, control: toggle)
        }
        column.add(Paragraph.make(text.aiInRules, size: 12, weight: .semibold, color: Theme.ink2))
        if !accounts.isEmpty { column.add(group(accounts), gap: 8) }
        column.add(Paragraph.make(text.aiSends, size: 12, color: Theme.ink2), gap: 8)

        let key = Buttons.make(model.hasKey ? text.changeKey : text.addKey) { [model] in model.askKey() }
        let limit = field(settings.monthlyLimit.formatted(.number.grouping(.never)), placeholder: "20",
                          label: text.monthlyLimit) { [model] value in
            // Half-typed text is not a limit.
            guard let number = Double(value.replacingOccurrences(of: ",", with: ".")), number >= 0 else { return }
            var next = model.aiSettings
            next.monthlyLimit = number
            try? model.store.save(next)
        } done: {}
        limit.frame.size.width = 90
        let spent = model.aiSpent.formatted(.number.precision(.fractionLength(2)))
        column.add(group([
            row(text.providerLabel, key: "Anthropic"),
            row(text.apiKeyLabel, sub: model.hasKey ? text.keySaved : text.keyMissing, control: key),
            row(text.monthlyLimit, sub: text.spentThisMonth(spent), control: limit),
        ]), gap: 24)

        let models = AIModel.all
        let picker = popUp(models.map(\.name), selected: models.firstIndex { $0.id == settings.model } ?? 0,
                           label: text.modelLabel) { [model] index in
            model.updateAI { $0.model = models[index].id }
        }
        let efforts = AIModel.efforts
        let effort = Segmented.make(efforts, selected: efforts.firstIndex(of: settings.effort) ?? 0) { [model] index in
            model.updateAI { $0.effort = efforts[index] }
        }
        column.add(group([row(text.modelLabel, control: picker), row(text.effortLabel, control: effort)]), gap: 16)
    }
}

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
            model.updateAI(quiet: true) { $0.monthlyLimit = number }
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
        agentPart(column, accounts: model.accounts)
    }

    private func agentPart(_ column: Column, accounts: [Account]) {
        let text = model.text
        column.add(Paragraph.make(text.agentTitle, size: 12, weight: .semibold, color: Theme.ink2), gap: 32)
        let rows = accounts.map { account in
            let toggle = Segmented.make([text.on, text.off], selected: account.agent ? 0 : 1) { [model] index in
                model.update(account: account.id) { $0.agent = index == 0 }
            }
            return row(model.displayName(account), sub: account.email, control: toggle)
        }
        if !rows.isEmpty { column.add(group(rows), gap: 8) }
        column.add(Paragraph.make(text.agentNote, size: 12, color: Theme.ink2), gap: 8)

        let state = switch model.agentServer {
        case .off: text.serverOff
        case .listening: text.serverOn
        case .portBusy: text.serverPortBusy
        }
        var server = [row(text.serverLabel, key: state)]
        if model.agentServer == .listening {
            let buttons = buttonRow([
                Buttons.make(text.copySetup) { [model] in model.copyAgentSetup() },
                Buttons.make(text.newToken, kind: .quiet) { [model] in model.newAgentToken() },
            ])
            let holder = Fixed.drawing(48) { _ in }
            buttons.frame = NSRect(x: 12, y: 10, width: 400, height: 28)
            holder.addSubview(buttons)
            server.append(holder)
        }
        column.add(group(server), gap: 16)

        if model.agentLog.isEmpty { return }
        column.add(Paragraph.make(text.activityLabel, size: 12, weight: .semibold, color: Theme.ink2), gap: 16)
        column.add(group(model.agentLog.map { entry in
            row([entry.tool, entry.accountID].filter { !$0.isEmpty }.joined(separator: " · "),
                key: entry.date.formatted(date: .omitted, time: .shortened))
        }), gap: 8)
    }
}

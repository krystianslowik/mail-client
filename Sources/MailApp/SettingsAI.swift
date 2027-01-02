import AppKit
import MailCore
import MailUI
import UniformTypeIdentifiers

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
        let reads = Segmented.make([text.on, text.off], selected: settings.readsMail ? 0 : 1) { [model] index in
            model.updateAI { $0.readsMail = index == 0 }
        }
        let ahead = Segmented.make([text.on, text.off], selected: settings.proposesReplies ? 0 : 1) { [model] index in
            model.updateAI { $0.proposesReplies = index == 0 }
        }
        column.add(group([row(text.readsMail, sub: text.readsMailHint, control: reads),
                          row(text.proposesReplies, sub: text.proposesRepliesHint, control: ahead)]), gap: 16)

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

        modelGroup(column, text.rulesModel, model: settings.model, effort: settings.effort) { [model] id, effort in
            model.updateAI { $0.model = id; $0.effort = effort }
        }
        modelGroup(column, text.writeModelTitle, model: settings.writeModel, effort: settings.writeEffort) { [model] id, effort in
            model.updateAI { $0.writeModel = id; $0.writeEffort = effort }
        }
        writingPart(column)
        agentPart(column, accounts: model.accounts)
    }

    private func writingPart(_ column: Column) {
        let text = model.text
        column.add(Paragraph.make(text.writingTitle, size: 12, weight: .semibold, color: Theme.ink2), gap: 32)
        let prompt = promptEditor ?? SignatureEditor()
        promptEditor = prompt
        if prompt.textView.string != model.aiSettings.writePrompt { prompt.textView.string = model.aiSettings.writePrompt }
        prompt.textView.setAccessibilityLabel(text.writingTitle)
        prompt.changed = { [model] value in model.updateAI(quiet: true) { $0.writePrompt = value } }
        column.add(prompt, gap: 8)
        column.add(Paragraph.make(text.writingHint, size: 12, color: Theme.ink2), gap: 8)

        column.add(Paragraph.make(text.skillsTitle, size: 12, weight: .semibold, color: Theme.ink2), gap: 24)
        column.add(Paragraph.keyed(text.skillsHint, size: 12), gap: 8)
        let edited = model.shownSkill
        let rows = model.aiSettings.skills.map { skill -> Fixed in
            let selected = skill.id == edited?.id
            return Fixed.make(32, label: "/" + skill.trigger, action: { [model] in model.editSkill(selected ? nil : skill.id) }) { [model] bounds in
                // Read as it is drawn, so a name being typed shows without rebuilding the page.
                guard let now = model.aiSettings.skills.first(where: { $0.id == skill.id }) else { return }
                if selected { Draw.box(bounds.insetBy(dx: 2, dy: 2), radius: 8, fill: Theme.f1) }
                Draw.text("/" + now.trigger, in: NSRect(x: 12, y: 0, width: 160, height: bounds.height),
                          font: Theme.font(13, .semibold), color: Theme.ink)
                Draw.text(now.instructions.split(whereSeparator: \.isNewline).joined(separator: " "),
                          in: NSRect(x: 180, y: 0, width: max(0, bounds.width - 192), height: bounds.height),
                          font: Theme.font(12), color: Theme.ink2)
            }
        }
        if !rows.isEmpty { column.add(group(rows), gap: 12) }
        column.add(buttonRow([
            Buttons.make(text.skillNew) { [model] in model.addSkill() },
            Buttons.make(text.skillImport) { [model] in Self.chooseSkill(model) },
        ] + (edited == nil ? [] : [Buttons.make(text.remove, kind: .quiet) { [model] in model.removeSkill() }])), gap: 12)
        guard let edited else { return }
        let redraw: () -> Void = { rows.forEach { $0.needsDisplay = true } }
        let name = field(edited.name, placeholder: text.skillName, label: text.skillName) { [model] value in
            model.updateSkill(edited.id, name: value)
            redraw()
        } done: {}
        let body = skillEditor ?? SignatureEditor()
        skillEditor = body
        if body.textView.string != edited.instructions { body.textView.string = edited.instructions }
        body.textView.setAccessibilityLabel(text.skillInstructions)
        body.changed = { [model] value in
            model.updateSkill(edited.id, instructions: value)
            redraw()
        }
        name.nextKeyView = body.textView
        column.add(group([row(text.skillName, control: name)]), gap: 12)
        column.add(body, gap: 8)
    }

    /// A SKILL.md, or any text file of instructions.
    private static func chooseSkill(_ model: MailModel) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText, UTType(filenameExtension: "md") ?? .plainText]
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        guard panel.runModal() == .OK, let url = panel.url,
              let data = try? Data(contentsOf: url), data.count <= 1_000_000,
              let markdown = String(data: data, encoding: .utf8) else { return }
        // A skill is usually a folder with a SKILL.md in it: the folder names it.
        let file = url.deletingPathExtension().lastPathComponent
        model.importSkill(markdown, fallbackName: file == "SKILL" ? url.deletingLastPathComponent().lastPathComponent : file)
    }

    private func modelGroup(_ column: Column, _ title: String, model current: String, effort: String,
                            change: @escaping (String, String) -> Void) {
        let text = model.text, models = AIModel.all, efforts = AIModel.efforts
        let picker = popUp(models.map(\.name), selected: models.firstIndex { $0.id == current } ?? 0,
                           label: title) { change(models[$0].id, effort) }
        let segments = Segmented.make(efforts, selected: efforts.firstIndex(of: effort) ?? 0) { change(current, efforts[$0]) }
        column.add(Paragraph.make(title, size: 12, weight: .semibold, color: Theme.ink2), gap: 16)
        column.add(group([row(text.modelLabel, control: picker), row(text.effortLabel, control: segments)]), gap: 8)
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
        case .failed: text.serverOff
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

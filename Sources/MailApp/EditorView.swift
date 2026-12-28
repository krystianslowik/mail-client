import AppKit
import MailCore
import MailUI

/// A text field that also offers names to pick from.
final class LiveCombo: NSComboBox, NSComboBoxDelegate {
    var changed: (String) -> Void = { _ in }

    func controlTextDidChange(_ notification: Notification) { changed(stringValue) }
    func comboBoxSelectionDidChange(_ notification: Notification) {
        // The field still holds the old text at this point.
        if let value = objectValueOfSelectedItem as? String { changed(value) }
    }
}

/// Rules and splits: a list, and the one being edited, in place of the list and the thread.
final class EditorView: NSView, FormHost {
    private struct ListSignature: Equatable {
        var rows: [String]
        var selected: String
        var rules: Bool
        var language: Language
    }

    /// What the form is built from. Typed text is left out, so typing does not rebuild it.
    private struct FormSignature: Equatable {
        var id: String
        var shape: [String]
        var problem: String?
        var language: Language
        var compact: Bool
    }

    let model: MailModel
    private let listHeader = Canvas()
    private let listScroller = Scroller()
    private let separator = Canvas.drawing { bounds in
        Theme.line.setFill()
        bounds.fill()
    }
    private let header = Canvas()
    private let scroller = Scroller()
    private var listSignature: ListSignature?
    private var formSignature: FormSignature?
    /// nil before the first fill of a new form.
    private var shownTrial: RuleTrial??
    private let trialColumn = Column()
    var actions: [ControlAction] = []
    private var listActions: [ControlAction] = []
    private(set) var headerControls: [NSView] = []
    var listWidth: CGFloat = 320
    /// Only one of list and form fits.
    var compact = false
    var leadingInset: CGFloat = 0
    private static let symbols = ["person", "building.2", "tray", "bell", "newspaper", "nosign"]

    static func symbol(_ index: Int) -> String { symbols[index % symbols.count] }

    override var isFlipped: Bool { true }

    init(model: MailModel) {
        self.model = model
        super.init(frame: .zero)
        for view in [listHeader, listScroller, separator, header, scroller] as [NSView] { addSubview(view) }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let left = compact ? 0 : listWidth
        listHeader.isHidden = compact
        listScroller.isHidden = compact
        separator.isHidden = compact
        listHeader.frame = NSRect(x: 0, y: 0, width: left, height: 56)
        listScroller.frame = NSRect(x: 0, y: 56, width: left, height: max(0, bounds.height - 56))
        separator.frame = NSRect(x: left, y: 1, width: 1, height: max(0, bounds.height - 2))
        let x = compact ? 0 : left + 1
        header.frame = NSRect(x: x, y: 0, width: max(0, bounds.width - x), height: 56)
        scroller.frame = NSRect(x: x, y: 56, width: max(0, bounds.width - x), height: max(0, bounds.height - 56))
        var right = header.bounds.width - 16
        for view in headerControls.reversed() {
            right -= view.frame.width
            view.frame.origin = NSPoint(x: right, y: 14)
            right -= 6
        }
    }

    func update() {
        guard let editor = model.editor else {
            listSignature = nil
            formSignature = nil
            return
        }
        let selected = model.editingRule?.id ?? model.editingSplit?.id ?? ""
        let rows = editor.isRules
            ? model.rules.map { "\($0.id)|\($0.name)|\($0.enabled)|\(summary($0))" }
            : model.splits.map { "\($0.id)|\($0.name)|\($0.symbol)" }
        let list = ListSignature(rows: rows, selected: selected, rules: editor.isRules, language: model.language)
        if list != listSignature {
            listSignature = list
            updateList(rules: editor.isRules, selected: selected)
        }
        var shape = ["\(editor.isRules)", "\(model.rules.count)", "\(model.splits.count)"]
        if let rule = model.editingRule {
            shape += rule.conditions.map { $0.options == nil ? "" : "list" } + ["\(model.isAsking)"]
            shape += rule.conditions.map(\.kind) + ["|"] + rule.actions.map(\.kind) + ["\(rule.any)", rule.accountIDs.joined()]
        }
        if let split = model.editingSplit {
            shape += split.conditions.map(\.kind) + ["\(split.any)", "\(split.symbol)", "\(split.pinned)"]
        }
        let form = FormSignature(id: selected, shape: shape, problem: model.editorProblem,
                                 language: model.language, compact: compact)
        if form != formSignature {
            formSignature = form
            updateForm()
            shownTrial = nil
        }
        // Apart from the form: a result comes and goes while a field is being typed in.
        if model.editingRule != nil && shownTrial != .some(model.trial) {
            shownTrial = .some(model.trial)
            updateTrial()
        }
        needsLayout = true
    }

    // MARK: List

    private func summary(_ rule: Rule) -> String {
        let conditions = rule.conditions.map(model.describe).joined(separator: rule.any ? " | " : ", ")
        return rule.enabled ? conditions : "\(model.text.ruleOff) · \(conditions)"
    }

    private func updateList(rules: Bool, selected: String) {
        let text = model.text, inset = leadingInset
        let title = rules ? text.rulesTitle : text.splitsTitle
        listHeader.subviews.forEach { $0.removeFromSuperview() }
        listHeader.painter = { bounds in
            Theme.line.setFill()
            NSRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1).fill()
            Draw.text(title, in: NSRect(x: inset + 20, y: 0, width: bounds.width - inset - 120, height: bounds.height),
                      font: Theme.font(15, .semibold), color: Theme.ink)
        }
        let add = Buttons.make(rules ? text.newRule : text.newSplit) { [model] in
            if rules { model.newRule() } else { model.newSplit() }
        }
        listHeader.onLayout = { bounds in
            add.frame.origin = NSPoint(x: bounds.width - add.frame.width - 16, y: 14)
        }
        listHeader.addSubview(add)

        let column = listScroller.column
        column.removeAll()
        listActions = []
        column.insets = NSEdgeInsets(top: 10, left: 10, bottom: 20, right: 10)
        if rules {
            for (index, rule) in model.rules.enumerated() {
                column.add(ruleRow(rule, number: index + 1, selected: rule.id == selected), gap: index == 0 ? 0 : 2)
            }
            column.add(Paragraph.make(model.rules.isEmpty ? text.emptyRules : text.rulesNote, size: 12, color: Theme.ink2),
                       gap: 12)
        } else {
            for (index, split) in model.splits.enumerated() {
                column.add(splitRow(split.name, symbol: split.symbol, number: index + 1, selected: split.id == selected) {
                    [model] in model.edit(split: split.id)
                }, gap: index == 0 ? 0 : 2)
            }
            // Always last, and not to be edited.
            column.add(splitRow(text.restSplit, symbol: Split.restSymbol, number: model.splits.count + 1, selected: false,
                                open: nil), gap: 2)
        }
        listScroller.relayout()
    }

    private func ruleRow(_ rule: Rule, number: Int, selected: Bool) -> Fixed {
        let name = rule.name, detail = summary(rule)
        let row = Fixed.make(56, label: name, action: { [model] in model.edit(rule: rule.id) }) { bounds in
            if selected { Draw.box(bounds, radius: 8, fill: Theme.f1) }
            Draw.text("\(number)", in: NSRect(x: 10, y: 0, width: 20, height: bounds.height), font: Theme.font(12), color: Theme.ink2)
            let room = max(0, bounds.width - 36 - 60)
            Draw.text(name, in: NSRect(x: 36, y: 10, width: room, height: 17), font: Theme.font(13, .semibold), color: Theme.ink)
            Draw.text(detail, in: NSRect(x: 36, y: 30, width: room, height: 16), font: Theme.font(12), color: Theme.ink2)
        }
        let toggle = NSSwitch()
        toggle.controlSize = .small
        toggle.state = rule.enabled ? .on : .off
        toggle.sizeToFit()
        toggle.setAccessibilityLabel(name)
        let action = ControlAction { [model] _ in model.toggleRule(rule.id) }
        toggle.target = action
        toggle.action = #selector(ControlAction.run)
        listActions.append(action)
        row.onLayout = { bounds in
            toggle.frame.origin = NSPoint(x: bounds.width - toggle.frame.width - 10,
                                          y: ((bounds.height - toggle.frame.height) / 2).rounded())
        }
        row.addSubview(toggle)
        return row
    }

    private func splitRow(_ name: String, symbol: Int, number: Int, selected: Bool, open: (() -> Void)?) -> Fixed {
        Fixed.make(40, label: name, action: open) { bounds in
            if selected { Draw.box(bounds, radius: 8, fill: Theme.f1) }
            Draw.text("\(number)", in: NSRect(x: 10, y: 0, width: 20, height: bounds.height), font: Theme.font(12), color: Theme.ink2)
            Draw.symbol(Self.symbol(symbol), in: NSRect(x: 36, y: 0, width: 16, height: bounds.height), size: 13,
                        color: open == nil ? Theme.ink2 : Theme.ink)
            Draw.text(name, in: NSRect(x: 62, y: 0, width: max(0, bounds.width - 72), height: bounds.height),
                      font: Theme.font(13, selected ? .semibold : .medium), color: open == nil ? Theme.ink2 : Theme.ink)
        }
    }

    // MARK: Form

    private func updateForm() {
        let text = model.text
        let rule = model.editingRule, split = model.editingSplit
        let isRules = model.editor?.isRules == true
        let title = rule.map { $0.name.isEmpty ? text.untitled : $0.name }
            ?? split.map { $0.name.isEmpty ? text.untitled : $0.name } ?? (isRules ? text.rulesTitle : text.splitsTitle)
        let inset = compact ? leadingInset : 0
        header.subviews.forEach { $0.removeFromSuperview() }
        headerControls = [Buttons.make("Esc", kind: .quiet) { [model] in model.closeEditor() }]
        if compact {
            // Without the list, its rows are in a menu.
            let names = isRules ? model.rules.map(\.name) : model.splits.map(\.name)
            let ids = isRules ? model.rules.map(\.id) : model.splits.map(\.id)
            let current = rule?.id ?? split?.id
            let picker = popUp(names + [isRules ? text.newRule : text.newSplit],
                               selected: ids.firstIndex { $0 == current } ?? names.count,
                               label: isRules ? text.rulesTitle : text.splitsTitle) { [model] index in
                guard index < ids.count else { return isRules ? model.newRule() : model.newSplit() }
                if isRules { model.edit(rule: ids[index]) } else { model.edit(split: ids[index]) }
            }
            picker.frame.size.width = 160
            headerControls.insert(picker, at: 0)
        }
        if rule != nil || split != nil {
            headerControls.append(Buttons.make(text.save, key: "⌘↩", kind: .main) { [model] in model.saveEditor() })
        }
        let taken = headerControls.reduce(CGFloat(16)) { $0 + $1.frame.width + 6 }
        header.painter = { bounds in
            Theme.line.setFill()
            NSRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1).fill()
            Draw.text(title, in: NSRect(x: inset + 20, y: 0, width: max(0, bounds.width - inset - 28 - taken), height: bounds.height),
                      font: Theme.font(15, .semibold), color: Theme.ink)
        }
        headerControls.forEach(header.addSubview)

        let column = scroller.column
        column.removeAll()
        actions = actions.suffix(compact ? 1 : 0)
        column.maxContentWidth = 720
        column.insets = NSEdgeInsets(top: 16, left: 20, bottom: 40, right: 20)
        if let problem = model.editorProblem {
            column.add(Paragraph.make(problem, size: 13, weight: .semibold))
        }
        if let rule { ruleForm(rule, column) }
        if let split { splitForm(split, column) }
        scroller.relayout()
    }

    private func ruleForm(_ rule: Rule, _ column: Column) {
        let text = model.text
        let ids = model.accounts.map(\.id)
        let accounts = popUp([text.everyAccount] + model.accounts.map(model.displayName),
                             selected: rule.accountIDs.first.flatMap { ids.firstIndex(of: $0) }.map { $0 + 1 } ?? 0,
                             label: text.accountsTitle) { [model] index in
            model.updateRule { $0.accountIDs = index == 0 ? [] : [ids[index - 1]] }
        }
        let name = field(rule.name, placeholder: text.nameLabel, label: text.nameLabel) { [model] value in
            model.updateRule(quiet: true) { $0.name = value }
        } done: {}
        column.add(group([row(text.nameLabel, control: name), row(text.accountsTitle, control: accounts)]), gap: 8)

        column.add(heading(text.ifLabel, any: rule.any) { [model] any in model.updateRule { $0.any = any } }, gap: 16)
        let conditions = rule.conditions.enumerated().map { index, condition in
            conditionRow(condition) { [model] field in
                model.updateRule { $0.conditions[index] = Condition(field, $0.conditions[index].value) }
            } list: { [model] list in
                model.updateRule { $0.conditions[index].options = list ? [] : nil }
            } options: { [model] options in
                model.updateRule(quiet: true) { if $0.conditions.indices.contains(index) { $0.conditions[index].options = options } }
            } typed: { [model] value in
                model.updateRule(quiet: true) { if $0.conditions.indices.contains(index) { $0.conditions[index].value = value } }
            } remove: { [model] in
                model.updateRule { $0.conditions.remove(at: index) }
            }
        }
        column.add(group(conditions + [addRow(text.addCondition) { [model] in
            model.updateRule { $0.conditions.append(Condition(.subject)) }
        }]), gap: 8)
        if rule.asksAI {
            column.add(Paragraph.make(text.aiRuleNote, size: 12, color: Theme.ink2), gap: 8)
        }

        column.add(heading(text.thenLabel), gap: 16)
        let steps = rule.actions.enumerated().map { index, action in actionRow(action, index: index) }
        column.add(group(steps + [addRow(text.addAction) { [model] in
            model.updateRule { $0.actions.append(RuleAction(.archive)) }
        }]), gap: 8)
        if rule.conditions.contains(where: { $0.options != nil }) {
            column.add(Paragraph.make(text.choiceHint, size: 12, color: Theme.ink2), gap: 8)
        }

        column.add(buttonRow([Buttons.make(model.isAsking ? text.asking : text.tryRule) { [model] in model.tryRule() }]), gap: 16)
        column.add(trialColumn)
        if model.rules.contains(where: { $0.id == rule.id }) { column.add(footer(text.deleteRule), gap: 24) }
    }

    private func updateTrial() {
        let text = model.text
        trialColumn.removeAll()
        if let trial = model.trial {
            trialColumn.add(Paragraph.make(text.trialResult(trial.matches.count, checked: trial.checked, unknown: trial.unknown),
                                           size: 12, weight: .semibold, color: Theme.ink2), gap: 16)
            let hits = trial.matches.prefix(8).map { key -> Fixed in
                let hit = model.trialRow(key)
                return Fixed.drawing(40) { bounds in
                    let who = min(160, bounds.width / 3)
                    Draw.text(hit.from, in: NSRect(x: 12, y: 0, width: who, height: bounds.height),
                              font: Theme.font(13, .semibold), color: Theme.ink)
                    Draw.text(hit.subject, in: NSRect(x: who + 24, y: 0, width: max(0, bounds.width - who - 36), height: bounds.height),
                              font: Theme.font(13), color: Theme.ink)
                }
            }
            if !hits.isEmpty { trialColumn.add(group(Array(hits)), gap: 8) }
            if !hits.isEmpty && model.editingRule?.asksAI == false {
                trialColumn.add(buttonRow([Buttons.make(text.applyToOld(trial.matches.count)) { [model] in model.applyToOld() }]),
                                gap: 12)
            }
        }
        scroller.relayout()
    }

    private func splitForm(_ split: Split, _ column: Column) {
        let text = model.text
        let name = field(split.name, placeholder: text.nameLabel, label: text.nameLabel) { [model] value in
            model.updateSplit(quiet: true) { $0.name = value }
        } done: {}
        let symbols = swatches(count: Split.symbols, selected: split.symbol, label: text.symbolTitle) { bounds, index, selected in
            if selected { Draw.box(bounds, radius: 8, fill: Theme.f1) }
            Draw.symbol(Self.symbol(index), in: bounds, size: 13, color: Theme.ink)
        } choose: { [model] index in
            model.updateSplit { $0.symbol = index }
        }
        let pinned = Segmented.make([text.on, text.off], selected: split.pinned ? 0 : 1) { [model] index in
            model.updateSplit { $0.pinned = index == 0 }
        }
        column.add(group([row(text.nameLabel, control: name), row(text.symbolTitle, control: symbols),
                          row(text.onTop, control: pinned)]), gap: 8)

        column.add(heading(text.showWhen, any: split.any) { [model] any in model.updateSplit { $0.any = any } }, gap: 16)
        let conditions = split.conditions.enumerated().map { index, condition in
            conditionRow(condition) { [model] field in
                model.updateSplit { $0.conditions[index] = Condition(field, $0.conditions[index].value) }
            } typed: { [model] value in
                model.updateSplit(quiet: true) { if $0.conditions.indices.contains(index) { $0.conditions[index].value = value } }
            } remove: { [model] in
                model.updateSplit { $0.conditions.remove(at: index) }
            }
        }
        column.add(group(conditions + [addRow(text.addCondition) { [model] in
            model.updateSplit { $0.conditions.append(Condition(.subject)) }
        }]), gap: 8)
        column.add(Paragraph.make(text.splitNote, size: 12, color: Theme.ink2), gap: 12)
        if model.splits.contains(where: { $0.id == split.id }) { column.add(footer(text.deleteSplit), gap: 24) }
    }

    // MARK: Parts

    private func heading(_ title: String, any: Bool? = nil, choose: ((Bool) -> Void)? = nil) -> Fixed {
        let view = Fixed.drawing(28) { bounds in
            Draw.text(title, in: NSRect(x: 0, y: 0, width: bounds.width, height: bounds.height),
                      font: Theme.font(12, .semibold), color: Theme.ink2)
        }
        if let any, let choose {
            let picker = Segmented.make([model.text.matchAll, model.text.matchAny], selected: any ? 1 : 0) { choose($0 == 1) }
            view.onLayout = { bounds in picker.frame.origin = NSPoint(x: bounds.width - picker.frame.width, y: 0) }
            view.addSubview(picker)
        }
        return view
    }

    private func addRow(_ title: String, action: @escaping () -> Void) -> Fixed {
        let row = Fixed.drawing(44) { _ in }
        let button = Buttons.make("+ \(title)", kind: .quiet, action: action)
        button.frame.origin = NSPoint(x: 0, y: 8)
        row.addSubview(button)
        return row
    }

    /// A menu of kinds, what belongs to the chosen one, and a way to drop the row.
    private func pickRow(_ picker: NSPopUpButton, value: NSView?, remove: @escaping () -> Void) -> Fixed {
        let close = Buttons.icon("xmark", label: model.text.remove, action: remove)
        let row = Fixed.drawing(48) { _ in }
        picker.frame.size.width = 190
        row.onLayout = { bounds in
            picker.frame.origin = NSPoint(x: 10, y: 10)
            close.frame.origin = NSPoint(x: bounds.width - 38, y: 10)
            value?.frame = NSRect(x: 208, y: 12, width: max(0, bounds.width - 208 - 46), height: value is NSComboBox ? 26 : 24)
        }
        row.addSubview(picker)
        if let value { row.addSubview(value) }
        row.addSubview(close)
        return row
    }

    /// A rule's row passes `list` and `options`, and may then ask a model. A split cannot: it is
    /// sorted inside a database write.
    private func conditionRow(_ condition: Condition, choose: @escaping (Condition.Field) -> Void,
                              list: ((Bool) -> Void)? = nil, options: (([String]) -> Void)? = nil,
                              typed: @escaping (String) -> Void, remove: @escaping () -> Void) -> Fixed {
        let fields = Condition.Field.allCases.filter { list != nil || $0 != .ai }
        let picker = popUp(fields.map(model.text.conditionName),
                           selected: condition.field.flatMap { fields.firstIndex(of: $0) } ?? 0,
                           label: model.text.ifLabel) { choose(fields[$0]) }
        var value: NSView?
        // An attachment's name may be left empty, which means any attachment.
        if let field = condition.field, Condition.needsValue(field) || field == .attachment {
            value = field == .label
                ? combo(condition.value, names: model.offered(.label) + model.offered(.folder), changed: typed)
                : self.field(condition.value, placeholder: field == .attachment ? model.text.nameLabel : "", label: model.text.conditionName(field), changed: typed, done: {})
        }
        let top = pickRow(picker, value: value, remove: remove)
        guard condition.field == .ai, let list, let options else { return top }
        // The question on top, how it may be answered below.
        (value as? NSTextField)?.placeholderString = model.text.questionHint
        let kind = Segmented.make([model.text.answerYesNo, model.text.answerList],
                                  selected: condition.options == nil ? 0 : 1) { list($0 == 1) }
        let choices = condition.options.map { chosen in
            field(chosen.joined(separator: ", "), placeholder: model.text.optionsHint, label: model.text.optionsHint,
                  changed: { options($0.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }) }, done: {})
        }
        let row = Fixed.drawing(88) { _ in }
        row.onLayout = { bounds in
            top.frame = NSRect(x: 0, y: 0, width: bounds.width, height: 48)
            kind.frame.origin = NSPoint(x: 208, y: 48)
            let x = 208 + kind.frame.width + 8
            choices?.frame = NSRect(x: x, y: 50, width: max(0, bounds.width - x - 46), height: 24)
        }
        row.addSubview(top)
        row.addSubview(kind)
        if let choices { row.addSubview(choices) }
        return row
    }

    private func actionRow(_ action: RuleAction, index: Int) -> Fixed {
        let kinds = RuleAction.Kind.allCases
        let picker = popUp(kinds.map(model.text.actionName),
                           selected: action.type.flatMap { kinds.firstIndex(of: $0) } ?? 0,
                           label: model.text.thenLabel) { [model] choice in
            model.updateRule { $0.actions[index] = RuleAction(kinds[choice], $0.actions[index].value) }
        }
        var value: NSView?
        if action.type == .addLabel || action.type == .moveToFolder {
            value = combo(action.value, names: model.offered(action.type == .moveToFolder ? .folder : .label)) { [model] typed in
                model.updateRule(quiet: true) { if $0.actions.indices.contains(index) { $0.actions[index].value = typed } }
            }
        }
        return pickRow(picker, value: value) { [model] in model.updateRule { $0.actions.remove(at: index) } }
    }

    private func combo(_ value: String, names: [String], changed: @escaping (String) -> Void) -> NSView {
        let box = LiveCombo(frame: NSRect(x: 0, y: 0, width: 220, height: 26))
        box.addItems(withObjectValues: names)
        box.stringValue = value
        box.completes = true
        box.changed = changed
        box.delegate = box
        return box
    }

    private func footer(_ delete: String) -> Fixed {
        buttonRow([
            Buttons.make(delete) { [model] in model.deleteEdited() },
            Buttons.make(model.text.moveUp, kind: .quiet) { [model] in model.moveEdited(by: -1) },
            Buttons.make(model.text.moveDown, kind: .quiet) { [model] in model.moveEdited(by: 1) },
        ])
    }
}

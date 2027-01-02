import Foundation
import MailCore

/// The rules or the splits page: a list, and the one being edited.
public enum Editor: Equatable, Sendable {
    case rules(Rule?, trial: RuleTrial?)
    case splits(Split?)

    public var isRules: Bool {
        if case .rules = self { return true }
        return false
    }
}

/// One line of "why is this here".
public struct WhyLine: Equatable, Sendable {
    public var title: String
    public var detail: String
    /// Set for a rule's line, so the rule can be opened.
    public var ruleID: String?
}

extension Split {
    /// Symbols a split can wear; the app draws them. The first is for people.
    public static let symbols = 6
    public static let restSymbol = 2
}

extension MailModel {
    var homeSplit: String { splits.first(where: \.pinned)?.id ?? Split.rest }

    public func splitName(_ id: String) -> String {
        id == Split.rest ? text.restSplit : splits.first { $0.id == id }?.name ?? text.inbox
    }

    public var editingRule: Rule? {
        if case .rules(let rule, _) = editor { return rule }
        return nil
    }

    public var editingSplit: Split? {
        if case .splits(let split) = editor { return split }
        return nil
    }

    public var trial: RuleTrial? {
        if case .rules(_, let trial) = editor { return trial }
        return nil
    }

    /// Splits that work without any setup. Does nothing when there is one already.
    public func seedSplits() {
        attempt {
            guard try store.splits().isEmpty else { return }
            try store.save(Split(name: text.newsletterSplit, conditions: [Condition(.list)], symbol: 4))
            try store.save(Split(name: text.notificationSplit, conditions: [
                Condition(.automated), Condition(.from, "noreply"), Condition(.from, "no-reply"),
                Condition(.from, "notifications@"),
            ], symbol: 3))
            // Without a company address nothing is internal, and the inbox would open on an empty split.
            if try store.accounts().contains(where: { !Facts.isPublicAddress($0.email) }) {
                try store.save(Split(name: text.internalSplit, conditions: [Condition(.internalOnly)], symbol: 1,
                                     pinned: true))
            }
        }
        reload()
    }

    public func showRules(_ id: String? = nil) {
        open(.rules(rules.first { $0.id == id } ?? rules.first, trial: nil))
    }

    public func showSplits() {
        open(.splits(splits.first))
    }

    func open(_ page: Editor) {
        closeComposer()
        settings = nil
        overlay = nil
        editorProblem = nil
        editor = page
        drawerOpen = false
        onChange()
    }

    public func closeEditor() {
        editor = nil
        editorProblem = nil
        reload()
    }

    public func edit(rule id: String) {
        // Choosing the one that is open must not throw away what was typed.
        guard editingRule?.id != id else { return }
        editorProblem = nil
        editor = .rules(rules.first { $0.id == id }, trial: nil)
        onChange()
    }

    public func edit(split id: String) {
        guard editingSplit?.id != id else { return }
        editorProblem = nil
        editor = .splits(splits.first { $0.id == id })
        onChange()
    }

    public func newRule() {
        editorProblem = nil
        editor = .rules(Rule(name: "", conditions: [Condition(.fromDomain)], actions: [RuleAction(.addLabel)]), trial: nil)
        onChange()
    }

    /// A rule that files mail under this name; the owner says which mail.
    public func newRule(filing name: String, as kind: LabelKind) {
        editorProblem = nil
        let action = RuleAction(kind == .folder ? .moveToFolder : .addLabel, name)
        editor = .rules(Rule(name: name, conditions: [Condition(.fromDomain)], actions: [action]), trial: nil)
        onChange()
    }

    public func newSplit() {
        editorProblem = nil
        editor = .splits(Split(name: "", conditions: [Condition(.fromDomain)]))
        onChange()
    }

    /// `quiet` for typing: the field already shows the text, so nothing is repainted.
    public func updateRule(quiet: Bool = false, _ change: (inout Rule) -> Void) {
        guard var rule = editingRule else { return }
        change(&rule)
        // A result for the old conditions would mislead, so it goes, typed or not.
        let stale = trial != nil
        editor = .rules(rule, trial: nil)
        if !quiet || stale { onChange() }
    }

    public func updateSplit(quiet: Bool = false, _ change: (inout Split) -> Void) {
        guard var split = editingSplit else { return }
        change(&split)
        editor = .splits(split)
        if !quiet { onChange() }
    }

    /// Empty rows are dropped. nil when what is left would do nothing.
    private func complete(_ conditions: [Condition]) -> [Condition] {
        conditions.compactMap { condition in
            guard let field = condition.field else { return condition }
            var condition = condition
            condition.options = condition.options.map { options in
                options.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            }
            let empty = condition.value.trimmingCharacters(in: .whitespaces).isEmpty
            return Condition.needsValue(field) && empty ? nil : condition
        }
    }

    private func complete(_ rule: Rule) -> Rule? {
        var rule = rule
        rule.name = rule.name.trimmingCharacters(in: .whitespacesAndNewlines)
        rule.conditions = complete(rule.conditions)
        rule.actions = rule.actions.compactMap { action in
            var action = action
            action.value = action.value.trimmingCharacters(in: .whitespacesAndNewlines)
            let needsName = action.type == .addLabel || action.type == .moveToFolder
            return needsName && action.value.isEmpty ? nil : action
        }
        // A choice needs something to choose from, and a name with a choice in it needs a choice.
        let choices = rule.conditions.compactMap { $0.field == .ai ? $0.options : nil }
        if choices.contains(where: \.isEmpty) { return nil }
        if choices.isEmpty && rule.actions.contains(where: { $0.value.contains(Rule.choice) }) { return nil }
        return rule.name.isEmpty || rule.conditions.isEmpty || rule.actions.isEmpty ? nil : rule
    }

    public func saveEditor() {
        switch editor {
        case .rules(let rule?, _):
            guard let rule = complete(rule) else { return refuse() }
            attempt { try store.save(rule) }
            // What was offered may be what was just written.
            habit = nil
            editorProblem = nil
            reload()
            editor = .rules(rule, trial: nil)
            onChange()
        case .splits(var split?):
            split.name = split.name.trimmingCharacters(in: .whitespacesAndNewlines)
            split.conditions = complete(split.conditions)
            guard !split.name.isEmpty, !split.conditions.isEmpty else { return refuse() }
            editorProblem = nil
            editor = .splits(split)
            sortInbox { [store, split] in try store.save(split) }
        default:
            break
        }
    }

    private func refuse() {
        editorProblem = text.incompleteRule
        onChange()
    }

    /// Changing splits sorts the whole inbox again, which can take seconds.
    private func sortInbox(_ work: @escaping @Sendable () throws -> Void) {
        background(work) { [weak self] error in
            if let error { self?.reportProblem("\(error)") }
            self?.reload()
        }
        onChange()
    }

    public func deleteEdited() {
        switch editor {
        case .rules(let rule?, _):
            attempt { try store.deleteRule(rule.id) }
            reload()
            editor = .rules(rules.first, trial: nil)
            onChange()
        case .splits(let split?):
            editor = .splits(splits.first { $0.id != split.id })
            sortInbox { [store] in try store.deleteSplit(split.id) }
        default:
            break
        }
    }

    public func moveEdited(by delta: Int) {
        switch editor {
        case .rules(let rule?, _):
            attempt { try store.moveRule(rule.id, by: delta) }
            reload()
        case .splits(let split?):
            sortInbox { [store] in try store.moveSplit(split.id, by: delta) }
        default:
            break
        }
    }

    public func toggleRule(_ id: String) {
        guard var rule = rules.first(where: { $0.id == id }) else { return }
        rule.enabled.toggle()
        attempt { try store.save(rule) }
        // The switch changes only itself, not what is being typed.
        if var draft = editingRule, draft.id == id {
            draft.enabled = rule.enabled
            editor = .rules(draft, trial: trial)
        }
        reload()
    }

    /// What the rule being edited would do to the newest mail, without doing it.
    public func tryRule() {
        guard let draft = editingRule else { return }
        // A rule can be tried before it has a name.
        var named = draft
        if named.name.isEmpty { named.name = text.untitled }
        guard let rule = complete(named) else { return refuse() }
        editorProblem = nil
        if rule.asksAI {
            guard hasKey else {
                editorProblem = text.aiNeedsKey
                return onChange()
            }
            asking = rule
            editor = .rules(draft, trial: nil)
            onEffect(.tryAI(rule))
            return onChange()
        }
        let found = Found()
        background({ [store] in found.trial = try store.trial(rule) }) { [weak self] error in
            guard let self else { return }
            if let error { return reportProblem("\(error)") }
            // The rule may have been edited meanwhile.
            guard editingRule == draft, let trial = found.trial else { return }
            editor = .rules(draft, trial: trial)
            onChange()
        }
    }

    public func applyToOld() {
        guard let rule = editingRule.flatMap(complete), !rule.asksAI, let trial, !trial.matches.isEmpty else { return }
        onEffect(.applyRule(rule, trial.matches))
    }

    /// Old mail was changed by a rule; it can be undone like any action.
    public func applied(_ changes: [LabelChange]) {
        if !changes.isEmpty {
            remember(changes)
            toast = Toast(text: text.ruleApplied(Set(changes.map(\.messageID)).count), canUndo: true)
            onEffect(.sync)
        }
        reload()
    }

    /// A trial match as a row: who, what.
    public func trialRow(_ key: ThreadKey) -> (from: String, subject: String) {
        let facts = try? store.facts(key)
        let from = facts?.message.participants[.from]?.first
        return (from.map { $0.name.isEmpty ? $0.email : $0.name } ?? "", facts?.message.subject ?? "")
    }

    /// Folder or label names to offer in the editor.
    public func offered(_ kind: LabelKind) -> [String] {
        var seen: [String] = []
        for label in namedLabels where label.kind == kind { seen.append(label.name) }
        return seen
    }

    // MARK: Why

    public func describe(_ condition: Condition) -> String {
        guard let field = condition.field else { return condition.kind }
        let name = text.conditionName(field)
        return condition.value.isEmpty ? name : "\(name) \(condition.value)"
    }

    public var whyLines: [WhyLine] {
        history.map { entry in
            let when = time(entry.date)
            var parts: [String] = []
            let added = entry.added.filter { $0 != "INBOX" }, removed = entry.removed.filter { $0 != "INBOX" }
            if !added.isEmpty { parts.append(text.changeAdded(added.joined(separator: ", "))) }
            if !removed.isEmpty { parts.append(text.changeRemoved(removed.joined(separator: ", "))) }
            if entry.removed.contains("INBOX") { parts.append(text.leftInbox) }
            if entry.added.contains("INBOX") { parts.append(text.backInInbox) }
            if parts.isEmpty { parts.append(text.keptFolder) }
            let who = switch entry.source {
            case .user: text.byYou
            case .gmail: text.inGmail
            case .tidy: text.tidyTitle
            case .rule: text.ruleLine(entry.ruleName ?? "")
            }
            return WhyLine(title: "\(when) · \(who): \(parts.joined(separator: ", "))",
                           detail: entry.because.map(describe).joined(separator: ", "), ruleID: entry.ruleID)
        }
    }

    /// The latest thing a rule did to the thread on screen.
    private var lastByRule: ChangeEntry? {
        history.last { $0.source == .rule && !($0.added.isEmpty && $0.removed.isEmpty) }
    }

    /// False once there is nothing left of what the rule did.
    public var canUndoRule: Bool {
        guard let entry = lastByRule, let key = cursor, let labels = try? store.labels(key.accountID) else { return false }
        let present = messages.reduce(into: Set<String>()) { $0.formUnion($1.labelIDs) }
        func has(_ name: String) -> Bool {
            name == "INBOX" ? present.contains(name)
                : labels.contains { MailLabel.sameName($0.name, name) && present.contains($0.id) }
        }
        return entry.added.contains(where: has) || !entry.removed.allSatisfy(has)
    }

    public func undoRule() {
        guard let entry = lastByRule else { return }
        attempt {
            let changes = try actions.revert(entry)
            guard !changes.isEmpty else { return }
            remember(changes)
            onEffect(.sync)
        }
        reload()
    }
}

/// Carries a result back from background work.
private final class Found: @unchecked Sendable {
    var trial: RuleTrial?
}

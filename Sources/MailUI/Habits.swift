import Foundation
import MailCore

/// The quiet offer of a rule, and the command that makes one from the thread on screen.
extension MailModel {
    /// The offer, when the mail is on screen to be offered over.
    public var shownHabit: Habit? {
        settings == nil && editor == nil && overlay == nil && composer?.inline != false && !accounts.isEmpty
            ? habit : nil
    }

    public func habitText(_ habit: Habit) -> String {
        let action = habit.rule.actions.first
        return switch action?.type {
        case .moveToFolder: text.habitFolder(habit.who, action?.value ?? "")
        case .addLabel: text.habitLabel(habit.who, action?.value ?? "")
        default: text.habitArchive(habit.who)
        }
    }

    func lookForHabit(_ keys: [ThreadKey]) {
        guard habit == nil else { return }
        let found = FoundHabit()
        let now = now()
        background({ [store] in found.habit = try store.habit(after: keys, now: now) }) { [weak self] error in
            // An offer is a nicety: what goes wrong with it is nobody's problem.
            guard let self, error == nil, habit == nil, let offer = found.habit else { return }
            habit = offer
            remember { $0.offered = now }
            onChange()
        }
    }

    /// An undo took back what the offer rests on.
    func withdrawHabit() {
        guard habit != nil else { return }
        habit = nil
        remember { $0.offered = nil }
    }

    private func remember(_ change: (inout HabitMemory) -> Void) {
        attempt {
            var memory = try store.habitMemory()
            change(&memory)
            try store.save(memory)
        }
    }

    public func createHabit() {
        guard var rule = habit?.rule, let offer = habit else { return }
        rule.name = habitText(offer)
        habit = nil
        attempt { try store.save(rule) }
        toast = Toast(text: text.habitCreated, canUndo: false)
        reload()
    }

    public func putOffHabit() {
        guard let who = habit?.who else { return }
        habit = nil
        let until = now().addingTimeInterval(Habits.putOff)
        remember { $0.later[who] = until }
        onChange()
    }

    public func refuseHabit() {
        guard let who = habit?.who else { return }
        habit = nil
        remember { $0.never.insert(who) }
        onChange()
    }

    public var canMakeRule: Bool {
        marked.isEmpty && bin == nil && !listsWriting && !messages.isEmpty
    }

    /// The editor, filled in from the thread on screen. Nothing is saved until it is.
    public func ruleFromThread() {
        guard canMakeRule, let thread = current else { return }
        let own = Set(accounts.map { $0.email.lowercased() })
        let people = messages.reversed().flatMap { message in
            [ParticipantRole.from, .to].flatMap { message.participants[$0] ?? [] }
        }
        let condition = people.first { !own.contains($0.email.lowercased()) }
            .map { Condition(.fromAddress, $0.email.lowercased()) } ?? Condition(.subject, thread.subject)
        let named = folders(of: thread)
        let actions: [RuleAction] = if let folder = named.first {
            [RuleAction(.moveToFolder, folder)]
        } else if let label = labelNames(of: thread).first {
            [RuleAction(.addLabel, label)]
        } else if !thread.labelIDs.contains("INBOX") {
            [RuleAction(.archive)]
        } else {
            [RuleAction(.moveToFolder)]
        }
        open(.rules(Rule(name: condition.value, conditions: [condition], actions: actions), trial: nil))
    }
}

/// Carries a result back from background work.
private final class FoundHabit: @unchecked Sendable {
    var habit: Habit?
}

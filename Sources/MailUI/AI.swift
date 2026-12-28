import Foundation
import MailCore

extension MailModel {
    /// The open question about the thread on screen.
    public var currentReview: ReviewItem? {
        guard let cursor, marked.isEmpty else { return nil }
        return reviews.first { $0.key == cursor }
    }

    /// The answers offered on the card, each with the key that gives it.
    public var reviewAnswers: [(key: Character, title: String, value: String)] {
        guard let item = currentReview else { return [] }
        if item.options.isEmpty { return [(text.noKey, text.no, "no"), (text.yesKey, text.yes, "yes")] }
        return [(text.noKey, text.noneOfThem, "none")] + item.options.prefix(9).enumerated().map {
            (Character("\($0.offset + 1)"), $0.element, $0.element)
        }
    }

    func answerKey(_ key: Key) -> Bool {
        guard case .character(let character) = key,
              let answer = reviewAnswers.first(where: { $0.key == character }) else { return false }
        answerReview(answer.value)
        return true
    }

    public func answerReview(_ value: String) {
        guard let item = currentReview else { return }
        // Off the screen at once, so a second press cannot answer it twice.
        reviews.removeAll { $0 == item }
        onEffect(.answerReview(item, value))
        onChange()
    }

    /// The answer has been stored and the rule has run.
    public func answered(changed: Bool) {
        if changed { onEffect(.sync) }
        reload()
    }

    /// `quiet` for typing: the field already shows the text.
    public func updateAI(quiet: Bool = false, _ change: (inout AISettings) -> Void) {
        var settings = aiSettings
        change(&settings)
        attempt { try store.save(settings) }
        aiSettings = settings
        if !quiet { onChange() }
    }

    public func askKey() {
        onEffect(.askKey)
    }

    public func setKey(_ present: Bool) {
        hasKey = present
        editorProblem = nil
        onChange()
    }

    /// The result of a dry run that asked the model, or what stopped it.
    public func tried(_ rule: Rule, _ trial: RuleTrial?, problem: String? = nil) {
        guard asking == rule else { return }
        asking = nil
        // The rule may have been edited meanwhile.
        guard let draft = editingRule, draft.id == rule.id else { return onChange() }
        editorProblem = problem
        editor = .rules(draft, trial: trial)
        onChange()
    }

    public var isAsking: Bool { asking != nil }
}

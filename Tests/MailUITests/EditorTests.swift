import Foundation
import MailCore
import Testing
@testable import MailUI

@MainActor
struct EditorTests {
    @Test func splitsTakeThePlaceOfTheInbox() throws {
        let h = try Harness()
        let all = h.rows.count
        h.model.seedSplits()
        #expect(h.model.mailbox == .split(h.model.splits.last!.id))
        #expect(h.model.splitTiles.map(\.title) == ["Internal", "Reszta"])
        #expect(h.model.splitRows.map(\.title) == ["Newslettery", "Powiadomienia"])
        #expect(!h.model.mailboxRows.contains { $0.title == "Odebrane" })
        h.model.activate(h.model.splitTiles[1])
        #expect(h.model.title == "Reszta" && h.rows.count <= all)
        h.model.seedSplits()
        #expect(h.model.splits.count == 3)
        // Without splits the one inbox is back.
        h.model.showSplits()
        for _ in 0..<3 { h.model.deleteEdited() }
        h.model.closeEditor()
        #expect(h.model.mailbox == .inbox && h.rows.count == all)
    }

    @Test func aNotificationOpensTheThreadInItsSplit() throws {
        let h = try Harness()
        h.model.seedSplits()
        try h.model.store.save(Split(id: "u", name: "Umowy z Norwidem", conditions: [Condition(.subject, "Norwid")]))
        // Ahead of Internal, which takes the demo's one-domain mail.
        try h.model.store.moveSplit("u", by: -3)
        h.model.reload()
        let other = try #require(try h.model.store.threads(split: "u").first)
        h.model.showRules()
        h.model.reveal(other.key)
        #expect(h.model.editor == nil && h.model.title == "Umowy z Norwidem" && h.model.cursor == other.key)
    }

    @Test func aRuleIsSavedOnlyWhenItWouldDoSomething() throws {
        let h = try Harness()
        h.model.showRules()
        h.model.newRule()
        h.model.saveEditor()
        #expect(h.model.editorProblem != nil && h.model.rules.isEmpty)
        h.model.updateRule(quiet: true) {
            $0.name = "Norwid"
            $0.conditions = [Condition(.subject, "Norwid"), Condition(.body, "  ")]
            $0.actions = [RuleAction(.archive)]
        }
        h.model.handle(.enter, command: true)
        #expect(h.model.rules.map(\.name) == ["Norwid"])
        #expect(h.model.rules[0].conditions.count == 1)
        h.press("e")
        #expect(h.model.toast == nil)
        h.model.handle(.escape)
        #expect(h.model.editor == nil)
    }

    @Test func tryApplyAndSayWhy() throws {
        let h = try Harness()
        h.model.showRules()
        h.model.newRule()
        h.model.updateRule(quiet: true) {
            $0.conditions = [Condition(.subject, "Norwid")]
            $0.actions = [RuleAction(.archive)]
        }
        h.model.tryRule()
        let matches = try #require(h.model.trial).matches
        #expect(!matches.isEmpty)
        h.model.updateRule(quiet: true) { $0.name = "Norwid" }
        #expect(h.model.trial == nil)
        h.model.tryRule()
        h.model.applyToOld()
        guard case .applyRule(let rule, let threads) = h.effects.last else {
            Issue.record("no effect")
            return
        }
        #expect(rule.name == "Norwid" && threads == matches)
        let changes = try h.model.actions.archive([matches[0]])
        h.model.applied(changes)
        h.model.closeEditor()
        h.model.open(matches[0], byUser: false)
        #expect(h.model.whyLines.last?.title.contains("ty: zarchiwizowane") == true)
        #expect(!h.model.canUndoRule)
    }

    @Test func theOpenRuleKeepsWhatWasTyped() throws {
        let h = try Harness()
        h.model.showRules()
        h.model.newRule()
        h.model.updateRule(quiet: true) {
            $0.name = "Norwid"
            $0.conditions = [Condition(.subject, "Norwid")]
            $0.actions = [RuleAction(.archive)]
        }
        h.model.saveEditor()
        let id = h.model.rules[0].id
        h.model.updateRule(quiet: true) { $0.name = "Norwid 2" }
        h.model.edit(rule: id)
        h.model.toggleRule(id)
        #expect(h.model.editingRule?.name == "Norwid 2" && h.model.editingRule?.enabled == false)
        #expect(h.model.rules[0].name == "Norwid" && !h.model.rules[0].enabled)
        #expect(h.model.mailboxRows.allSatisfy { !$0.selected })
    }

    @Test func undoingARuleIsOfferedOnce() throws {
        let h = try Harness()
        DemoMail.why(h.model)
        #expect(h.model.canUndoRule)
        h.model.undoRule()
        #expect(!h.model.canUndoRule)
    }

    @Test func aPublicAddressGetsNoInternalSplit() throws {
        let model = MailModel(store: try MailStore())
        try model.store.addAccount(id: "a", email: "me@gmail.com")
        model.reload()
        model.seedSplits()
        #expect(model.splits.count == 2 && model.mailbox == .split(Split.rest))
    }
}

@MainActor
struct ReviewTests {
    private func model() throws -> MailModel {
        let model = MailModel(store: try DemoMail.store(now: Date()))
        model.reload()
        DemoMail.review(model)
        return model
    }

    @Test func anOpenQuestionIsListedAndAnsweredByKey() throws {
        let model = try model()
        #expect(model.mailbox == .review && model.threads.count == 1)
        #expect(model.editorRows.first?.kind == .review && model.editorRows.first?.count == 1)
        #expect(model.reviewAnswers.map(\.value) == ["no", "yes"])
        var sent: [String] = []
        model.onEffect = { if case .answerReview(_, let value) = $0 { sent.append(value) } }
        #expect(model.handle(.character("y")))
        // A second press finds nothing left to answer.
        #expect(!model.handle(.character("y")))
        #expect(sent == ["yes"])
    }

    @Test func aRuleWithAQuestionIsTriedThroughTheApp() throws {
        let model = try model()
        model.showRules("hiring")
        var tried: [Rule] = []
        model.onEffect = { if case .tryAI(let rule) = $0 { tried.append(rule) } }
        model.tryRule()
        let rule = try #require(tried.first)
        #expect(model.isAsking)
        model.tried(rule, RuleTrial())
        #expect(!model.isAsking && model.trial != nil)
        model.hasKey = false
        model.tryRule()
        #expect(model.editorProblem == model.text.aiNeedsKey && tried.count == 1)
    }

    @Test func aListWithoutChoicesAndAChoiceWithoutAListAreRefused() throws {
        let model = try model()
        model.showRules("hiring")
        model.updateRule { $0.conditions[0].options = [""] }
        model.saveEditor()
        #expect(model.editorProblem != nil)
        model.updateRule { $0.conditions[0].options = nil; $0.actions = [RuleAction(.addLabel, "x/{ai}")] }
        model.saveEditor()
        #expect(model.editorProblem != nil)
        model.updateRule { $0.conditions[0].options = [" a ", "b"] }
        model.saveEditor()
        #expect(model.editorProblem == nil && model.editingRule?.conditions[0].options == ["a", "b"])
    }
}

import Foundation
import Testing
import MailCore
@testable import MailUI

@MainActor
struct AgentTests {
    private let model: MailModel
    private let thread: ThreadSummary
    private let email: String

    init() throws {
        model = MailModel(store: try DemoMail.store(now: Date()))
        model.reload()
        thread = model.threads[0]
        let first = model.threads[0].accountID
        var account = try #require(model.accounts.first { $0.id == first })
        account.agent = true
        try model.store.updateAccount(account)
        model.reload()
        email = account.email
    }

    private func call(_ name: String, _ input: [String: Any]) throws -> (result: [String: Any], text: String, failed: Bool) {
        let answer = model.agentCall(name, try JSONSerialization.data(withJSONObject: input))
        let object = (try? JSONSerialization.jsonObject(with: Data(answer.text.utf8))) as? [String: Any]
        return (object ?? [:], answer.text, answer.isError)
    }

    @Test func aClosedAccountIsNotThere() throws {
        let other = try #require(model.accounts.first { !$0.agent })
        #expect(try call("list_accounts", [:]).result["accounts"] as? [String] == [email])
        #expect(try call("list_threads", ["account": other.email]).failed)
        let hidden = try model.store.saveDraft(Draft(accountID: other.id, body: "sekret"))
        let missing = try call("get_draft", ["draft": "nothing"]), closed = try call("get_draft", ["draft": hidden.id])
        #expect(closed.failed && closed.text == missing.text)
        #expect(try call("edit_draft", ["draft": hidden.id, "version": 1, "old_text": "sekret", "new_text": "x"]).failed)
    }

    @Test func searchNeverReachesSpamOrTrash() throws {
        let message = try #require(try model.store.thread(thread.key).last)
        for (bin, id) in [("SPAM", "bin-spam"), ("TRASH", "bin-trash")] {
            var copy = message
            (copy.id, copy.threadID, copy.subject, copy.labelIDs) = (id, id, "kosztorys zakazany", [bin])
            try model.store.save(thread.accountID, copy)
        }
        for query in ["in:spam", "in:trash", "in:anywhere zakazany", "label:spam", "label:trash", "zakazany",
                      "in:spam zakazany", "-in:inbox zakazany"] {
            let answer = try call("search_threads", ["account": email, "query": query])
            #expect(!answer.failed && !answer.text.contains("zakazany"), "\(query)")
        }
    }

    @Test func aReplyIsDraftedAndEditedByVersion() throws {
        let made = try call("create_draft", ["account": email, "thread": thread.threadID, "body": "Dzień dobry."])
        let id = try #require(made.result["draft"] as? String)
        #expect((made.result["to"] as? [String])?.isEmpty == false)
        #expect(try call("create_draft", ["account": email, "thread": thread.threadID, "body": "x"]).failed)
        let edited = try call("edit_draft", ["draft": id, "version": 1, "old_text": "dobry", "new_text": "wieczór"])
        #expect(edited.result["version"] as? Int == 2)
        let stale = try call("edit_draft", ["draft": id, "version": 1, "old_text": "Dzień", "new_text": "x"])
        #expect(stale.failed && stale.text.contains("2"))
        #expect(try call("edit_draft", ["draft": id, "version": 2, "old_text": "nie ma", "new_text": "x"]).failed)
        #expect(try model.store.draft(id)?.bcc == [])
        #expect(try model.store.agentLog().map(\.tool) == ["edit_draft", "create_draft"])
    }

    @Test func anOpenComposerShowsWhatTheAgentWrote() throws {
        model.open(thread.key, byUser: false)
        model.reply()
        model.edit(.body, "moje słowa")
        let draft = try #require(model.composer?.draft)
        // The agent read before the last keystroke: its edit is refused and the typing stays.
        #expect(try call("edit_draft", ["draft": draft.id, "version": draft.version - 1, "old_text": "moje", "new_text": "x"]).failed)
        #expect(model.composer?.body == "moje słowa")
        #expect(try !call("edit_draft", ["draft": draft.id, "version": draft.version, "old_text": "moje", "new_text": "twoje"]).failed)
        #expect(model.composer?.body == "twoje słowa" && model.composer?.problem == model.text.agentEdited)
        model.closeComposer()
        #expect(try model.store.draft(draft.id)?.body == "twoje słowa")
    }

    @Test func aDraftOnItsWayOutDoesNotChange() throws {
        let made = try call("create_draft", ["account": email, "to": ["a@example.com"], "subject": "s\nBcc: x@example.com", "body": "b"])
        let id = try #require(made.result["draft"] as? String)
        #expect(made.result["subject"] as? String == "s Bcc: x@example.com")
        try model.store.queueSend(id, at: Date().addingTimeInterval(60))
        #expect(try call("edit_draft", ["draft": id, "version": 1, "old_text": "b", "new_text": "c"]).failed)
        #expect(try model.store.draft(id)?.body == "b")
    }
}

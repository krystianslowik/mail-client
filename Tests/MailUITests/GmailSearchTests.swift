import Foundation
import Testing
import MailCore
@testable import MailUI

@MainActor
struct GmailSearchTests {
    private func asked(_ effects: [Effect]) -> (query: String, request: Int)? {
        effects.reversed().lazy.compactMap {
            if case .searchGmail(let query, _, let request) = $0 { (query, request) } else { nil }
        }.first
    }

    /// A stored message no local search for `query` would find, as Gmail's metadata-only finds are.
    private func hidden(_ h: Harness) throws -> [String: [String]] {
        let account = h.model.accounts[0].id
        try h.model.store.save(account, Message(id: "far", threadID: "far", date: Date(timeIntervalSince1970: 1),
                                                subject: "stare", labelIDs: ["INBOX"]))
        return [account: ["far"]]
    }

    @Test func theRowAsksGmailAndTheHitsSurviveAReload() throws {
        let h = try Harness()
        #expect(h.model.remoteSearchRow == nil)
        h.model.startSearch("zielinska")
        #expect(h.model.remoteSearchRow == "Szukaj w całym Gmailu")
        h.model.searchGmail()
        let request = try #require(asked(h.effects))
        #expect(request.query == "zielinska" && h.model.remoteSearch == .searching)
        h.model.remoteSearched(request.request, .init(hits: try hidden(h), failed: false))
        h.model.reload()
        #expect(Set(h.rows) == ["t1", "t4", "far"])
        #expect(h.rows.last == "far" && h.model.remoteSearchRow == nil)
        h.model.setSearch("zielinsk")
        #expect(!h.rows.contains("far") && h.model.remoteSearch == .idle)
    }

    @Test func aLateAnswerIsDroppedAndTheSearchCancelled() throws {
        let h = try Harness()
        h.model.startSearch("zielinska")
        h.model.searchGmail()
        let first = try #require(asked(h.effects))
        h.model.setSearch("umowa")
        #expect(h.effects.contains(.cancelGmailSearch))
        h.model.remoteSearched(first.request, .init(hits: try hidden(h), failed: false))
        #expect(!h.rows.contains("far"))
    }

    @Test func enterOpensFirstAndAsksOnTheSecond() throws {
        let h = try Harness()
        h.press("/")
        h.model.setSearch("zielinska")
        h.model.handle(.enter, typing: true)
        #expect(h.model.threadInFront && asked(h.effects) == nil)
        h.model.handle(.enter)
        #expect(asked(h.effects)?.query == "zielinska")
    }

    @Test func enterWithNoResultsAsksAtOnceAndAFailureCanBeRetried() throws {
        let h = try Harness()
        h.press("/")
        h.model.setSearch("niemategoslowa")
        h.model.handle(.enter, typing: true)
        let request = try #require(asked(h.effects))
        h.model.remoteSearched(request.request, .init(hits: [:], failed: true))
        #expect(h.model.remoteSearchRow == "Gmail nie odpowiedział. Spróbuj ponownie")
        h.model.searchGmail()
        #expect(asked(h.effects)?.request != request.request)
    }

    @Test func aPictureWithNoStoredPartAsksForTheMessageOnce() throws {
        let h = try Harness()
        let account = h.model.accounts[0].id
        try h.model.store.save(account, Message(id: "old", threadID: "old", date: h.now, subject: "obrazek",
                                                labelIDs: ["INBOX"], bodyHTML: "<img src=\"cid:logo\">"))
        h.model.startSearch("obrazek")
        h.model.open(ThreadKey(account, "old"), byUser: false)
        let message = try #require(h.model.messages.first)
        _ = h.model.withPictures(message.bodyHTML!, of: message)
        _ = h.model.withPictures(message.bodyHTML!, of: message)
        #expect(h.effects.filter { $0 == .loadBodies(accountID: account, messageIDs: ["old"]) }.count == 1)
    }

    /// A live, a trashed and a spam thread in one list, all marked, the cursor on `cursor`.
    private func mixed(_ cursor: String) throws -> (Harness, (String) throws -> Set<String>) {
        let h = try Harness()
        let account = h.model.accounts[0].id
        for (id, label) in [("live", "INBOX"), ("gone", "TRASH"), ("junk", "SPAM")] {
            try h.model.store.save(account, Message(id: id, threadID: id, date: h.now, subject: "mieszanka",
                                                    labelIDs: [label], bodyText: "x"))
        }
        h.model.startSearch("in:anywhere mieszanka")
        h.model.selectAll()
        h.model.open(ThreadKey(account, cursor), byUser: false)
        #expect(Set(h.rows) == ["live", "gone", "junk"])
        return (h, { try h.model.store.message(account, $0)!.labelIDs })
    }

    @Test(arguments: ["live", "gone", "junk"])
    func trashOnAMixedSelectionNeverRestores(cursor: String) throws {
        let (h, labels) = try mixed(cursor)
        #expect(h.model.title(.trash) == h.model.text.trashAction)
        h.model.trash()
        #expect(try labels("live") == ["TRASH"] && labels("gone") == ["TRASH"] && labels("junk") == ["TRASH"])
    }

    @Test(arguments: ["live", "gone", "junk"])
    func spamAndArchiveLeaveTheBinnedRowsOfAMixedSelection(cursor: String) throws {
        let (h, labels) = try mixed(cursor)
        h.model.reportSpam()
        #expect(try labels("live") == ["SPAM"] && labels("gone") == ["TRASH"] && labels("junk") == ["SPAM"])
        let (other, after) = try mixed(cursor)
        other.model.archive()
        #expect(try after("live") == [] && after("gone") == ["TRASH"] && after("junk") == ["SPAM"])
    }

    @Test func aResultFromTheBinBehavesAsOne() throws {
        let h = try Harness()
        let account = h.model.accounts[0].id
        try h.model.store.save(account, Message(id: "s", threadID: "s", date: h.now, subject: "podejrzane",
                                                labelIDs: ["SPAM"], bodyText: "x"))
        h.model.remoteImages = true
        h.model.startSearch("in:spam podejrzane")
        #expect(h.rows == ["s"] && h.model.bin == .spam && !h.model.loadsImages)
        #expect(h.model.messages.map(\.id) == ["s"])
        h.model.restore()
        #expect(try h.model.store.message(account, "s")?.labelIDs == ["INBOX"])
    }
}

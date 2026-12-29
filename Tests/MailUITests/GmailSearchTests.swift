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

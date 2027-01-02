import Foundation
import MailCore
import Testing
@testable import MailUI

@MainActor
struct LooseEndUITests {
    private func list() throws -> Harness {
        let h = try Harness()
        DemoMail.looseEnds(h.model)
        h.model.go(to: .looseEnds)
        return h
    }

    private func put(_ h: Harness, on id: String) throws {
        h.model.open(try #require(h.model.threads.first { $0.threadID == id }?.key), byUser: false)
    }

    @Test func theListIsGroupedAndWhatPressesComesFirst() throws {
        let h = try list()
        let bill = ThreadKey("prywatne", "le-bill"), late = ThreadKey("praca", "le-late")
        #expect(try #require(h.rows.firstIndex(of: "le-late")) < #require(h.rows.firstIndex(of: "le-bill")))
        #expect(h.rows.last == "le-draft")
        #expect(h.model.headings[h.model.threads[0].key] == "Termin blisko")
        #expect(Set(h.model.headings.values) == ["Termin blisko", "Twój ruch", "Obiecane", "Bez odpowiedzi", "Później", "Szkice"])
        #expect(h.model.rowMark(bill) == "Termin jutro  ·  249,00 zł")
        #expect(h.model.isPressing(late) && !h.model.isPressing(bill))
        #expect(h.model.mailboxRows.first { $0.target == .looseEnds }?.count == h.model.looseEndCount)
    }

    @Test func aWaitSaysForWhom() throws {
        let h = try list()
        #expect(h.model.sender(try #require(h.model.threads.first { $0.threadID == "le-asked" })) == "do ewa@borealis.example")
    }

    @Test func archivingHereEndsItAndUndoBringsItBack() throws {
        let h = try list()
        try put(h, on: "le-bill")
        h.press("e")
        #expect(!h.rows.contains("le-bill"))
        #expect(try h.model.store.summary(ThreadKey("prywatne", "le-bill"))?.labelIDs.contains("INBOX") == false)
        h.press("z")
        #expect(h.rows.contains("le-bill"))
        #expect(try h.model.store.summary(ThreadKey("prywatne", "le-bill"))?.labelIDs.contains("INBOX") == true)
    }

    @Test func archivingInTheInboxKeepsTheDayAndSaysSo() throws {
        let h = try list()
        h.model.go(to: .inbox)
        try put(h, on: "le-bill")
        h.press("e")
        #expect(h.model.toast?.text.contains("249,00 zł") == true)
        #expect(!h.rows.contains("le-bill"))
        h.model.go(to: .looseEnds)
        #expect(h.rows.contains("le-bill"))
    }

    @Test func archivingAQuestionInTheInboxEndsIt() throws {
        let h = try list()
        #expect(h.rows.contains("t1"))
        h.model.go(to: .inbox)
        // Without a day in it.
        try h.model.store.save("praca", Message(id: "q", threadID: "q", date: h.now.addingTimeInterval(-60), subject: "x", snippet: "",
            labelIDs: ["INBOX"], participants: [.from: [Address(email: "ola@klient.example")], .to: [Address(email: "praca@example.com")]],
            bodyText: "Czy to działa?"))
        h.model.reload()
        try put(h, on: "q")
        #expect(h.model.looseEnd(ThreadKey("praca", "q"))?.kind == .turn)
        h.press("e")
        #expect(h.model.looseEnd(ThreadKey("praca", "q")) == nil)
        h.press("z")
        #expect(h.model.looseEnd(ThreadKey("praca", "q"))?.kind == .turn)
    }

    @Test func dEndsItAndLeavesTheMailInTheInbox() throws {
        let h = try list()
        try put(h, on: "le-bill")
        h.press("d")
        #expect(!h.rows.contains("le-bill"))
        h.model.go(to: .inbox)
        #expect(h.rows.contains("le-bill"))
    }

    @Test func aDayIsAnnouncedOnce() throws {
        let h = try list()
        let first = h.model.dueNotices(), hour = Calendar.current.component(.hour, from: h.now)
        #expect(first.count == (hour >= 9 ? 2 : 0))
        #expect(h.model.dueNotices().isEmpty)
    }
}

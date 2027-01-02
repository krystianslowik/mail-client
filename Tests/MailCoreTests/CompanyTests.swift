import Foundation
import Testing
@testable import MailCore

struct CompanyTests {
    private let now = Date()
    private let store: MailStore

    init() throws {
        store = try MailStore()
        try store.addAccount(id: "a", email: "ja@firma.example")
    }

    private func add(_ thread: String, _ id: String, days: Double, from: String, to: [String] = ["ja@firma.example"], _ body: String = "Hej",
                     labels: Set<String> = ["INBOX"], files: [(String, Int)] = [], unsubscribe: String = "") throws {
        try store.save("a", Message(id: id, threadID: thread, date: now.addingTimeInterval(-days * 86_400), subject: "Temat", labelIDs: labels,
                                    participants: [.from: [Address(name: String(from.prefix { $0 != "@" }), email: from)], .to: to.map { Address(email: $0) }],
                                    listUnsubscribe: unsubscribe, bodyText: body,
                                    attachments: files.map { Attachment(partID: $0.0, filename: $0.0, mimeType: "application/pdf", size: $0.1, attachmentID: "x") }))
    }

    private func companies() throws -> [Company] {
        try store.companies(open: store.looseEnds(now: now), now: now, since: now.addingTimeInterval(-90 * 86_400))
    }

    @Test func aCompanyIsOneTheOwnerWritesWithOrThatWaits() throws {
        try add("shop", "1", days: 1, from: "sklep@sklep.example")
        try add("news", "2", days: 1, from: "ola@gazeta.example", "Gotowi?", unsubscribe: "<https://x.example>")
        try add("mate", "3", days: 1, from: "jan@firma.example", "Idziesz?")
        try add("open", "4", days: 1, from: "ktos@gmail.com", "Idziesz?")
        try add("old", "5", days: 5, from: "ewa@mail.borealis.example")
        try add("old", "6", days: 4, from: "ja@firma.example", to: ["ewa@mail.borealis.example"], labels: ["SENT"])
        try add("new", "7", days: 2, from: "iga@norwid.example", "Czy da się to włączyć?")
        #expect(try companies().map(\.domain) == ["norwid.example", "borealis.example"])
        #expect(try companies().map(\.open) == [1, 0])
    }

    @Test func thePageHasPeopleAndFilesOfEveryFolder() throws {
        try add("t", "1", days: 9, from: "ewa@borealis.example", labels: [], files: [("umowa.pdf", 10)])
        try add("t", "2", days: 8, from: "ja@firma.example", to: ["ewa@borealis.example", "adam@borealis.example"], labels: ["SENT"], files: [("umowa.pdf", 10), ("plan.pdf", 20)])
        try add("u", "3", days: 1, from: "noreply@borealis.example", files: [("raport.pdf", 5)])
        let page = try store.companyPage("borealis.example")
        #expect(page.people.map(\.address.email) == ["adam@borealis.example", "ewa@borealis.example"])
        #expect(page.files.map(\.attachment.filename) == ["raport.pdf", "plan.pdf", "umowa.pdf"])
        #expect(try store.threads(.company("borealis.example")).map(\.threadID) == ["u", "t"])
        #expect(try store.company(of: ThreadKey("a", "t")) == "borealis.example")
    }

    @Test func hiddenAndPinnedAreKept() throws {
        try add("x", "1", days: 200, from: "iga@norwid.example")
        try add("y", "2", days: 1, from: "ewa@borealis.example", "Kiedy?")
        #expect(try companies().map(\.domain) == ["borealis.example"])
        var choice = CompanyChoice()
        choice.pinned = ["norwid.example"]
        try store.save(choice)
        #expect(try companies().map(\.domain) == ["norwid.example", "borealis.example"])
        choice.hidden = ["borealis.example"]
        try store.save(choice)
        #expect(try companies().map(\.domain) == ["norwid.example"])
    }

    @Test func aThreadInTheTrashLeavesTheCompany() throws {
        try add("t", "1", days: 1, from: "ewa@borealis.example", "Kiedy?")
        _ = try MailActions(store: store).trash([ThreadKey("a", "t")])
        #expect(try companies().isEmpty)
        #expect(try store.threads(.company("borealis.example")).isEmpty)
    }
}

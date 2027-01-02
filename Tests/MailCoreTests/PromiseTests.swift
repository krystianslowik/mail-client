import Foundation
import Testing
@testable import MailCore

struct PromiseTests {
    private let calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Warsaw")!; return c }()
    private func day(_ d: Int, _ h: Int = 0) -> Date { calendar.date(from: DateComponents(year: 2027, month: 1, day: d, hour: h))! }
    /// Written on Saturday, 2 January 2027.
    private func find(_ text: String) -> Promise? { Promise.find(in: text, sent: day(2, 12), calendar: calendar) }

    @Test(arguments: [("Cześć. Wyślę umowę jutro. Pozdrawiam", 3), ("I’ll send the logs by Friday.", 8), ("Ich schicke Ihnen das Angebot bis Montag", 4),
                      ("Sprawdzę i wrócę z odpowiedzią do 14.01.2027", 14)])
    func aPromiseHasItsDay(_ text: String, _ expected: Int) { #expect(find(text)?.due?.day == day(expected)) }

    @Test func onlyItsOwnSentenceGivesTheDay() {
        #expect(find("I'll send it over. The meeting is on Friday.") == Promise(words: "I'll send it over", due: nil))
        #expect(find("I'll send the report tomorrow, let me know if you need more.")?.due?.day == day(3))
        #expect(find("Hi,\u{A0}I'll send it tomorrow") != nil)
    }

    @Test func itIsKeptInTheOwnersWords() {
        #expect(find("Hej,\nsprawdzę to z zespołem i dam znać.\nK.") == Promise(words: "sprawdzę to z zespołem i dam znać", due: nil))
        #expect(find("We will look into it") != nil && find("Let me check with the team") != nil && find("Ich melde mich") != nil)
    }

    @Test(arguments: ["Wysłałem wczoraj.", "Jeśli chcesz, wyślę przykład.", "If you like, I'll send it.", "Nie wyślę tego.", "Dzięki!",
                      "Ok\n\nOn Mon, 4 Jan 2027, Ola wrote:\n> I'll send it tomorrow"])
    func otherWordsPromiseNothing(_ text: String) { #expect(find(text) == nil) }
}

struct PromiseListTests {
    private let store: MailStore, now = Date()

    init() throws {
        store = try MailStore()
        try store.addAccount(id: "a", email: "ja@firma.example")
    }

    private func add(_ id: String, days: Double, mine: Bool, _ body: String) throws {
        let (me, them) = (Address(email: "ja@firma.example"), Address(email: "ola@klient.example"))
        try store.save("a", Message(id: id, threadID: "t", date: now.addingTimeInterval(-days * 86_400), subject: "x", labelIDs: [mine ? "SENT" : "INBOX"],
                                    participants: [.from: [mine ? me : them], .to: [mine ? them : me]], bodyText: body))
    }
    private func open() throws -> [LooseEnd] { try store.looseEnds(now: now) }

    @Test func aPromiseStaysUntilTheOwnerWritesAgain() throws {
        try add("1", days: 5, mine: false, "Kiedy będzie umowa?")
        try add("2", days: 3, mine: true, "Podeślę, jak tylko prawnik skończy.")
        #expect(try open().map(\.kind) == [.promise] && open().first?.action == "Podeślę, jak tylko prawnik skończy")
        // Their thanks do not keep it, and neither does archiving.
        try add("3", days: 2, mine: false, "Dzięki, czekam!")
        #expect(try open().map(\.kind) == [.promise])
        try store.closeLooseEnds([ThreadKey("a", "t")], keepingDays: true)
        #expect(try open().map(\.kind) == [.promise])
        try add("4", days: 1, mine: true, "W załączeniu umowa.")
        #expect(try open().isEmpty)
    }

    @Test func itMayBeClosedByHand() throws {
        try add("1", days: 3, mine: true, "Zadzwonię w tej sprawie.")
        try store.closeLooseEnds([ThreadKey("a", "t")])
        #expect(try open().isEmpty)
    }

    @Test func notesAreKeptPerCompany() throws {
        try store.saveCompanyNote("klient.example", "Dzwonić po 14")
        #expect(try store.companyNote("klient.example") == "Dzwonić po 14" && store.companyNote("inna.example") == "")
        try store.saveCompanyNote("klient.example", "")
        #expect(try store.companyNote("klient.example") == "")
    }
}

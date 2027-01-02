import Foundation
import Testing
@testable import MailCore

struct DueDateTests {
    private let calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Warsaw")!; return c }()
    private func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0) -> Date { calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))! }

    /// Sent on Saturday, 2 January 2027.
    private func find(_ text: String, person: Bool = false) -> DueDate? {
        DueDate.find(in: text, sent: day(2027, 1, 2, 12), person: person, calendar: calendar)
    }

    @Test(arguments: [
        "Termin płatności: 14.01.2027", "Termin płatności\n14.01.2027", "Prosimy o wpłatę do 14 stycznia 2027 r.",
        "Zapłać do 14.01", "płatne najpóźniej do dnia 2027-01-14", "Zahlungsziel: 14. Januar 2027",
        "Der Betrag ist fällig am 14.01.2027.", "Bitte überweisen Sie den Betrag bis zum 14.01.2027",
        "Payment due date: January 14, 2027", "This invoice is due on 14 Jan 2027", "Due: 01/14/2027",
        "termin płatności upływa 14.01.27", "Informujemy, że dnia 14.01.2027 upłynie termin zapłaty należności",
        "Termin płatności 12 dni", "zahlbar innerhalb von 12 Tagen", "payment within 12 days",
        "kwota faktury: 97,40 zł termin płatności 14.01.2027 r. Zobacz",
    ])
    func aDeadlineIsReadInThreeLanguages(_ text: String) { #expect(find(text)?.day == day(2027, 1, 14)) }

    @Test func aPersonMaySayItShorter() {
        #expect(find("Potrzebuję odpowiedzi do piątku.", person: true)?.day == day(2027, 1, 8))
        #expect(find("Can you send it by tomorrow?", person: true)?.day == day(2027, 1, 3))
        #expect(find("Bis Freitag bitte", person: true)?.day == day(2027, 1, 8))
        #expect(find("Potrzebuję odpowiedzi do piątku.") == nil)
    }

    @Test(arguments: [
        "Your account will be disabled on January 14th", "Konto zostanie usunięte za 12 dni", "Ihr Konto wird am 14.01.2027 gesperrt",
        "Konto zostanie 14 stycznia 2027 r. usunięte",
        "Ważność Twojej polisy kończy się za 12 dni", "Your domain expires on January 14, 2027", "Polisa straci ważność 14.01.2027",
    ])
    func whatRunsOutHasADay(_ text: String) { #expect(find(text)?.day == day(2027, 1, 14)) }

    @Test(arguments: ["Oferta kończy się 14.01.2027", "Your discount code expires on January 14", "Sale! It ends soon, coupon expires in 12 days",
                      "Promocja na polisy kończy się za 12 dni"])
    func anOfferThatRunsOutIsNoDeadline(_ text: String) { #expect(find(text) == nil) }

    @Test func aFailedPaymentIsADemand() {
        let due = DueDate.demand(subject: "€49.00 payment to Example Ltd was unsuccessful", text: "We could not charge your card.", sent: day(2027, 1, 2, 12), calendar: calendar)
        #expect(due?.day == day(2027, 1, 2) && due?.amount == "€49.00")
        #expect(DueDate.demand(subject: "Your payment was successful", text: "", sent: day(2027, 1, 2), calendar: calendar) == nil)
    }

    @Test func whatIsNoDeadlineIsLeftAlone() {
        for text in ["Promocja do -50%", "Rabat do 14.50 zł", "Faktura z 02.01.2027", "Version 1.2 by 3.4 people",
                     "due to 10 changes", "Due: 05/04/2027", "Termin płatności 31.02.2027", "deadline 12.05.1990",
                     "Oferta ważna do 14 stycznia"] {
            #expect(find(text) == nil, "\(text)")
        }
    }

    @Test(arguments: ["Amount due: $12.01", "Total due €10.02", "Your invoice was due 10 days ago.", "Due to the public holiday on January 6, our office will be closed.",
                      "Due to maintenance on 12 January the site is down"])
    func whatOnlyLooksLikeADayIsNone(_ text: String) { #expect(find(text) == nil) }

    @Test(arguments: ["Pracujemy od poniedziałku do piątku w godz. 9-17.", "Wir sind Montag bis Freitag erreichbar.", "I am on holiday until 14 January.",
                      "Jestem na urlopie do 15 stycznia."])
    func officeHoursAndHolidaysAreNoDeadline(_ text: String) { #expect(find(text, person: true) == nil) }

    @Test func theLaterDayHolds() {
        #expect(find("The deadline moved from 12 January to 19 January.")?.day == day(2027, 1, 19))
        #expect(DueDate.find(in: "Can you send it by next Monday?", sent: day(2027, 1, 4, 12), person: true, calendar: calendar)?.day == day(2027, 1, 11))
        #expect(find("–Due date: 14 January 2027")?.day == day(2027, 1, 14))
        #expect(find("Potrzebuję tego od Ciebie do piątku.", person: true)?.day == day(2027, 1, 8))
    }

    @Test func onlyThanksClose() {
        for text in ["Okazało się, że serwer nie działa od rana.", "Okno logowania się nie otwiera.", "Dzięki, ale w pliku brakuje strony trzeciej.",
                     "Thanks. The VAT number on the invoice is wrong, send me a corrected one."] { #expect(!Asking.closes(Asking.own(text)), "\(text)") }
        for text in ["Dziękuję!", "Ok", "Dzięki, nie ma problemu", "Thanks, got it."] { #expect(Asking.closes(Asking.own(text)), "\(text)") }
        #expect(!Asking.settled(Asking.own("The first issue has been resolved. The second needs your decision, please confirm.")))
    }

    @Test func aReminderOfAnOldBillGivesItsDay() {
        #expect(find("Termin płatności 20.12 minął")?.day == day(2026, 12, 20))
    }

    @Test func theAmountComesAlong() {
        #expect(find("Kwota do zapłaty: 1 249,00 zł\nTermin płatności: 14.01.2027")?.amount == "1 249,00 zł")
        #expect(find("Amount due: $49.00. Due date: January 14, 2027")?.amount == "$49.00")
        #expect(find("Rechnungsbetrag 99,90 EUR, fällig am 14.01.2027")?.amount == "99,90 €")
        #expect(find("Termin płatności: 14.01.2027")?.amount == nil)
    }
}

struct LooseEndTests {
    private let now = Date()
    private let store: MailStore

    init() throws {
        store = try MailStore()
        try store.addAccount(id: "a", email: "ja@firma.example")
    }

    private func add(_ thread: String, _ id: String, days: Double, from: String = "ola@klient.example", to: [String] = ["ja@firma.example"],
                     cc: [String] = [], _ body: String?, labels: Set<String> = ["INBOX"], unsubscribe: String = "") throws {
        try store.save("a", Message(id: id, threadID: thread, date: now.addingTimeInterval(-days * 86_400), subject: "Temat",
                                    snippet: body ?? "", labelIDs: labels,
                                    participants: [.from: [Address(email: from)], .to: to.map { Address(email: $0) },
                                                   .cc: cc.map { Address(email: $0) }],
                                    listUnsubscribe: unsubscribe, bodyText: body))
    }

    private func open(_ at: Date? = nil) throws -> [LooseEnd] { try store.looseEnds(now: at ?? now) }

    @Test func aQuestionWaitsUntilItIsAnswered() throws {
        try add("t", "1", days: 2, "Czy pasuje?")
        #expect(try open().map(\.kind) == [.turn])
        try add("t", "2", days: 1, from: "ja@firma.example", to: ["ola@klient.example"], "Tak, pasuje.", labels: ["SENT"])
        #expect(try open().isEmpty)
    }

    @Test func thanksCloseAThreadAndOtherWordsDoNot() throws {
        try add("t", "1", days: 3, from: "ja@firma.example", to: ["ola@klient.example"], "Wysyłam.", labels: ["SENT"])
        try add("t", "2", days: 2, "Dziękuję!")
        #expect(try open().isEmpty)
        try add("t", "3", days: 1, "W załączeniu projekt umowy z naszymi zmianami do punktu drugiego.")
        #expect(try open().map(\.kind) == [.turn])
    }

    @Test func thanksAfterAQuestionDoNotAnswerIt() throws {
        try add("t", "1", days: 2, "Czy możesz przysłać logi?")
        try add("t", "2", days: 1.9, "Dzięki!")
        #expect(try open().map(\.kind) == [.turn])
        let day = Calendar.current.date(byAdding: .day, value: 5, to: now)!, parts = Calendar.current.dateComponents([.year, .month, .day], from: day)
        try add("b", "3", days: 2, "Termin płatności: \(parts.day!).\(String(format: "%02d", parts.month!)).\(parts.year!)")
        try add("b", "4", days: 1, from: "ja@firma.example", to: ["ola@klient.example"], "Dziękuję, otrzymałem.", labels: ["SENT"])
        #expect(try open().contains { $0.key.threadID == "b" && $0.kind == .due })
        try add("b", "5", days: 0.5, from: "ja@firma.example", to: ["ola@klient.example"], "Ok, zapłacone.", labels: ["SENT"])
        #expect(try !open().contains { $0.key.threadID == "b" })
    }

    @Test func anAutomaticReplyAnswersNothing() throws {
        try add("t", "1", days: 1, from: "ja@firma.example", to: ["ola@klient.example"], "Wyślę umowę we wtorek.", labels: ["SENT"])
        try store.save("a", Message(id: "2", threadID: "t", date: now.addingTimeInterval(-80_000), subject: "Automatic reply: Temat", labelIDs: ["INBOX"],
                                    participants: [.from: [Address(email: "ola@klient.example")], .to: [Address(email: "ja@firma.example")]],
                                    bodyText: "Jestem na urlopie."))
        #expect(try open().map(\.kind) == [.promise])
    }

    @Test func machinesAndCopiesAskNothing() throws {
        try add("a", "1", days: 1, from: "noreply@sklep.example", "Masz pytania?")
        try add("b", "2", days: 1, "Wielka wyprzedaż! Gotowi?", unsubscribe: "<https://x.example>")
        try add("c", "3", days: 1, to: ["jan@firma.example"], cc: ["ja@firma.example"], "Janie, zrobisz to?")
        #expect(try open().isEmpty)
    }

    @Test func aBillOfAMachineKeepsItsDay() throws {
        let day = Calendar.current.date(byAdding: .day, value: 20, to: Calendar.current.startOfDay(for: now))!
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: day)
        try add("t", "1", days: 1, from: "noreply@prad.example", "Kwota do zapłaty: 120,00 zł. Termin płatności: \(parts.day!).\(parts.month! < 10 ? "0" : "")\(parts.month!).\(parts.year!)")
        let end = try #require(try open().first)
        #expect(end.kind == .due && end.due == DueDate(day: day, amount: "120,00 zł") && end.group(now: now) == .later)
        #expect(try open(day.addingTimeInterval(-3 * 86_400)).first?.group(now: day.addingTimeInterval(-3 * 86_400)) == .soon)
        // Archiving is not paying.
        try store.closeLooseEnds([end.key], keepingDays: true)
        #expect(try open().count == 1)
        let closed = try store.closeLooseEnds([end.key])
        #expect(try open().isEmpty)
        try store.reopenLooseEnds(closed)
        #expect(try open().count == 1)
        // Announced the day before, once.
        let eve = Calendar.current.date(bySettingHour: 10, minute: 0, second: 0, of: day.addingTimeInterval(-43_200))!
        #expect(try store.takeDueReminders(now: eve).count == 1)
        #expect(try store.takeDueReminders(now: eve).isEmpty)
    }

    @Test func aDemandForMoneyIsSeenEvenAmongPromotions() throws {
        func bill(_ id: String, _ subject: String, _ body: String) throws {
            try store.save("a", Message(id: id, threadID: id, date: now.addingTimeInterval(-86_400), subject: subject,
                                        labelIDs: ["INBOX", "CATEGORY_PROMOTIONS"],
                                        participants: [.from: [Address(email: "kontakt@szkola.example")], .to: [Address(email: "ja@firma.example")]],
                                        bodyText: body))
        }
        try bill("1", "Ostateczne wezwanie do zapłaty", "Zaległość razem 310,00 zł")
        try bill("2", "Ostatni dzwonek", "Deadline: jutro. Gotowi?")
        #expect(try open().map(\.key.threadID) == ["1"])
        #expect(try open().first?.due?.amount == "310,00 zł")
    }

    @Test func aMachineThatAsksForSomethingByADayIsHeard() throws {
        let day = Calendar.current.date(byAdding: .day, value: 30, to: Calendar.current.startOfDay(for: now))!
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: day)
        let month = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"][parts.month! - 1]
        try store.save("a", Message(id: "1", threadID: "1", date: now.addingTimeInterval(-60),
                                    subject: "Action required: move to the new API by \(month) \(parts.day!), \(parts.year!)", labelIDs: ["INBOX"],
                                    participants: [.from: [Address(email: "noreply@api.example")], .to: [Address(email: "ja@firma.example")]], bodyText: "Dear developer"))
        #expect(try open().first?.due?.day == day)
    }

    @Test func anAnswerThatEndsTheMatterAsksNothing() throws {
        for (index, body) in ["Dear customer, thank you for reaching out. No further action is needed from you at this time.",
                              "Dziękujemy za wiadomość. Potwierdzenie zostało zweryfikowane pozytywnie przez dział księgowy."].enumerated() {
            try add("t\(index)", "a\(index)", days: 3, from: "ja@firma.example", to: ["pomoc@sklep.example"], "Co z moim zamówieniem?", labels: ["SENT"])
            try add("t\(index)", "b\(index)", days: 1, from: "pomoc@sklep.example", body)
        }
        #expect(try open().isEmpty)
        try add("q", "c", days: 1, "No action needed on SSO, but could you check the logs?")
        #expect(try open().count == 1)
    }

    @Test func aShortNoteWithFilesAwaitsNoAnswer() throws {
        try add("t", "1", days: 9, from: "ja@firma.example", to: ["ola@klient.example"], "Cześć, w załączniku faktury.", labels: ["SENT"])
        #expect(try open().isEmpty)
    }

    @Test func actionRequiredWithADayInTheSubjectIsHeard() throws {
        let day = Calendar.current.date(byAdding: .day, value: 5, to: Calendar.current.startOfDay(for: now))!
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: day)
        try store.save("a", Message(id: "1", threadID: "1", date: now.addingTimeInterval(-60),
                                    subject: "Action required: your access changes on \(parts.day!).\(parts.month! < 10 ? "0" : "")\(parts.month!).\(parts.year!)", labelIDs: ["INBOX"],
                                    participants: [.from: [Address(email: "noreply@api.example")], .to: [Address(email: "ja@firma.example")]], bodyText: "Hi"))
        #expect(try open().first?.due?.day == day)
    }

    @Test func mailAlreadyHereIsJudgedByNewWords() throws {
        try add("t", "1", days: 1, "Czy pasuje?")
        try store.db.write { db in
            try db.execute(sql: "DELETE FROM loose_end; UPDATE loose_judged SET version = 1")
        }
        #expect(try open().isEmpty)
        #expect(try store.judgeSome())
        #expect(try !store.judgeSome())
        #expect(try open().count == 1)
    }

    @Test func silenceShowsAfterAFewWorkingDays() throws {
        try add("t", "1", days: 0, from: "ja@firma.example", to: ["ola@klient.example"], "Czy możemy przesunąć termin?", labels: ["SENT"])
        #expect(try open().isEmpty)
        #expect(try open(now.addingTimeInterval(8 * 86_400)).map(\.kind) == [.wait])
        try store.setFollowUp(ThreadKey("a", "t"), .workingDays(5), now: now)
        #expect(try open(now.addingTimeInterval(8 * 86_400)).isEmpty)
    }

    @Test func closedStaysClosedUntilSomethingNewComes() throws {
        try add("t", "1", days: 3, "Czy pasuje?")
        try store.closeLooseEnds([ThreadKey("a", "t")])
        #expect(try open().isEmpty)
        try add("t", "2", days: 1, "Halo, jest tam kto?")
        #expect(try open().count == 1)
    }

    @Test func snoozeHidesAndTrashEnds() throws {
        try add("t", "1", days: 1, "Czy pasuje?")
        _ = try store.snooze([ThreadKey("a", "t")], until: now.addingTimeInterval(86_400))
        #expect(try open().isEmpty)
        try store.unsnooze([ThreadKey("a", "t")])
        #expect(try open().count == 1)
        _ = try MailActions(store: store).trash([ThreadKey("a", "t")])
        #expect(try open().isEmpty)
    }

    @Test func aSecondAddressOfTheOwnerIsTheOwner() throws {
        try add("x", "0", days: 9, from: "ja@alias.example", to: ["ktos@klient.example"], "Hej", labels: ["SENT"])
        try add("t", "1", days: 1, from: "ja@alias.example", "Zapisać to?")
        #expect(try open().filter { $0.key.threadID == "t" }.isEmpty)
    }

    @Test func aBodyThatComesLaterIsRead() throws {
        try add("t", "1", days: 1, nil)
        #expect(try open().isEmpty)
        try add("t", "1", days: 1, "Czy pasuje?")
        #expect(try open().count == 1)
    }

    @Test func aDraftLeftForADayIsOpen() throws {
        try add("d", "1", days: 3, from: "ja@firma.example", to: ["ola@klient.example"], "Hej Ola", labels: ["DRAFT"])
        #expect(try open().map(\.kind) == [.draft])
    }
}

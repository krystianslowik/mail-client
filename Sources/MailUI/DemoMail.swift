import Foundation
import MailCore

/// Fictional mail for `--demo`, snapshots and tests. Nothing here is real.
public enum DemoMail {
    /// Wider than the reading column, like real newsletters.
    private static let newsletter = """
        <html><body style="margin:0;font-family:-apple-system,sans-serif">
        <table width="640" cellpadding="0" cellspacing="0" style="font-size:14px;line-height:1.55">
        <tr><td style="background:#2F3B33;color:#fff;padding:18px 24px;font-size:20px;font-weight:700">Tygodnik Kolejowy</td></tr>
        <tr><td style="padding:20px 24px">
        <img src="https://example.org/tracking.png" width="592" height="120" alt="Zablokowany obrazek">
        <p><b>Nocne pociągi wracają na dłużej</b></p>
        <p>Przewoźnicy zapowiadają więcej połączeń nocnych od wiosny. Rozkład obejmie także trasy górskie i nadmorskie, a bilety trafią do sprzedaży w lutym.</p>
        <p style="text-align:right"><a href="https://example.org/issue">Czytaj cały numer</a></p>
        </td></tr></table></body></html>
        """

    public static func store(now: Date = Date()) throws -> MailStore {
        let store = try MailStore()
        let accounts = [("praca", "praca@example.com"), ("prywatne", "prywatne@example.com"),
                        ("projekt", "projekt@example.com")]
        let labels: [(String, LabelKind)] = [("Umowy", .folder), ("Faktury", .folder),
                                             ("engagements-fde/Norwid", .label), ("internal", .label),
                                             ("engagements-fde/Borealis", .label), ("VIP", .label)]
        for (id, email) in accounts {
            try store.addAccount(id: id, email: email)
            try store.saveLabels(id, labels.enumerated().map { index, label in
                MailLabel(id: "L\(index)", name: label.0, isSystem: false, kind: .label)
            })
            for (index, label) in labels.enumerated() { try store.setLabelKind(id, "L\(index)", label.1) }
        }

        var counter = 0
        func add(_ account: String, _ thread: String, _ hoursAgo: Double, _ from: (String, String), _ subject: String,
                 _ body: String, labels: Set<String> = ["INBOX"], html: String? = nil,
                 attachment: (String, Int)? = nil, to: [(String, String)] = []) throws {
            counter += 1
            let me = Address(email: "\(account)@example.com")
            let own = from.1 == me.email
            try store.save(account, Message(
                id: "m\(counter)", threadID: thread, date: now.addingTimeInterval(-hoursAgo * 3600),
                subject: subject, snippet: String(body.prefix(90)).replacingOccurrences(of: "\n", with: " "),
                labelIDs: labels,
                participants: [.from: [Address(name: from.0, email: from.1)],
                               .to: to.isEmpty ? (own ? [] : [me]) : to.map { Address(name: $0.0, email: $0.1) }],
                bodyText: body, bodyHTML: html,
                attachments: attachment.map {
                    [Attachment(partID: "1", filename: $0.0, mimeType: "application/pdf", size: $0.1, attachmentID: "a")]
                } ?? []))
        }

        let marta = ("Marta Zielińska", "marta@example.com"), me = ("Alex Nowak", "praca@example.com")
        let norwid = "Umowa z Norwidem: dwie poprawki przed podpisem"
        try add("praca", "t1", 50, marta, norwid, "Wysłałam im naszą wersję umowy. Daję im czas do środy na uwagi.",
                labels: ["INBOX", "L2"])
        try add("praca", "t1", 48, me, norwid, "Dzięki. Daj znać, gdy odpiszą, zwłaszcza w sprawie wypowiedzenia.",
                labels: ["SENT", "L2"], to: [marta])
        try add("praca", "t1", 1, marta, norwid, "Cześć, prawnicy Norwida odesłali umowę. Zostały dwie rzeczy: termin wypowiedzenia chcą skrócić z 90 do 30 dni, a kary umowne ograniczyć do wartości jednego miesiąca.\n\nNa 30 dni bym się nie zgodziła, 60 to rozsądny środek. Kary są w porządku.\n\nDasz znać do środy? W czwartek rano mamy podpis.",
                labels: ["INBOX", "UNREAD", "L2"])

        let tomek = ("Tomek Wilk", "tomek@example.com")
        try add("prywatne", "t2", 30, tomek, "Narty w lutym, kto się pisze?", "Myślę o drugim tygodniu lutego.")
        try add("prywatne", "t2", 2, tomek, "Narty w lutym, kto się pisze?",
                "Znalazłem dom na osiem osób, 12 do 19 lutego. Potrzebuję odpowiedzi do piątku.",
                labels: ["INBOX", "UNREAD"])

        let helena = ("Helena Brandt", "helena@example.com")
        try add("projekt", "t3", 3, helena, "Webhook zwraca 401 po rotacji klucza",
                "Po wczorajszej rotacji klucza każdy webhook kończy się błędem 401. Podpis liczymy tak jak w dokumentacji.",
                labels: ["INBOX", "UNREAD"])

        let joanna = ("Joanna Lis", "joanna@example.com"), piotr = ("Piotr Sowa-Konstantynowicz", "piotr@example.com")
        let plan = "Re: Fwd: Re: Harmonogram wdrożenia na pierwszy kwartał, wersja po uwagach działu bezpieczeństwa"
        let steps: [((String, String), String)] = [
            (joanna, "Pierwsza wersja harmonogramu w załączniku."), (me, "Przejrzę jutro."),
            (piotr, "Testy penetracyjne kolidują z urlopami."), (marta, "Prawny potrzebuje dodatkowego tygodnia."),
            (joanna, "Przesuwam kamień milowy drugi."), (piotr, "Wysłałem im dzisiaj, czekam na uwagi."),
            (piotr, "Poprawiłem harmonogram po uwagach bezpieczeństwa. Testy penetracyjne przesunęły się o tydzień, start produkcyjny zostaje bez zmian.\n\nJeśli nikt nie zgłosi uwag do poniedziałku, uznaję plan za przyjęty."),
        ]
        for (index, step) in steps.enumerated() {
            try add("praca", "t4", Double(400 - index * 62), step.0, plan, step.1, labels: ["INBOX", "L3"],
                    attachment: index == 6 ? ("harmonogram-q1.pdf", 245_760) : nil)
        }

        try add("projekt", "t5", 26, ("Ola Kurek", "ola@example.com"), "Faktura za grudzień",
                "Hej, w załączniku faktura za grudzień. Termin płatności 14 dni.", labels: ["INBOX", "L1"],
                attachment: ("faktura-12.pdf", 98_304))
        try add("prywatne", "t6", 28, ("Tygodnik Kolejowy", "news@example.org"), "Nocne pociągi wracają na dłużej",
                "Przewoźnicy zapowiadają więcej połączeń nocnych.",
                html: newsletter)
        try add("projekt", "t10", 80, ("Joanna Lis", "joanna@example.com"), "Borealis: dostęp do sandboxa",
                "Konto testowe jest już aktywne.", labels: ["INBOX", "L4"])
        try add("prywatne", "t7", 75, ("Igor Maj", "igor@example.com"), "Klucze do piwnicy",
                "Zostawiłem klucze u sąsiadki spod czwórki.")
        try add("praca", "t8", 120, ("Babcia Halina", "halina@example.com"), "Obiad w niedzielę",
                "Czekam w niedzielę o czternastej. Zrobię rosół.")
        try add("praca", "t9", 700, ("Kancelaria", "biuro@example.org"), "Umowa najmu, podpisana",
                "W załączniku skan.", labels: ["L0"], attachment: ("umowa.pdf", 412_000))
        return store
    }

    /// Thirty accounts in all.
    @MainActor
    public static func manyAccounts(_ model: MailModel) {
        for number in 4...30 { try? model.store.addAccount(id: "klient-\(number)", email: "klient-\(number)@example.com") }
        model.reload()
    }

    /// An inbox nobody has cleaned for months.
    @MainActor
    public static func clutter(_ model: MailModel) {
        let senders = [("Sklep Przykładowy", "noreply@sklep.example", 46), ("Kurier", "noreply@kurier.example", 31),
                       ("Status usługi", "alerts@status.example", 22), ("Gazeta Poranna", "news@gazeta.example", 17)]
        for (index, sender) in senders.enumerated() {
            for number in 0..<sender.2 {
                let id = "cl-\(index)-\(number)"
                try? model.store.save("prywatne", Message(
                    id: id, threadID: id, date: model.now().addingTimeInterval(-Double(number * 3 + index + 1) * 86_400),
                    subject: "Wiadomość \(number + 1)", labelIDs: ["INBOX"],
                    participants: [.from: [Address(name: sender.0, email: sender.1)], .to: [Address(email: "prywatne@example.com")]],
                    bodyText: "Treść"))
            }
        }
        model.reload()
    }

    /// Bills, a question left and a draft begun, for the list of loose ends.
    @MainActor
    public static func looseEnds(_ model: MailModel) {
        let now = model.now(), calendar = Calendar.current
        func day(_ ahead: Int) -> String {
            let parts = calendar.dateComponents([.day, .month, .year], from: calendar.date(byAdding: .day, value: ahead, to: now)!)
            return String(format: "%d.%02d.%d", parts.day!, parts.month!, parts.year!)
        }
        func add(_ id: String, _ account: String, daysAgo: Double, from: (String, String), to: String, _ subject: String,
                 _ body: String, _ labels: Set<String> = ["INBOX"]) {
            try? model.store.save(account, Message(
                id: "le-\(id)", threadID: "le-\(id)", date: now.addingTimeInterval(-daysAgo * 86_400), subject: subject,
                snippet: String(body.prefix(90)), labelIDs: labels,
                participants: [.from: [Address(name: from.0, email: from.1)], .to: [Address(email: to)]], bodyText: body))
        }
        add("bill", "prywatne", daysAgo: 4, from: ("Energia Przykładowa", "noreply@energia.example"), to: "prywatne@example.com",
            "Faktura za grudzień", "Kwota do zapłaty: 249,00 zł. Termin płatności: \(day(1)).")
        add("late", "praca", daysAgo: 9, from: ("Biuro Rachunkowe", "biuro@rachunki.example"), to: "praca@example.com",
            "Dokumenty za czwarty kwartał", "Prosimy o komplet dokumentów najpóźniej do \(day(0)).")
        add("insurance", "prywatne", daysAgo: 6, from: ("Polisa Przykładowa", "noreply@polisa.example"), to: "prywatne@example.com",
            "Odnowienie polisy", "Składka razem 1 120,00 zł, termin płatności \(day(24)).")
        add("client", "projekt", daysAgo: 0.3, from: ("Ewa Nowicka", "ewa@borealis.example"), to: "projekt@example.com",
            "Limit zapytań w sandboxie", "Cześć, dobijamy do limitu 100 zapytań na minutę. Da się go podnieść na czas testów?")
        for (index, entry) in [("Ewa Nowicka", "ewa@borealis.example", "Wyniki testów obciążenia", "wyniki-testow.pdf"),
                               ("Adam Reszka", "adam@borealis.example", "Schemat webhooków", "schemat-webhookow.pdf")].enumerated() {
            let mine = "le-old\(index)", date = now.addingTimeInterval(-Double(5 + index * 6) * 86_400)
            try? model.store.save("projekt", Message(
                id: mine, threadID: mine, date: date, subject: entry.2, snippet: "W załączniku, zgodnie z rozmową.", labelIDs: [],
                participants: [.from: [Address(name: entry.0, email: entry.1)], .to: [Address(email: "projekt@example.com")]],
                bodyText: "W załączniku, zgodnie z rozmową.",
                attachments: [Attachment(partID: "1", filename: entry.3, mimeType: "application/pdf", size: 184_320, attachmentID: "a")]))
            try? model.store.save("projekt", Message(
                id: mine + "r", threadID: mine, date: date.addingTimeInterval(3600), subject: entry.2, snippet: "Dzięki, mam.", labelIDs: ["SENT"],
                participants: [.from: [Address(email: "projekt@example.com")], .to: [Address(name: entry.0, email: entry.1)]],
                bodyText: "Dzięki, mam."))
        }
        add("asked", "praca", daysAgo: 8, from: ("Alex Nowak", "praca@example.com"), to: "ewa@borealis.example",
            "Dostęp do logów", "Cześć Ewa, czy możesz podesłać logi z wtorku?", ["SENT"])
        try? model.store.keep(AIReading(state: .ownerActs, action: "Podnieś limit zapytań na czas testów", due: "", amount: ""),
                              ThreadKey("projekt", "le-client"), messageID: "le-client")
        add("promise", "praca", daysAgo: 2, from: ("Alex Nowak", "praca@example.com"), to: "ewa@borealis.example",
            "Konfiguracja SSO", "Cześć Ewa, sprawdzę to z zespołem i wrócę z odpowiedzią.", ["SENT"])
        add("draft", "praca", daysAgo: 12, from: ("Alex Nowak", "praca@example.com"), to: "jan@norwid.example",
            "Plan na luty", "Hej Jan, zebrałem trzy warianty:", ["DRAFT"])
        model.reload()
    }

    /// Mail with formatting of its own but no background, so it takes the app's colours.
    static let writtenHTML = """
        <div>
        <p>Cześć,</p>
        <p>po spotkaniu zostały <b>trzy rzeczy</b> do zamknięcia przed piątkiem:</p>
        <ul>
        <li>wersja umowy z 60 dniami wypowiedzenia,</li>
        <li>lista osób z dostępem do <i>sandboxa</i>,</li>
        <li>termin przeglądu bezpieczeństwa.</li>
        </ul>
        <p>Notatki są w <a href="https://example.org/notes">dokumencie ze spotkania</a>.</p>
        <p style="color:#444444">Pozdrawiam<br>Marta</p>
        </div>
        """

    static let invitationHTML = """
        <table width="560" cellpadding="0" cellspacing="0" style="border:1px solid #dadce0;font-size:14px">
        <tr><td style="background:#f1f3f4;padding:16px 20px;font-size:18px;font-weight:700">Przegląd umowy</td></tr>
        <tr><td style="padding:16px 20px">
        <p><b>Kiedy</b><br>czwartek, 14 stycznia, 10:00 - 10:45</p>
        <p><b>Gdzie</b><br>Sala Bursztynowa</p>
        <p><b>Kto</b><br>Marta Zielińska, Alex Nowak</p>
        <p><a href="https://example.org/yes">Tak</a> &nbsp; <a href="https://example.org/maybe">Może</a> &nbsp; <a href="https://example.org/no">Nie</a></p>
        </td></tr></table>
        """

    /// Snippets for the pictures and tests.
    @MainActor
    public static func snippets(_ model: MailModel) {
        let book = SnippetBook(snippets: [
            Snippet(id: "logs", name: "logs", body: "Hi {first_name},\n\ncould you send the logs from {field:environment}?\n{cursor}\n\n{my_name}, {date}"),
            Snippet(id: "lunch", name: "later", body: "Thanks, we are looking into it."),
        ], myName: "Ola Nowak")
        try? model.store.saveSnippetBook(book)
        model.reload()
    }

    /// A written HTML mail, open, for the pictures.
    @MainActor
    public static func written(_ model: MailModel) {
        open(model, Message(
            id: "written", threadID: "written", date: model.now(), subject: "Po spotkaniu: trzy rzeczy",
            snippet: "po spotkaniu zostały trzy rzeczy do zamknięcia przed piątkiem",
            labelIDs: ["INBOX"],
            participants: [.from: [Address(name: "Marta Zielińska", email: "marta@example.com")],
                           .to: [Address(email: "praca@example.com")]],
            bodyHTML: writtenHTML))
    }

    /// A calendar invitation, open, for the pictures.
    @MainActor
    public static func invitation(_ model: MailModel) {
        open(model, Message(
            id: "invite", threadID: "invite", date: model.now(),
            subject: "Invitation: Przegląd umowy @ Thu Jan 14, 10:00 - 10:45 (praca@example.com)",
            snippet: "Przegląd umowy, czwartek 10:00, Sala Bursztynowa", labelIDs: ["INBOX"],
            participants: [.from: [Address(name: "Marta Zielińska", email: "marta@example.com")],
                           .to: [Address(email: "praca@example.com")]],
            bodyHTML: invitationHTML,
            attachments: [Attachment(partID: "1", filename: "invite.ics", mimeType: "text/calendar",
                                     size: 2_048, attachmentID: "a")]))
    }

    @MainActor
    private static func open(_ model: MailModel, _ message: Message) {
        try? model.store.save("praca", message)
        model.reload()
        model.open(ThreadKey("praca", message.threadID), byUser: false)
    }

    /// A thread a rule has moved, open, for "why is this here".
    @MainActor
    public static func why(_ model: MailModel) {
        rules(model)
        guard let rule = model.rules.first(where: { $0.id == "invoices" }),
              let key = (try? model.store.trial(rule))?.matches.first else { return }
        _ = try? model.store.applyRule(rule, to: key)
        model.go(to: .named("Faktury"))
        model.open(key, byUser: false)
    }

    /// The splits of the design, for the demo window and its pictures; tests start without any.
    @MainActor
    public static func splits(_ model: MailModel) {
        model.reload()
        model.seedSplits()
        let clients = Split(id: "clients", name: "Klienci", conditions: [Condition(.label, "engagements-fde")],
                            symbol: 0, pinned: true)
        try? model.store.save(clients)
        model.reload()
        for _ in model.splits { try? model.store.moveSplit(clients.id, by: -1) }
        model.go(to: .split(clients.id))
    }

    @MainActor
    public static func rules(_ model: MailModel) {
        model.reload()
        try? model.store.save(Rule(id: "invoices", name: "Faktury do folderu",
                                   conditions: [Condition(.attachment, ".pdf"), Condition(.subject, "faktura")],
                                   actions: [RuleAction(.moveToFolder, "Faktury")]))
        try? model.store.save(Rule(id: "norwid", name: "Norwid: etykieta", conditions: [Condition(.subject, "Norwid")],
                                   actions: [RuleAction(.addLabel, "engagements-fde/Norwid")]))
        try? model.store.save(Rule(id: "lists", name: "Newslettery poza inbox", enabled: false,
                                   conditions: [Condition(.list)], actions: [RuleAction(.archive)]))
        model.reload()
    }

    /// The third invoice from one sender filed by hand, so a rule is offered.
    @MainActor
    public static func habit(_ model: MailModel) {
        model.reload()
        let ids = ["habit1", "habit2", "habit3", "habit4", "habit5"]
        for (index, id) in ids.enumerated() {
            try? model.store.save("praca", Message(
                id: id, threadID: id, date: model.now().addingTimeInterval(Double(-index - 2) * 3600),
                subject: "Faktura \(index + 1)/2026", snippet: "W załączniku faktura.", labelIDs: ["INBOX"],
                participants: [.from: [Address(name: "Księgowość", email: "faktury@example.org")],
                               .to: [Address(email: "praca@example.com")]],
                bodyText: "W załączniku faktura."))
        }
        model.reload()
        for id in ids.prefix(3) {
            model.open(ThreadKey("praca", id), byUser: false)
            model.apply(name: "Faktury", as: .folder)
        }
        model.dismissToast()
    }

    /// Repository and build mail for bundles: fictional, with a review request that stays out.
    /// `bundle` turns both sources on; without it they are only offered.
    @MainActor
    public static func bundles(_ model: MailModel, bundle: Bool = true) {
        let repo = "acme/web <web.acme.github.com>"
        let mail: [(String, String, String, String, String)] = [
            ("gh1", "Maria", "subscribed", repo, "[acme/web] Cache the avatar tiles (#418)"),
            ("gh2", "Jonas", "push", repo, "[acme/web] Tidy the build script (#417)"),
            ("gh3", "Maria", "state_change", repo, "[acme/web] Drop the old banner (#409)"),
            ("gh4", "Lena", "subscribed", repo, "[acme/web] Dark mode for tables (#402)"),
            ("gh5", "Jonas", "subscribed", repo, "[acme/web] Faster first paint (#398)"),
            ("gh6", "Lena", "review_requested", repo, "[acme/web] New checkout form (#420)"),
            ("ci1", "CI", "", "", "Build 812 passed"), ("ci2", "CI", "", "", "Build 811 failed"),
            ("ci3", "CI", "", "", "Build 810 passed"), ("ci4", "CI", "", "", "Build 809 passed"),
            ("ci5", "CI", "", "", "Build 808 passed"),
        ]
        for (index, (id, name, reason, list, subject)) in mail.enumerated() {
            let github = !reason.isEmpty
            try? model.store.save("praca", Message(
                id: id, threadID: id, date: model.now().addingTimeInterval(Double(-index - 1) * 600),
                subject: subject, snippet: subject, labelIDs: index < 3 ? ["INBOX", "UNREAD"] : ["INBOX"],
                participants: [
                    .from: [Address(name: name, email: github ? "notifications@github.com" : "builds@ci.example.org")],
                    .to: [Address(email: "praca@example.com")],
                    .cc: github ? [Address(email: "\(reason)@noreply.github.com")] : [],
                ],
                listID: list, listUnsubscribe: "<https://example.org/unsubscribe>", bodyText: subject))
        }
        if bundle {
            var settings = BundleSettings()
            settings.on = [BundleSource(id: "github:acme/web", name: "GitHub · acme/web"),
                           BundleSource(id: "builds@ci.example.org", name: "CI")]
            try? model.store.save(settings)
        }
        model.reload()
    }

    /// A rule with a question, and a thread it could not decide.
    @MainActor
    public static func review(_ model: MailModel) {
        rules(model)
        for var account in model.accounts where account.id != "prywatne" {
            account.ai = true
            try? model.store.updateAccount(account)
        }
        model.reload()
        model.hasKey = true
        let rule = Rule(id: "hiring", name: "Rekrutacja",
                        conditions: [Condition(.ai, "Czy ktoś zgłasza się do pracy u nas albo przesyła CV?")],
                        actions: [RuleAction(.moveToFolder, "Rekrutacja")])
        try? model.store.save(rule)
        model.reload()
        if let thread = model.threads.first, let facts = try? model.store.facts(thread.key) {
            try? model.store.addReview(thread.key, messageID: facts.message.id, ruleID: rule.id)
        }
        model.go(to: .review)
    }
}

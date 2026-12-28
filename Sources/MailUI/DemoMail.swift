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

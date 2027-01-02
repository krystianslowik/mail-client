import Foundation

/// A day by which something is to be done or paid, read from a mail in Polish, German or English.
/// Nothing leaves the Mac. What is not certain is not reported: a wrong day is worse than none.
public struct DueDate: Sendable, Equatable {
    /// The start of the day.
    public var day: Date
    /// As the mail has it, with its currency: "1 249,00 zł".
    public var amount: String?
}

extension DueDate {
    /// `person`: a human wrote it, so "do piątku" and "by 14 May" count as well. From a machine
    /// only words of payment and deadlines do.
    static func find(in text: String, sent: Date, person: Bool, calendar: Calendar = .current) -> DueDate? {
        let folded = Folding.fold(String(text.prefix(12_000))).replacingOccurrences(of: "\u{A0}", with: " ")
        let today = calendar.startOfDay(for: sent)
        var days: [Date] = [], strong = false
        func collect(_ expression: NSRegularExpression, near: Bool) {
            let whole = NSRange(folded.startIndex..., in: folded)
            for match in expression.matches(in: folded, range: whole).prefix(8) {
                guard let range = Range(match.range(at: 1), in: folded),
                      let day = Self.day(String(folded[range]), from: today, near: near, calendar: calendar) else { continue }
                days.append(day)
                if near { strong = true }
            }
        }
        collect(Self.strong, near: true)
        collect(Self.reversed, near: true)
        if days.isEmpty && person { collect(Self.weak, near: false) }
        guard let day = days.filter({ $0 >= today }).min() ?? days.max() else { return nil }
        return DueDate(day: day, amount: strong ? amount(folded) : nil)
    }

    /// Any day to come that is named at all: for a sentence already known to be a promise.
    static func mentioned(in text: String, sent: Date, calendar: Calendar = .current) -> DueDate? {
        let folded = Folding.fold(text), today = calendar.startOfDay(for: sent)
        let days = named.matches(in: folded, range: NSRange(folded.startIndex..., in: folded)).compactMap { match in
            Range(match.range(at: 1), in: folded).flatMap { day(String(folded[$0]), from: today, near: false, calendar: calendar) }
        }
        return days.min().map { DueDate(day: $0, amount: nil) }
    }

    // MARK: Words

    private static let months: [(words: String, number: Int)] = [
        ("stycznia|styczen|sty|januar|january|jan", 1), ("lutego|luty|lut|februar|february|feb", 2),
        ("marca|marzec|marz|maerz|march|mar", 3), ("kwietnia|kwiecien|kwi|april|apr", 4),
        ("maja|maj|mai|may", 5), ("czerwca|czerwiec|cze|juni|june|jun", 6),
        ("lipca|lipiec|lip|juli|july|jul", 7), ("sierpnia|sierpien|sie|august|aug", 8),
        ("wrzesnia|wrzesien|wrz|september|sept|sep", 9), ("pazdziernika|pazdziernik|paz|oktober|october|okt|oct", 10),
        ("listopada|listopad|lis|november|nov", 11), ("grudnia|grudzien|gru|dezember|december|dez|dec", 12),
    ]
    /// Sunday is 1, as in Calendar.
    private static let weekdays: [(words: String, number: Int)] = [
        ("niedzieli|niedziele|sonntag|sunday", 1), ("poniedzialku|poniedzialek|montag|monday", 2),
        ("wtorku|wtorek|dienstag|tuesday", 3), ("srody|srode|mittwoch|wednesday", 4),
        ("czwartku|czwartek|donnerstag|thursday", 5), ("piatku|piatek|freitag|friday", 6),
        ("soboty|sobote|samstag|saturday", 7),
    ]
    private static let relative: [(words: String, days: Int)] = [
        ("dzisiaj|dzis|heute|today", 0), ("jutra|jutro|morgen|tomorrow", 1),
    ]

    private static let monthWords = months.map(\.words).joined(separator: "|")
    private static let dayWords = (weekdays.map(\.words) + relative.map(\.words)).joined(separator: "|")
    /// A number that is a price or a share is no date.
    private static let notMoney = #"(?![\d])(?! ?(?:zl|pln|eur|€|%|usd|\$|chf|gbp))"#
    private static let date = [
        #"\d{4}-\d{1,2}-\d{1,2}"#,
        #"\d{1,2}[./]\d{1,2}[./]\d{4}"#,
        #"\d{1,2}\.\d{1,2}\.\d{2}(?!\d)"#,
        #"\d{1,2}\.\d{2}\.?"# + notMoney,
        #"\d{1,2}\.?(?:st|nd|rd|th)? (?:of )?(?:"# + monthWords + #")\b\.?(?:,? \d{4})?"#,
        "(?:" + monthWords + #")\b\.? \d{1,2}(?:st|nd|rd|th)?\b(?:,? \d{4})?"#,
        "(?:" + dayWords + #")\b"#,
        #"\d{1,2} (?:dni|days|tagen|tage)\b"#,
    ].joined(separator: "|")

    private static let strong = compile(
        #"\b(?:termin(?:em|ie|u)? (?:platnosci|zaplaty|wplaty|skladania|uplywa)|ostateczny termin|w terminie do"#
        + #"|najpozniej (?:do|w)|(?:platne|platnosc|zaplac|zaplacic|zaplate|zaplaty|oplac|oplacic|oplate|wplate|wplaty|wplac|uregulowac)\b[^.\n]{0,30}? do"#
        + #"|(?:platne|platnosc|zahlbar|payable|payment) (?:w ciagu|innerhalb von|within|in)"#
        + #"|zahlungsziel|zahlungsfrist|falligkeit|falligkeitsdatum|fallig|zahlbar bis|spatestens|frist|bis zum"#
        + #"|due date|due by|due on|due|payable by|pay by|no later than|deadline|respond by|reply by)\b"#
        + #"[^\d\n]{0,24}?\s{0,4}[^\d\n]{0,12}?\b("# + date + ")")
    private static let weak = compile(
        #"\b(?:do|przed|by|until|before|bis|vor)(?: dnia| konca| the| end of| zum| next| nastepnego| nastepnej| dem)? ("# + date + ")")

    private static let named = compile(#"\b("# + date + ")")
    /// "Dnia 12.11.2026 upływa termin zapłaty"
    private static let reversed = compile(
        #"\b("# + date + #")(?: ?r\.?)? (?:uplynie|uplywa|mija|minie|minal|uplynal) termin"#)

    private static let demands = ["wezwanie do zaplaty", "wezwanie do uregulowania", "przypomnienie o platnosci", "mahnung",
                                  "zahlungserinnerung", "letzte zahlungs", "payment overdue", "past due", "overdue invoice",
                                  "final notice", "payment reminder"]

    /// A demand for money gives its own day when it names none: it was due already.
    static func demand(subject: String, text: String, sent: Date, calendar: Calendar = .current) -> DueDate? {
        let subject = Folding.fold(subject)
        guard demands.contains(where: subject.contains) else { return nil }
        return DueDate(day: calendar.startOfDay(for: sent), amount: amount(Folding.fold(String(text.prefix(12_000)))))
    }

    private static let money = #"(?:\d{1,3}(?:[ .,]\d{3})+|\d+)(?:[.,]\d{2})?"#
    private static let amounts = compile(
        #"\b(?:do zaplaty|kwota|kwote|naleznosc|naleznosci|razem|suma|zu zahlen|rechnungsbetrag|gesamtbetrag|betrag|amount due|amount|total|balance)\b"#
        + #"[^\d€$£]{0,30}?(?:([€$£]) ?("# + money + #")(?!\d)|("# + money + #") ?(zl|pln|eur|euro|€|usd|\$|chf|gbp|£)(?![a-z]))"#)

    private static func compile(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern)
    }

    private static func amount(_ folded: String) -> String? {
        guard let match = amounts.firstMatch(in: folded, range: NSRange(folded.startIndex..., in: folded)) else { return nil }
        func group(_ index: Int) -> String? { Range(match.range(at: index), in: folded).map { String(folded[$0]) } }
        if let sign = group(1), let number = group(2) { return sign + number }
        guard let number = group(3), let unit = group(4) else { return nil }
        return number + " " + (["zl": "zł", "pln": "zł", "eur": "€", "euro": "€", "usd": "$", "gbp": "£"][unit] ?? unit.uppercased())
    }

    // MARK: Days

    /// `near`: without a year the nearest such day is meant, so a reminder of a bill gives a day gone by;
    /// else the next one.
    private static func day(_ text: String, from today: Date, near: Bool, calendar: Calendar) -> Date? {
        let word = { (list: String) in list.split(separator: "|").contains { $0 == text } }
        if let found = relative.first(where: { word($0.words) }) {
            return calendar.date(byAdding: .day, value: found.days, to: today)
        }
        if let found = weekdays.first(where: { word($0.words) }) {
            let ahead = (found.number - calendar.component(.weekday, from: today) + 7) % 7
            return calendar.date(byAdding: .day, value: ahead, to: today)
        }
        let numbers = text.split { !$0.isNumber }.compactMap { Int($0) }
        if ["dni", "days", "tagen", "tage"].contains(where: text.hasSuffix) {
            return numbers.first.flatMap { calendar.date(byAdding: .day, value: $0, to: today) }
        }
        var day = 0, month = 0, year: Int?
        if let named = text.split(whereSeparator: { !$0.isLetter }).lazy.compactMap({ part in
            months.first { $0.words.split(separator: "|").contains(part) }?.number
        }).first {
            guard let first = numbers.first else { return nil }
            (day, month, year) = (first, named, numbers.count > 1 ? numbers[1] : nil)
        } else if text.contains("-") {
            guard numbers.count == 3 else { return nil }
            (year, month, day) = (numbers[0], numbers[1], numbers[2])
        } else {
            guard numbers.count >= 2 else { return nil }
            (day, month, year) = (numbers[0], numbers[1], numbers.count > 2 ? numbers[2] : nil)
            if text.contains("/") {
                // 05/04 is a day in April or one in May: nobody can tell.
                if day <= 12 && month <= 12 && day != month { return nil }
                if month > 12 { swap(&day, &month) }
            }
        }
        if let short = year, short < 100 { year = 2000 + short }
        func make(_ year: Int) -> Date? {
            // The calendar would turn 31.02 into a day in March.
            guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day)),
                  calendar.component(.day, from: date) == day, calendar.component(.month, from: date) == month
            else { return nil }
            return date
        }
        let found: Date?
        if let year {
            found = make(year)
        } else {
            let now = calendar.component(.year, from: today)
            let all = [now - 1, now, now + 1].compactMap(make)
            found = near ? all.min { abs($0.timeIntervalSince(today)) < abs($1.timeIntervalSince(today)) }
                : all.first { $0 >= today }
        }
        // A date far off either way is of something else: a birth, a contract, an issue.
        guard let found, found >= today.addingTimeInterval(near ? -120 * 86_400 : 0),
              found <= today.addingTimeInterval(200 * 86_400) else { return nil }
        return found
    }
}

/// What the words of a mail ask of its reader.
enum Asking {
    private static let phrases = [
        "daj znac", "dasz znac", "dajcie znac", "prosze o", "prosimy o", "potrzebuje", "potrzebujemy", "czekam na", "czekamy na",
        "let me know", "could you", "can you", "would you", "please confirm", "please send", "please review",
        "please advise", "please provide", "please reply", "get back to me", "looking forward to your",
        "bitte um", "bitte senden", "bitte bestatigen", "bitte geben", "bitte teilen", "ruckmeldung", "melden sie sich",
        "konnten sie", "konntest du", "wir benotigen", "ich brauche",
    ]
    private static let thanks = ["dziek", "thank", "thx", "danke", "vielen dank", "super", "ok", "jasne", "perfect", "great",
                                 "pozdrawiam", "swietnie", "alles klar", "sounds good", "got it", "potwierdzam", "received"]

    /// Only what the sender wrote, folded, without links: their "?" asks nothing.
    static func own(_ text: String) -> String {
        Folding.fold(String((Quotes.splitText(text) ?? text).prefix(12_000)))
            .replacingOccurrences(of: #"https?://\S+"#, with: "", options: .regularExpression)
    }

    static func asks(_ own: String) -> Bool { own.contains("?") || phrases.contains(where: own.contains) }

    /// "Thanks, got it": nothing to answer.
    static func closes(_ own: String) -> Bool {
        let text = own.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.count <= 160 && !asks(text) && thanks.contains(where: text.hasPrefix)
    }
}

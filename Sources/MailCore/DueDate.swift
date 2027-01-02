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
                guard let whole = Range(match.range, in: folded), let range = Range(match.range(at: 1), in: folded) else { continue }
                var words = String(folded[range])
                if near {
                    // "moved from 12 January to 19 January": the later one holds.
                    let rest = String(folded[range.upperBound...].prefix(40))
                    if let second = Self.second.firstMatch(in: rest, range: NSRange(rest.startIndex..., in: rest)),
                       let inner = Range(second.range(at: 1), in: rest) { words = String(rest[inner]) }
                } else if Self.isSpan(folded, whole) { continue }
                guard var day = Self.day(words, from: today, near: near, calendar: calendar) else { continue }
                // "By next Monday", written on a Monday.
                if day == today, folded[whole].contains(" next ") || folded[whole].contains(" nastepn") {
                    day = calendar.date(byAdding: .day, value: 7, to: day) ?? day
                }
                days.append(day)
                if near { strong = true }
            }
        }
        if Self.strongStems.begin(in: folded) {
            collect(Self.strong, near: true)
            collect(Self.reversed, near: true)
        }
        if Self.endingStems.begin(in: folded) {
            collect(Self.ending, near: true)
            collect(Self.endingLate, near: true)
        }
        if Self.expiryStems.begin(in: folded) { days += Self.expiring(folded, from: today, calendar: calendar) }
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
    private static let date = #"(?<![$€£])(?<![$€£] )(?:"# + [
        #"\d{4}-\d{1,2}-\d{1,2}"#,
        #"\d{1,2}[./]\d{1,2}[./]\d{4}"#,
        #"\d{1,2}\.\d{1,2}\.\d{2}(?!\d)"#,
        #"\d{1,2}\.\d{2}\.?"# + notMoney,
        #"\d{1,2}\.?(?:st|nd|rd|th)? (?:of )?(?:"# + monthWords + #")\b\.?(?:,? \d{4})?"#,
        "(?:" + monthWords + #")\b\.? \d{1,2}(?:st|nd|rd|th)?\b(?:,? \d{4})?"#,
        "(?:" + dayWords + #")\b"#,
        // "10 days ago" and "vor 10 Tagen" are gone by.
        #"(?<!\bvor )\d{1,2} (?:dni|days|tagen|tage)\b(?! (?:ago|temu))"#,
    ].joined(separator: "|") + ")"

    // Each holds a word of every branch of the expression it stands before.
    private static let strongStems = Stems("termin|ostateczny|w terminie|najpozniej|platn|zapla|oplac|oplat|wpla|uregulowac|zahl|fallig|spatestens|frist|bis zum|due|payable|payment|pay by|no later|deadline|respond by|reply by")
    private static let endingStems = Stems("disabled|deleted|removed|suspended|closed|deactivated|cancel|usuniet|zablokowan|dezaktywowan|zawieszon|geloscht|gesperrt|deaktiviert|geschlossen")
    private static let expiryStems = Stems("expir|wygas|waznosc|konczy sie|lauft|ablauft")

    private static let strong = compile(
        #"\b(?:termin(?:em|ie|u)? (?:platnosci|zaplaty|wplaty|skladania|uplywa)|ostateczny termin|w terminie do"#
        + #"|najpozniej (?:do|w)|(?:platne|platnosc|zaplac|zaplacic|zaplate|zaplaty|oplac|oplacic|oplate|wplate|wplaty|wplac|uregulowac)\b[^.\n]{0,30}? do"#
        + #"|(?:platne|platnosc|zahlbar|payable|payment) (?:w ciagu|innerhalb von|within|in)"#
        + #"|zahlungsziel|zahlungsfrist|falligkeit|falligkeitsdatum|fallig|zahlbar bis|spatestens|frist|bis zum"#
        + #"|due date|due by|due on|due(?! to\b)|payable by|pay by|no later than|deadline|respond by|reply by)\b"#
        + #"[^\d\n]{0,24}?\s{0,4}[^\d\n]{0,12}?\b("# + date + ")")
    private static let weak = compile(
        #"\b(?:do|przed|by|until|before|bis|vor)(?: dnia| konca| the| end of| zum| next| nastepnego| nastepnej| dem)? ("# + date + ")")

    private static let second = compile(#"^ ?(?:to|na|auf) ("# + date + ")")
    private static let spanStart = #"(?:\b(?:od|from|von|vom|ab) (?:"# + date + #")[^.\n]{0,12}|\b(?:"# + dayWords + #")\s*)$"#
    private static let away = #"\b(?:urlop\w*|holidays?|vacation|on leave|out of (?:the )?office|nieobecn\w*|abwesend|erreichbar|godz|godzinach|czynne|opening hours|offnungszeiten)\b"#

    /// The end of a span, "Monday to Friday", or the day somebody is back: no deadline of anybody.
    private static func isSpan(_ folded: String, _ match: Range<String.Index>) -> Bool {
        let ends: (Character) -> Bool = { ".!?\n".contains($0) }
        let before = folded[..<match.lowerBound].suffix(80), after = folded[match.upperBound...].prefix(80)
        let head = before.lastIndex(where: ends).map { before[before.index(after: $0)...] } ?? before
        let sentence = head + folded[match] + after.prefix { !ends($0) }
        return before.range(of: spanStart, options: .regularExpression) != nil || sentence.range(of: away, options: .regularExpression) != nil
    }

    private static let named = compile(#"\b("# + date + ")")
    /// "Dnia 12.11.2026 upływa termin zapłaty"
    private static let reversed = compile(
        #"\b("# + date + #")(?: ?r\.?)? (?:uplynie|uplywa|mija|minie|minal|uplynal) termin"#)

    /// "Your account will be disabled on January 25th", "konto zostanie usunięte za 30 dni"
    private static let ending = compile(
        #"\b(?:will be|is going to be|zostanie|zostana|wird|werden)\b[^.\n]{0,40}?\b(?:disabled|deleted|removed|suspended|closed|deactivated|cancelled|canceled"#
        + #"|usuniet[aeyio]|zablokowan[aeyio]|dezaktywowan[aeyio]|zawieszon[aeyio]|geloscht|gesperrt|deaktiviert)\b[^\d\n]{0,40}?\b("# + date + ")")
    /// German and Polish put the day before the verb: "wird am 14.01. gesperrt".
    private static let endingLate = compile(
        #"\b(?:wird|werden|zostanie|zostana)\b[^\d\n]{0,30}?\b("# + date
        + #")[^\n]{0,20}?\b(?:geloscht|gesperrt|deaktiviert|geschlossen|usuniet[aeyio]|zablokowan[aeyio]|dezaktywowan[aeyio]|zawieszon[aeyio])\b"#)
    /// A policy, a domain or a card. An offer runs out too, and that is nobody's deadline.
    private static let expiry = compile(
        #"\b(?:expires?|expiring|will expire|wygasa|wygasnie|(?:s?traci|straca) waznosc|konczy sie|uplywa waznosc|lauft|ablauft)\b[^\d\n]{0,24}?\b("# + date + ")")
    private static let offers = #"\b(?:ofert\w*|promocj\w*|rabat\w*|znizk\w*|wyprzedaz\w*|kod|kupon\w*|konkurs\w*|offers?|sale|discount|coupon|deals?|code|trial|angebot\w*|aktion|gutschein\w*)\b"#

    private static func expiring(_ folded: String, from today: Date, calendar: Calendar) -> [Date] {
        expiry.matches(in: folded, range: NSRange(folded.startIndex..., in: folded)).prefix(8).compactMap { match in
            guard let whole = Range(match.range, in: folded), let range = Range(match.range(at: 1), in: folded) else { return nil }
            let start = folded.index(whole.lowerBound, offsetBy: -80, limitedBy: folded.startIndex) ?? folded.startIndex
            guard folded[start..<whole.upperBound].range(of: offers, options: .regularExpression) == nil else { return nil }
            return day(String(folded[range]), from: today, near: true, calendar: calendar)
        }
    }

    private static let failed = #"\b(?:payment|charge|platnosc|zahlung)\b.{0,60}\b(?:unsuccessful|failed|declined|nie powiodla|odrzucona|nieudana|fehlgeschlagen)\b|\bnieudana platnosc\b"#
    private static let demands = ["wezwanie do zaplaty", "wezwanie do uregulowania", "przypomnienie o platnosci", "mahnung",
                                  "zahlungserinnerung", "letzte zahlungs", "payment overdue", "past due", "overdue invoice",
                                  "final notice", "payment reminder"]

    /// A demand for money gives its own day when it names none: it was due already.
    static func demand(subject: String, text: String, sent: Date, calendar: Calendar = .current) -> DueDate? {
        let subject = Folding.fold(subject)
        guard demands.contains(where: subject.contains) || subject.range(of: failed, options: .regularExpression) != nil else { return nil }
        // "€180.00 payment to …": in a subject like this any sum is the one meant.
        return DueDate(day: calendar.startOfDay(for: sent), amount: amount(Folding.fold(String(text.prefix(12_000)))) ?? amount("total " + subject))
    }

    private static let money = #"(?:\d{1,3}(?:[ .,]\d{3})+|\d+)(?:[.,]\d{2})?"#
    private static let amounts = compile(
        #"\b(?:do zaplaty|kwota|kwote|naleznosc|naleznosci|razem|suma|zu zahlen|rechnungsbetrag|gesamtbetrag|betrag|amount due|amount|total|balance)\b"#
        + #"[^\d€$£]{0,30}?(?:([€$£]) ?("# + money + #")(?!\d)|("# + money + #") ?(zl|pln|eur|euro|€|usd|\$|chf|gbp|£)(?![a-z]))"#)

    /// For the benchmark.
    static var expressions: [(String, NSRegularExpression)] {
        [("strong", strong), ("weak", weak), ("reversed", reversed), ("ending", ending), ("endingLate", endingLate), ("expiry", expiry), ("amounts", amounts)]
    }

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
    /// Whole words: "Okazało się" is no "ok".
    private static let thanks = #"^(?:dziek\w*|thanks?|thank you|thx|danke\w*|vielen dank|super|ok|okay|okej|jasne|perfect|great|pozdrawiam|swietnie|alles klar|sounds good|got it|potwierdzam|received)\b"#
    /// What follows such a beginning when the matter is not closed after all.
    private static let objections = #"\b(?:ale|jednak|tylko|niestety|brakuj\w*|brak|but|however|although|unfortunately|missing|wrong|send me|aber|jedoch|leider|fehlt|nie (?!ma (?:problemu|sprawy|za co)|trzeba)|not (?!a problem)|doesn't|don't|can't|przesl\w*|przyslij\w*|wyslij\w*|popraw\w*)"#

    /// Only what the sender wrote, folded, without links: their "?" asks nothing.
    static func own(_ text: String) -> String {
        let folded = Folding.fold(String((Quotes.splitText(text) ?? text).prefix(12_000)))
            return folded.contains("http") ? folded.replacingOccurrences(of: #"https?://\S+"#, with: "", options: .regularExpression) : folded
    }

    /// What still wants something; "let me know if…" closes many a settled matter.
    private static let requests = ["could you", "can you", "would you", "please confirm", "please send", "please provide", "please review",
                                   "needs your", "need your", "prosze o", "prosimy o", "potrzebuje", "czekam na", "czekamy na",
                                   "bitte um", "bitte senden", "wir benotigen"]
    /// "Paid": then the day it was due is over too.
    static func done(_ own: String) -> Bool {
        own.range(of: #"\b(?:zaplacon\w*|oplacon\w*|zaplacil\w*|przelan\w*|przelalem|przelalam|paid|bezahlt|uberwiesen|done|zrobione|erledigt|zalatwion\w*)\b"#, options: .regularExpression) != nil
    }

    private static let settledStems = Stems("no further|no additional|no action|nothing|has been resolved|has been closed|zweryfikowan|pozytywnie|sprawa|nie wymaga|nie musi|kein handlungs|ist erledigt|ist abgeschlossen|ist damit")

    /// "No further action is needed": an answer that ends the matter.
    static func settled(_ own: String) -> Bool {
        settledStems.begin(in: own) && !own.contains("?") && !requests.contains(where: own.contains) && own.range(of: #"\bno (?:further |additional )?actions? (?:is |are )?(?:needed|required|necessary)|\bnothing (?:else )?(?:you need|needed|for you) |\bhas been (?:resolved|closed)\b|\bzweryfikowan\w+ pozytywnie|\bpozytywnie zweryfikowan|\bsprawa zostala (?:zamknieta|zakonczona|rozwiazana)|\bnie (?:wymaga|wymagaja) (?:dalszych |dodatkowych )?dzialan|\bnie musi(?:sz| pan| pani) nic|\bkein handlungsbedarf|\bist (?:damit )?(?:erledigt|abgeschlossen)"#,
                                          options: .regularExpression) != nil
    }

    static func asks(_ own: String) -> Bool { own.contains("?") || phrases.contains(where: own.contains) }

    /// "Thanks, got it": nothing to answer.
    static func closes(_ own: String) -> Bool {
        let text = own.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.count <= 160 && !asks(text)
            && text.range(of: thanks, options: .regularExpression) != nil && text.range(of: objections, options: .regularExpression) == nil
    }
}

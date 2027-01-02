import Foundation

/// What the owner said they would do, in their own words.
struct Promise: Equatable {
    /// The sentence, cut to a line.
    var words: String
    var due: DueDate?
}

extension Promise {
    private static let said = [
        #"(?<!\bnie )\b(?:wysle|wyslemy|przesle|przeslemy|podesle|podeslemy|odesle|dosle|dam znac|damy znac|odezwe sie|wroce (?:do|z)|sprawdze|sprawdzimy|przygotuje|przygotujemy|zrobie|wrzuce|dorzuce|ogarne|dopytam|potwierdze|zadzwonie|umowie|poprawie)\b"#,
        #"\b(?:i'll|i will|i am going to|i'm going to|we'll|we will) (?!not\b|never\b)(?:\w+ ){0,2}?(?:send|check|get back|come back|follow up|prepare|share|look|let you know|confirm|update|fix|write|ping|schedule|dig|test|call|forward|provide|add)\b"#,
        #"\blet me (?:check|look|dig|get back|ask|confirm)\b"#,
        #"\b(?:ich|wir) (?:\w+ ){0,3}?(?:sende|senden|schicke|schicken|melde|melden|prufe|prufen|kummere|leite|bereite|rufe)\b(?! nicht)"#,
        #"\bmelde mich\b"#,
    ].joined(separator: "|")
    /// An offer binds nobody: "if you like, I will send it".
    private static let conditional = #"\b(?:jesli|jezeli|gdyby|gdybys|if|unless|falls|wenn)\b"#

    /// "… let me know if you need more" puts no condition on what was said before it.
    private static let courtesy = #"\b(?:let me know|daj(?:cie)? znac|sag(?:en sie)? bescheid|melden sie sich)\b.*$"#

    private static let stems = Stems("wysl|przesl|podes|odes|dosl|dam znac|damy znac|odezwe|wroce|sprawdz|przygotuj|zrobie|wrzuce|dorzuce|ogarne|dopytam|potwierdze|zadzwonie|umowie|poprawie|i'll|i\u{2019}ll|we'll|we\u{2019}ll|i will|we will|i am going|i'm going|i\u{2019}m going|let me|ich |wir |melde mich")

    /// Whether it is worth looking; `own` is folded.
    static func may(_ own: String) -> Bool { stems.begin(in: own) }

    /// `text` is what the owner wrote, without the quote.
    static func find(in text: String, sent: Date, calendar: Calendar = .current) -> Promise? {
        let own = (Quotes.splitText(text) ?? text).prefix(12_000)
        for sentence in own.split(whereSeparator: { ".!?\n\r".contains($0) }) where sentence.contains(where: \.isLetter) {
            let folded = Folding.fold(String(sentence)).replacingOccurrences(of: "\u{2019}", with: "'")
            guard folded.range(of: said, options: .regularExpression) != nil,
                  folded.replacingOccurrences(of: courtesy, with: "", options: .regularExpression)
                    .range(of: conditional, options: .regularExpression) == nil else { continue }
            let line = sentence.trimmingCharacters(in: .whitespaces)
            // A date has dots of its own, so it is looked for from the sentence on.
            var after = String(own[sentence.startIndex...].prefix { $0 != "\n" }.prefix(200))
            // The next sentence speaks of something else; after a number a dot belongs to the date.
            if let end = after.range(of: #"(?<!\d)[.!?]\s+(?=\p{Lu})"#, options: .regularExpression) { after = String(after[..<end.lowerBound]) }
            let due = DueDate.find(in: String(sentence), sent: sent, person: true, calendar: calendar)
                ?? DueDate.mentioned(in: after, sent: sent, calendar: calendar)
            return Promise(words: line.count > 80 ? line.prefix(79) + "…" : line, due: due)
        }
        return nil
    }
}

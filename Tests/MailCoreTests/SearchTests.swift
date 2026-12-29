import Foundation
import Testing
@testable import MailCore

struct SearchQueryTests {
    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Warsaw")!
        return calendar
    }
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func parse(_ text: String) -> SearchQuery { SearchQuery(text, now: now, calendar: calendar) }
    func kinds(_ text: String) -> [SearchQuery.Kind] { parse(text).terms.map(\.kind) }

    @Test func operatorsAndPlainText() {
        #expect(kinds("FROM:Ala subject:\"Żółta łódź\"") == [.person(role: .from, words: ["ala"]), .subject(["zolta", "lodz"])])
        #expect(kinds("\"dwa slowa\" a-b") == [.text(["dwa", "slowa"], phrase: true), .text(["a", "b"], phrase: false)])
        #expect(kinds("\u{201E}smart quotes\u{201D}") == [.text(["smart", "quotes"], phrase: true)])
        #expect(kinds("to:me has:attachment") == [.me(role: .to), .attachment])
        #expect(parse("-from:ala -x a").terms.map(\.negated) == [true, true, false])
        #expect(parse("is:read").terms.map(\.negated) == [true])
    }

    @Test func whatIsNotAnOperatorIsText() {
        #expect(kinds("foo:bar") == [.text(["foo", "bar"], phrase: false)])
        #expect(kinds("has:drive") == [.text(["has", "drive"], phrase: false)])
        #expect(kinds("before:wczoraj") == [.text(["before", "wczoraj"], phrase: false)])
        #expect(kinds("before:2025/02/31") == [.text(["before", "2025", "02", "31"], phrase: false)])
        #expect(kinds("\"unclosed") == [.text(["unclosed"], phrase: false)])
        #expect(parse("from:").isEmpty && parse("!!! - \"\"").isEmpty)
    }

    @Test func scopeAndDates() {
        #expect(parse("in:spam x").scope == .spam && parse("in:anywhere").scope == .anywhere)
        #expect(parse("-in:trash x").scope == .live)
        #expect(!parse("in:trash").isEmpty)
        let start = calendar.date(from: DateComponents(year: 2025, month: 3, day: 1))!.timeIntervalSince1970
        #expect(kinds("after:2025-03-01") == [.date(before: false, start)])
        #expect(parse("-after:2025/03/01 older_than:2d").gmail == "-after:\(Int(start)) older_than:2d")
        #expect(kinds("older_than:2d") == [.date(before: true, Double(1_800_000_000 - 2 * 86_400))])
        #expect(parse("from:ala  has:drive").gmail == "from:ala has:drive")
    }
}

struct StoreSearchTests {
    let store: MailStore

    init() throws {
        store = try MailStore()
        try store.addAccount(id: "me", email: "me@example.com")
        try store.saveLabels("me", [MailLabel(id: "L1", name: "Klienci/Umowy 2025", isSystem: false, kind: .label),
                                    MailLabel(id: "SPAM", name: "SPAM", isSystem: true, kind: .label)])
        func save(_ id: String, thread: String? = nil, subject: String, from: String, to: String = "me@example.com",
                  cc: String? = nil, labels: Set<String> = ["INBOX"], date: Int, body: String,
                  files: [(String, String)] = []) throws {
            var people: [ParticipantRole: [Address]] = [.from: Address.list(from: from), .to: Address.list(from: to)]
            if let cc { people[.cc] = Address.list(from: cc) }
            try store.save("me", Message(
                id: id, threadID: thread ?? id, date: Date(timeIntervalSince1970: Double(date)), subject: subject,
                labelIDs: labels, participants: people, bodyText: body,
                attachments: files.enumerated().map {
                    MailCore.Attachment(partID: "\($0.offset)", filename: $0.element.0, mimeType: "application/pdf",
                                        size: 1, attachmentID: nil, contentID: $0.element.1)
                }))
        }
        try save("ala", subject: "Faktura za łódź", from: "Ala Zielińska <ala@example.com>", labels: ["INBOX", "UNREAD", "L1"],
                 date: 1_700_000_000, body: "kwota do zapłaty", files: [("Faktura-Marzec.pdf", "")])
        try save("bob", subject: "Spotkanie", from: "Bob <bob@example.org>", cc: "Ala <ala@example.com>",
                 labels: ["INBOX", "STARRED"], date: 1_710_000_000, body: "article o kwocie", files: [("image.png", "cid1")])
        try save("sent", subject: "Re: plan", from: "me@example.com", to: "Bob <bob@example.org>", labels: ["SENT"],
                 date: 1_720_000_000, body: "wysyłam plan")
        try save("junk", subject: "Faktura pilna", from: "Spam <x@bad.example>", labels: ["SPAM"],
                 date: 1_730_000_000, body: "kwota")
        try save("binned", thread: "ala", subject: "Faktura stara", from: "Ala <ala@example.com>", labels: ["TRASH"],
                 date: 1_690_000_000, body: "kosz kwota")
        try save("gone", subject: "Faktura usunięta", from: "Ala <ala@example.com>", labels: ["TRASH"],
                 date: 1_680_000_000, body: "kosz")
    }

    func found(_ query: String, bins: Bool = true) throws -> [String] {
        try store.search(query, allowBins: bins).map(\.threadID)
    }

    @Test func operators() throws {
        for (query, expected) in [
            ("from:zielinska", ["ala"]), ("from:ala@example.com", ["ala"]), ("from:me", ["sent"]),
            ("to:bob", ["sent"]), ("to:me", ["bob", "ala"]), ("cc:ala", ["bob"]),
            ("subject:lodz", ["ala"]), ("subject:\"za łódź\"", ["ala"]), ("subject:kwota", []),
            ("label:klienci-umowy-2025", ["ala"]), ("label:\"Klienci/Umowy 2025\"", ["ala"]), ("label:nope", []),
            ("has:attachment", ["ala"]), ("filename:marzec", ["ala"]), ("filename:pdf", ["ala"]),
            ("is:unread", ["ala"]), ("is:read", ["sent", "bob"]), ("is:starred", ["bob"]),
            ("in:inbox", ["bob", "ala"]), ("in:sent", ["sent"]),
            ("before:2023-12-01", ["ala"]), ("after:2024/04/01", ["sent"]),
            ("older_than:1y newer_than:30y", ["sent", "bob", "ala"]), ("newer_than:1d", []),
            ("\"do zaplaty\"", ["ala"]), ("\"zapłaty do\"", []),
            ("kwo", ["bob", "ala"]), ("kwo -from:ala", ["bob"]), ("-art kwo", ["bob", "ala"]), ("-article kwo", ["ala"]),
            ("-in:inbox", ["sent"]), ("-label:klienci-umowy-2025 kwo", ["bob"]), ("-label:nope is:starred", ["bob"]),
            ("from:bob kwocie has:attachment", []), ("label:spam", []), ("label:trash", []),
        ] {
            #expect(try found(query) == expected, "\(query)")
        }
    }

    @Test func spamAndTrashOnlyWhenAsked() throws {
        #expect(try found("faktura") == ["ala"])
        #expect(try found("in:spam faktura") == ["junk"])
        #expect(try found("in:trash") == ["ala", "gone"])
        #expect(try found("in:trash from:ala kwota") == ["ala"])
        #expect(try found("in:anywhere faktura") == ["junk", "ala", "gone"])
        #expect(try store.search("in:anywhere faktura").count == 1)
        #expect(try found("in:spam", bins: false) == [] && found("in:trash faktura", bins: false) == [])
        #expect(try found("in:anywhere faktura", bins: false) == ["ala"])
        #expect(try found("label:spam", bins: false) == [])
    }

    @Test func hostileInputIsOnlyText() throws {
        for query in ["\"; DROP TABLE message; --", "from:'); DELETE FROM message --", "label:\" OR 1=1", "a\" OR \"b",
                      "NEAR(a b) AND *", "subject:* ^col: {x}", "\u{0D4E}\" x", "filename:% _", "-\"", "from:\"\""] {
            _ = try found(query)
        }
        #expect(try found("kwo").count == 2)
    }

    @Test func remoteHitsFollowTheScope() throws {
        let ids = ["me": ["ala", "junk", "gone", "missing"]]
        #expect(try store.hits(ids, for: "x").map(\.threadID) == ["ala"])
        #expect(try store.hits(ids, for: "in:spam").map(\.threadID) == ["junk"])
        #expect(try store.hits(ids, for: "in:trash").map(\.threadID) == ["gone"])
        #expect(try store.hits(ids, for: "in:anywhere").map(\.threadID) == ["junk", "ala", "gone"])
        try store.apply("me", messageIDs: ["ala"], add: ["TRASH"])
        #expect(try store.hits(ids, for: "x").isEmpty)
    }

    @Test func manyMatchesAndFewGiveTheSameRows() throws {
        for n in 0..<3200 {
            try store.save("me", Message(id: "n\(n)", threadID: "n\(n)", date: Date(timeIntervalSince1970: Double(n)),
                                         subject: "hurt \(n)", labelIDs: ["INBOX"],
                                         participants: [.from: [Address(email: "h@example.com")]]))
        }
        #expect(try found("hurt").first == "n3199" && found("hurt").count == 50)
        #expect(try found("from:h@example.com in:inbox").first == "n3199")
        #expect(try found("hurt 17").first == "n1799")
    }
}

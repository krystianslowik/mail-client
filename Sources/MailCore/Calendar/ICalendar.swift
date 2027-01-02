import Foundation

/// A moment as a calendar part states it.
public enum CalendarTime: Equatable, Sendable {
    /// A whole day: year, month, day.
    case day(DateComponents)
    case instant(Date)
    /// A clock time whose zone is unknown (its name is kept) or that has none (empty name).
    case wall(DateComponents, zone: String)
}

public struct Recurrence: Equatable, Sendable {
    public enum Frequency: String, Sendable { case daily, weekly, monthly, yearly }
    public var frequency: Frequency
    public var interval = 1
    /// 1 is Sunday, as in `Calendar`.
    public var weekdays: [Int] = []
    public var count: Int?
    public var until: DateComponents?

    public init(frequency: Frequency, interval: Int = 1, weekdays: [Int] = [], count: Int? = nil,
                until: DateComponents? = nil) {
        self.frequency = frequency
        self.interval = interval
        self.weekdays = weekdays
        self.count = count
        self.until = until
    }
}

public struct CalendarPerson: Equatable, Sendable {
    public var name: String
    public var email: String
    /// ACCEPTED, DECLINED, TENTATIVE, NEEDS-ACTION or empty.
    public var status: String

    public var shown: String { Address.shown(name, email) }
}

/// The one event a mail is about.
public struct CalendarEvent: Equatable, Sendable {
    public var method = ""
    public var title = ""
    public var location = ""
    /// The organizer's own text about the event, as plain lines.
    public var note = ""
    public var start: CalendarTime
    public var end: CalendarTime?
    public var repeats = false
    /// Nil for a repeating event whose rule is too unusual to put into words.
    public var recurrence: Recurrence?
    /// The part is about one occurrence of a series.
    public var oneOccurrence = false
    public var organizer: CalendarPerson?
    public var attendees: [CalendarPerson] = []
    public var attendeeCount = 0
    public var sequence = 0
    public var cancelled = false
    public var meeting: URL?
    /// Names the event across the mails about it.
    public var uid = ""
    /// Which occurrence of a series the part is about: the time it had before any change.
    public var recurrenceID: CalendarTime?
    /// DTSTAMP, when the part was made.
    public var stamp: Date?
    /// What a guest wrote along with an answer.
    public var comment = ""
}

/// A small reader for the text/calendar part of a mail (RFC 5545). Everything in it is untrusted:
/// sizes are capped, and text loses control and direction characters.
public enum ICalendar {
    public static let sizeLimit = 256 * 1024
    static let lineLimit = 5_000
    static let guestLimit = 2_000
    static let textLimit = 300

    public static func parse(_ data: Data) -> CalendarEvent? {
        guard data.count <= sizeLimit else { return nil }
        var method = ""
        var stack: [String] = []
        var events: [[Line]] = []
        for raw in lines(data).prefix(lineLimit) {
            guard let line = Line(raw) else { continue }
            switch line.name {
            case "BEGIN":
                stack.append(line.value.uppercased())
                if stack.last == "VEVENT" { events.append([]) }
                if stack.count > 8 { return nil }
            case "END":
                if !stack.isEmpty { stack.removeLast() }
            case "METHOD" where stack == ["VCALENDAR"]:
                method = line.value.uppercased()
            default:
                // Only the event's own lines: an alarm or a zone has lines of the same names.
                if stack.last == "VEVENT", !events.isEmpty { events[events.count - 1].append(line) }
            }
        }
        // The series stands for itself before any one changed occurrence of it.
        guard let lines = events.first(where: { !$0.contains { $0.name == "RECURRENCE-ID" } }) ?? events.first
        else { return nil }
        return event(lines, method: method)
    }

    private static func event(_ lines: [Line], method: String) -> CalendarEvent? {
        func first(_ name: String) -> Line? { lines.first { $0.name == name } }
        guard let start = first("DTSTART").flatMap(time) else { return nil }
        var event = CalendarEvent(start: start)
        event.method = String(method.prefix(20))
        event.title = clean(first("SUMMARY")?.value ?? "")
        event.location = clean(first("LOCATION")?.value ?? "")
        event.note = note(first("DESCRIPTION")?.value ?? "")
        event.end = first("DTEND").flatMap(time) ?? first("DURATION").flatMap { later(start, by: $0.value) }
        event.oneOccurrence = first("RECURRENCE-ID") != nil
        // Kept whole or not at all: a cut one could name another event.
        if let uid = first("UID")?.value, uid.utf8.count <= 1_000 { event.uid = uid }
        event.recurrenceID = first("RECURRENCE-ID").flatMap(time)
        if case .instant(let date) = first("DTSTAMP").flatMap(time) { event.stamp = date }
        let answer = first("ATTENDEE")?.parameters["X-RESPONSE-COMMENT"] ?? ""
        let comment = clean(first("COMMENT")?.value ?? "")
        event.comment = comment.isEmpty ? clean(answer) : comment
        if let rule = first("RRULE") {
            event.repeats = true
            event.recurrence = recurrence(rule.value)
        } else if first("RDATE") != nil {
            event.repeats = true
        }
        event.organizer = first("ORGANIZER").flatMap(person)
        let guests = lines.filter { $0.name == "ATTENDEE" }
        event.attendeeCount = guests.count
        event.attendees = guests.prefix(guestLimit).compactMap(person)
        event.sequence = first("SEQUENCE").flatMap { Int($0.value) } ?? 0
        event.cancelled = method == "CANCEL" || first("STATUS")?.value.uppercased() == "CANCELLED"
        for name in ["X-GOOGLE-CONFERENCE", "LOCATION", "URL", "DESCRIPTION"] {
            if let url = first(name).flatMap({ meetingLink(in: unescape($0.value)) }) {
                event.meeting = url
                break
            }
        }
        return event
    }

    // MARK: Lines

    /// Folded lines are joined while still bytes: a fold may cut a character in two.
    private static func lines(_ data: Data) -> [String] {
        var lines: [[UInt8]] = [[]]
        var index = data.startIndex
        while index < data.endIndex {
            let byte = data[index]
            index = data.index(after: index)
            if byte == 13 { continue }
            guard byte == 10 else { lines[lines.count - 1].append(byte); continue }
            if index < data.endIndex, data[index] == 32 || data[index] == 9 {
                index = data.index(after: index)
            } else {
                if lines.count > lineLimit { break }
                lines.append([])
            }
        }
        return lines.map { String(decoding: $0, as: UTF8.self) }
    }

    struct Line {
        var name: String
        var parameters: [String: String] = [:]
        var value: String

        /// NAME;KEY="a:b";KEY=c:value
        init?(_ text: String) {
            var pieces = [""]
            var quoted = false
            var index = text.unicodeScalars.startIndex
            let scalars = text.unicodeScalars
            while index < scalars.endIndex {
                let scalar = scalars[index]
                if scalar == "\"" { quoted.toggle() }
                if !quoted && scalar == ":" { break }
                if !quoted && scalar == ";" {
                    guard pieces.count < 20 else { return nil }
                    pieces.append("")
                } else {
                    pieces[pieces.count - 1].unicodeScalars.append(scalar)
                }
                index = scalars.index(after: index)
            }
            guard index < scalars.endIndex, !pieces[0].isEmpty else { return nil }
            name = pieces[0].uppercased()
            value = String(scalars[scalars.index(after: index)...])
            for piece in pieces.dropFirst() {
                guard let equals = piece.firstIndex(of: "=") else { continue }
                parameters[piece[..<equals].uppercased()] =
                    piece[piece.index(after: equals)...].trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            }
        }
    }

    private static func unescape(_ value: String) -> String {
        var result = String.UnicodeScalarView(), escaped = false
        for scalar in value.unicodeScalars {
            if escaped {
                result.append(scalar == "n" || scalar == "N" ? "\n" : scalar)
                escaped = false
            } else if scalar == "\\" {
                escaped = true
            } else {
                result.append(scalar)
            }
        }
        return String(result)
    }

    /// One line of plain text: no control characters and nothing that reorders what is around it.
    static func clean(_ value: String) -> String {
        var result = String.UnicodeScalarView()
        for scalar in unescape(value).unicodeScalars.prefix(textLimit * 4) {
            switch scalar.value {
            case 9, 10: result.append(" ")
            case 0..<32, 127..<160, 0x061C, 0x200B, 0x200E, 0x200F, 0x2028...0x202E, 0x2060...0x2069, 0xFEFF: continue
            default: result.append(scalar)
            }
        }
        let text = String(result).trimmingCharacters(in: .whitespaces)
        return text.count > textLimit ? String(text.prefix(textLimit)) + "…" : text
    }

    static let noteLimit = 4_000

    /// The description without the block Google writes about its video call.
    private static func note(_ value: String) -> String {
        var text = unescape(String(value.prefix(noteLimit * 8)))
        // Google writes HTML here when the organizer formatted the text.
        if text.range(of: "<(br|p|a|b|i|u|ul|ol|li|div|span)\\b[^>]*>", options: [.regularExpression, .caseInsensitive]) != nil {
            text = HTMLText.plain(text)
        }
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        // Only between a pair of its marks: a lone one must not take the rest of the text with it.
        let marks = lines.indices.filter { lines[$0].hasPrefix("-::~") }
        for pair in stride(from: marks.count / 2 * 2 - 2, through: 0, by: -2) {
            lines.removeSubrange(marks[pair]...marks[pair + 1])
        }
        var result = String.UnicodeScalarView()
        for scalar in lines.joined(separator: "\n").unicodeScalars {
            switch scalar.value {
            case 10: result.append(scalar)
            case 9: result.append(" ")
            case 0..<32, 127..<160, 0x061C, 0x200B, 0x200E, 0x200F, 0x2028...0x202E, 0x2060...0x2069, 0xFEFF: continue
            default: result.append(scalar)
            }
        }
        let trimmed = String(result).trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count > noteLimit ? String(trimmed.prefix(noteLimit)) + "…" : trimmed
    }

    private static func person(_ line: Line) -> CalendarPerson? {
        var email = line.value
        if email.lowercased().hasPrefix("mailto:") { email = String(email.dropFirst(7)) }
        email = clean(email).lowercased()
        let name = clean(line.parameters["CN"] ?? "")
        guard email.contains("@") || !name.isEmpty else { return nil }
        return CalendarPerson(name: name, email: email, status: (line.parameters["PARTSTAT"] ?? "").uppercased())
    }

    // MARK: Time

    private static func time(_ line: Line) -> CalendarTime? {
        time(line.value, zone: line.parameters["TZID"])
    }

    /// 20260114, 20260114T100000 or 20260114T090000Z.
    static func time(_ value: String, zone name: String?) -> CalendarTime? {
        let bytes = Array(value.utf8)
        func number(_ from: Int, _ length: Int) -> Int? {
            guard bytes.count >= from + length else { return nil }
            var result = 0
            for byte in bytes[from..<from + length] {
                guard byte >= 48 && byte <= 57 else { return nil }
                result = result * 10 + Int(byte - 48)
            }
            return result
        }
        guard let year = number(0, 4), let month = number(4, 2), let day = number(6, 2),
              year >= 1900, (1...12).contains(month), (1...31).contains(day) else { return nil }
        var parts = DateComponents(year: year, month: month, day: day)
        if bytes.count == 8 { return .day(parts) }
        guard bytes.count >= 15, bytes[8] == UInt8(ascii: "T"),
              let hour = number(9, 2), let minute = number(11, 2), let second = number(13, 2),
              hour < 24, minute < 60, second <= 60 else { return nil }
        (parts.hour, parts.minute, parts.second) = (hour, minute, second)
        let utc = bytes.count == 16 && bytes[15] == UInt8(ascii: "Z")
        guard utc || bytes.count == 15 else { return nil }
        let zone = utc ? TimeZone(secondsFromGMT: 0) : name.flatMap(timeZone)
        guard let zone else { return .wall(parts, zone: clean(name ?? "")) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.date(from: parts).map { .instant($0) }
    }

    /// Outlook names zones its own way.
    private static let windowsZones = [
        "Central European Standard Time": "Europe/Warsaw", "Central Europe Standard Time": "Europe/Budapest",
        "W. Europe Standard Time": "Europe/Berlin", "Romance Standard Time": "Europe/Paris",
        "GMT Standard Time": "Europe/London", "E. Europe Standard Time": "Europe/Chisinau",
        "GTB Standard Time": "Europe/Bucharest", "FLE Standard Time": "Europe/Kyiv",
        "Turkey Standard Time": "Europe/Istanbul", "Israel Standard Time": "Asia/Jerusalem",
        "India Standard Time": "Asia/Kolkata", "China Standard Time": "Asia/Shanghai",
        "Tokyo Standard Time": "Asia/Tokyo", "AUS Eastern Standard Time": "Australia/Sydney",
        "Eastern Standard Time": "America/New_York", "Central Standard Time": "America/Chicago",
        "Mountain Standard Time": "America/Denver", "Pacific Standard Time": "America/Los_Angeles",
        "UTC": "GMT",
    ]

    private static func timeZone(_ name: String) -> TimeZone? {
        TimeZone(identifier: windowsZones[name] ?? name)
    }

    /// P1D, PT45M, P1DT2H.
    private static func later(_ start: CalendarTime, by duration: String) -> CalendarTime? {
        var seconds = 0, number = 0
        for character in duration.uppercased().prefix(30) {
            if let digit = character.wholeNumberValue, digit < 10 {
                number = min(number * 10 + digit, 100_000)
                continue
            }
            switch character {
            case "W": seconds += number * 604_800
            case "D": seconds += number * 86_400
            case "H": seconds += number * 3_600
            case "M": seconds += number * 60
            case "S": seconds += number
            case "P", "T", "+": break
            default: return nil
            }
            number = 0
        }
        guard seconds > 0 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        func moved(_ parts: DateComponents, _ keep: Set<Calendar.Component>) -> DateComponents? {
            calendar.date(from: parts).map { calendar.dateComponents(keep, from: $0 + Double(seconds)) }
        }
        switch start {
        case .instant(let date): return .instant(date + Double(seconds))
        case .day(let parts): return moved(parts, [.year, .month, .day]).map { .day($0) }
        case .wall(let parts, let zone):
            return moved(parts, [.year, .month, .day, .hour, .minute, .second]).map { .wall($0, zone: zone) }
        }
    }

    // MARK: Repetition

    /// Only what can be said truthfully; anything else is nil.
    static func recurrence(_ rule: String) -> Recurrence? {
        var values: [String: String] = [:]
        for pair in rule.prefix(500).split(separator: ";") {
            let halves = pair.split(separator: "=", maxSplits: 1)
            if halves.count == 2 { values[halves[0].uppercased()] = halves[1].uppercased() }
        }
        guard Set(values.keys).isSubset(of: ["FREQ", "INTERVAL", "BYDAY", "COUNT", "UNTIL", "WKST"]),
              let frequency = Recurrence.Frequency(rawValue: values["FREQ"]?.lowercased() ?? "") else { return nil }
        var result = Recurrence(frequency: frequency)
        if let text = values["INTERVAL"] {
            guard let interval = Int(text), (1...999).contains(interval) else { return nil }
            result.interval = interval
        }
        if let days = values["BYDAY"] {
            // "2TU" is the second Tuesday, which the words below cannot say.
            guard frequency == .weekly || frequency == .daily else { return nil }
            let names = ["SU", "MO", "TU", "WE", "TH", "FR", "SA"]
            for day in days.split(separator: ",") {
                guard let number = names.firstIndex(of: String(day)) else { return nil }
                if !result.weekdays.contains(number + 1) { result.weekdays.append(number + 1) }
            }
        }
        if let text = values["COUNT"] {
            guard let count = Int(text), (1...9999).contains(count) else { return nil }
            result.count = count
        }
        if let until = values["UNTIL"] {
            switch time(until, zone: nil) {
            case .day(let parts), .wall(let parts, _): result.until = parts
            case .instant(let date):
                result.until = Calendar.current.dateComponents([.year, .month, .day], from: date)
            case nil: return nil
            }
        }
        return result
    }

    // MARK: Links

    /// The first link to a known meeting service.
    static func meetingLink(in text: String) -> URL? {
        let text = String(text.prefix(20_000))
        var rest = Substring(text)
        for _ in 0..<50 {
            guard let found = rest.range(of: "https://", options: .caseInsensitive) else { return nil }
            let link = rest[found.lowerBound...].prefix(500)
                .prefix { !$0.isWhitespace && !"<>\"'".contains($0) }
            rest = rest[found.upperBound...]
            if let url = URL(string: String(link)), isMeeting(url) { return url }
        }
        return nil
    }

    public static func isMeeting(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil, url.port == nil,
              let host = url.host?.lowercased() else { return false }
        // Meet also has paths that lead elsewhere; only a meeting's own are taken.
        if host == "meet.google.com" {
            return url.path.range(of: "^/([a-z]{3}-[a-z]{4}-[a-z]{3}|lookup/[A-Za-z0-9_-]+)$",
                                  options: .regularExpression) != nil
        }
        return ["teams.microsoft.com", "teams.live.com", "zoom.us"].contains(host)
            || host.hasSuffix(".zoom.us")
    }
}

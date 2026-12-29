import Foundation

public enum InviteAnswer: Int, CaseIterable, Sendable {
    // Google's `rst` values.
    case yes = 1, no = 2, maybe = 3
}

/// Google's invitation mail carries its own Yes, No and Maybe links. Opening one is what answers in
/// Google Calendar: a mail to the organizer would not change the reader's own calendar for certain,
/// and the calendar API needs a permission this app does not ask for.
public enum ReplyLinks {
    private static let htmlLimit = 600_000

    public static func isReply(_ url: URL) -> Bool {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "https", parts.user == nil, parts.password == nil, parts.port == nil
        else { return false }
        switch parts.host?.lowercased() {
        case "calendar.google.com": break
        case "www.google.com": guard parts.path.hasPrefix("/calendar/") else { return false }
        default: return false
        }
        return value("action", parts) == "RESPOND" && answer(url) != nil
    }

    public static func answer(_ url: URL) -> InviteAnswer? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)
            .flatMap { value("rst", $0) }.flatMap(Int.init).flatMap(InviteAnswer.init)
    }

    private static func value(_ name: String, _ parts: URLComponents) -> String? {
        let found = parts.queryItems?.filter { $0.name == name } ?? []
        return found.count == 1 ? found[0].value : nil
    }

    /// The links a reader can trust to mean what the button says. Two different links for one answer
    /// leave that answer out.
    public static func find(in html: String) -> [InviteAnswer: URL] {
        guard html.utf8.count <= htmlLimit else { return [:] }
        var found: [InviteAnswer: Set<URL>] = [:]
        var rest = Substring(html)
        for _ in 0..<1_000 {
            guard let open = rest.range(of: "<a", options: .caseInsensitive) else { break }
            rest = rest[open.upperBound...]
            guard rest.first?.isWhitespace == true else { continue }
            let element = rest.prefix(3_000)
            guard let close = element.firstIndex(of: ">"),
                  let url = href(element[..<close]), isReply(url), let answer = answer(url) else { continue }
            let body = element[element.index(after: close)...]
            let end = body.range(of: "</a", options: .caseInsensitive)?.lowerBound ?? body.startIndex
            if let said = meaning(HTMLText.plain(String(body[..<end]))), said != answer { continue }
            found[answer, default: []].insert(url)
        }
        return found.compactMapValues { $0.count == 1 ? $0.first : nil }
    }

    private static func href(_ attributes: Substring) -> URL? {
        guard let found = attributes.range(of: #"(?i)(?<![-\w])href\s*=\s*["']"#, options: .regularExpression)
        else { return nil }
        let quote = attributes[attributes.index(before: found.upperBound)]
        let value = attributes[found.upperBound...]
        guard let end = value.firstIndex(of: quote), let url = URL(string: HTMLText.unescape(String(value[..<end])))
        else { return nil }
        // Gmail and others wrap links; what counts is where the wrapper leads.
        if url.host?.lowercased() == "www.google.com", url.path == "/url",
           let inner = URLComponents(url: url, resolvingAgainstBaseURL: false)?
               .queryItems?.first(where: { $0.name == "q" })?.value {
            return URL(string: inner)
        }
        return url
    }

    /// What a button's word promises, for the words known here.
    private static func meaning(_ text: String) -> InviteAnswer? {
        switch text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) {
        case "yes", "tak": .yes
        case "no", "nie": .no
        case "maybe", "może": .maybe
        default: nil
        }
    }
}

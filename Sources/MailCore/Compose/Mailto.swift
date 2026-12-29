import Foundation

/// A mailto: link (RFC 6068). It comes from a mail or another app, so only these five fields are
/// read; anything else, attachments above all, is dropped.
public struct Mailto: Sendable, Equatable {
    public var to: [Address] = []
    public var cc: [Address] = []
    public var bcc: [Address] = []
    public var subject = ""
    public var body = ""

    private static let limit = 100_000
    private static let recipients = 100

    public init?(_ url: URL) {
        let text = url.absoluteString
        guard text.utf8.count <= Self.limit, text.lowercased().hasPrefix("mailto:") else { return nil }
        let rest = text.dropFirst("mailto:".count).prefix { $0 != "#" }
        let parts = rest.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)

        // Split first and decode after, so an encoded separator stays part of its value.
        func decoded(_ value: Substring) -> String { value.removingPercentEncoding ?? String(value) }
        func addresses(_ value: Substring) -> [Address] {
            // One by one, so a stray quote in one address cannot swallow the next.
            value.split(separator: ",").flatMap { Address.list(from: Address.plainName(decoded($0))) }
        }

        to = addresses(parts.first ?? "")
        var hasSubject = false, hasBody = false
        for field in (parts.count > 1 ? parts[1] : "").split(separator: "&") {
            let pair = field.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard pair.count == 2 else { continue }
            switch decoded(pair[0]).lowercased() {
            case "to": to += addresses(pair[1])
            case "cc": cc += addresses(pair[1])
            case "bcc": bcc += addresses(pair[1])
            case "subject" where !hasSubject:
                subject = Address.plainName(decoded(pair[1]))
                hasSubject = true
            case "body" where !hasBody:
                let lines = decoded(pair[1]).replacingOccurrences(of: "\r\n", with: "\n")
                    .replacingOccurrences(of: "\r", with: "\n")
                body = String(String.UnicodeScalarView(lines.unicodeScalars.filter {
                    $0 == "\n" || $0 == "\t" || $0.properties.generalCategory != .control
                }))
                hasBody = true
            default: break
            }
        }
        to = Array(to.prefix(Self.recipients))
        cc = Array(cc.prefix(Self.recipients))
        bcc = Array(bcc.prefix(Self.recipients))
    }
}

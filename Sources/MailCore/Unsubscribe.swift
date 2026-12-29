import Foundation

/// The ways out a list offers in List-Unsubscribe. The header is the sender's: only https to a
/// public name and mailto are taken.
public struct UnsubscribeLinks: Equatable, Sendable {
    public var web: URL?
    public var mail: URL?

    public init?(_ header: String) {
        var rest = Substring(header)
        while let open = rest.firstIndex(of: "<"), let close = rest[open...].firstIndex(of: ">") {
            // Long links are folded over lines.
            let text = rest[rest.index(after: open)..<close].filter { !$0.isWhitespace }
            rest = rest[rest.index(after: close)...]
            guard let url = URL(string: String(text)) else { continue }
            switch url.scheme?.lowercased() {
            case "https" where web == nil && Self.isPublic(url): web = url
            case "mailto" where mail == nil && Self.letter(url) != nil: mail = url
            default: break
            }
        }
        if web == nil && mail == nil { return nil }
    }

    /// Not this Mac and not an address on the local network.
    private static func isPublic(_ url: URL) -> Bool {
        guard url.user == nil, url.password == nil, var host = url.host?.lowercased() else { return false }
        if host.hasSuffix(".") { host.removeLast() }
        let last = host.split(separator: ".").last ?? ""
        return host.contains(".") && !host.contains(":") && last.contains(where: \.isLetter)
            && !["local", "localhost", "internal", "lan", "home"].contains(last) && !last.hasPrefix("0x")
    }

    /// What a mailto link asks to be written. Only the address, subject and text are taken.
    public static func letter(_ url: URL) -> (to: String, subject: String, body: String)? {
        let text = url.absoluteString.dropFirst("mailto:".count)
        let parts = text.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        func decoded(_ text: Substring) -> String { text.removingPercentEncoding ?? String(text) }
        func line(_ text: String) -> String { text.split(whereSeparator: \.isNewline).joined(separator: " ") }
        let to = decoded(parts[0])
        // One plain address: a list would write to people the reader did not choose.
        guard to.contains("@"), !to.contains(where: { $0.isWhitespace || ",;<>\"".contains($0) }) else { return nil }
        var subject = "", body = ""
        for item in parts.count > 1 ? parts[1].split(separator: "&") : [] {
            let pair = item.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard pair.count == 2 else { continue }
            switch pair[0].lowercased() {
            case "subject": subject = line(decoded(pair[1]))
            case "body": body = decoded(pair[1])
            default: break
            }
        }
        return (to, subject, body)
    }

    /// RFC 8058: the list takes a POST, with nothing of the reader's but the link itself.
    public static func oneClick(_ url: URL, transport: any HTTPTransport) async throws {
        guard url.scheme?.lowercased() == "https", isPublic(url) else { throw URLError(.unsupportedURL) }
        var request = HTTPRequest(method: "POST", url: url,
                                  headers: ["Content-Type": "application/x-www-form-urlencoded"],
                                  body: Data("List-Unsubscribe=One-Click".utf8))
        request.timeout = 20
        let response = try await transport.send(request)
        guard (200..<300).contains(response.status) else { throw URLError(.badServerResponse) }
    }

    /// Whether the List-Unsubscribe-Post header allows the POST.
    public static func allowsOneClick(_ header: String) -> Bool {
        header.filter { !$0.isWhitespace }.lowercased() == "list-unsubscribe=one-click"
    }
}

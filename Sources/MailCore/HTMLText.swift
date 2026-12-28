import Foundation

/// Mail HTML as plain text, keeping its lines. For search, previews and the text view.
/// Never a sanitiser: the result is only ever drawn as text.
public enum HTMLText {
    public static func plain(_ html: String) -> String {
        func replace(_ text: inout String, _ pattern: String, _ with: String) {
            text = text.replacingOccurrences(of: pattern, with: with, options: .regularExpression)
        }
        var text = html
        replace(&text, "(?s)<!--.*?-->", "")
        replace(&text, "(?is)<(script|style|head|title)\\b[^>]*>.*?</\\1\\s*>", " ")
        // Line breaks in the source mean nothing.
        replace(&text, "\\s+", " ")
        // An empty block with a break is a blank line; a break at the end of a block is nothing.
        replace(&text, "(?i)<(div|p)\\b[^>]*> ?<br[^>]*> ?</\\1>", "\u{2}")
        replace(&text, "(?i)<br[^>]*>(?= ?</(div|p|li)>)", "")
        replace(&text, "(?i)<br[^>]*>", "\n")
        replace(&text, "(?i)</p\\s*>", "\n\n")
        replace(&text, "(?i)<li\\b[^>]*>", "\u{1}• ")
        replace(&text, "(?i)</?(div|p|li|ul|ol|tr|table|blockquote|h[1-6]|pre|hr)\\b[^>]*>", "\u{1}")
        replace(&text, "(?i)</t[dh]>", " ")
        replace(&text, "<[^>]+>", "")
        replace(&text, "\u{1}( ?\u{1})*", "\n")
        replace(&text, "\u{2}", "\n")
        replace(&text, " *\n *", "\n")
        replace(&text, "\n{3,}", "\n\n")
        return unescape(text).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let entities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ",
        "ndash": "–", "mdash": "—", "hellip": "…", "bull": "•", "middot": "·",
        "lsquo": "‘", "rsquo": "’", "sbquo": "‚", "ldquo": "“", "rdquo": "”", "bdquo": "„",
        "laquo": "«", "raquo": "»", "copy": "©", "reg": "®", "trade": "™",
        "euro": "€", "pound": "£", "deg": "°", "times": "×", "shy": "", "zwnj": "", "zwj": "",
        "oacute": "ó", "Oacute": "Ó", "aogon": "ą", "Aogon": "Ą", "cacute": "ć", "Cacute": "Ć",
        "eogon": "ę", "Eogon": "Ę", "lstrok": "ł", "Lstrok": "Ł", "nacute": "ń", "Nacute": "Ń",
        "sacute": "ś", "Sacute": "Ś", "zacute": "ź", "Zacute": "Ź", "zdot": "ż", "Zdot": "Ż",
        "auml": "ä", "ouml": "ö", "uuml": "ü", "Auml": "Ä", "Ouml": "Ö", "Uuml": "Ü", "szlig": "ß",
        "eacute": "é", "egrave": "è", "agrave": "à", "ccedil": "ç", "aacute": "á", "iacute": "í",
    ]

    /// One pass, so "&amp;lt;" stays "&lt;". Unknown names are left as they are.
    public static func unescape(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var result = "", rest = Substring(text)
        while let start = rest.firstIndex(of: "&") {
            result += rest[..<start]
            rest = rest[start...]
            let body = rest.dropFirst().prefix(10)
            guard let end = body.firstIndex(of: ";") else { result += "&"; rest = rest.dropFirst(); continue }
            let name = String(body[..<end])
            var value = entities[name]
            if name.hasPrefix("#") {
                let hex = name.hasPrefix("#x") || name.hasPrefix("#X")
                value = UInt32(name.dropFirst(hex ? 2 : 1), radix: hex ? 16 : 10)
                    .flatMap(Unicode.Scalar.init).map { String(Character($0)) }
            }
            if let value {
                result += value
                rest = rest[rest.index(after: end)...]
            } else {
                result += "&"
                rest = rest.dropFirst()
            }
        }
        return result + rest
    }

    private static let plainTags: Set<String> = ["html", "head", "meta", "title", "body", "div", "p", "br", "span", "wbr"]
    private static let formatting = ["font-weight", "font-style", "font-size", "font-family", "text-decoration",
                                     "text-align", "color", "background", "border"]

    /// Whether drawing the mail as text would lose something. When unsure, it would.
    public static func isFormatted(_ html: String) -> Bool {
        let text = html.replacingOccurrences(of: "(?s)<!--.*?-->", with: "", options: .regularExpression).lowercased()
        var rest = Substring(text)
        while let start = rest.firstIndex(of: "<") {
            rest = rest[rest.index(after: start)...]
            guard let end = rest.firstIndex(of: ">") else { return true }
            let tag = rest[..<end]
            rest = rest[rest.index(after: end)...]
            if tag.hasPrefix("/") || tag.hasPrefix("!") { continue }
            let name = String(tag.prefix { $0.isLetter || $0.isNumber || $0 == ":" || $0 == "-" })
            if !plainTags.contains(name) { return true }
            let attributes = tag.dropFirst(name.count)
            if attributes.contains("bgcolor") || attributes.contains("align=") { return true }
            if attributes.contains("style=") && formatting.contains(where: attributes.contains) { return true }
        }
        return false
    }
}

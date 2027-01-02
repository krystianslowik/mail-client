import Foundation

/// Mail HTML as plain text, keeping its lines. For search, previews and the text view.
/// Never a sanitiser: the result is only ever drawn as text.
public enum HTMLText {
    public static func plain(_ html: String) -> String { plain(html, upTo: .max) }

    /// `upTo`: how much of the mail is looked at, where only its beginning matters.
    static func plain(_ html: String, upTo limit: Int) -> String {
        func replace(_ text: inout String, _ pattern: String, _ with: String) {
            text = text.replacingOccurrences(of: pattern, with: with, options: .regularExpression)
        }
        // Each of these stops at the next "<": a mail of nothing but opened tags must not take a minute.
        var (text, rest) = shown(html)
        if text.utf8.count > limit { (text, rest) = (String(text.prefix(limit)), "") }
        // Line breaks in the source mean nothing.
        replace(&text, "\\s+", " ")
        // An empty block with a break is a blank line; a break at the end of a block is nothing.
        replace(&text, "(?i)<(div|p)\\b[^<>]*> ?<br[^<>]*> ?</\\1>", "\u{2}")
        replace(&text, "(?i)<br[^<>]*>(?= ?</(div|p|li)>)", "")
        replace(&text, "(?i)<br[^<>]*>", "\n")
        replace(&text, "(?i)</p\\s*>", "\n\n")
        replace(&text, "(?i)<li\\b[^<>]*>", "\u{1}• ")
        replace(&text, "(?i)</?(div|p|li|ul|ol|tr|table|blockquote|h[1-6]|pre|hr)\\b[^<>]*>", "\u{1}")
        replace(&text, "(?i)</t[dh]>", " ")
        // What follows the last ">" holds no tag, so every "<" before it finds one.
        replace(&text, "<[^>]+>", "")
        replace(&rest, "\\s+", " ")
        text += rest
        replace(&text, "\u{1}( ?\u{1})*", "\n")
        replace(&text, "\u{2}", "\n")
        replace(&text, " *\n *", "\n")
        replace(&text, "\n{3,}", "\n\n")
        return unescape(text).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The mail without comments, styles, scripts and its head, and apart from it what follows the last tag.
    /// One pass forward: once a closing mark is missing it is not looked for again.
    static func shown(_ html: String, commentsOnly: Bool = false) -> (String, String) {
        let bytes = Array(html.utf8), count = bytes.count
        func lower(_ byte: UInt8) -> UInt8 { byte >= 65 && byte <= 90 ? byte + 32 : byte }
        func at(_ index: Int, _ word: [UInt8]) -> Bool {
            guard index + word.count <= count else { return false }
            for k in word.indices where lower(bytes[index + k]) != word[k] { return false }
            return true
        }
        func space(_ byte: UInt8) -> Bool { byte == 32 || byte >= 9 && byte <= 13 }
        let comment = Array("<!--".utf8), commentEnd = Array("-->".utf8)
        var hidden = (commentsOnly ? [] : ["script", "style", "head", "title"]).map {
            (open: Array("<\($0)".utf8), close: Array("</\($0)".utf8), missing: false)
        }
        var commentMissing = false
        var result: [UInt8] = []
        result.reserveCapacity(count)
        var index = 0
        scan: while index < count {
            guard bytes[index] == 60 else { result.append(bytes[index]); index += 1; continue }
            if !commentMissing, at(index, comment) {
                var end = index + 4
                while end < count, !at(end, commentEnd) { end += 1 }
                if end < count { index = end + 3; continue }
                commentMissing = true
            }
            for which in hidden.indices where !hidden[which].missing && at(index, hidden[which].open) {
                let after = index + hidden[which].open.count
                // "<header>" is no "<head>".
                guard after < count, !(lower(bytes[after]) >= 97 && lower(bytes[after]) <= 122), !(bytes[after] >= 48 && bytes[after] <= 57) else { break }
                var end = after
                while end < count, bytes[end] != 62 { end += 1 }
                while end < count {
                    if at(end, hidden[which].close) {
                        var close = end + hidden[which].close.count
                        while close < count, space(bytes[close]) { close += 1 }
                        if close < count, bytes[close] == 62 { result.append(32); index = close + 1; continue scan }
                    }
                    end += 1
                }
                hidden[which].missing = true
                break
            }
            result.append(60)
            index += 1
        }
        let cut = (result.lastIndex(of: 62) ?? -1) + 1
        return (String(decoding: result[..<cut], as: UTF8.self), String(decoding: result[cut...], as: UTF8.self))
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
    /// Styles that change nothing in a text view. Any other one counts as formatting.
    private static let harmlessStyles: Set<String> = ["word-wrap", "overflow-wrap", "word-break", "line-break",
                                                      "-webkit-line-break", "-webkit-nbsp-mode"]

    /// Whether drawing the mail as text would lose something. When unsure, it would.
    public static func isFormatted(_ html: String) -> Bool {
        let (body, tail) = shown(html, commentsOnly: true), text = (body + tail).lowercased()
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
            if attributes.range(of: "(^|\\s)hidden(\\s|=|/|$)", options: .regularExpression) != nil { return true }
            if attributes.contains("style") && !harmless(String(attributes)) { return true }
        }
        return false
    }

    /// Whether every quoted style attribute holds only harmless properties.
    private static func harmless(_ attributes: String) -> Bool {
        var rest = Substring(attributes)
        while let found = rest.range(of: "(^|\\s)style\\s*=\\s*", options: .regularExpression) {
            rest = rest[found.upperBound...]
            guard let quote = rest.first, quote == "\"" || quote == "'" else { return false }
            rest = rest.dropFirst()
            guard let end = rest.firstIndex(of: quote) else { return false }
            for declaration in rest[..<end].split(separator: ";") {
                let name = declaration.prefix { $0 != ":" }.trimmingCharacters(in: .whitespaces)
                if !name.isEmpty && !harmlessStyles.contains(name) { return false }
            }
            rest = rest[rest.index(after: end)...]
        }
        return true
    }
}

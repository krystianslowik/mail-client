import Foundation
import MailCore

/// Finds the history quoted under a mail, for showing only. Only a quote with nothing after it is
/// cut: answers written between or under quoted lines stay. Nil means there is nothing to hide.
public enum Quotes {
    public static func splitText(_ text: String) -> String? {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        // trailing[i]: from line i on there is only quoted or empty text.
        var trailing = [Bool](repeating: true, count: lines.count + 1)
        for i in lines.indices.reversed() {
            trailing[i] = trailing[i + 1] && (lines[i].isEmpty || lines[i].hasPrefix(">"))
        }
        for i in lines.indices {
            var cut: Int?
            if isSeparator(lines[i]) || isHeaderBlock(lines, i) {
                cut = i
                while cut! > 0, lines[cut! - 1].isEmpty || isRule(lines[cut! - 1]) { cut! -= 1 }
            } else if let start = attributionStart(lines, i) {
                let next = lines[(i + 1)...].firstIndex { !$0.isEmpty }
                if let next, lines[next].hasPrefix(">") ? trailing[next] : isStrict(lines[start]) { cut = start }
            } else if lines[i].hasPrefix(">") && trailing[i] {
                cut = i
            }
            guard let cut else { continue }
            let head = lines[..<cut]
            let own = head.prefix { $0 != "--" }
            guard own.contains(where: { !$0.isEmpty }) else { return nil }
            return text.split(separator: "\n", omittingEmptySubsequences: false)[..<cut].joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return nil
    }

    // MARK: Lines

    private static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func isSeparator(_ line: String) -> Bool {
        matches(line, "^-{2,} ?(original message|forwarded message|oryginalna wiadomość|wiadomość oryginalna|wiadomość przekazana|przekazana wiadomość) ?-*$")
            || matches(line, "^(begin forwarded message|początek przekazywanej wiadomości):$")
    }

    private static func isRule(_ line: String) -> Bool { matches(line, "^_{10,}$") }

    /// The header Outlook puts above what it quotes.
    private static func isHeaderBlock(_ lines: [String], _ i: Int) -> Bool {
        guard matches(lines[i], "^\\*?(from|od):") else { return false }
        let next = lines[(i + 1)..<min(i + 7, lines.count)]
        return next.contains { matches($0, "^\\*?(sent|date|wysłano|data):") }
            && next.contains { matches($0, "^\\*?(subject|temat):") }
    }

    /// "On …, X wrote:", which mail programs may wrap onto two lines. Returns its first line.
    private static func attributionStart(_ lines: [String], _ i: Int) -> Int? {
        guard matches(lines[i], "(wrote|napisał|napisała|napisał\\(a\\)|pisze)\\s?:$") else { return nil }
        if i > 0 && !isStrict(lines[i]) && isStrict(lines[i - 1]) { return i - 1 }
        return matches(lines[i], "\\d") || isStrict(lines[i]) ? i : nil
    }

    /// Certain enough to hide what follows even without ">" marks.
    private static func isStrict(_ line: String) -> Bool {
        matches(line, "^(on |w dniu |dnia |(pon|wt|śr|czw|pt|sob|niedz)\\.?, )") && matches(line, "\\d")
    }

    // MARK: HTML

    private struct Tag {
        var name: String
        var attributes: String
        var closing: Bool
        var range: Range<String.Index>
    }

    /// Text between block boundaries, and where its first boundary tag begins.
    private struct Line {
        var start: String.Index
        var text: String
        /// Where its words begin.
        var words: String.Index?
    }

    private static let blocks: Set<String> = ["div", "p", "br", "hr", "blockquote", "table", "tr", "li", "ul", "ol",
                                              "h1", "h2", "h3", "h4", "h5", "h6", "pre", "body"]

    public static func splitHTML(_ html: String) -> String? {
        let (tags, lines, last) = scan(html)
        var cuts: [String.Index] = []
        // Marks that begin the history: all that follows belongs to it.
        let texts = lines.map(\.text)
        for i in lines.indices where isSeparator(texts[i]) || isHeaderBlock(texts, i) {
            cuts.append(lines[i].start)
            break
        }
        if let tag = tags.first(where: { !$0.closing && matches($0.attributes, "\\bid\\s*=\\s*[\"']?(x_)?(divRplyFwdMsg|appendonsend)\\b") }) {
            cuts.append(tag.range.lowerBound)
        }
        // Elements that are a quote: only with nothing but space after them.
        for (i, tag) in tags.enumerated() where !tag.closing {
            let marked = matches(tag.attributes, "\\bclass\\s*=\\s*(\"[^\"]*|'[^']*)?(gmail_quote(?!_)|yahoo_quoted|protonmail_quote)")
                || (tag.name == "blockquote" && matches(tag.attributes, "\\btype\\s*=\\s*[\"']?cite"))
            // A bare blockquote may be an indent; the line above must say it is a quote.
            var attribution: String.Index?
            if marked || tag.name == "blockquote",
               let line = lines.lastIndex(where: { $0.words! < tag.range.lowerBound }),
               let first = attributionStart(Array(texts[...line]), line) {
                attribution = lines[first].start
            }
            guard marked || (tag.name == "blockquote" && attribution != nil) else { continue }
            guard end(of: i, in: tags, html) >= last else { continue }
            cuts.append(min(attribution ?? tag.range.lowerBound, tag.range.lowerBound))
            break
        }
        guard var cut = cuts.min() else { return nil }
        // The line Outlook draws above its header goes too.
        if let rule = tags.last(where: { $0.name == "hr" && $0.range.upperBound <= cut }),
           HTMLText.plain(String(html[rule.range.upperBound..<cut])).isEmpty {
            cut = rule.range.lowerBound
        }
        guard hasOwnContent(String(html[..<cut])) else { return nil }
        // Styles after the cut may dress what stays.
        let styles = html[cut...].ranges(of: /(?is)<style\b.*?<\/style\s*>/).map { String(html[$0]) }
        return String(html[..<cut]) + styles.joined()
    }

    /// Something besides a signature.
    private static func hasOwnContent(_ head: String) -> Bool {
        let tags = scan(head).tags
        var own = head
        if let i = tags.firstIndex(where: { !$0.closing && matches($0.attributes, "gmail_signature(?!_)") }) {
            own.removeSubrange(tags[i].range.lowerBound..<end(of: i, in: tags, head))
        }
        if own.range(of: "<img", options: .caseInsensitive) != nil { return true }
        let lines = HTMLText.plain(own).split(separator: "\n", omittingEmptySubsequences: false)
        return lines.prefix { $0.trimmingCharacters(in: .whitespaces) != "--" }
            .contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    /// Where the element opened by `tags[i]` ends; the end of the mail when it is never closed.
    private static func end(of i: Int, in tags: [Tag], _ html: String) -> String.Index {
        var depth = 0
        for tag in tags[i...] where tag.name == tags[i].name {
            depth += tag.closing ? -1 : 1
            if depth == 0 { return tag.range.upperBound }
        }
        return html.endIndex
    }

    /// `last` is where the last thing to see ends: a word or a picture.
    private static func scan(_ html: String) -> (tags: [Tag], lines: [Line], last: String.Index) {
        var tags: [Tag] = [], lines: [Line] = []
        var line = Line(start: html.startIndex, text: "")
        var index = html.startIndex, last = html.startIndex
        func text(_ part: Substring) {
            if line.words == nil && part.contains(where: { !$0.isWhitespace }) { line.words = part.startIndex }
            let plain = HTMLText.unescape(String(part)).replacingOccurrences(of: "\u{a0}", with: " ")
            if plain.contains(where: { !$0.isWhitespace }) { last = part.endIndex }
            line.text += plain
        }
        func finish(at next: String.Index) {
            line.text = line.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            // Empty blocks in a row are one boundary, at the first of them.
            guard !line.text.isEmpty, line.words != nil else { return line.words = nil }
            lines.append(line)
            line = Line(start: next, text: "")
        }
        while let open = html[index...].firstIndex(of: "<") {
            text(html[index..<open])
            if html[open...].hasPrefix("<!--") {
                index = html[open...].range(of: "-->")?.upperBound ?? html.endIndex
                continue
            }
            guard let close = html[open...].firstIndex(of: ">") else {
                index = open
                break
            }
            index = html.index(after: close)
            var inner = html[html.index(after: open)..<close]
            let closing = inner.first == "/"
            if closing { inner = inner.dropFirst() }
            let name = inner.prefix { $0.isLetter || $0.isNumber }.lowercased()
            if !closing && ["style", "script", "head", "title"].contains(name),
               let end = html[index...].range(of: "</\(name)", options: .caseInsensitive) {
                index = html[end.upperBound...].firstIndex(of: ">").map { html.index(after: $0) } ?? html.endIndex
                continue
            }
            if blocks.contains(name) {
                finish(at: open)
                if line.text.isEmpty && lines.isEmpty { line.start = open }
            }
            if name == "img" && !closing { last = index }
            tags.append(Tag(name: name, attributes: String(inner.dropFirst(name.count)), closing: closing,
                            range: open..<index))
        }
        text(html[index...])
        finish(at: html.endIndex)
        return (tags, lines, last)
    }
}

import Foundation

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
                if let next, lines[next].hasPrefix(">"), trailing[next] { cut = start }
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
        guard line.hasPrefix("--") || line.hasSuffix(":") else { return false }
        return matches(line, "^-{2,} ?(original message|forwarded message|oryginalna wiadomość|wiadomość oryginalna|wiadomość przekazana|przekazana wiadomość) ?-*$")
            || matches(line, "^(begin forwarded message|początek przekazywanej wiadomości):$")
    }

    private static func isRule(_ line: String) -> Bool { matches(line, "^_{10,}$") }

    /// The header Outlook puts above what it quotes.
    private static func isHeaderBlock(_ lines: [String], _ i: Int) -> Bool {
        guard let first = lines[i].first, "fFoO*".contains(first), matches(lines[i], "^\\*?(from|od):") else { return false }
        let next = lines[(i + 1)..<min(i + 7, lines.count)]
        return next.contains { matches($0, "^\\*?(sent|date|wysłano|data):") }
            && next.contains { matches($0, "^\\*?(subject|temat):") }
    }

    /// "On …, X wrote:", which mail programs may wrap onto two lines. Returns its first line.
    private static func attributionStart(_ lines: [String], _ i: Int) -> Int? {
        guard lines[i].hasSuffix(":"), matches(lines[i], "(wrote|napisał|napisała|napisał\\(a\\)|pisze)\\s?:$") else { return nil }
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

    /// Longer mail is shown whole: looking through it would hold up the window.
    private static let limit = 600_000

    private static let marks = ["quote", "cite", "from:", "od:", "-----", "divrplyfwdmsg", "appendonsend",
                                "forwarded", "przekaz"].map { Array($0.utf8) }
    private static let firsts = Set(marks.map { $0[0] })

    /// One pass over the bytes. A case-blind search for each mark takes too long on a large mail.
    private static func mentionsQuote(_ html: String) -> Bool {
        let bytes = html.utf8.map { $0 >= 65 && $0 <= 90 ? $0 + 32 : $0 }
        return bytes.indices.contains { start in
            firsts.contains(bytes[start]) && marks.contains { bytes[start...].starts(with: $0) }
        }
    }

    public static func splitHTML(_ html: String) -> String? {
        // Most mail quotes nothing, and says so without being taken apart.
        guard html.utf8.count <= limit, mentionsQuote(html) else { return nil }
        let (tags, lines, last) = scan(html)
        var cuts: [String.Index] = []
        // Where each blockquote ends, by where it begins.
        var quotes: [Range<String.Index>] = [], open: [String.Index] = []
        for tag in tags where tag.name == "blockquote" {
            if !tag.closing { open.append(tag.range.lowerBound) }
            else if let start = open.popLast(), open.isEmpty { quotes.append(start..<tag.range.upperBound) }
        }
        if let start = open.first { quotes.append(start..<html.endIndex) }
        func quoted(_ at: String.Index) -> Bool {
            var low = 0, high = quotes.count
            while low < high {
                let middle = (low + high) / 2
                if quotes[middle].upperBound <= at { low = middle + 1 } else { high = middle }
            }
            return low < quotes.count && quotes[low].contains(at)
        }
        let ends = Self.ends(tags, html)
        // The next blockquote after each tag.
        var inside = [Int?](repeating: nil, count: tags.count), coming: Int?
        for i in tags.indices.reversed() {
            inside[i] = coming
            if tags[i].name == "blockquote" && !tags[i].closing { coming = i }
        }
        // Marks that begin the history: all that follows belongs to it. Inside a blockquote they are
        // someone else's history, and an answer may follow.
        let texts = lines.map(\.text)
        for i in lines.indices where (isSeparator(texts[i]) || isHeaderBlock(texts, i)) && !quoted(lines[i].words!) {
            cuts.append(lines[i].start)
            break
        }
        if let tag = tags.first(where: { !$0.closing && !quoted($0.range.lowerBound) && $0.attributes.contains("id") && matches($0.attributes, "\\bid\\s*=\\s*[\"']?(x_)?(divRplyFwdMsg|appendonsend)\\b") }) {
            cuts.append(tag.range.lowerBound)
        }
        // Elements that are a quote: only with nothing but space after them.
        for (i, tag) in tags.enumerated() where !tag.closing {
            let classed = tag.attributes.contains("quote")
            let cited = tag.name == "blockquote" && tag.attributes.contains("cite")
            guard classed || cited || tag.name == "blockquote" else { continue }
            let marked = classed && matches(tag.attributes, "\\bclass\\s*=\\s*(\"[^\"]*|'[^']*)?(gmail_quote(?!_)|yahoo_quoted|protonmail_quote)")
                || cited && matches(tag.attributes, "\\btype\\s*=\\s*[\"']?cite")
            let close = ends[i]
            guard close >= last else { continue }
            // A bare blockquote may be an indent; the line above must say it is a quote.
            var attribution: String.Index?
            var low = 0, high = lines.count
            while low < high {
                let middle = (low + high) / 2
                if lines[middle].words! < tag.range.lowerBound { low = middle + 1 } else { high = middle }
            }
            if low > 0 {
                let above = max(0, low - 2)
                if let first = attributionStart(texts[above..<low].map { $0 }, low - 1 - above) {
                    attribution = lines[above + first].start
                }
            }
            guard marked || (tag.name == "blockquote" && attribution != nil) else { continue }
            // Gmail puts answers between the quoted lines inside its own wrapper.
            if tag.name != "blockquote",
               let inner = inside[i], tags[inner].range.lowerBound < close, ends[inner] < last { continue }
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
        var styles: [String] = [], from = cut
        while let start = html.range(of: "<style", options: .caseInsensitive, range: from..<html.endIndex),
              let end = html.range(of: "</style", options: .caseInsensitive, range: start.upperBound..<html.endIndex),
              let close = html[end.upperBound...].firstIndex(of: ">") {
            from = html.index(after: close)
            styles.append(String(html[start.lowerBound..<from]))
        }
        return String(html[..<cut]) + styles.joined()
    }

    /// Something besides a signature.
    private static func hasOwnContent(_ head: String) -> Bool {
        let tags = scan(head).tags
        var own = head
        if let i = tags.firstIndex(where: { !$0.closing && matches($0.attributes, "gmail_signature(?!_)") }) {
            own.removeSubrange(tags[i].range.lowerBound..<ends(tags, head)[i])
        }
        if own.range(of: "<img", options: .caseInsensitive) != nil { return true }
        let lines = HTMLText.plain(own).split(separator: "\n", omittingEmptySubsequences: false)
        return lines.prefix { $0.trimmingCharacters(in: .whitespaces) != "--" }
            .contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    /// Where the element each tag opens ends; the end of the mail when it is never closed. In one pass,
    /// whatever the number of tags.
    private static func ends(_ tags: [Tag], _ html: String) -> [String.Index] {
        var ends = [String.Index](repeating: html.endIndex, count: tags.count), open: [String: [Int]] = [:]
        for (i, tag) in tags.enumerated() {
            if !tag.closing { open[tag.name, default: []].append(i) }
            else if let start = open[tag.name]?.popLast() { ends[start] = tag.range.upperBound }
        }
        return ends
    }

    /// `last` is where the last thing to see ends: a word or a picture.
    private static func scan(_ html: String) -> (tags: [Tag], lines: [Line], last: String.Index) {
        var tags: [Tag] = [], lines: [Line] = []
        var line = Line(start: html.startIndex, text: "")
        var index = html.startIndex, last = html.startIndex
        /// Looked for once and not there.
        var unclosed: Set<String> = []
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
            if !closing && ["style", "script", "head", "title"].contains(name) && !unclosed.contains(name) {
                if let end = html[index...].range(of: "</\(name)", options: .caseInsensitive) {
                    index = html[end.upperBound...].firstIndex(of: ">").map { html.index(after: $0) } ?? html.endIndex
                    continue
                }
                unclosed.insert(name)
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

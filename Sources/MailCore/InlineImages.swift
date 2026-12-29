import Foundation

/// Pictures a mail carries in itself and shows with `cid:`. They become data: URIs, so the page
/// still loads nothing.
public enum InlineImages {
    public static let imageLimit = 5 * 1024 * 1024
    /// Counted for every place a picture is shown: one picture named a thousand times is a thousand.
    public static let messageLimit = 15 * 1024 * 1024
    /// The sender's type string goes into the page, so only these exact ones do. SVG stays a file.
    private static let types: Set<String> = ["image/png", "image/jpeg", "image/jpg", "image/gif", "image/webp",
                                             "image/bmp", "image/heic", "image/heif", "image/tiff"]
    /// Only where a picture goes; "cid:" in the text stays as written.
    private static let reference = try! NSRegularExpression(
        pattern: #"((?:\bsrc|\bbackground)\s*=\s*["']?|url\(\s*["']?)cid:([^"'\s>)]+)"#, options: .caseInsensitive)

    private static func key(_ id: String) -> String {
        let text = HTMLText.unescape(id)
        return (text.removingPercentEncoding ?? text).lowercased()
    }

    private static func references(_ html: String) -> [(range: NSRange, prefix: NSRange, id: String)] {
        guard html.range(of: "cid:", options: .caseInsensitive) != nil else { return [] }
        let text = html as NSString
        return reference.matches(in: html, range: NSRange(location: 0, length: text.length)).map {
            ($0.range, $0.range(at: 1), key(text.substring(with: $0.range(at: 2))))
        }
    }

    /// The HTML shows a picture no stored part answers to. An earlier build did not keep parts without
    /// a name, so the message is worth asking for again.
    public static func lacksParts(_ html: String, _ attachments: [Attachment]) -> Bool {
        let known = Set(attachments.map { $0.contentID.lowercased() })
        return references(html).contains { !known.contains($0.id) }
    }

    /// The attachments worth fetching to show this HTML.
    public static func wanted(_ html: String, _ attachments: [Attachment]) -> [Attachment] {
        let named = Set(references(html).map(\.id))
        var total = 0
        return attachments.filter { part in
            guard !part.contentID.isEmpty, types.contains(part.mimeType), part.size <= imageLimit,
                  named.contains(part.contentID.lowercased()), total + part.size <= messageLimit else { return false }
            total += part.size
            return true
        }
    }

    /// `data` is by part id. `shown` names the parts that are now in the page.
    public static func embed(_ html: String, _ attachments: [Attachment], data: [String: Data])
        -> (html: String, shown: Set<String>) {
        var parts: [String: Attachment] = [:]
        for part in wanted(html, attachments) where parts[part.contentID.lowercased()] == nil {
            parts[part.contentID.lowercased()] = part
        }
        let text = html as NSString
        var result = "", last = 0, total = 0
        var shown: Set<String> = [], encoded: [String: String] = [:]
        for match in references(html) {
            guard let part = parts[match.id], let bytes = data[part.partID], bytes.count <= imageLimit,
                  total + bytes.count <= messageLimit else { continue }
            total += bytes.count
            shown.insert(part.partID)
            let uri = encoded[part.partID] ?? "data:\(part.mimeType);base64,\(bytes.base64EncodedString())"
            encoded[part.partID] = uri
            result += text.substring(with: NSRange(location: last, length: match.range.location - last))
            result += text.substring(with: match.prefix) + uri
            last = match.range.location + match.range.length
        }
        return (result + text.substring(from: last), shown)
    }
}

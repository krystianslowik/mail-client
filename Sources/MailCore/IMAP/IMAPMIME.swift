import Foundation

/// Headers and body structure of an IMAP message, in the shape `MIME.message` reads.
enum IMAPMIME {
    static func headers(_ block: [UInt8]) -> [GmailMessage.Header] {
        var lines: [[UInt8]] = []
        for var line in block.split(separator: 10, omittingEmptySubsequences: false).map(Array.init) {
            if line.last == 13 { line.removeLast() }
            if line.isEmpty { break }
            if (line[0] == 32 || line[0] == 9) && !lines.isEmpty {
                if lines[lines.count - 1].count < 100_000 { lines[lines.count - 1] += line }
            } else if lines.count < 2000 {
                lines.append(line)
            }
        }
        return lines.compactMap { line in
            guard let colon = line.firstIndex(of: UInt8(ascii: ":")) else { return nil }
            let value = line[(colon + 1)...]
            return GmailMessage.Header(
                name: String(decoding: line[..<colon], as: UTF8.self).trimmingCharacters(in: .whitespaces),
                value: text(Array(value)).trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    /// Old mail puts eight-bit bytes into headers.
    static func text(_ bytes: [UInt8]) -> String {
        String(validating: bytes, as: UTF8.self) ?? String(bytes: bytes, encoding: .isoLatin1) ?? ""
    }

    struct Leaf {
        var section: String
        var encoding: String
    }

    /// The parts, and how each leaf is encoded. A shape that cannot be read gives no parts.
    static func parts(_ structure: IMAPValue) -> (part: GmailMessage.Part, leaves: [String: Leaf])? {
        var leaves: [String: Leaf] = [:]
        var count = 0
        func part(_ value: IMAPValue, _ section: String, _ depth: Int) -> GmailMessage.Part? {
            count += 1
            guard depth < 20, count < 500, let fields = value.list, !fields.isEmpty else { return nil }
            if fields[0].list != nil {
                var children: [GmailMessage.Part] = []
                var index = 0
                while index < fields.count, fields[index].list != nil {
                    let child = section.isEmpty ? "\(index + 1)" : "\(section).\(index + 1)"
                    if let found = part(fields[index], child, depth + 1) { children.append(found) }
                    index += 1
                }
                let kind = index < fields.count ? fields[index].text?.lowercased() ?? "mixed" : "mixed"
                return GmailMessage.Part(partId: section, mimeType: "multipart/" + kind, headers: [], parts: children)
            }
            guard fields.count >= 7, let type = fields[0].text?.lowercased(),
                  let subtype = fields[1].text?.lowercased() else { return nil }
            let parameters = pairs(fields[2])
            let section = section.isEmpty ? "1" : section
            let encoding = fields[5].text?.lowercased() ?? ""
            let size = Int(min(max(fields[6].number ?? 0, 0), 1 << 40))
            // Where the disposition is depends on the type (RFC 3501, body-extension).
            let base = type == "text" ? 8 : type == "message" && subtype == "rfc822" ? 10 : 7
            var filename = ""
            if fields.count > base + 1, let disposition = fields[base + 1].list, disposition.count > 1 {
                filename = parameter("filename", pairs(disposition[1]))
            }
            if filename.isEmpty { filename = parameter("name", parameters) }
            let mime = clean(type + "/" + subtype)
            var content = mime
            for name in ["charset", "method"] {
                if let value = parameters[name], !value.isEmpty { content += "; \(name)=\"\(clean(value))\"" }
            }
            var headers = [GmailMessage.Header(name: "Content-Type", value: content)]
            if let id = fields[3].text { headers.append(GmailMessage.Header(name: "Content-ID", value: clean(id))) }
            leaves[section] = Leaf(section: section, encoding: encoding)
            // The text of the message comes inline; everything else is fetched when asked for.
            let inline = filename.isEmpty && (mime == "text/plain" || mime == "text/html" || mime == "text/calendar")
            let decoded = encoding == "base64" ? size / 4 * 3 : size
            return GmailMessage.Part(
                partId: section, mimeType: mime, filename: filename, headers: headers,
                body: GmailMessage.Body(size: decoded, attachmentId: inline && mime != "text/calendar" ? nil : section))
        }
        return part(structure, "", 0).map { ($0, leaves) }
    }

    private static func clean(_ value: String) -> String {
        String(OutgoingMIME.clean(value).filter { $0 != "\"" && $0 != ";" }.prefix(200))
    }

    private static func pairs(_ value: IMAPValue) -> [String: String] {
        var result: [String: String] = [:]
        let list = value.list ?? []
        var index = 0
        while index + 1 < list.count, result.count < 100 {
            if let name = list[index].text?.lowercased(), let bytes = list[index + 1].bytes {
                result[name] = text(bytes)
            }
            index += 2
        }
        return result
    }

    /// Plain, RFC 2047 or RFC 2231 (`name*=`, `name*0*=`, ...).
    static func parameter(_ name: String, _ all: [String: String]) -> String {
        var raw = ""
        var extended = false
        if let whole = all[name + "*"] {
            raw = whole
            extended = true
        } else if all[name + "*0"] != nil || all[name + "*0*"] != nil {
            for number in 0..<100 {
                if let piece = all["\(name)*\(number)*"] {
                    raw += piece
                    extended = true
                } else if let piece = all["\(name)*\(number)"] {
                    raw += piece
                } else {
                    break
                }
            }
        } else {
            return MIME.decodeWords(all[name] ?? "")
        }
        guard extended else { return raw }
        let fields = raw.split(separator: "'", maxSplits: 2, omittingEmptySubsequences: false)
        guard fields.count == 3 else { return raw.removingPercentEncoding ?? raw }
        let charset = fields[0].lowercased()
        var bytes: [UInt8] = []
        var rest = ArraySlice(Array(fields[2].utf8))
        while let byte = rest.popFirst() {
            if byte == UInt8(ascii: "%"), rest.count >= 2,
               let value = UInt8(String(decoding: rest.prefix(2), as: UTF8.self), radix: 16) {
                bytes.append(value)
                rest = rest.dropFirst(2)
            } else {
                bytes.append(byte)
            }
        }
        return MIME.decode(Data(bytes), contentType: "charset=\(charset)")
    }

    /// Undoes the transfer encoding.
    static func decode(_ bytes: [UInt8], encoding: String) -> Data {
        switch encoding {
        case "base64":
            var letters = bytes.filter { !($0 == 13 || $0 == 10 || $0 == 32 || $0 == 9) }
            // A part cut off in the middle still shows what it has.
            letters.removeLast(letters.count % 4)
            return Data(base64Encoded: Data(letters)) ?? Data()
        case "quoted-printable":
            var out: [UInt8] = []
            out.reserveCapacity(bytes.count)
            var index = 0
            while index < bytes.count {
                let byte = bytes[index]
                if byte == UInt8(ascii: "=") && index + 1 < bytes.count {
                    if bytes[index + 1] == 10 { index += 2; continue }
                    if bytes[index + 1] == 13 { index += index + 2 < bytes.count && bytes[index + 2] == 10 ? 3 : 2; continue }
                    if index + 2 < bytes.count,
                       let value = UInt8(String(decoding: bytes[(index + 1)...(index + 2)], as: UTF8.self), radix: 16) {
                        out.append(value)
                        index += 3
                        continue
                    }
                }
                out.append(byte)
                index += 1
            }
            return Data(out)
        default:
            return Data(bytes)
        }
    }
}

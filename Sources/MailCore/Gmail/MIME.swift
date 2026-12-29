import Foundation

struct GmailMessage: Decodable, Sendable {
    var id: String
    var threadId: String?
    var labelIds: [String]?
    var snippet: String?
    var internalDate: String?
    var payload: Part?

    struct Part: Decodable, Sendable {
        var partId: String?
        var mimeType: String?
        var filename: String?
        var headers: [Header]?
        var body: Body?
        var parts: [Part]?

        func header(_ name: String) -> String {
            headers?.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value ?? ""
        }
    }
    struct Header: Decodable, Sendable { var name: String; var value: String }
    struct Body: Decodable, Sendable { var size: Int?; var data: String?; var attachmentId: String? }
}

extension Data {
    init?(base64URL: String) {
        var text = base64URL.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while text.count % 4 != 0 { text += "=" }
        self.init(base64Encoded: text)
    }
}

enum MIME {
    /// `fetch` loads a body part that Gmail did not inline.
    static func message(from raw: GmailMessage, includeBody: Bool,
                        fetch: (String) async throws -> Data) async throws -> Message {
        let payload = raw.payload
        func header(_ name: String) -> String { decodeWords(payload?.header(name) ?? "") }
        var participants: [ParticipantRole: [Address]] = [:]
        for (role, name) in [(ParticipantRole.from, "From"), (.to, "To"), (.cc, "Cc"), (.bcc, "Bcc"), (.replyTo, "Reply-To")] {
            // Split the raw header first: a decoded name may contain commas.
            let list = addresses(payload?.header(name) ?? "")
            if !list.isEmpty { participants[role] = list }
        }
        var message = Message(
            id: raw.id, threadID: raw.threadId ?? raw.id,
            date: Date(timeIntervalSince1970: (Double(raw.internalDate ?? "") ?? 0) / 1000),
            subject: header("Subject"), snippet: HTMLText.unescape(raw.snippet ?? ""),
            labelIDs: Set(raw.labelIds ?? []), participants: participants,
            messageIDHeader: header("Message-ID"), references: header("References"),
            listID: header("List-Id"), listUnsubscribe: header("List-Unsubscribe"))

        message.autoSubmitted = header("Auto-Submitted")
        message.precedence = header("Precedence")

        guard includeBody, let payload else { return message }
        var plain: [String] = [], html: [String] = []
        var queue = [payload]
        var invite: Attachment?
        while !queue.isEmpty {
            let part = queue.removeFirst()
            let type = (part.mimeType ?? "").lowercased()
            var filename = part.filename ?? ""
            let contentID = part.header("Content-ID").trimmingCharacters(in: CharacterSet(charactersIn: "<> "))
            // A picture shown inside the text, or a whole attached mail, often has no name. Without
            // one it could be neither opened nor forwarded.
            if filename.isEmpty && !type.hasPrefix("text/") && !type.hasPrefix("multipart/")
                && (part.body?.attachmentId != nil || (part.body?.size ?? 0) > 0) {
                let kind = type.split(separator: "/").last.map { String($0.prefix { $0.isLetter || $0.isNumber }) } ?? ""
                filename = type == "message/rfc822" ? "message.eml"
                    : (type.hasPrefix("image/") ? "image." : "attachment.") + (kind.isEmpty ? "bin" : kind)
            }
            // An attached mail kept as a file keeps its own text and files. Without bytes of its own,
            // what is in it is all there is to keep.
            let whole = type == "message/rfc822" && !filename.isEmpty
                && (part.body?.attachmentId != nil || (part.body?.size ?? 0) > 0)
            if !whole { queue.insert(contentsOf: part.parts ?? [], at: 0) }
            if type == "text/calendar" && message.calendarMethod.isEmpty { message.calendarMethod = method(part) }
            if filename.isEmpty && type == "text/calendar" {
                invite = Attachment(partID: part.partId ?? "", filename: "invite.ics", mimeType: type,
                                    size: part.body?.size ?? 0, attachmentID: part.body?.attachmentId)
            }
            if !filename.isEmpty {
                message.attachments.append(Attachment(
                    partID: part.partId ?? "", filename: filename, mimeType: type,
                    size: part.body?.size ?? 0, attachmentID: part.body?.attachmentId,
                    contentID: contentID))
                continue
            }
            guard type == "text/plain" || type == "text/html" else { continue }
            var data = part.body?.data.flatMap { Data(base64URL: $0) }
            if data == nil, let attachment = part.body?.attachmentId { data = try await fetch(attachment) }
            guard let data else { continue }
            let text = decode(data, contentType: part.header("Content-Type"))
            if type == "text/plain" { plain.append(text) } else { html.append(text) }
        }
        // Most invitations carry the same event as a file too.
        if let invite, !message.attachments.contains(where: {
            $0.mimeType == "text/calendar" || $0.mimeType == "application/ics" || $0.filename.lowercased().hasSuffix(".ics")
        }) {
            message.attachments.append(invite)
        }
        message.bodyHTML = html.isEmpty ? nil : html.joined(separator: "\n")
        message.bodyText = plain.isEmpty ? HTMLText.plain(message.bodyHTML ?? "") : plain.joined(separator: "\n")
        message.partsComplete = true
        return message
    }

    /// Said by the part's Content-Type or, where the bytes came inside the message, by the calendar.
    private static func method(_ part: GmailMessage.Part) -> String {
        func value(_ text: String, _ pattern: String) -> String? {
            guard let found = text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { return nil }
            return String(text[found].reversed().prefix { $0.isLetter }.reversed()).uppercased()
        }
        if let said = value(part.header("Content-Type"), #";\s*method\s*=\s*"?[a-z]+"#) { return said }
        guard let data = part.body?.data.flatMap({ Data(base64URL: $0) }) else { return "" }
        return value(String(decoding: data, as: UTF8.self), #"(?<![^\r\n])METHOD:[a-z]+"#) ?? ""
    }

    static func decode(_ data: Data, contentType: String) -> String {
        let lower = contentType.lowercased()
        let charset = lower.range(of: "charset=").map {
            String(lower[$0.upperBound...].prefix { $0 != ";" }).trimmingCharacters(in: CharacterSet(charactersIn: " \""))
        } ?? "utf-8"
        // Gmail usually hands over UTF-8 even when the part declares something else.
        if let text = String(data: data, encoding: .utf8) { return text }
        let encoding: String.Encoding = switch charset {
        case "iso-8859-2": .isoLatin2
        case "windows-1250": .windowsCP1250
        case "windows-1252": .windowsCP1252
        default: .isoLatin1
        }
        return String(data: data, encoding: encoding) ?? String(decoding: data, as: UTF8.self)
    }

    static func addresses(_ header: String) -> [Address] {
        var items: [String] = [""]
        var quoted = false, angled = false, escaped = false
        for character in header {
            if escaped { escaped = false; items[items.count - 1].append(character); continue }
            switch character {
            case "\\" where quoted: escaped = true; continue
            case "\"": quoted.toggle()
            case "<" where !quoted: angled = true
            case ">" where !quoted: angled = false
            case "," where !quoted && !angled: items.append(""); continue
            default: break
            }
            items[items.count - 1].append(character)
        }
        return items.compactMap { item in
            let text = item.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            if let open = text.lastIndex(of: "<"), let close = text.lastIndex(of: ">"), open < close {
                let name = String(text[..<open]).trimmingCharacters(in: CharacterSet(charactersIn: " \t\""))
                return Address(name: decodeWords(name), email: String(text[text.index(after: open)..<close]).lowercased())
            }
            return text.contains("@") ? Address(email: text.lowercased()) : nil
        }
    }

    /// RFC 2047 encoded words, e.g. =?UTF-8?B?...?=
    static func decodeWords(_ value: String) -> String {
        guard value.contains("=?") else { return value }
        let pattern = try! NSRegularExpression(pattern: "=\\?([^?]+)\\?([bBqQ])\\?([^?]*)\\?=")
        let text = value as NSString
        var result = "", last = 0
        var previousWasWord = false
        for match in pattern.matches(in: value, range: NSRange(location: 0, length: text.length)) {
            let gap = text.substring(with: NSRange(location: last, length: match.range.location - last))
            // Whitespace between adjacent encoded words is not part of the text.
            if !(previousWasWord && gap.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) { result += gap }
            let charset = text.substring(with: match.range(at: 1))
            let payload = text.substring(with: match.range(at: 3))
            let data: Data? = text.substring(with: match.range(at: 2)).lowercased() == "b"
                ? Data(base64Encoded: payload) : quotedPrintable(payload)
            result += data.map { decode($0, contentType: "charset=\(charset)") } ?? text.substring(with: match.range)
            last = match.range.location + match.range.length
            previousWasWord = true
        }
        return result + text.substring(from: last)
    }

    private static func quotedPrintable(_ text: String) -> Data {
        var data = Data()
        var bytes = ArraySlice(Array(text.utf8))
        while let byte = bytes.popFirst() {
            if byte == UInt8(ascii: "_") {
                data.append(32)
            } else if byte == UInt8(ascii: "="), bytes.count >= 2,
                      let value = UInt8(String(decoding: bytes.prefix(2), as: UTF8.self), radix: 16) {
                data.append(value)
                bytes = bytes.dropFirst(2)
            } else {
                data.append(byte)
            }
        }
        return data
    }
}

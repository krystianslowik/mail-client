import Foundation

/// Builds the RFC 5322 message of a draft. Every value from outside is kept out of header syntax.
public enum OutgoingMIME {
    public struct File: Sendable {
        public var filename: String
        public var mimeType: String
        public var data: Data
        public init(filename: String, mimeType: String, data: Data) {
            self.filename = filename
            self.mimeType = mimeType
            self.data = data
        }
    }

    public static func build(_ draft: Draft, from: Address, files: [File], boundary: String = UUID().uuidString) -> Data {
        var head = ["From: " + list([from])]
        if !draft.to.isEmpty { head.append("To: " + list(draft.to)) }
        if !draft.cc.isEmpty { head.append("Cc: " + list(draft.cc)) }
        // Gmail delivers to these and strips the header from what others receive.
        if !draft.bcc.isEmpty { head.append("Bcc: " + list(draft.bcc)) }
        head.append("Subject: " + encoded(clean(draft.subject)))
        head.append("Message-ID: " + clean(draft.rfcMessageID))
        if !draft.inReplyTo.isEmpty { head.append("In-Reply-To: " + clean(draft.inReplyTo)) }
        if !draft.references.isEmpty {
            head.append("References: " + clean(draft.references).split(separator: " ").joined(separator: "\r\n "))
        }
        head.append("MIME-Version: 1.0")

        let text = (draft.quote.isEmpty ? draft.body : draft.body + "\n\n" + draft.quote).unixLines
        let alternative = "alt-" + boundary
        var content = "Content-Type: multipart/alternative; boundary=\"\(alternative)\"\r\n\r\n"
        content += "--\(alternative)\r\n" + part("text/plain", text)
        content += "--\(alternative)\r\n" + part("text/html", html(text))
        content += "--\(alternative)--\r\n"

        guard !files.isEmpty else { return Data((head.joined(separator: "\r\n") + "\r\n" + content).utf8) }
        let mixed = "mix-" + boundary
        var message = head.joined(separator: "\r\n")
        message += "\r\nContent-Type: multipart/mixed; boundary=\"\(mixed)\"\r\n\r\n--\(mixed)\r\n" + content
        for file in files {
            let type = clean(file.mimeType).split(separator: ";").first.map(String.init) ?? "application/octet-stream"
            message += "--\(mixed)\r\nContent-Type: \(type.contains("/") ? type : "application/octet-stream")\r\n"
            message += "Content-Disposition: attachment; \(filename(file.filename))\r\n"
            message += "Content-Transfer-Encoding: base64\r\n\r\n" + wrapped(file.data) + "\r\n"
        }
        message += "--\(mixed)--\r\n"
        return Data(message.utf8)
    }

    /// Plain writing as minimal HTML, so lines survive in clients that show HTML.
    static func html(_ text: String) -> String {
        let escaped = text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
        return "<div dir=\"auto\">" + escaped.split(separator: "\n", omittingEmptySubsequences: false)
            .joined(separator: "<br>\n") + "</div>"
    }

    private static func part(_ type: String, _ text: String) -> String {
        "Content-Type: \(type); charset=UTF-8\r\nContent-Transfer-Encoding: base64\r\n\r\n" + wrapped(Data(text.utf8)) + "\r\n"
    }

    private static func wrapped(_ data: Data) -> String {
        data.base64EncodedString(options: [.lineLength76Characters, .endLineWithCarriageReturn, .endLineWithLineFeed])
    }

    /// Control characters would end a header and start another.
    static func clean(_ value: String) -> String {
        String(String.UnicodeScalarView(value.unicodeScalars.map {
            $0.properties.generalCategory == .control ? " " : $0
        })).trimmingCharacters(in: .whitespaces)
    }

    /// RFC 2047, in pieces short enough for one line each.
    static func encoded(_ value: String) -> String {
        guard !value.allSatisfy(\.isASCII) || value.count > 900 else { return value }
        var words: [String] = [], piece = ""
        for character in value {
            if piece.utf8.count + String(character).utf8.count > 42 {
                words.append(piece)
                piece = ""
            }
            piece.append(character)
        }
        words.append(piece)
        return words.map { "=?UTF-8?B?\(Data($0.utf8).base64EncodedString())?=" }.joined(separator: "\r\n ")
    }

    private static func list(_ addresses: [Address]) -> String {
        addresses.map { address in
            let email = clean(address.email).filter { !"<>,;\" ".contains($0) }
            let name = clean(address.name)
            if name.isEmpty { return email }
            let shown = name.allSatisfy(\.isASCII)
                ? "\"" + name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
                : encoded(name)
            return "\(shown) <\(email)>"
        }.joined(separator: ",\r\n ")
    }

    private static func filename(_ name: String) -> String {
        let safe = clean(name).replacingOccurrences(of: "\"", with: "'").replacingOccurrences(of: "\\", with: "_")
        if safe.allSatisfy(\.isASCII) { return "filename=\"\(safe)\"" }
        var allowed = CharacterSet()
        allowed.insert(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._")
        return "filename*=UTF-8''" + (safe.addingPercentEncoding(withAllowedCharacters: allowed) ?? "file")
    }
}

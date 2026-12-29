import Foundation

/// One value of an IMAP answer.
indirect enum IMAPValue: Equatable, Sendable {
    case atom(String)
    case string([UInt8])
    case list([IMAPValue])
    case null

    var text: String? {
        switch self {
        case .atom(let text): text
        case .string(let bytes): String(decoding: bytes, as: UTF8.self)
        default: nil
        }
    }
    var bytes: [UInt8]? {
        switch self {
        case .atom(let text): Array(text.utf8)
        case .string(let bytes): bytes
        default: nil
        }
    }
    var list: [IMAPValue]? { if case .list(let list) = self { list } else { nil } }
    var number: Int64? { if case .atom(let text) = self { Int64(text) } else { nil } }
}

/// A response line, with the literals that belong to it.
struct IMAPPiece: Equatable, Sendable {
    var text: [UInt8]
    /// The literal that followed the text, if any.
    var literal: [UInt8]?
}

struct IMAPResponse: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case continuation
        /// `* OK`, `* NO`, `* BAD`, `* BYE`, `* PREAUTH`, or a tagged completion.
        case status(tag: String, status: String)
        case data
    }
    var kind: Kind
    /// The response code, e.g. `[UIDVALIDITY 7]`, without the brackets.
    var code: [IMAPValue] = []
    /// Free text of a status, or of a continuation.
    var message = ""
    /// What an untagged data response holds.
    var values: [IMAPValue] = []

    var codeName: String { code.first?.text?.uppercased() ?? "" }
}

enum IMAPParser {
    static let maxDepth = 40
    /// Values in one response. A SEARCH over a very large mailbox is the biggest.
    static let maxValues = 2_000_000

    /// Server text for messages and logs: short, one line.
    static func clean(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.filter {
            $0.properties.generalCategory != .control && !$0.properties.isBidiControl
        }.prefix(200)))
    }

    /// The size a line announces at its end, e.g. `{42}`.
    static func literalSize(_ line: [UInt8]) -> Int? {
        guard line.last == UInt8(ascii: "}"), let open = line.lastIndex(of: UInt8(ascii: "{")) else { return nil }
        var digits = line[(open + 1)..<(line.count - 1)]
        if digits.last == UInt8(ascii: "+") { digits = digits.dropLast() }
        guard !digits.isEmpty, digits.count <= 12, digits.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return Int(String(decoding: digits, as: UTF8.self))
    }

    static func parse(_ pieces: [IMAPPiece]) throws -> IMAPResponse {
        guard let first = pieces.first?.text else { throw MailWireError.protocolError("empty response") }
        if first.first == UInt8(ascii: "+") {
            return IMAPResponse(kind: .continuation,
                                message: String(decoding: first.dropFirst().drop { $0 == 32 }, as: UTF8.self))
        }
        let words = first.split(separator: 32, maxSplits: 2, omittingEmptySubsequences: true)
        guard words.count >= 2 else { throw MailWireError.protocolError("short response") }
        let tag = String(decoding: words[0], as: UTF8.self)
        let second = String(decoding: words[1], as: UTF8.self).uppercased()
        // Status text is for people: it is not tokenized, so stray quotes in it do no harm.
        if ["OK", "NO", "BAD", "BYE", "PREAUTH"].contains(second) {
            var response = IMAPResponse(kind: .status(tag: tag, status: second))
            var rest = words.count > 2 ? Array(words[2]) : []
            if rest.first == UInt8(ascii: "["), let end = rest.firstIndex(of: UInt8(ascii: "]")) {
                var tokens = Tokens([IMAPPiece(text: Array(rest[1..<end]))])
                // A code that cannot be read is no code.
                response.code = (try? tokens.all()) ?? []
                rest = Array(rest[(end + 1)...].drop { $0 == 32 })
            }
            response.message = clean(String(decoding: rest, as: UTF8.self))
            return response
        }
        guard tag == "*" else { throw MailWireError.protocolError("unknown response") }
        var tokens = Tokens(pieces)
        var values = try tokens.all()
        values.removeFirst() // the "*"
        return IMAPResponse(kind: .data, values: values)
    }

    private struct Tokens {
        let pieces: [IMAPPiece]
        var piece = 0
        var index = 0
        var count = 0

        init(_ pieces: [IMAPPiece]) { self.pieces = pieces }

        mutating func all() throws -> [IMAPValue] {
            var values: [IMAPValue] = []
            while let value = try next(depth: 0, closing: false) { values.append(value) }
            return values
        }

        /// Past the parenthesis that closes the list just opened, without building it.
        private mutating func skipList() throws {
            var open = 1
            var quoted = false
            while piece < pieces.count {
                let text = pieces[piece].text
                while index < text.count {
                    let byte = text[index]
                    index += 1
                    if quoted {
                        if byte == UInt8(ascii: "\\") { index += 1 }
                        else if byte == UInt8(ascii: "\"") { quoted = false }
                    } else if byte == UInt8(ascii: "\"") {
                        quoted = true
                    } else if byte == UInt8(ascii: "(") {
                        open += 1
                    } else if byte == UInt8(ascii: ")") {
                        open -= 1
                        if open == 0 { return }
                    }
                }
                piece += 1
                index = 0
            }
            throw MailWireError.protocolError("unclosed list")
        }

        private mutating func next(depth: Int, closing: Bool) throws -> IMAPValue? {
            count += 1
            guard count <= IMAPParser.maxValues else { throw MailWireError.protocolError("response too large") }
            while piece < pieces.count {
                let text = pieces[piece].text
                while index < text.count && text[index] == 32 { index += 1 }
                if index < text.count { break }
                if let literal = pieces[piece].literal {
                    piece += 1
                    index = 0
                    return .string(literal)
                }
                piece += 1
                index = 0
            }
            guard piece < pieces.count else {
                if closing { throw MailWireError.protocolError("unclosed list") }
                return nil
            }
            let text = pieces[piece].text
            switch text[index] {
            case UInt8(ascii: "("):
                index += 1
                // Deeper than any real mail goes: passed over, so that one message cannot stop the rest.
                if depth >= IMAPParser.maxDepth {
                    try skipList()
                    return .null
                }
                var values: [IMAPValue] = []
                while let value = try next(depth: depth + 1, closing: true) {
                    if value == .atom(")") { return .list(values) }
                    values.append(value)
                }
                throw MailWireError.protocolError("unclosed list")
            case UInt8(ascii: ")"):
                index += 1
                guard closing else { throw MailWireError.protocolError("unopened list") }
                return .atom(")")
            case UInt8(ascii: "\""):
                index += 1
                var value: [UInt8] = []
                while index < text.count {
                    let byte = text[index]
                    index += 1
                    if byte == UInt8(ascii: "\"") { return .string(value) }
                    if byte == UInt8(ascii: "\\"), index < text.count {
                        value.append(text[index])
                        index += 1
                    } else {
                        value.append(byte)
                    }
                }
                throw MailWireError.protocolError("unclosed string")
            case UInt8(ascii: "{") where IMAPParser.literalSize(Array(text[index...])) != nil
                && pieces[piece].literal != nil:
                let literal = pieces[piece].literal!
                piece += 1
                index = 0
                return .string(literal)
            default:
                let start = index
                var bracket = 0
                while index < text.count {
                    let byte = text[index]
                    if byte == UInt8(ascii: "[") { bracket += 1 }
                    else if byte == UInt8(ascii: "]") { bracket -= 1 }
                    else if bracket <= 0 && (byte == 32 || byte == UInt8(ascii: "(") || byte == UInt8(ascii: ")")) { break }
                    index += 1
                }
                let atom = String(decoding: text[start..<index], as: UTF8.self)
                return atom.uppercased() == "NIL" ? .null : .atom(atom)
            }
        }
    }
}

/// Mailbox names on the wire (RFC 3501 section 5.1.3).
enum ModifiedUTF7 {
    static func decode(_ name: String) -> String {
        var result = ""
        var rest = Substring(name)
        while let amp = rest.firstIndex(of: "&") {
            result += rest[..<amp]
            let after = rest[rest.index(after: amp)...]
            guard let end = after.firstIndex(of: "-") else { return result + rest[amp...] }
            let chunk = after[..<end]
            if chunk.isEmpty {
                result += "&"
            } else {
                var base64 = chunk.replacingOccurrences(of: ",", with: "/")
                while base64.count % 4 != 0 { base64 += "=" }
                if let data = Data(base64Encoded: base64), data.count % 2 == 0 {
                    let units = stride(from: 0, to: data.count, by: 2).map {
                        UInt16(data[data.startIndex + $0]) << 8 | UInt16(data[data.startIndex + $0 + 1])
                    }
                    result += String(decoding: units, as: UTF16.self)
                } else {
                    result += rest[amp...end]
                }
            }
            rest = after[after.index(after: end)...]
        }
        return result + rest
    }

    static func encode(_ name: String) -> String {
        var result = "", pending: [UInt16] = []
        func flush() {
            guard !pending.isEmpty else { return }
            let data = Data(pending.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xff)] })
            result += "&" + data.base64EncodedString().replacingOccurrences(of: "=", with: "")
                .replacingOccurrences(of: "/", with: ",") + "-"
            pending = []
        }
        for unit in name.utf16 {
            if (0x20...0x7e).contains(unit) {
                flush()
                result += unit == 0x26 ? "&-" : String(UnicodeScalar(UInt8(unit)))
            } else {
                pending.append(unit)
            }
        }
        flush()
        return result
    }
}

/// `1:3,7` and back. Ranges are never expanded: a server may name billions.
struct UIDSet: Sendable, Equatable {
    var ranges: [ClosedRange<Int64>]

    init(_ uids: [Int64]) {
        var ranges: [ClosedRange<Int64>] = []
        for uid in uids.sorted() {
            if let last = ranges.last, uid <= last.upperBound + 1 {
                ranges[ranges.count - 1] = last.lowerBound...max(uid, last.upperBound)
            } else {
                ranges.append(uid...uid)
            }
        }
        self.ranges = ranges
    }

    init(parsing text: String) {
        ranges = text.split(separator: ",").compactMap { item in
            let ends = item.split(separator: ":").compactMap { Int64($0) }
            guard let low = ends.min(), let high = ends.max(), Self.valid(low), Self.valid(high) else { return nil }
            return low...high
        }
    }

    /// UIDs and the numbers like them are unsigned 32 bit; anything else is not one.
    static func valid(_ uid: Int64) -> Bool { uid > 0 && uid <= Int64(UInt32.max) }

    func contains(_ uid: Int64) -> Bool { ranges.contains { $0.contains(uid) } }
    var first: Int64? { ranges.first?.lowerBound }

    var written: String {
        ranges.map { $0.lowerBound == $0.upperBound ? "\($0.lowerBound)" : "\($0.lowerBound):\($0.upperBound)" }
            .joined(separator: ",")
    }
}

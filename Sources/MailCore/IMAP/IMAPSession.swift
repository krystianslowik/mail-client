import Foundation

/// A piece of a command. `raw` is only ever written by this code; everything that came from a
/// person or a server goes in as `string`, `literal` or `mailbox`, which cannot end the line.
enum IMAPArg: Sendable {
    case raw(String)
    case string(String)
    case literal([UInt8])
    /// A mailbox name as the wire has it.
    case mailbox(String)
}

/// A tagged NO or BAD. The connection is still good.
struct IMAPRefusal: Error, CustomStringConvertible {
    var status: String
    var code: String
    var message: String
    var description: String { "\(status) \(code.isEmpty ? "" : "[\(code)] ")\(message)" }
}

struct IMAPFolder: Sendable, Equatable {
    var wire: String
    var delimiter: String
    /// Lower-cased, with the backslash.
    var attributes: Set<String>
}

struct IMAPSelected: Sendable, Equatable {
    var mailbox: String
    var uidValidity: Int64 = 0
    var uidNext: Int64 = 0
    var highestModSeq: Int64 = 0
    var exists: Int = 0
}

struct IMAPFetch: Sendable {
    var uid: Int64
    var flags: Set<String>?
    var internalDate: Date?
    var size: Int64 = 0
    var structure: IMAPValue?
    /// Sections by name, e.g. `HEADER` or `1.2`.
    var sections: [String: [UInt8]] = [:]
}

/// One logged-in IMAP connection. Used by one caller at a time: the provider holds the lock.
final class IMAPSession: @unchecked Sendable {
    static let lineLimit = 16 << 20
    static let literalLimit = 64 << 20
    static let responseLimit = 256 << 20

    private var reader: MailReader
    private let stream: any MailStream
    private var tag = 0
    private(set) var capabilities: Set<String> = []
    private var known: String?
    private(set) var selected: IMAPSelected?
    private(set) var qresync = false
    /// False once anything went wrong in the middle of a command.
    private(set) var usable = true
    var lastUsed = Date()
    /// Capabilities to pretend the server lacks, for tests.
    private let ignored: Set<String>

    private init(_ stream: any MailStream, ignoring: Set<String>) {
        self.stream = stream
        self.ignored = ignoring
        reader = MailReader(stream)
    }

    deinit { stream.close() }

    /// Cuts the line from outside a command that does not come back.
    func abort() { stream.close() }

    func close() {
        usable = false
        stream.close()
    }

    func has(_ capability: String) -> Bool { capabilities.contains(capability) }

    /// Connects, secures the line and logs in. Throws `AuthError.reauthorizationRequired` when the
    /// server refuses the name or password.
    static func open(_ endpoint: ServerSettings.Endpoint, password: String, dial: MailDial,
                     ignoring: Set<String> = []) async throws -> IMAPSession {
        let stream = try await dial(endpoint)
        let session = IMAPSession(stream, ignoring: ignoring)
        do {
            try await session.handshake(endpoint, password: password)
        } catch {
            session.close()
            throw error
        }
        return session
    }

    private func handshake(_ endpoint: ServerSettings.Endpoint, password: String) async throws {
        let greeting = try await response()
        guard case .status(_, let status) = greeting.kind, status == "OK" || status == "PREAUTH" else {
            throw MailWireError.protocolError("refused the connection: \(greeting.message)")
        }
        // PREAUTH before STARTTLS would leave the line open to read: someone in the middle sends it.
        guard status == "OK" else { throw MailWireError.tls("the server skipped the login") }
        if endpoint.security == .startTLS {
            try await refreshCapabilities()
            guard has("STARTTLS") else { throw MailWireError.tls("the server does not offer STARTTLS") }
            _ = try await command([.raw("STARTTLS")])
            // Anything sent in the clear after the OK would be read as if it were protected.
            guard reader.isEmpty else { throw MailWireError.tls("unexpected data before TLS") }
            try await stream.startTLS()
        }
        try await refreshCapabilities()
        let user = endpoint.username
        guard !user.utf8.contains(where: { $0 == 0 || $0 == 13 || $0 == 10 }),
              !password.utf8.contains(where: { $0 == 0 || $0 == 13 || $0 == 10 }) else {
            throw AuthError.reauthorizationRequired
        }
        capabilities = []
        do {
            let done: IMAPResponse
            if rawCapabilities.contains("LOGINDISABLED") {
                guard rawCapabilities.contains("AUTH=PLAIN") else { throw MailWireError.protocolError("login is disabled") }
                let plain = Data("\u{0}\(user)\u{0}\(password)".utf8).base64EncodedString()
                done = try await command([.raw("AUTHENTICATE PLAIN")], answer: plain).done
            } else {
                done = try await command([.raw("LOGIN "), .string(user), .raw(" "), .string(password)]).done
            }
            if done.codeName == "CAPABILITY" { take(done.code.dropFirst()) }
        } catch let refusal as IMAPRefusal {
            // A server that is busy or down has not judged the password.
            if ["UNAVAILABLE", "INUSE", "LIMIT", "CONTACTADMIN", "SERVERBUG"].contains(refusal.code) {
                throw MailWireError.protocolError(refusal.description)
            }
            throw AuthError.reauthorizationRequired
        }
        if capabilities.isEmpty { try await refreshCapabilities() }
        if has("QRESYNC") && has("ENABLE") {
            _ = try await command([.raw("ENABLE QRESYNC")])
            qresync = true
        }
    }

    private var rawCapabilities: Set<String> = []

    private func take(_ values: ArraySlice<IMAPValue>) {
        rawCapabilities = Set(values.compactMap { $0.text?.uppercased() })
        capabilities = rawCapabilities.subtracting(ignored)
    }

    private func refreshCapabilities() async throws {
        let result = try await command([.raw("CAPABILITY")])
        for response in result.data where response.values.first?.text?.uppercased() == "CAPABILITY" {
            take(response.values.dropFirst())
        }
    }

    // MARK: Protocol

    private func response() async throws -> IMAPResponse {
        var pieces: [IMAPPiece] = []
        var total = 0
        while true {
            let line = try await reader.line(limit: Self.lineLimit)
            total += line.count
            guard let size = IMAPParser.literalSize(line) else {
                pieces.append(IMAPPiece(text: line))
                return try IMAPParser.parse(pieces)
            }
            guard size <= Self.literalLimit, total + size <= Self.responseLimit, pieces.count < 10_000 else {
                throw MailWireError.protocolError("literal too large")
            }
            total += size
            pieces.append(IMAPPiece(text: line, literal: try await reader.bytes(size)))
        }
    }

    /// Sends one command and reads up to its completion. `answer` replies to a continuation.
    @discardableResult
    func command(_ args: [IMAPArg], answer: String? = nil) async throws
        -> (data: [IMAPResponse], done: IMAPResponse) {
        guard usable else { throw MailWireError.closed }
        do {
            return try await perform(args, answer: answer)
        } catch let refusal as IMAPRefusal {
            throw refusal
        } catch {
            close()
            throw error
        }
    }

    private func perform(_ args: [IMAPArg], answer: String?) async throws
        -> (data: [IMAPResponse], done: IMAPResponse) {
        tag += 1
        let name = "A\(tag)"
        var line = Array("\(name) ".utf8)
        var data: [IMAPResponse] = []
        var size = 0
        var done: IMAPResponse?

        func collect(_ response: IMAPResponse) throws -> Bool {
            switch response.kind {
            case .continuation: return true
            case .status(let tagged, let status):
                if tagged == name {
                    guard status == "OK" else {
                        throw IMAPRefusal(status: status, code: response.codeName, message: response.message)
                    }
                    done = response
                } else if status == "BYE" && !args.contains(where: { if case .raw("LOGOUT") = $0 { true } else { false } }) {
                    throw MailWireError.closed
                } else if !response.code.isEmpty {
                    data.append(response)
                }
            case .data:
                size += response.values.count + 1
                guard data.count < 500_000, size < IMAPParser.maxValues * 2 else {
                    throw MailWireError.protocolError("too many responses")
                }
                data.append(response)
            }
            return false
        }

        /// Waits until the server asks for the rest.
        func goAhead() async throws {
            while true {
                let next = try await response()
                if try collect(next) { return }
                if done != nil { throw MailWireError.protocolError("command ended early") }
            }
        }

        func literal(_ bytes: [UInt8]) async throws {
            let plus = has("LITERAL+") || (has("LITERAL-") && bytes.count <= 4096)
            line += Array("{\(bytes.count)\(plus ? "+" : "")}\r\n".utf8)
            try await stream.send(line)
            line = []
            if !plus { try await goAhead() }
            line = bytes
        }

        for arg in args {
            switch arg {
            case .raw(let text): line += Array(text.utf8)
            case .literal(let bytes): try await literal(bytes)
            case .string(let text), .mailbox(let text):
                let bytes = Array(text.utf8)
                guard !bytes.contains(0) else { throw MailWireError.protocolError("zero byte in a command") }
                if bytes.count < 500 && bytes.allSatisfy({ (0x20...0x7e).contains($0) }) {
                    line.append(UInt8(ascii: "\""))
                    for byte in bytes {
                        if byte == UInt8(ascii: "\"") || byte == UInt8(ascii: "\\") { line.append(UInt8(ascii: "\\")) }
                        line.append(byte)
                    }
                    line.append(UInt8(ascii: "\""))
                } else {
                    try await literal(bytes)
                }
            }
        }
        line += Array("\r\n".utf8)
        try await stream.send(line)
        var answer = answer
        while done == nil {
            let next = try await response()
            if try collect(next) {
                try await stream.send(Array(((answer ?? "*") + "\r\n").utf8))
                answer = nil
            }
        }
        lastUsed = Date()
        return (data, done!)
    }

    // MARK: Commands

    func noop() async throws { try await command([.raw("NOOP")]) }

    func list() async throws -> [IMAPFolder] {
        var args: [IMAPArg] = [.raw("LIST \"\" \"*\"")]
        if has("SPECIAL-USE") && has("LIST-EXTENDED") { args.append(.raw(" RETURN (SPECIAL-USE)")) }
        return try await command(args).data.compactMap { response in
            let v = response.values
            guard v.count >= 4, v[0].text?.uppercased() == "LIST", let attributes = v[1].list,
                  let wire = v[3].text, !wire.isEmpty, wire.utf8.count < 1000,
                  !wire.utf8.contains(where: { $0 == 0 || $0 == 13 || $0 == 10 }) else { return nil }
            return IMAPFolder(wire: wire.uppercased() == "INBOX" ? "INBOX" : wire, delimiter: v[2].text ?? "",
                              attributes: Set(attributes.compactMap { $0.text?.lowercased() }))
        }
    }

    private static func read(_ responses: [IMAPResponse], into box: inout IMAPSelected) {
        for response in responses {
            if response.values.count >= 2, response.values[1].text?.uppercased() == "EXISTS" {
                box.exists = Int(response.values[0].number ?? 0)
            }
            let value = response.code.count > 1 ? response.code[1].number ?? 0 : 0
            switch response.codeName {
            case "UIDVALIDITY" where UIDSet.valid(value): box.uidValidity = value
            case "UIDNEXT" where UIDSet.valid(value): box.uidNext = value
            case "HIGHESTMODSEQ": box.highestModSeq = value
            default: break
            }
        }
    }

    @discardableResult
    func select(_ mailbox: String) async throws -> IMAPSelected {
        selected = nil
        var args: [IMAPArg] = [.raw("SELECT "), .mailbox(mailbox)]
        if has("CONDSTORE") && !qresync { args.append(.raw(" (CONDSTORE)")) }
        let result = try await command(args)
        var box = IMAPSelected(mailbox: mailbox)
        Self.read(result.data + [result.done], into: &box)
        if !has("CONDSTORE") && !qresync { box.highestModSeq = 0 }
        guard box.uidValidity > 0 else { throw MailWireError.protocolError("no UIDVALIDITY") }
        // Not every server says it.
        if box.uidNext == 0 {
            box.uidNext = (try await search([.raw("ALL")]).max() ?? 0) + 1
        }
        selected = box
        return box
    }

    func fetch(_ set: UIDSet, _ items: String, changedSince: Int64? = nil) async throws
        -> (messages: [IMAPFetch], vanished: UIDSet) {
        var line = "UID FETCH \(set.written) (\(items))"
        if let changedSince { line += " (CHANGEDSINCE \(changedSince)\(qresync ? " VANISHED" : ""))" }
        let result = try await command([.raw(line)])
        var messages: [Int64: IMAPFetch] = [:], order: [Int64] = []
        var vanished = UIDSet([])
        for response in result.data {
            let v = response.values
            if v.first?.text?.uppercased() == "VANISHED", let text = v.last?.text {
                vanished.ranges += UIDSet(parsing: text).ranges
                continue
            }
            guard v.count >= 3, v[1].text?.uppercased() == "FETCH", let fields = v[2].list else { continue }
            var item = IMAPFetch(uid: 0)
            var index = 0
            while index + 1 < fields.count {
                let name = fields[index].text?.uppercased() ?? "", value = fields[index + 1]
                index += 2
                if name == "UID" { item.uid = value.number ?? 0 }
                else if name == "FLAGS" { item.flags = Set((value.list ?? []).compactMap { $0.text?.lowercased() }) }
                else if name == "INTERNALDATE" { item.internalDate = value.text.flatMap(Self.date) }
                else if name == "RFC822.SIZE" { item.size = value.number ?? 0 }
                else if name == "BODYSTRUCTURE" { item.structure = value }
                else if name.hasPrefix("BODY["), let end = name.firstIndex(of: "]") {
                    var section = String(name[name.index(name.startIndex, offsetBy: 5)..<end])
                    if section.hasPrefix("HEADER") { section = "HEADER" }
                    item.sections[section] = value.bytes ?? []
                }
            }
            // Unasked flag updates carry no UID.
            guard UIDSet.valid(item.uid) else { continue }
            if var known = messages[item.uid] {
                known.flags = item.flags ?? known.flags
                known.internalDate = item.internalDate ?? known.internalDate
                known.structure = item.structure ?? known.structure
                if item.size > 0 { known.size = item.size }
                known.sections.merge(item.sections) { _, new in new }
                messages[item.uid] = known
            } else {
                messages[item.uid] = item
                order.append(item.uid)
            }
        }
        return (order.compactMap { messages[$0] }, vanished)
    }

    static func date(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "d-MMM-yyyy HH:mm:ss Z"
        return formatter.date(from: text.trimmingCharacters(in: .whitespaces))
    }

    func search(_ criteria: [IMAPArg]) async throws -> [Int64] {
        let ascii = criteria.allSatisfy {
            switch $0 {
            case .string(let text): text.allSatisfy(\.isASCII)
            default: true
            }
        }
        let result = try await command([.raw(ascii ? "UID SEARCH " : "UID SEARCH CHARSET UTF-8 ")] + criteria)
        return result.data.filter { $0.values.first?.text?.uppercased() == "SEARCH" }
            .flatMap { $0.values.dropFirst().compactMap(\.number).filter(UIDSet.valid) }
    }

    func store(_ set: UIDSet, _ operation: String, _ flags: String) async throws {
        try await command([.raw("UID STORE \(set.written) \(operation).SILENT (\(flags))")])
    }

    /// The UIDs in the target, in the order of the source set.
    private func copied(_ responses: [IMAPResponse]) -> [Int64] {
        guard has("UIDPLUS") else { return [] }
        for response in responses where response.codeName == "COPYUID" && response.code.count > 3 {
            return UIDSet(parsing: response.code[3].text ?? "").ranges.flatMap { range in
                range.count < 10_000 ? Array(range) : []
            }
        }
        return []
    }

    /// Moves without ever a plain EXPUNGE. Returns the new UIDs when the server says them.
    func move(_ set: UIDSet, to mailbox: String) async throws -> [Int64] {
        if has("MOVE") {
            let result = try await command([.raw("UID MOVE \(set.written) "), .mailbox(mailbox)])
            return copied(result.data + [result.done])
        }
        let result = try await command([.raw("UID COPY \(set.written) "), .mailbox(mailbox)])
        try await delete(set)
        return copied(result.data + [result.done])
    }

    /// Marks as deleted and, with UIDPLUS, removes exactly these. Without it they stay marked and
    /// are treated as gone; a plain EXPUNGE would take what others marked too.
    func delete(_ set: UIDSet) async throws {
        try await store(set, "+FLAGS", "\\Deleted")
        if has("UIDPLUS") { try await command([.raw("UID EXPUNGE \(set.written)")]) }
    }

    /// Returns where it landed, when the server says.
    func append(_ message: [UInt8], to mailbox: String, flags: String) async throws -> (validity: Int64, uid: Int64)? {
        let done = try await command([.raw("APPEND "), .mailbox(mailbox), .raw(" (\(flags)) "), .literal(message)]).done
        guard has("UIDPLUS"), done.codeName == "APPENDUID", done.code.count > 2, let validity = done.code[1].number,
              let uid = done.code[2].number, UIDSet.valid(validity), UIDSet.valid(uid) else { return nil }
        return (validity, uid)
    }

    /// What the names of the user's own folders begin with, e.g. "INBOX.". Empty for most servers.
    func prefix() async -> String {
        if let known { return known }
        var found = ""
        if has("NAMESPACE"), let result = try? await command([.raw("NAMESPACE")]),
           let line = result.data.first(where: { $0.values.first?.text?.uppercased() == "NAMESPACE" }), line.values.count > 1 {
            found = line.values[1].list?.first?.list?.first?.text ?? ""
            if found.uppercased().hasPrefix("INBOX") { found = "INBOX" + found.dropFirst(5) }
        }
        known = found
        return found
    }

    func create(_ mailbox: String) async throws {
        try await command([.raw("CREATE "), .mailbox(mailbox)])
        _ = try? await command([.raw("SUBSCRIBE "), .mailbox(mailbox)])
    }

    func logout() async {
        _ = try? await command([.raw("LOGOUT")])
        close()
    }
}

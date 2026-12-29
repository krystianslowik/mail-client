import Foundation
import Testing
@testable import MailCore

/// A server that says what it is told to. `turns` are read in order, one after each line sent; the
/// first is the greeting. `#` in a turn becomes the tag of the command just sent.
final class ScriptedStream: MailStream, @unchecked Sendable {
    private let lock = NSLock()
    private var turns: [String]
    private var ready: [String]
    private(set) var sent: [String] = []
    private(set) var securedAfter: Int?
    private var tag = ""

    init(_ greeting: String, _ turns: [String]) {
        ready = [greeting]
        self.turns = turns
    }

    func receive() async throws -> [UInt8] {
        try lock.withLock {
            guard !ready.isEmpty else { throw MailWireError.closed }
            return Array(ready.removeFirst().utf8)
        }
    }

    func send(_ bytes: [UInt8]) async throws {
        lock.withLock {
            let text = String(decoding: bytes, as: UTF8.self)
            sent.append(text)
            if let first = text.split(separator: " ").first, first.hasPrefix("A"), Int(first.dropFirst()) != nil {
                tag = String(first)
            }
            if !turns.isEmpty {
                let turn = turns.removeFirst()
                if !turn.isEmpty { ready.append(turn.replacingOccurrences(of: "#", with: tag)) }
            }
        }
    }

    func startTLS() async throws { lock.withLock { securedAfter = sent.count } }
    func close() {}

    var dial: MailDial { { _ in self } }
}

private let imapEndpoint = ServerSettings.Endpoint(host: "imap.example.com", port: 993, security: .tls, username: "me")

struct IMAPParserTests {
    @Test func readsAFetchWithALiteralAndNesting() throws {
        let response = try IMAPParser.parse([
            IMAPPiece(text: Array("* 1 FETCH (UID 7 FLAGS (\\Seen) BODY[HEADER.FIELDS (SUBJECT)] {4}".utf8),
                      literal: Array("a\r\n\r".utf8)),
            IMAPPiece(text: Array(" X \"q\\\"uote\" NIL)".utf8)),
        ])
        #expect(response.kind == .data)
        #expect(response.values == [.atom("1"), .atom("FETCH"), .list([
            .atom("UID"), .atom("7"), .atom("FLAGS"), .list([.atom("\\Seen")]), .atom("BODY[HEADER.FIELDS (SUBJECT)]"),
            .string(Array("a\r\n\r".utf8)), .atom("X"), .string(Array("q\"uote".utf8)), .null,
        ])])
    }

    @Test func statusTextIsNotTokenized() throws {
        let response = try IMAPParser.parse([IMAPPiece(text: Array("A1 NO [AUTHENTICATIONFAILED] it's \"bad (".utf8))])
        #expect(response.kind == .status(tag: "A1", status: "NO") && response.codeName == "AUTHENTICATIONFAILED")
    }

    @Test func deepNestingIsPassedOverAndBrokenListsAreRefused() throws {
        let deep = "* X " + String(repeating: "(", count: 1000) + "\")\"" + String(repeating: ")", count: 1000) + " y"
        #expect(try IMAPParser.parse([IMAPPiece(text: Array(deep.utf8))]).values.last == .atom("y"))
        #expect(try IMAPParser.parse([IMAPPiece(text: Array("A1 NO [(] no".utf8))]).code.isEmpty)
        #expect(UIDSet(parsing: "0,9223372036854775807,4294967296,7").written == "7")
        #expect(throws: MailWireError.self) { try IMAPParser.parse([IMAPPiece(text: Array("* X (a".utf8))]) }
    }

    @Test func literalSizes() {
        #expect(IMAPParser.literalSize(Array("x {12}".utf8)) == 12)
        #expect(IMAPParser.literalSize(Array("x {12+}".utf8)) == 12)
        #expect(IMAPParser.literalSize(Array("x {-1}".utf8)) == nil)
        #expect(IMAPParser.literalSize(Array("x {99999999999999999999}".utf8)) == nil)
    }

    @Test func modifiedUTF7HandlesPolishNames() {
        for name in ["Wysłane", "Elementy usunięte", "Zażółć gęślą jaźń", "R&D", "😀"] {
            let wire = ModifiedUTF7.encode(name)
            #expect(wire.utf8.count == wire.unicodeScalars.count)
            #expect(ModifiedUTF7.decode(wire) == name)
        }
        #expect(ModifiedUTF7.encode("Wys&ane") == "Wys&-ane")
        #expect(ModifiedUTF7.decode("Wys&AUI-ane") == "Wysłane")
    }

    @Test func uidSetsStayRanges() {
        #expect(UIDSet([5, 1, 2, 3, 9]).written == "1:3,5,9")
        let huge = UIDSet(parsing: "1:4294967295")
        #expect(huge.contains(4_000_000_000))
    }

    @Test func bodyStructureGivesSectionsNamesAndEncodings() throws {
        let text = #"((("TEXT" "PLAIN" ("CHARSET" "utf-8") NIL NIL "QUOTED-PRINTABLE" 10 1)("TEXT" "HTML" NIL NIL NIL "7BIT" 10 1) "ALTERNATIVE")("APPLICATION" "PDF" ("NAME" "=?utf-8?B?xYJhLnBkZg==?=") NIL NIL "BASE64" 400 NIL ("ATTACHMENT" ("FILENAME*0*" "utf-8''%C5%82a" "FILENAME*1" ".pdf"))) "MIXED")"#
        let response = try IMAPParser.parse([IMAPPiece(text: Array("* X \(text)".utf8))])
        let parsed = try #require(IMAPMIME.parts(response.values[1]))
        #expect(parsed.part.mimeType == "multipart/mixed")
        #expect(Set(parsed.leaves.keys) == ["1.1", "1.2", "2"])
        let file = try #require(parsed.part.parts?.last)
        #expect(file.filename == "ła.pdf" && file.body?.size == 300 && file.body?.attachmentId == "2")
        #expect(parsed.part.parts?.first?.parts?.first?.body?.attachmentId == nil)
        let plain = IMAPMIME.decode(Array("=C5=82=C3=B3d=C5=BA=\r\n!".utf8), encoding: "quoted-printable")
        #expect(MIME.decode(plain, contentType: "charset=utf-8") == "łódź!")
    }
}

struct IMAPSessionTests {
    private let login = [
        "# OK done\r\n" ,
    ]

    private func session(_ turns: [String], endpoint: ServerSettings.Endpoint = imapEndpoint,
                         password: String = "secret") async throws -> (IMAPSession, ScriptedStream) {
        let stream = ScriptedStream("* OK ready\r\n", turns)
        let session = try await IMAPSession.open(endpoint, password: password, dial: stream.dial)
        return (session, stream)
    }

    private let capability = "* CAPABILITY IMAP4rev1\r\n# OK\r\n"

    @Test func whatPeopleAndServersWriteCannotAddACommand() async throws {
        let password = "a\" \\b) NOOP"
        let (session, stream) = try await session([capability, "# OK\r\n", capability, "+ go\r\n", "# OK\r\n"],
                                                  password: password)
        #expect(stream.sent[1] == "A2 LOGIN \"me\" \"a\\\" \\\\b) NOOP\"\r\n")
        // A line break never goes into a quoted string: it becomes a literal of known length.
        _ = try await session.command([.raw("SELECT "), .mailbox("x\r\nA9 DELETE INBOX")])
        #expect(stream.sent[3].hasPrefix("A4 SELECT {18}\r\n"))
        #expect(stream.sent[4] == "x\r\nA9 DELETE INBOX\r\n")
    }

    @Test func aPasswordWithALineBreakIsNeverSent() async throws {
        await #expect(throws: AuthError.self) {
            _ = try await self.session([self.capability], password: "a\r\nA9 LOGOUT")
        }
    }

    @Test func onlyARefusalAsksForTheLoginAgain() async throws {
        await #expect(throws: AuthError.self) {
            _ = try await self.session([self.capability, "# NO [AUTHENTICATIONFAILED] no\r\n"])
        }
        await #expect(throws: MailWireError.self) {
            _ = try await self.session([self.capability, "# NO [UNAVAILABLE] later\r\n"])
        }
    }

    @Test func startTLSHasNoWayBack() async throws {
        let endpoint = ServerSettings.Endpoint(host: "imap.example.com", port: 143, security: .startTLS, username: "me")
        // Not offered.
        var stream = ScriptedStream("* OK ready\r\n", ["* CAPABILITY IMAP4rev1\r\n# OK\r\n"])
        await #expect(throws: MailWireError.self) { _ = try await IMAPSession.open(endpoint, password: "p", dial: stream.dial) }
        #expect(!stream.sent.contains { $0.contains("LOGIN") })
        // Something slipped in after the OK, in the clear.
        stream = ScriptedStream("* OK ready\r\n", ["* CAPABILITY IMAP4rev1 STARTTLS\r\n# OK\r\n", "# OK go\r\nA3 OK fake\r\n"])
        await #expect(throws: MailWireError.self) { _ = try await IMAPSession.open(endpoint, password: "p", dial: stream.dial) }
        #expect(stream.securedAfter == nil && !stream.sent.contains { $0.contains("LOGIN") })
        // Logged in before TLS could start.
        stream = ScriptedStream("* PREAUTH hello\r\n", [])
        await #expect(throws: MailWireError.self) { _ = try await IMAPSession.open(endpoint, password: "p", dial: stream.dial) }
        // As it should go: the password only after TLS.
        stream = ScriptedStream("* OK ready\r\n", ["* CAPABILITY IMAP4rev1 STARTTLS\r\n# OK\r\n", "# OK go\r\n",
                                                    capability, "# OK\r\n", capability])
        _ = try await IMAPSession.open(endpoint, password: "p", dial: stream.dial)
        #expect(stream.securedAfter == 2 && stream.sent[3].contains("LOGIN"))
    }

    @Test func anOversizedLiteralClosesTheConnection() async throws {
        let (session, _) = try await session([capability, "# OK\r\n", capability, "* 1 FETCH (BODY[] {999999999}\r\n"])
        await #expect(throws: MailWireError.self) { _ = try await session.command([.raw("NOOP")]) }
        #expect(!session.usable)
    }

    @Test func deletingNeverExpungesEverything() async throws {
        // No UIDPLUS: the message stays marked.
        let (plain, stream) = try await session([capability, "# OK\r\n", capability, "# OK\r\n", "# OK\r\n"])
        _ = try await plain.move(UIDSet([3]), to: "Trash")
        #expect(stream.sent.suffix(2).map { $0.dropFirst(3) } == [
            "UID COPY 3 \"Trash\"\r\n", "UID STORE 3 +FLAGS.SILENT (\\Deleted)\r\n",
        ])
        let caps = "* CAPABILITY IMAP4rev1 UIDPLUS\r\n# OK\r\n"
        let (plus, second) = try await session([caps, "# OK\r\n", caps, "# OK\r\n", "# OK\r\n", "# OK\r\n"])
        _ = try await plus.move(UIDSet([3]), to: "Trash")
        #expect(second.sent.last == "A6 UID EXPUNGE 3\r\n")
        #expect(!second.sent.contains { $0.hasSuffix(" EXPUNGE\r\n") || $0.contains("CLOSE") })
    }
}

struct SMTPTests {
    private let endpoint = ServerSettings.Endpoint(host: "smtp.example.com", port: 465, security: .tls, username: "me")
    private let hello = "250-hello\r\n250 AUTH PLAIN\r\n"

    private func submit(_ turns: [String], to: [String] = ["to@example.com"],
                        message: String = "Subject: a\r\n\r\n.dot\nbare\r.\r\n") async throws -> ScriptedStream {
        let stream = ScriptedStream("220 ready\r\n", turns)
        try await SMTPClient.submit(Data(message.utf8), from: "me@example.com", to: to, endpoint: endpoint,
                                    password: "p", dial: stream.dial)
        return stream
    }

    private func failure(_ turns: [String], to: [String] = ["to@example.com"]) async -> (any Error)? {
        do { _ = try await submit(turns, to: to) } catch { return error }
        return nil
    }

    @Test func sendsWithDotsDoubledAndOnlyCRLF() async throws {
        let stream = try await submit([hello, "235 ok\r\n", "250 ok\r\n", "250 ok\r\n", "354 go\r\n", "250 queued\r\n"])
        #expect(stream.sent[5] == "Subject: a\r\n\r\n..dot\r\nbare\r\n..\r\n.\r\n")
    }

    @Test func addressesCannotAddCommands() async throws {
        for bad in ["a@b.com>\r\nRCPT TO:<x@y.com", "a b@c.com", "a@b.com\nDATA", "<a@b.com>"] {
            let error = await failure([], to: [bad])
            guard case .badRequest = error as? ProviderError else { Issue.record("\(bad) got \(String(describing: error))"); continue }
        }
    }

    @Test func saysWhatIsCertain() async {
        let before = [hello, "235 ok\r\n", "250 ok\r\n", "250 ok\r\n", "354 go\r\n"]
        // The line drops after the text: nobody knows.
        #expect(await failure(before + [""]) is SMTPUnconfirmed)
        // Refused for good, and refused for now.
        guard case .badRequest = await failure(before + ["554 spam\r\n"]) as? ProviderError else { Issue.record("554"); return }
        guard case .notSent = await failure(before + ["451 later\r\n"]) as? ProviderError else { Issue.record("451"); return }
        // Wrong password, and a line that drops before the text.
        guard case .notSent = await failure([hello, "535 no\r\n"]) as? ProviderError else { Issue.record("535"); return }
        guard case .notSent = await failure([hello, "235 ok\r\n", ""]) as? ProviderError else { Issue.record("drop"); return }
        // One refused recipient: no DATA at all.
        let error = await failure([hello, "235 ok\r\n", "250 ok\r\n", "550 who\r\n"])
        guard case .badRequest = error as? ProviderError else { Issue.record("550"); return }
    }

    @Test func startTLSIsRequiredWhenAskedFor() async {
        let endpoint = ServerSettings.Endpoint(host: "smtp.example.com", port: 587, security: .startTLS, username: "me")
        let stream = ScriptedStream("220 ready\r\n", ["250 hello\r\n"])
        await #expect(throws: (any Error).self) {
            try await SMTPClient.check(endpoint, password: "p", dial: stream.dial)
        }
        #expect(!stream.sent.contains { $0.hasPrefix("AUTH") })
    }
}

struct IMAPRulesTests {
    @Test func microsoftHostsTakeNoPasswords() {
        for host in ["outlook.office365.com", "smtp-mail.outlook.com", "IMAP-MAIL.OUTLOOK.COM.", "smtp.office365.com"] {
            #expect(IMAPSetup.isMicrosoft(host))
        }
        #expect(!IMAPSetup.isMicrosoft("imap.example.com") && !IMAPSetup.isMicrosoft("notoutlook.com"))
    }

    @Test func rolesComeFromTheServerThenTheOwner() {
        func folder(_ wire: String, _ attributes: Set<String> = []) -> IMAPFolder {
            IMAPFolder(wire: wire, delimiter: "/", attributes: attributes)
        }
        let folders = IMAPFolders.usable([
            folder("INBOX"), folder("Out", ["\\sent"]), folder(ModifiedUTF7.encode("Kosz")),
            folder("Wszystko", ["\\all"]), folder("SPAM"),
        ])
        #expect(folders.count == 4)
        let roles = IMAPFolders.roles(folders, chosen: [.sent: "SPAM", .trash: "Kosz", .spam: "gone"])
        #expect(roles == ["INBOX": .inbox, "Out": .sent, "Kosz": .trash])
        #expect(IMAPFolders.suggested(folders) == [.trash: "Kosz", .spam: "SPAM"])
    }

    @Test func searchCriteriaKeepTheLettersAsTyped() {
        let query = SearchQuery("from:Zielińska -subject:umowa is:unread label:Klienci faktura")
        let built = IMAPProvider.criteria(query, email: "me@example.com", labels: ["klienci": "Klienci"])
        #expect(built.only == ["Klienci"])
        let text = built.args.map {
            switch $0 {
            case .raw(let raw): raw
            case .string(let value): "<\(value)>"
            default: ""
            }
        }.joined()
        #expect(text == "FROM <Zielińska> NOT SUBJECT <umowa> UNSEEN TEXT <faktura>")
    }

    @Test func mailWithoutAMessageIDIsKnownByWhatAMoveKeeps() {
        let headers = IMAPMIME.headers(Array("Subject: a\r\nDate: b\r\n\r\n".utf8))
        #expect(IMAPProvider.headerKey(headers, size: 9) == IMAPProvider.headerKey(headers, size: 9))
        #expect(IMAPProvider.headerKey(headers, size: 9) != IMAPProvider.headerKey(headers, size: 10))
    }
}

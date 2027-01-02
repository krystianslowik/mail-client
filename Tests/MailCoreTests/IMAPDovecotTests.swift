import Foundation
import Testing
@testable import MailCore

// Needs Dovecot and an SMTP sink: run scripts/imap-test.sh. Skipped otherwise.

private let authority = ProcessInfo.processInfo.environment["IMAP_TEST_CA"]
private let trusted = NIOMail.dial(MailTrust(rootsFile: authority))
private let imap = ServerSettings.Endpoint(host: "localhost", port: 10993, security: .tls, username: "")
private let smtp = ServerSettings.Endpoint(host: "localhost", port: 11025, security: .startTLS, username: "test@example.com")

/// Cuts the line once the message text has gone out, before the server's answer is read.
private final class CutAfterData: MailStream, @unchecked Sendable {
    let inner: any MailStream
    private var cut = false
    init(_ inner: any MailStream) { self.inner = inner }
    func receive() async throws -> [UInt8] {
        if cut {
            // The server still gets the whole text.
            _ = try? await inner.receive()
            inner.close()
            throw MailWireError.closed
        }
        return try await inner.receive()
    }
    func send(_ bytes: [UInt8]) async throws {
        try await inner.send(bytes)
        if bytes.suffix(5) == Array("\r\n.\r\n".utf8)[...] { cut = true }
    }
    func startTLS() async throws { try await inner.startTLS() }
    func close() { inner.close() }
}

/// What another mail program would do.
private struct Other {
    let session: IMAPSession

    init(_ user: String) async throws {
        var endpoint = imap
        endpoint.username = user
        session = try await IMAPSession.open(endpoint, password: "pass", dial: trusted)
    }

    func deliver(_ subject: String, id: String?, to box: String = "INBOX", extra: String = "", body: String = "Treść") async throws {
        var text = "From: Ala <ala@example.com>\r\nTo: me@example.com\r\nSubject: \(subject)\r\nDate: Tue, 01 Dec 2026 10:00:00 +0000\r\n"
        if let id { text += "Message-ID: \(id)\r\n" }
        text += extra + "MIME-Version: 1.0\r\nContent-Type: text/plain; charset=UTF-8\r\n\r\n\(body)\r\n"
        _ = try await session.append(Array(text.utf8), to: ModifiedUTF7.encode(box), flags: "")
    }

    func uids(_ box: String) async throws -> [Int64] {
        try await session.select(ModifiedUTF7.encode(box))
        return try await session.search([.raw("UNDELETED")])
    }

    func move(_ uid: Int64, from: String, to: String) async throws {
        try await session.select(ModifiedUTF7.encode(from))
        _ = try await session.move(UIDSet([uid]), to: ModifiedUTF7.encode(to))
    }
}

private struct Account_ {
    let user: String
    let store: MailStore
    let tokens = MemoryTokenStore()
    let ignoring: Set<String>
    let other: Other

    init(ignoring: Set<String> = []) async throws {
        user = "u\(UUID().uuidString.prefix(8).lowercased())@example.com"
        self.ignoring = ignoring
        store = try MailStore()
        var endpoint = imap
        endpoint.username = user
        var setup = IMAPSetup(email: user, imap: endpoint, smtp: smtp, password: "pass", smtpPassword: "pass")
        setup.dial = trusted
        let found = try await setup.check(store)
        #expect(found.open.isEmpty)
        try await setup.add(store, tokens: tokens, chosen: [:])
        other = try await Other(user)
    }

    func provider(dial: @escaping MailDial = trusted) throws -> IMAPProvider {
        let account = try #require(try store.accounts().first)
        return IMAPProvider(account: account, store: store, tokens: tokens, dial: dial, ignoring: ignoring)
    }

    func sync(_ provider: IMAPProvider) async throws {
        try await SyncEngine(accountID: user, store: store, client: provider).sync()
    }

    func all() throws -> [Message] {
        let ids = try store.db.read { db in try String.fetchAll(db, sql: "SELECT id FROM message ORDER BY date, subject") }
        return try ids.compactMap { try store.message(user, $0) }
    }

    func one(_ subject: String) throws -> Message {
        let found = try all().filter { $0.subject == subject }
        #expect(found.count == 1, "\(subject): \(found.count)")
        return try #require(found.first)
    }
}

private let variants: [Set<String>] = [
    [], ["QRESYNC"], ["CONDSTORE", "QRESYNC"], ["MOVE", "UIDPLUS"],
    ["MOVE", "UIDPLUS", "CONDSTORE", "QRESYNC", "SPECIAL-USE", "LITERAL+", "LITERAL-"],
]

@Suite(.serialized, .enabled(if: authority != nil))
struct DovecotTests {
    @Test func certificatesAndNamesAreChecked() async throws {
        var endpoint = imap
        endpoint.username = "x@example.com"
        // Not our authority.
        await #expect(throws: MailWireError.self) {
            _ = try await IMAPSession.open(endpoint, password: "pass", dial: NIOMail.dial())
        }
        // The certificate says localhost.
        endpoint.host = "127.0.0.1"
        let wrong = endpoint
        await #expect(throws: MailWireError.self) {
            _ = try await IMAPSession.open(wrong, password: "pass", dial: trusted)
        }
        // STARTTLS on the plain port, with the same checks.
        endpoint.host = "localhost"
        endpoint.port = 10143
        endpoint.security = .startTLS
        let session = try await IMAPSession.open(endpoint, password: "pass", dial: trusted)
        await session.logout()
        let start = endpoint
        await #expect(throws: MailWireError.self) {
            _ = try await IMAPSession.open(start, password: "pass", dial: NIOMail.dial())
        }
        await #expect(throws: AuthError.self) {
            _ = try await IMAPSession.open(start, password: "wrong", dial: trusted)
        }
        var out = smtp
        out.host = "127.0.0.1"
        let badName = out
        await #expect(throws: (any Error).self) { try await SMTPClient.check(badName, password: "pass", dial: trusted) }
        await #expect(throws: (any Error).self) { try await SMTPClient.check(smtp, password: "pass", dial: NIOMail.dial()) }
        await #expect(throws: AuthError.self) { try await SMTPClient.check(smtp, password: "wrong", dial: trusted) }
    }

    @Test(arguments: variants) func syncsFlagsMovesAndDeletions(_ ignoring: Set<String>) async throws {
        let a = try await Account_(ignoring: ignoring)
        try await a.other.deliver("Pierwsza", id: "<1@example.com>", body: "Zażółć gęślą jaźń")
        try await a.other.deliver("=?UTF-8?B?xbzDs8WCxIc=?=", id: "<2@example.com>",
                                  extra: "References: <1@example.com>\r\n")
        try await a.other.deliver("Bez numeru", id: nil)
        let provider = try a.provider()
        let folder = try await provider.createLabel("Umowy żółte", kind: .folder)
        try await a.sync(provider)
        #expect(try a.all().count == 3)
        let first = try a.one("Pierwsza"), second = try a.one("żółć")
        #expect(first.bodyText?.contains("Zażółć gęślą jaźń") == true)
        #expect(first.labelIDs == ["INBOX", "UNREAD"] && first.threadID == second.threadID)
        #expect(try a.store.labels(a.user).contains { $0.name == "Umowy żółte" && $0.id == folder.id })

        // Here: read, starred, filed, archived, binned.
        let none = try a.one("Bez numeru")
        try a.store.apply(a.user, messageIDs: [first.id], add: ["STARRED"], remove: ["UNREAD"])
        try a.store.apply(a.user, messageIDs: [second.id], add: [folder.id], remove: ["INBOX"])
        try a.store.apply(a.user, messageIDs: [none.id], remove: ["INBOX"])
        try await a.sync(provider)
        #expect(try a.store.pendingChanges(a.user).isEmpty)
        #expect(try a.one("Pierwsza").labelIDs == ["INBOX", "STARRED"])
        #expect(try a.one("żółć").labelIDs == [folder.id, "UNREAD"])
        #expect(try a.one("Bez numeru").labelIDs == ["UNREAD"])
        #expect(try await a.other.uids("Archive").count == 1)
        #expect(try await a.other.uids("Umowy żółte").count == 1)
        #expect(try await a.other.uids("INBOX").count == 1)
        #expect(try a.all().map(\.id).sorted() == [first.id, second.id, none.id].sorted())

        try a.store.apply(a.user, messageIDs: [first.id], add: ["TRASH"], remove: ["INBOX"])
        try await a.sync(provider)
        #expect(try a.one("Pierwsza").labelIDs == ["TRASH", "STARRED"])

        // Elsewhere: unread again, moved back, deleted for good.
        try await a.other.move(try await a.other.uids("Trash")[0], from: "Trash", to: "INBOX")
        try await a.other.session.select("INBOX")
        try await a.other.session.store(UIDSet(try await a.other.uids("INBOX")), "-FLAGS", "\\Flagged \\Seen")
        try await a.other.session.select("Archive")
        try await a.other.session.delete(UIDSet(try await a.other.uids("Archive")))
        try await a.sync(provider)
        #expect(try a.one("Pierwsza").id == first.id)
        #expect(try a.one("Pierwsza").labelIDs == ["INBOX", "UNREAD"])
        #expect(try a.all().map(\.id).sorted() == [first.id, second.id].sorted())

        // A flag alone, which moves no UID and no count.
        try await a.other.session.select("INBOX")
        try await a.other.session.store(UIDSet(try await a.other.uids("INBOX")), "+FLAGS", "\\Seen")
        try await a.sync(provider)
        #expect(try a.one("Pierwsza").labelIDs == ["INBOX"])
    }

    @Test(arguments: variants) func changesQueuedHereSurviveWhatHappenedThere(_ ignoring: Set<String>) async throws {
        let a = try await Account_(ignoring: ignoring)
        try await a.other.session.create("Projekty")
        try await a.other.deliver("W folderze", id: "<p@example.com>", to: "Projekty")
        try await a.other.deliver("Bez numeru", id: nil, to: "Projekty")
        try await a.other.deliver("W odebranych", id: "<i@example.com>")
        let provider = try a.provider()
        try await a.sync(provider)
        let kept = try a.one("W folderze"), bare = try a.one("Bez numeru"), moved = try a.one("W odebranych")
        let label = MailLabel.local("Klient", kind: .label)
        try a.store.addLabel(a.user, label)
        try a.store.apply(a.user, messageIDs: [kept.id], add: ["STARRED", label.id])
        try a.store.apply(a.user, messageIDs: [bare.id], add: [label.id])
        try a.store.apply(a.user, messageIDs: [moved.id], add: ["STARRED"])

        // The folder is made anew, with the same mail: a new UIDVALIDITY.
        try await a.other.session.select("INBOX")
        try await a.other.session.command([.raw("DELETE \"Projekty\"")])
        try await Task.sleep(for: .seconds(1.5))
        try await a.other.session.create("Projekty")
        try await a.other.deliver("W folderze", id: "<p@example.com>", to: "Projekty")
        try await a.other.deliver("Bez numeru", id: nil, to: "Projekty")
        // And another program moves the third one.
        try await a.other.move(try await a.other.uids("INBOX")[0], from: "INBOX", to: "Archive")

        try await a.sync(provider)
        #expect(try a.store.pendingChanges(a.user).isEmpty)
        #expect(try a.one("W folderze").id == kept.id)
        #expect(try a.one("W folderze").labelIDs.isSuperset(of: ["STARRED", label.id]))
        #expect(try a.one("Bez numeru").id == bare.id)
        #expect(try a.one("Bez numeru").labelIDs.contains(label.id))
        #expect(try a.one("W odebranych").id == moved.id)
        #expect(try a.one("W odebranych").labelIDs.contains("STARRED"))
        #expect(!(try a.one("W odebranych").labelIDs.contains("INBOX")))
        try await a.other.session.select("Archive")
        #expect(try await a.other.session.search([.raw("FLAGGED")]).count == 1)
    }

    @Test(arguments: variants) func aRenamedFolderKeepsItsMailAndWhatIsQueued(_ ignoring: Set<String>) async throws {
        let a = try await Account_(ignoring: ignoring)
        try await a.other.session.create("Stare")
        try await a.other.deliver("W folderze", id: "<r@example.com>", to: "Stare")
        try await a.other.deliver("Bez numeru", id: nil, to: "Stare")
        let provider = try a.provider()
        try await a.sync(provider)
        let named = try a.one("W folderze"), bare = try a.one("Bez numeru")
        try a.store.apply(a.user, messageIDs: [named.id, bare.id], add: ["STARRED"])
        try await a.other.session.select("INBOX")
        try await a.other.session.command([.raw("RENAME \"Stare\" \"Nowe\"")])
        try await a.sync(provider)
        #expect(try a.one("W folderze").id == named.id && a.one("Bez numeru").id == bare.id)
        #expect(try a.one("W folderze").labelIDs == ["imap:Nowe", "STARRED", "UNREAD"])
        #expect(try a.one("Bez numeru").labelIDs.contains("STARRED"))
        #expect(try a.store.mailboxes(a.user).map(\.id).contains("Nowe"))
        #expect(!(try a.store.mailboxes(a.user).map(\.id).contains("Stare")))
    }

    @Test(arguments: variants) func ownMovesAreNotNewMail(_ ignoring: Set<String>) async throws {
        let a = try await Account_(ignoring: ignoring)
        try await a.other.deliver("Tam i z powrotem", id: "<t@example.com>")
        try await a.other.deliver("Bez numeru", id: nil)
        let provider = try a.provider()
        try await a.sync(provider)
        for subject in ["Tam i z powrotem", "Bez numeru"] {
            let message = try a.one(subject)
            var cursor = try await provider.startCursor()
            for (add, remove) in [([], ["INBOX"]), (["INBOX"], [String]())] {
                _ = try await provider.apply(PendingChange(messageID: message.id, add: add, remove: remove, throughSequence: 0))
                let changes = try await provider.changes(since: cursor)
                #expect(changes.added.isEmpty && changes.deleted.isEmpty)
                cursor = changes.cursor
            }
        }
    }

    private func thread(_ a: Account_) async throws {
        try await a.other.deliver("Pytanie", id: "<q@example.com>")
        try await a.other.deliver("Odp", id: "<r@example.com>", to: "Sent", extra: "In-Reply-To: <q@example.com>\r\nReferences: <q@example.com>\r\n")
    }

    @Test func wakingASnoozeLeavesTheAnswerInSent() async throws {
        let a = try await Account_()
        try await thread(a)
        let p = try a.provider()
        try await a.sync(p)
        let key = ThreadKey(a.user, try a.one("Pytanie").threadID)
        #expect(try a.one("Odp").threadID == key.threadID)
        _ = try a.store.snooze([key], until: Date().addingTimeInterval(1))
        try await a.sync(p)
        #expect(try await a.other.uids("Sent").count == 1)
        try await Task.sleep(for: .seconds(1.5))
        try await a.sync(p)
        #expect(try await a.other.uids("Sent").count == 1)
        #expect(try await a.other.uids("INBOX").count == 1)
    }

    @Test func filingAThreadLeavesSentAndDraftsAlone() async throws {
        let a = try await Account_()
        try await thread(a)
        try await a.other.deliver("Szkic", id: "<dr@example.com>", to: "Drafts", extra: "In-Reply-To: <q@example.com>\r\n")
        let p = try a.provider()
        _ = try await p.createLabel("Projekt", kind: .folder)
        try await a.sync(p)
        let key = ThreadKey(a.user, try a.one("Pytanie").threadID)
        let done = try MailActions(store: a.store).move([key], toFolder: "Projekt")
        try await a.sync(p)
        #expect(try await a.other.uids("Sent").count == 1)
        #expect(try await a.other.uids("Drafts").count == 1)
        try a.store.revert(done)
        try await a.sync(p)
        #expect(try await a.other.uids("Sent").count == 1)
        #expect(try await a.other.uids("Archive").count == 0)
    }

    @Test func takingBackATrashReturnsToTheFolder() async throws {
        let a = try await Account_()
        try await a.other.session.create("Projekt")
        try await a.other.deliver("W folderze", id: "<w@example.com>", to: "Projekt")
        let p = try a.provider()
        try await a.sync(p)
        let key = ThreadKey(a.user, try a.one("W folderze").threadID)
        let done = try MailActions(store: a.store).trash([key])
        try await a.sync(p)
        try a.store.revert(done)
        try await a.sync(p)
        #expect(try await a.other.uids("Projekt").count == 1)
        #expect(try await a.other.uids("INBOX").count == 0)
    }

    @Test(arguments: variants) func mailThatLeftAndCameBackIsNotNew(_ ignoring: Set<String>) async throws {
        let a = try await Account_(ignoring: ignoring)
        try await a.other.deliver("Wraca", id: "<back@example.com>")
        let p = try a.provider()
        try await a.sync(p)
        let m = try a.one("Wraca")
        let label = MailLabel.local("Klient", kind: .label)
        try a.store.addLabel(a.user, label)
        try a.store.apply(a.user, messageIDs: [m.id], add: [label.id])
        try await a.sync(p)
        #expect(try a.one("Wraca").labelIDs.contains(label.id))
        try await a.other.move(try await a.other.uids("INBOX")[0], from: "INBOX", to: "Archive")
        try await a.other.move(try await a.other.uids("Archive")[0], from: "Archive", to: "INBOX")
        let arrived = Count()
        try await SyncEngine(accountID: a.user, store: a.store, client: p, arrived: { arrived.n += $0.count }).sync()
        #expect(try a.one("Wraca").id == m.id)
        #expect(try a.one("Wraca").labelIDs.contains(label.id))
        #expect(arrived.n == 0)
    }

    @Test func aMailNestedTooDeepDoesNotStopTheSync() async throws {
        let a = try await Account_()
        var raw = "Subject: Deep\r\nMessage-ID: <deep@example.com>\r\nMIME-Version: 1.0\r\n"
        for level in 0..<60 { raw += "Content-Type: multipart/mixed; boundary=b\(level)\r\n\r\n--b\(level)\r\n" }
        raw += "Content-Type: text/plain\r\n\r\nx\r\n"
        for level in (0..<60).reversed() { raw += "--b\(level)--\r\n" }
        _ = try await a.other.session.append(Array(raw.utf8), to: "INBOX", flags: "")
        try await a.other.deliver("Po nim", id: "<after@example.com>")
        try await a.sync(try a.provider())
        #expect(try a.all().count == 2)
    }

    @Test func aCopyTheServerFiledItselfIsNotDoubled() async throws {
        let a = try await Account_()
        let provider = try a.provider()
        try await a.sync(provider)
        let draft = try a.store.saveDraft(Draft(accountID: a.user, to: [Address(email: "z@example.com")], subject: "Raz"))
        try await a.other.deliver("Raz", id: draft.rfcMessageID, to: "Sent")
        try a.store.queueSend(draft.id, at: Date())
        try await a.sync(provider)
        #expect(try await a.other.uids("Sent").count == 1)
        #expect(try await a.other.uids("Drafts").isEmpty)
    }

    @Test func attachmentsSearchAndPages() async throws {
        let a = try await Account_()
        let file = Data((0..<200_000).map { UInt8($0 % 251) })
        let raw = "From: ala@example.com\r\nSubject: Załącznik\r\nMessage-ID: <f@example.com>\r\nMIME-Version: 1.0\r\n"
            + "Content-Type: multipart/mixed; boundary=b\r\n\r\n--b\r\nContent-Type: text/plain; charset=UTF-8\r\n\r\nW załączniku.\r\n"
            + "--b\r\nContent-Type: application/octet-stream\r\nContent-Disposition: attachment; filename*=UTF-8''%C5%82%C4%85ka.bin\r\n"
            + "Content-Transfer-Encoding: base64\r\n\r\n"
            + file.base64EncodedString(options: [.lineLength76Characters, .endLineWithCarriageReturn, .endLineWithLineFeed])
            + "\r\n--b--\r\n"
        _ = try await a.other.session.append(Array(raw.utf8), to: "INBOX", flags: "\\Seen")
        for number in 1...7 { try await a.other.deliver("List \(number)", id: "<n\(number)@example.com>") }
        let provider = try a.provider()
        try await SyncEngine(accountID: a.user, store: a.store, client: provider, pageSize: 3).sync()
        #expect(try a.all().count == 8)
        let message = try a.one("Załącznik")
        let part = try #require(message.attachments.first)
        #expect(part.filename == "łąka.bin" && message.bodyText?.contains("W załączniku.") == true)
        let content = try await provider.attachment(part, of: message.id)
        #expect(content.data == file)
        #expect(try await provider.search(SearchQuery("subject:załącznik"), limit: 10) == [message.id])
        #expect(try await provider.header("Subject", of: message.id) == "Załącznik")
    }

    @Test func draftsAreSentOnceAndFiledOnce() async throws {
        let a = try await Account_()
        let provider = try a.provider()
        try await a.sync(provider)
        let subject = "Oferta \(UUID().uuidString.prefix(8))"
        var draft = try a.store.saveDraft(Draft(accountID: a.user, to: [Address(name: "Żaneta", email: "z@example.com")],
                                                subject: subject, body: "Pierwsza wersja\n.kropka"))
        try a.store.attach(draft.id, filename: "umowa.pdf", mimeType: "application/pdf", data: Data(count: 5000))
        try await a.sync(provider)
        #expect(try await a.other.uids("Drafts").count == 1)
        draft = try #require(try a.store.draft(draft.id))
        draft.body = "Druga wersja\n.kropka"
        draft.bcc = [Address(email: "ukryty@example.com")]
        draft = try a.store.saveDraft(draft)
        try await a.sync(provider)
        #expect(try await a.other.uids("Drafts").count == 1)
        #expect(try a.one(subject).bodyText?.contains("Druga wersja") == true)
        try a.store.queueSend(draft.id, at: Date())
        try await a.sync(provider)
        try await a.sync(provider)
        #expect(try a.store.draft(draft.id) == nil)
        #expect(try await a.other.uids("Drafts").isEmpty)
        #expect(try await a.other.uids("Sent").count == 1)
        #expect(try a.one(subject).labelIDs == ["SENT"])
        #expect(try await delivered(subject) == 1)
    }

    @Test func aLineLostAfterDataIsNotSentAgain() async throws {
        let a = try await Account_()
        let dial: MailDial = { endpoint in
            let stream = try await trusted(endpoint)
            return endpoint.port == smtp.port ? CutAfterData(stream) : stream
        }
        let provider = try a.provider(dial: dial)
        try await a.sync(provider)
        let subject = "Niepewne \(UUID().uuidString.prefix(8))"
        let draft = try a.store.saveDraft(Draft(accountID: a.user, to: [Address(email: "z@example.com")], subject: subject))
        try a.store.queueSend(draft.id, at: Date())
        await #expect(throws: SMTPUnconfirmed.self) { try await a.sync(provider) }
        // Later, when the engine asks what became of it.
        let later = Date().addingTimeInterval(600)
        try await SyncEngine(accountID: a.user, store: a.store, client: provider, now: { later }).sync()
        #expect(try a.store.draft(draft.id)?.state == .failed)
        #expect(try a.store.draft(draft.id)?.error == "unconfirmed")
        try await SyncEngine(accountID: a.user, store: a.store, client: provider, now: { later }).sync()
        #expect(try await delivered(subject) == 1)
    }

    @Test func mailStillArrivesWhenSendingFails() async throws {
        let a = try await Account_()
        try a.tokens.save("wrong", for: a.user + "#smtp")
        let provider = try a.provider()
        try await a.sync(provider)
        try await a.other.deliver("Przyszło", id: "<in@example.com>")
        let draft = try a.store.saveDraft(Draft(accountID: a.user, to: [Address(email: "z@example.com")], subject: "Czeka"))
        try a.store.queueSend(draft.id, at: Date())
        await #expect(throws: ProviderError.self) { try await a.sync(provider) }
        #expect(try a.one("Przyszło").labelIDs.contains("INBOX"))
        #expect(try a.store.draft(draft.id)?.state == .queued)
    }

    /// How many messages with this subject the sink took.
    private func delivered(_ subject: String) async throws -> Int {
        let url = URL(string: "http://127.0.0.1:18025/api/v1/search?query=subject:%22\(subject.replacingOccurrences(of: " ", with: "%20"))%22")!
        let response = try await URLSessionTransport().send(HTTPRequest(url: url))
        let json = try JSONSerialization.jsonObject(with: response.body) as? [String: Any]
        return (json?["messages"] as? [Any])?.count ?? -1
    }
}

private final class Count: @unchecked Sendable { var n = 0 }

import Foundation
import GRDB
import Testing
@testable import MailCore

/// A server with mailboxes, ids that change on a move and no labels of its own: what IMAP is to
/// the engine. All data is synthetic.
private final class FakeFolders: MailProvider, @unchecked Sendable {
    struct Mail { var header: String; var references = ""; var unread = false }

    let store: MailStore
    var boxes: [String: [Int64: Mail]] = ["INBOX": [:], "Archive": [:]]
    var validity: [String: Int64] = ["INBOX": 1, "Archive": 1]
    var next: Int64 = 100
    var capabilities: ProviderCapabilities = [.archive, .remoteSearch]
    var sent: [OutgoingMessage] = []
    var sendError: (any Error)?
    var status = SendStatus.unknown
    var failMessages = false

    init(_ store: MailStore) { self.store = store }

    func put(_ box: String, _ mail: Mail) {
        next += 1
        boxes[box]![next] = mail
    }

    private func scan() throws -> Set<String> {
        var ids: Set<String> = []
        for (box, mails) in boxes {
            for (uid, mail) in mails.sorted(by: { $0.key < $1.key }) {
                ids.insert(try store.localID("me", at: ServerLocation(mailboxID: box, uidValidity: validity[box]!, uid: uid),
                                             messageID: mail.header))
            }
        }
        return ids
    }

    private func find(_ id: String) throws -> (box: String, uid: Int64, mail: Mail)? {
        for l in try store.locations("me", id) where validity[l.mailboxID] == l.uidValidity {
            if let mail = boxes[l.mailboxID]?[l.uid] { return (l.mailboxID, l.uid, mail) }
        }
        return nil
    }

    private func labelIDs(_ box: String, _ mail: Mail) -> Set<String> {
        mail.unread ? [box, "UNREAD"] : [box]
    }

    func labels() async throws -> [MailLabel] {
        [MailLabel(id: "Archive", name: "Archive", isSystem: false, kind: .folder)]
    }
    func createLabel(_ name: String, kind: LabelKind) async throws -> MailLabel { .local(name, kind: kind) }
    func startCursor() async throws -> String { String(next) }

    func list(_ scope: ListScope, pageToken: String?, pageSize: Int) async throws -> MessagePage {
        MessagePage(ids: scope == .recent || scope == .all ? try scan().sorted() : [])
    }

    func changes(since cursor: String) async throws -> ChangeSet {
        let before = try boxes.keys.flatMap { try store.locations("me", mailbox: $0) }
        let now = try scan()
        let stale = before.map(\.location).filter {
            validity[$0.mailboxID] != $0.uidValidity || boxes[$0.mailboxID]?[$0.uid] == nil
        }
        try store.removeLocations("me", stale)
        // New by the saved cursor, so a run that fails and repeats says the same.
        var added: Set<String> = []
        for id in now where try store.locations("me", id).contains(where: { $0.uid > Int64(cursor)! }) {
            added.insert(id)
        }
        return ChangeSet(added: added, changed: now, deleted: try store.unlocated("me"), cursor: String(next))
    }

    func messages(_ ids: [String], includeBody: Bool) async throws -> [Message] {
        if failMessages { throw URLError(.timedOut) }
        return try ids.compactMap { id in
            guard let found = try find(id) else { return nil }
            let thread = try store.threadID("me", messageID: found.mail.header, references: found.mail.references,
                                            fallback: id)
            return Message(id: id, threadID: thread, date: Date(timeIntervalSince1970: Double(found.uid)),
                           subject: "Temat", labelIDs: labelIDs(found.box, found.mail),
                           messageIDHeader: found.mail.header, references: found.mail.references,
                           bodyText: includeBody ? "tekst" : nil)
        }
    }

    func currentLabels(_ ids: [String]) async throws -> [String: Set<String>] {
        var result: [String: Set<String>] = [:]
        for id in ids { if let found = try find(id) { result[id] = labelIDs(found.box, found.mail) } }
        return result
    }

    func apply(_ change: PendingChange) async throws -> Set<String> {
        #expect(!(change.add + change.remove).contains { $0.hasPrefix("local:") })
        guard let found = try find(change.messageID) else { throw ProviderError.notFound }
        guard change.remove.contains("INBOX") else { return labelIDs(found.box, found.mail) }
        boxes[found.box]![found.uid] = nil
        put("Archive", found.mail)
        _ = try store.removeLocations("me", store.locations("me", change.messageID))
        try store.setLocation("me", change.messageID,
                              at: ServerLocation(mailboxID: "Archive", uidValidity: validity["Archive"]!, uid: next))
        return labelIDs("Archive", found.mail)
    }

    func header(_ name: String, of messageID: String) async throws -> String { "" }
    func attachment(_ wanted: MailCore.Attachment, of messageID: String) async throws -> AttachmentContent {
        throw ProviderError.notFound
    }
    func saveDraft(id: String?, message: OutgoingMessage) async throws -> RemoteDraft { throw ProviderError.notFound }
    func draftID(holding messageID: String) async throws -> String? { nil }
    func deleteDraft(_ id: String) async throws {}
    func send(draftID: String?, message: @Sendable () throws -> OutgoingMessage) async throws {
        sent.append(try message())
        if let sendError { throw sendError }
    }
    func sendStatus(draftID: String?, rfcMessageID: String) async throws -> SendStatus { status }
    func search(_ query: SearchQuery, limit: Int) async throws -> [String] { [] }
    func signature(_ email: String) async throws -> String { "" }
}

private final class Clock: @unchecked Sendable {
    var date = Date(timeIntervalSince1970: 1_800_000_000)
}

private final class Arrivals: @unchecked Sendable {
    var ids: [String] = []
}

struct ProviderTests {
    private let store: MailStore
    private let server: FakeFolders
    private let clock = Clock()

    init() throws {
        store = try MailStore()
        try store.addAccount(id: "me", email: "me@example.com", kind: .imap)
        server = FakeFolders(store)
    }

    private func sync() async throws {
        let clock = clock
        try await SyncEngine(accountID: "me", store: store, client: server, now: { clock.date }).sync()
    }

    private func only(_ header: String) throws -> Message {
        let ids = try store.db.read { db in
            try String.fetchAll(db, sql: "SELECT id FROM message WHERE message_id_header = ?", arguments: [header])
        }
        #expect(ids.count == 1)
        return try #require(try store.message("me", ids[0]))
    }

    @Test func aMoveKeepsTheLocalIDAndLocalLabels() async throws {
        server.put("INBOX", .init(header: "<a@example.com>"))
        try await sync()
        let id = try only("<a@example.com>").id
        let label = MailLabel.local("Klient", kind: .label)
        try store.addLabel("me", label)
        try store.apply("me", messageIDs: [id], add: [label.id])
        try await sync()
        #expect(try store.pendingChanges("me").isEmpty)
        #expect(try store.message("me", id)?.labelIDs == ["INBOX", label.id])
        // Archived here: the server gives it another UID in another mailbox.
        try store.apply("me", messageIDs: [id], remove: ["INBOX"])
        try await sync()
        #expect(try only("<a@example.com>").id == id)
        #expect(try store.message("me", id)?.labelIDs == ["Archive", label.id])
        // Moved back by another client.
        let mail = server.boxes["Archive"]!.values.first!
        server.boxes["Archive"] = [:]
        server.put("INBOX", mail)
        try await sync()
        #expect(try only("<a@example.com>").id == id)
        #expect(try store.message("me", id)?.labelIDs == ["INBOX", label.id])
        #expect(try store.labels("me").map(\.name).sorted() == ["Archive", "Klient"])
        #expect(try store.folderNames() == ["archive"])
    }

    @Test func aNewUIDValidityRefetchesNothingAway() async throws {
        server.put("INBOX", .init(header: "<a@example.com>"))
        server.put("Archive", .init(header: "<b@example.com>"))
        try await sync()
        let a = try only("<a@example.com>").id, b = try only("<b@example.com>").id
        server.validity["INBOX"] = 2
        try await sync()
        #expect(try only("<a@example.com>").id == a && only("<b@example.com>").id == b)
        #expect(try store.locations("me", a).map(\.uidValidity) == [2])
        server.boxes["INBOX"] = [:]
        try await sync()
        #expect(try store.message("me", a) == nil && store.locations("me", a).isEmpty)
        #expect(try store.message("me", b) != nil)
    }

    @Test func aParentThatArrivesLateJoinsItsAnswers() async throws {
        server.put("INBOX", .init(header: "<b@example.com>", references: "<a@example.com>"))
        server.put("INBOX", .init(header: "<d@example.com>", references: "<c@example.com>"))
        server.put("INBOX", .init(header: "<x@example.com>"))
        try await sync()
        // The same subject joins nothing.
        #expect(try Set(store.threads(.inbox).map(\.threadID)).count == 3)
        server.put("INBOX", .init(header: "<c@example.com>", references: "<a@example.com>"))
        try await sync()
        let threads = try ["a", "b", "c", "d"].dropFirst().map { try only("<\($0)@example.com>").threadID }
        #expect(Set(threads).count == 1)
        #expect(try only("<x@example.com>").threadID != threads[0])
        #expect(try store.threads(.inbox).count == 2)
    }

    @Test func aParentInTheSameBatchStillJoinsItsAnswers() throws {
        let mails = [("<b@example.com>", "<a@example.com>"), ("<d@example.com>", "<c@example.com>"),
                     ("<c@example.com>", "<a@example.com>")]
        // All built before any is stored, as `messages()` returns them.
        let batch = try mails.map { header, references in
            let thread = try store.threadID("me", messageID: header, references: references, fallback: header)
            return Message(id: header, threadID: thread, date: Date(), labelIDs: ["INBOX"],
                           messageIDHeader: header, references: references)
        }
        for message in batch { try store.save("me", message) }
        #expect(try store.threads(.inbox).map(\.messageCount) == [3])
    }

    @Test func aFailedRunLosesNeitherDeletionNorArrival() async throws {
        server.put("INBOX", .init(header: "<a@example.com>"))
        try await sync()
        let a = try only("<a@example.com>").id
        server.boxes["INBOX"] = [:]
        server.put("INBOX", .init(header: "<b@example.com>", unread: true))
        server.failMessages = true
        await #expect(throws: URLError.self) { try await sync() }
        server.failMessages = false
        let arrivals = Arrivals()
        let clock = clock
        try await SyncEngine(accountID: "me", store: store, client: server, now: { clock.date },
                             arrived: { arrivals.ids += $0.map(\.id) }).sync()
        #expect(try store.message("me", a) == nil)
        #expect(try arrivals.ids == [only("<b@example.com>").id])
    }

    @Test func anAccountKeepsItsKind() {
        #expect(throws: ProviderError.self) { try store.addAccount(id: "me", email: "me@example.com") }
    }

    private func queued() throws -> Draft {
        let draft = try store.saveDraft(Draft(accountID: "me", to: [Address(email: "a@example.com")],
                                              bcc: [Address(email: "hidden@example.com")], subject: "s", body: "b"))
        try store.queueSend(draft.id, at: clock.date)
        return draft
    }

    @Test func anAccountWithoutServerDraftsSendsDirectly() async throws {
        server.capabilities = [.archive]
        let draft = try queued()
        server.sendError = ProviderError.notSent("offline")
        await #expect(throws: ProviderError.self) { try await sync() }
        #expect(try store.draft(draft.id)?.state == .queued)
        server.sendError = nil
        try await sync()
        #expect(try store.draft(draft.id) == nil)
        let message = try #require(server.sent.last)
        #expect(message.recipients.map(\.email) == ["a@example.com", "hidden@example.com"])
        #expect(!String(decoding: message.data(includingBcc: false), as: UTF8.self).contains("hidden@example.com"))
    }

    @Test func anUncertainSendIsNotRepeated() async throws {
        server.capabilities = [.archive]
        let draft = try queued()
        server.sendError = URLError(.networkConnectionLost)
        await #expect(throws: URLError.self) { try await sync() }
        server.sendError = nil
        clock.date += 3600
        try await sync()
        #expect(server.sent.count == 1)
        #expect(try store.draft(draft.id)?.state == .failed)
    }

    @Test func upgradingAUsedV10DatabaseMakesEveryAccountGmail() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("v10-\(UUID().uuidString).db").path
        defer { for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + suffix) } }
        do {
            let old = try DatabaseQueue(path: path)
            try Schema.migrator.migrate(old, upTo: "v10")
            try old.write { db in
                try db.execute(sql: """
                    INSERT INTO account (id, email, worker) VALUES ('me', 'me@example.com', 1);
                    INSERT INTO sync_state (account_id, history_id, bins_listed) VALUES ('me', '5', 1);
                    INSERT INTO label (account_id, id, name, is_system, kind) VALUES ('me', 'L1', 'Klient', 0, 'folder');
                    INSERT INTO message (account_id, id, thread_id, date, subject, snippet, message_id_header,
                      reference_ids, list_id, list_unsubscribe, body_text, generation) VALUES
                      ('me', 'm1', 't1', 1, 's', 's', '<a@example.com>', '', '', '', 'tekst', 1);
                    INSERT INTO message_label VALUES ('me', 'm1', 'L1');
                    INSERT INTO pending_label (account_id, message_id, label_id, present) VALUES ('me', 'm1', 'INBOX', 1);
                    DELETE FROM thread_dirty;
                    """)
            }
            try old.close()
        }
        let store = try MailStore(path: path)
        let account = try #require(try store.accounts().first)
        #expect(account.kind == .gmail && account.server == ServerSettings() && account.worker)
        #expect(account.capabilities == .all)
        #expect(try store.labels("me").map(\.isLocal) == [false])
        #expect(try store.message("me", "m1")?.labelIDs == ["INBOX", "L1"])
        #expect(try store.pendingChanges("me").map(\.add) == [["INBOX"]])
        #expect(try store.syncState("me").historyID == "5" && store.locations("me", "m1").isEmpty)
    }

    @Test func serverSettingsAndMissingCapabilitiesAreKept() throws {
        let server = ServerSettings(imap: .init(host: "imap.example.com", port: 993, security: .tls, username: "me"),
                                    missing: [.spam])
        try store.addAccount(id: "me", email: "me@example.com", kind: .imap, server: server)
        let account = try #require(try store.accounts().first)
        #expect(account.server == server)
        #expect(!account.capabilities.contains(.spam) && account.capabilities.contains(.archive))
        #expect(!account.capabilities.contains(.worker))
    }
}

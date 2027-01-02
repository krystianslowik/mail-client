import Crypto
import Foundation

/// IMAP for reading, SMTP for sending. See docs/providers.md.
///
/// One connection, used by one operation at a time. A label is a folder; `INBOX`, `SENT`, `DRAFT`,
/// `TRASH` and `SPAM` are the folders with those roles. Archive is a folder that adds no label.
public actor IMAPProvider: MailProvider {
    public nonisolated let capabilities: ProviderCapabilities
    private let accountID: String
    private let email: String
    private let server: ServerSettings
    private let store: MailStore
    private let tokens: any TokenStore
    private let dial: MailDial
    private let ignoring: Set<String>
    private var session: IMAPSession?
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    /// The UIDs of one mailbox while it is being paged through.
    /// Where this provider's own moves put messages: not new mail when it is listed.
    private var moved: Set<String> = []
    /// Folders still recorded that the server no longer lists, until a whole run has looked for
    /// what was in them.
    private var vanishedFolders: Set<String> = []
    private var listed: (mailbox: String, validity: Int64, query: String, uids: [Int64])?

    static let headerFields = "BODY.PEEK[HEADER.FIELDS (MESSAGE-ID DATE FROM SUBJECT)]"
    /// Text beyond this is cut off.
    static let textLimit = 2 << 20
    static let attachmentLimit = 200 << 20
    static let labelPrefix = "imap:"

    public init(account: Account, store: MailStore, tokens: any TokenStore,
                dial: @escaping MailDial = NIOMail.dial()) {
        capabilities = account.capabilities
        accountID = account.id
        email = account.email
        server = account.server
        self.store = store
        self.tokens = tokens
        self.dial = dial
        ignoring = []
    }

    /// For tests: a server that has less.
    init(account: Account, store: MailStore, tokens: any TokenStore, dial: @escaping MailDial, ignoring: Set<String>) {
        capabilities = account.capabilities
        accountID = account.id
        email = account.email
        server = account.server
        self.store = store
        self.tokens = tokens
        self.dial = dial
        self.ignoring = ignoring
    }

    // MARK: Connection

    private func lock() async {
        if !busy {
            busy = true
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    private func unlock() {
        if waiters.isEmpty { busy = false } else { waiters.removeFirst().resume() }
    }

    /// Refusals that may well not be repeated.
    private static let passing: Set<String> = ["UNAVAILABLE", "INUSE", "LIMIT", "SERVERBUG"]

    /// With `final` the caller's queue drops what the server refuses, instead of asking forever.
    private func locked<T: Sendable>(final: Bool = false, _ body: (IMAPSession) async throws -> T) async throws -> T {
        await lock()
        defer { unlock() }
        do {
            return try await body(try await connected())
        } catch let refusal as IMAPRefusal {
            // The queue keeps what was not done; a change the server refuses for good is dropped.
            if refusal.code == "NOPERM" || refusal.code == "CANNOT" || (final && !Self.passing.contains(refusal.code)) {
                throw ProviderError.badRequest(refusal.description)
            }
            throw ProviderError.http(0, refusal.description)
        }
    }

    private func password(_ id: String) throws -> String {
        guard let password = try tokens.refreshToken(id) else { throw AuthError.reauthorizationRequired }
        return password
    }

    private func connected() async throws -> IMAPSession {
        if let session, session.usable {
            // Servers drop idle connections; better to find out before a command that changes things.
            if Date().timeIntervalSince(session.lastUsed) < 20 { return session }
            // After a sleep the line may be dead without saying so.
            let watchdog = Task {
                try await Task.sleep(for: .seconds(10))
                session.abort()
            }
            let alive = (try? await session.noop()) != nil
            watchdog.cancel()
            if alive { return session }
        }
        session = nil
        guard let endpoint = server.imap else { throw AuthError.reauthorizationRequired }
        let fresh = try await IMAPSession.open(endpoint, password: try password(accountID), dial: dial,
                                               ignoring: ignoring)
        session = fresh
        return fresh
    }

    // MARK: Folders

    private func stored() throws -> [String: ServerMailbox] {
        Dictionary(try store.mailboxes(accountID).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    /// Lists the folders and records them with their roles. A chosen role outlives the listing.
    @discardableResult
    private func refresh(_ session: IMAPSession) async throws -> [ServerMailbox] {
        let folders = IMAPFolders.usable(try await session.list())
        guard folders.contains(where: { $0.wire == "INBOX" }) else { throw MailWireError.protocolError("no inbox") }
        var known = try stored()
        var chosen: [MailboxRole: String] = [:]
        for box in known.values where box.role != .other { chosen[box.role] = box.id }
        let roles = IMAPFolders.roles(folders, chosen: chosen), prefix = await session.prefix()
        var boxes: [ServerMailbox] = []
        for folder in folders {
            var box = known.removeValue(forKey: folder.wire) ?? ServerMailbox(id: folder.wire, name: "")
            box.name = IMAPFolders.name(folder, under: prefix)
            box.role = roles[folder.wire] ?? .other
            box.delimiter = folder.delimiter
            try store.saveMailbox(accountID, box)
            boxes.append(box)
        }
        // Kept until `changes` has looked everywhere: their places say what moved where.
        vanishedFolders = Set(known.keys)
        return boxes.sorted { (Self.order($0.role), $0.id) < (Self.order($1.role), $1.id) }
    }

    private static func order(_ role: MailboxRole) -> Int {
        [.inbox: 0, .sent: 1, .drafts: 2, .archive: 3, .other: 4, .trash: 5, .spam: 6][role] ?? 4
    }

    private func folders(_ session: IMAPSession) async throws -> [ServerMailbox] {
        let known = try store.mailboxes(accountID)
        if known.isEmpty { return try await refresh(session) }
        return known.filter { !vanishedFolders.contains($0.id) }
            .sorted { (Self.order($0.role), $0.id) < (Self.order($1.role), $1.id) }
    }

    /// Nil when the server refuses to open a folder other than the inbox: the rest still syncs.
    private func open(_ session: IMAPSession, _ box: ServerMailbox) async throws -> IMAPSelected? {
        do {
            return try await session.select(box.id)
        } catch let refusal as IMAPRefusal where box.role != .inbox && !Self.passing.contains(refusal.code) {
            return nil
        }
    }

    private func box(_ role: MailboxRole, _ session: IMAPSession) async throws -> ServerMailbox? {
        try await folders(session).first { $0.role == role }
    }

    private static func label(_ box: ServerMailbox) -> String? {
        switch box.role {
        case .inbox: "INBOX"
        case .sent: "SENT"
        case .drafts: "DRAFT"
        case .trash: "TRASH"
        case .spam: "SPAM"
        case .archive: nil
        case .other: labelPrefix + box.id
        }
    }

    private static func labels(_ places: [(box: ServerMailbox, flags: Set<String>)]) -> Set<String> {
        var labels: Set<String> = []
        for place in places {
            if let label = label(place.box) { labels.insert(label) }
            if place.flags.contains("\\flagged") { labels.insert("STARRED") }
            if place.flags.contains("\\draft") { labels.insert("DRAFT") }
        }
        // Read in one place is read: the first place is the one that counts.
        if let first = places.first, !first.flags.contains("\\seen") { labels.insert("UNREAD") }
        return labels
    }

    public func labels() async throws -> [MailLabel] {
        try await locked { session in
            try await refresh(session).filter { $0.role == .other }.map {
                MailLabel(id: Self.labelPrefix + $0.id, name: $0.name, isSystem: false, kind: .folder)
            }
        }
    }

    public func createLabel(_ name: String, kind: LabelKind) async throws -> MailLabel {
        guard kind == .folder else { return .local(name, kind: kind) }
        return try await locked { session in
            let delimiter = try await folders(session).first { !$0.delimiter.isEmpty }?.delimiter ?? "/"
            let wire = await session.prefix() + ModifiedUTF7.encode(name.replacingOccurrences(of: "/", with: delimiter))
            do {
                try await session.create(wire)
            } catch let refusal as IMAPRefusal {
                if refusal.code == "ALREADYEXISTS" { throw ProviderError.http(409, refusal.description) }
                throw ProviderError.badRequest(refusal.description)
            }
            try await refresh(session)
            return MailLabel(id: Self.labelPrefix + wire, name: name, isSystem: false, kind: .folder)
        }
    }

    // MARK: Listing

    private static func flagText(_ flags: Set<String>) -> String { flags.sorted().joined(separator: " ") }

    /// `Message-ID`, or a stand-in made of what does not change when a message is moved, so that
    /// mail without one is still recognised in its new place.
    static func headerKey(_ headers: [GmailMessage.Header], size: Int64) -> String {
        func value(_ name: String) -> String {
            headers.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value ?? ""
        }
        let id = MIME.decodeWords(value("Message-ID"))
        if !id.isEmpty { return id }
        let text = [value("Date"), value("From"), value("Subject"), "\(size)"]
            .joined(separator: "\n")
        return "<noid." + SHA256.hash(data: Data(text.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined() + "@local>"
    }

    private struct Seen {
        var id: String
        var uid: Int64
        var date: Date
    }

    /// Notes where these UIDs of the selected mailbox are, and which messages they are.
    private func listing(_ session: IMAPSession, _ selected: IMAPSelected, _ uids: [Int64],
                         gone: Set<Int64> = []) async throws -> [Seen] {
        var seen: [Seen] = []
        for batch in stride(from: 0, to: uids.count, by: 500).map({ Array(uids[$0..<min($0 + 500, uids.count)]) }) {
            let fetched = try await session.fetch(UIDSet(batch), "UID FLAGS INTERNALDATE RFC822.SIZE \(Self.headerFields)").messages
            for item in fetched {
                let flags = item.flags ?? []
                if flags.contains("\\deleted") { continue }
                let key = Self.headerKey(IMAPMIME.headers(item.sections["HEADER"] ?? []), size: item.size)
                let location = ServerLocation(mailboxID: selected.mailbox, uidValidity: selected.uidValidity,
                                              uid: item.uid, flags: Self.flagText(flags))
                seen.append(Seen(id: try store.localID(accountID, at: location, messageID: key, gone: gone), uid: item.uid,
                                 date: item.internalDate ?? .distantPast))
            }
        }
        return seen
    }

    private func present(_ session: IMAPSession, _ extra: [IMAPArg] = []) async throws -> [Int64] {
        try await session.search(extra + [.raw(extra.isEmpty ? "UNDELETED" : " UNDELETED")])
    }

    /// Lists a mailbox again after its UIDVALIDITY changed, keeping local ids, and forgets the
    /// places of the old one.
    private func relist(_ session: IMAPSession, _ selected: IMAPSelected) async throws {
        _ = try await listing(session, selected, try await present(session))
        let stale = try store.locations(accountID, mailbox: selected.mailbox)
            .map(\.location).filter { $0.uidValidity != selected.uidValidity }
        try store.removeLocations(accountID, stale)
    }

    private struct PageToken: Codable {
        var mailbox: String
        var validity: Int64
        /// Only UIDs below this are still to list.
        var below: Int64
    }

    private static func since(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "d-MMM-yyyy"
        return formatter.string(from: date)
    }

    public func list(_ scope: ListScope, pageToken: String?, pageSize: Int) async throws -> MessagePage {
        try await locked { session in
            let all = try await folders(session).filter {
                switch scope {
                case .recent, .all: true
                case .trash: $0.role == .trash
                case .spam: $0.role == .spam
                }
            }
            var token = pageToken.flatMap { try? JSONDecoder().decode(PageToken.self, from: Data($0.utf8)) }
            var index = 0
            if pageToken != nil {
                guard let token, let found = all.firstIndex(where: { $0.id == token.mailbox }) else {
                    throw ProviderError.badRequest("stale page")
                }
                index = found
            }
            let query = scope == .recent ? "SINCE \(Self.since(Date().addingTimeInterval(-90 * 86_400)))" : ""
            while index < all.count {
                guard let selected = try await open(session, all[index]) else {
                    index += 1
                    token = nil
                    continue
                }
                if let token, token.validity != 0, token.validity != selected.uidValidity {
                    throw ProviderError.badRequest("mailbox changed")
                }
                let uids: [Int64]
                if token != nil, let listed, listed.mailbox == selected.mailbox,
                   listed.validity == selected.uidValidity, listed.query == query {
                    uids = listed.uids
                } else {
                    uids = try await present(session, query.isEmpty ? [] : [.raw(query)]).sorted()
                    listed = (selected.mailbox, selected.uidValidity, query, uids)
                }
                let below = token?.below ?? Int64.max
                let rest = uids.prefix { $0 < below }
                let page = Array(rest.suffix(pageSize).reversed())
                let seen = try await listing(session, selected, page)
                var next: PageToken?
                if rest.count > page.count, let lowest = page.last {
                    next = PageToken(mailbox: selected.mailbox, validity: selected.uidValidity, below: lowest)
                } else if index + 1 < all.count {
                    // The next folder, whatever it holds.
                    next = PageToken(mailbox: all[index + 1].id, validity: 0, below: Int64.max)
                }
                if !seen.isEmpty || next == nil {
                    var ids: [String] = []
                    for item in seen.sorted(by: { $0.uid > $1.uid }) where !ids.contains(item.id) { ids.append(item.id) }
                    return MessagePage(ids: ids, nextPageToken: try next.map {
                        String(decoding: try JSONEncoder().encode($0), as: UTF8.self)
                    })
                }
                index += 1
                token = nil
            }
            return MessagePage(ids: [])
        }
    }

    // MARK: Changes

    struct Cursor: Codable, Equatable {
        struct Box: Codable, Equatable {
            var v: Int64
            var n: Int64
            var m: Int64
            /// The role it was listed under: a new one changes every label in it.
            var r: String?
        }
        var boxes: [String: Box] = [:]

        var encoded: String {
            (try? JSONEncoder().encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        }
    }

    public func startCursor() async throws -> String {
        try await locked { session in
            var cursor = Cursor()
            for box in try await refresh(session) {
                guard let selected = try await open(session, box) else { continue }
                cursor.boxes[box.id] = Cursor.Box(v: selected.uidValidity, n: selected.uidNext, m: selected.highestModSeq,
                                                  r: box.role.rawValue)
            }
            return cursor.encoded
        }
    }

    public func changes(since cursor: String) async throws -> ChangeSet {
        guard let old = try? JSONDecoder().decode(Cursor.self, from: Data(cursor.utf8)) else {
            throw ProviderError.historyExpired
        }
        return try await locked { session in
            var before: [String: [ServerLocation]] = [:], places: [String: Set<String>] = [:]
            var ids: [String: [Int64: String]] = [:]
            for box in try store.mailboxes(accountID) {
                for item in try store.locations(accountID, mailbox: box.id) {
                    before[box.id, default: []].append(item.location)
                    places[item.messageID, default: []].insert(box.id)
                    ids[box.id, default: [:]][item.location.uid] = item.messageID
                }
            }
            var next = Cursor()
            var added: Set<String> = [], changed: Set<String> = []
            // Removed only after every mailbox was looked at, so a moved message is still known by
            // its old place when its new one is listed.
            var stale: [ServerLocation] = []
            let boxes = try await refresh(session)
            for box in boxes {
                guard let selected = try await open(session, box) else {
                    next.boxes[box.id] = old.boxes[box.id]
                    continue
                }
                next.boxes[box.id] = Cursor.Box(v: selected.uidValidity, n: selected.uidNext, m: selected.highestModSeq,
                                                r: box.role.rawValue)
                let mine = before[box.id] ?? []
                let known = Dictionary(mine.filter { $0.uidValidity == selected.uidValidity }.map { ($0.uid, $0) },
                                       uniquingKeysWith: { a, _ in a })
                stale += mine.filter { $0.uidValidity != selected.uidValidity }
                let was = old.boxes[box.id]

                /// New to the account: not merely moved here from another folder.
                let ours = moved
                func arrived(_ seen: [Seen], from uid: Int64) {
                    for item in seen where item.uid >= uid && (places[item.id] ?? []).subtracting([box.id]).isEmpty
                        && !ours.contains(Self.draftID(ServerLocation(
                            mailboxID: box.id, uidValidity: selected.uidValidity, uid: item.uid))) {
                        added.insert(item.id)
                    }
                }

                guard let was, was.v == selected.uidValidity, was.r == box.role.rawValue, known.count == mine.count else {
                    let current = try await present(session)
                    let seen = try await listing(session, selected, current)
                    changed.formUnion(seen.map(\.id))
                    let set = Set(current)
                    stale += known.values.filter { !set.contains($0.uid) }
                    if let was {
                        if was.v == selected.uidValidity {
                            arrived(seen, from: was.n)
                        } else {
                            added.formUnion(seen.map(\.id).filter { places[$0] == nil })
                        }
                    }
                    continue
                }
                let modseq = was.m > 0 && selected.highestModSeq > 0
                if modseq && selected.highestModSeq == was.m && selected.uidNext == was.n
                    && selected.exists == known.count { continue }

                var new: [Int64] = []
                if selected.uidNext > was.n {
                    new = try await present(session, [.raw("UID \(was.n):*")])
                        .filter { $0 >= was.n && $0 < selected.uidNext }
                }
                let fresh = Set(new)
                var gone: Set<Int64> = []
                var unknown: [Int64] = []
                if modseq {
                    if selected.highestModSeq != was.m && selected.exists > 0 {
                        let result = try await session.fetch(UIDSet(parsing: "1:\(max(1, selected.uidNext - 1))"),
                                                             "UID FLAGS", changedSince: was.m)
                        for item in result.messages where item.uid < selected.uidNext && !fresh.contains(item.uid) {
                            if (item.flags ?? []).contains("\\deleted") { gone.insert(item.uid) }
                            else if let id = ids[box.id]?[item.uid] { changed.insert(id) }
                            else { unknown.append(item.uid) }
                        }
                        gone.formUnion(known.keys.filter(result.vanished.contains))
                    }
                    // Expunges leave no trace without QRESYNC: the count tells whether to look.
                    if known.count - gone.count + fresh.count + unknown.count != selected.exists {
                        let current = Set(try await present(session))
                        gone.formUnion(known.keys.filter { !current.contains($0) })
                        unknown = current.filter { known[$0] == nil && !fresh.contains($0) && $0 < selected.uidNext }
                    }
                } else {
                    // Without mod-sequences: every flag, compared with what is stored.
                    let labels = try store.serverLabels(accountID, mailbox: box.id)
                    let all = selected.exists == 0 ? [] : try await session.fetch(
                        UIDSet(parsing: "1:\(max(1, selected.uidNext - 1))"), "UID FLAGS").messages
                    var current: Set<Int64> = []
                    for item in all where item.uid < selected.uidNext {
                        let flags = item.flags ?? []
                        if flags.contains("\\deleted") { continue }
                        current.insert(item.uid)
                        if fresh.contains(item.uid) { continue }
                        guard let id = ids[box.id]?[item.uid], known[item.uid] != nil else {
                            unknown.append(item.uid)
                            continue
                        }
                        let have = labels[id]
                        if have == nil || have!.contains("UNREAD") == flags.contains("\\seen")
                            || have!.contains("STARRED") != flags.contains("\\flagged") {
                            changed.insert(id)
                        }
                    }
                    gone = Set(known.keys.filter { !current.contains($0) })
                }
                // After what is gone is known: mail that left the folder and came back is not new.
                let seen = try await listing(session, selected, new, gone: gone)
                let back = Set(gone.compactMap { ids[box.id]?[$0] })
                changed.formUnion(seen.map(\.id))
                arrived(seen.filter { !back.contains($0.id) }, from: was.n)
                for uid in gone {
                    guard let location = known[uid] else { continue }
                    stale.append(location)
                    if let id = ids[box.id]?[uid] { changed.insert(id) }
                }
                changed.formUnion(try await listing(session, selected, unknown, gone: gone).map(\.id))
            }
            for gone in vanishedFolders {
                stale += before[gone] ?? []
            }
            try store.removeLocations(accountID, stale)
            for gone in vanishedFolders { try store.removeMailbox(accountID, gone) }
            vanishedFolders = []
            moved = []
            let deleted = try store.unlocated(accountID)
            return ChangeSet(added: added.subtracting(deleted), changed: changed.subtracting(deleted),
                             deleted: deleted, cursor: next.encoded)
        }
    }

    // MARK: Finding messages

    private struct Found {
        var box: ServerMailbox
        var location: ServerLocation
        var flags: Set<String>
    }

    /// Where each message is now, checked against the server. A message is left out only when no
    /// folder holds it. Ordered so that the inbox comes first.
    private func locate(_ session: IMAPSession, _ ids: [String]) async throws -> [String: [Found]] {
        let boxes = try await folders(session)
        var result: [String: [Found]] = [:]

        func look(_ wanted: [String]) async throws {
            for box in boxes {
                func places() throws -> [(String, ServerLocation)] {
                    try wanted.flatMap { id in
                        try store.locations(accountID, id).filter { $0.mailboxID == box.id }.map { (id, $0) }
                    }
                }
                var here = try places()
                if here.isEmpty { continue }
                let selected = try await session.select(box.id)
                // A UID means nothing under another UIDVALIDITY.
                if here.contains(where: { $0.1.uidValidity != selected.uidValidity }) {
                    try await relist(session, selected)
                    here = try places()
                }
                var flags: [Int64: Set<String>] = [:]
                for batch in stride(from: 0, to: here.count, by: 500) {
                    let uids = here[batch..<min(batch + 500, here.count)].map(\.1.uid)
                    for item in try await session.fetch(UIDSet(uids), "UID FLAGS").messages {
                        flags[item.uid] = item.flags ?? []
                    }
                }
                var lost: [ServerLocation] = []
                for (id, location) in here {
                    if let found = flags[location.uid], !found.contains("\\deleted") {
                        result[id, default: []].append(Found(box: box, location: location, flags: found))
                    } else {
                        lost.append(location)
                    }
                }
                try store.removeLocations(accountID, lost)
            }
        }

        try await look(ids)
        return result
    }

    /// `locate` again for what moved while it was being looked at.
    private func verified(_ session: IMAPSession, _ ids: [String]) async throws -> [String: [Found]] {
        var result = try await locate(session, ids)
        let missing = ids.filter { result[$0] == nil }
        if !missing.isEmpty {
            // Moved meanwhile, or its folder renamed: only a look everywhere tells that it is gone.
            try await find(session, missing)
            result.merge(try await locate(session, missing)) { _, new in new }
        }
        return result
    }

    private func find(_ session: IMAPSession, _ ids: [String]) async throws {
        try await refresh(session)
        var unnamed = false
        for id in ids {
            guard let message = try store.message(accountID, id) else { continue }
            let header = message.messageIDHeader
            if header.isEmpty {
                unnamed = true
                continue
            }
            for box in try await folders(session) {
                guard let selected = try await open(session, box) else { continue }
                for uid in try await present(session, [.raw("HEADER Message-ID "), .string(header)]) {
                    try store.setLocation(accountID, id, at: ServerLocation(
                        mailboxID: box.id, uidValidity: selected.uidValidity, uid: uid))
                }
            }
        }
        // Without a Message-ID only the stand-in key can tell, so everything is listed.
        guard unnamed else { return }
        for box in try await folders(session) {
            guard let selected = try await open(session, box) else { continue }
            _ = try await listing(session, selected, try await present(session))
        }
    }

    public func currentLabels(_ ids: [String]) async throws -> [String: Set<String>] {
        try await locked { session in
            try await verified(session, ids).mapValues { found in
                Self.labels(found.map { ($0.box, $0.flags) })
            }
        }
    }

    // MARK: Messages

    public func messages(_ ids: [String], includeBody: Bool) async throws -> [Message] {
        var messages: [Message] = []
        for start in stride(from: 0, to: ids.count, by: 25) {
            let batch = Array(ids[start..<min(start + 25, ids.count)])
            messages += try await locked { session in try await read(session, batch, includeBody: includeBody) }
        }
        return messages
    }

    private func read(_ session: IMAPSession, _ ids: [String], includeBody: Bool) async throws -> [Message] {
        let found = try await verified(session, ids)
        var byID: [String: Message] = [:]
        for (mailbox, group) in Dictionary(grouping: ids.filter { found[$0] != nil }, by: { found[$0]![0].box.id }) {
            try await session.select(mailbox)
            let uids = group.map { found[$0]![0].location.uid }
            let items = try await whole(session, uids)
            let byUID = Dictionary(items.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
            for id in group {
                guard let item = byUID[found[id]![0].location.uid] else { continue }
                byID[id] = try await message(session, id, item, found[id]!, includeBody: includeBody)
            }
        }
        return ids.compactMap { byID[$0] }
    }

    /// One damaged message must not stop the account: when the server refuses them together, each is asked
    /// for alone, then only its headers, and one refused even then is left out.
    private func whole(_ session: IMAPSession, _ uids: [Int64]) async throws -> [IMAPFetch] {
        func refused(_ refusal: IMAPRefusal) -> Bool { refusal.code == "SERVERBUG" || !Self.passing.contains(refusal.code) }
        do {
            return try await session.fetch(UIDSet(uids), "UID INTERNALDATE BODYSTRUCTURE BODY.PEEK[HEADER]").messages
        } catch let refusal as IMAPRefusal where refused(refusal) {
            if uids.count > 1 {
                var items: [IMAPFetch] = []
                for uid in uids { items += try await whole(session, [uid]) }
                return items
            }
            do { return try await session.fetch(UIDSet(uids), "UID INTERNALDATE BODY.PEEK[HEADER]").messages }
            catch let refusal as IMAPRefusal where refused(refusal) { return [] }
        }
    }

    private func message(_ session: IMAPSession, _ id: String, _ item: IMAPFetch, _ found: [Found],
                         includeBody: Bool) async throws -> Message {
        let headers = IMAPMIME.headers(item.sections["HEADER"] ?? [])
        let parsed = item.structure.flatMap(IMAPMIME.parts)
        var root = parsed?.part ?? GmailMessage.Part(partId: "", mimeType: "multipart/mixed", parts: [])
        root.headers = headers + (root.headers ?? [])
        if includeBody, let parsed { try await fill(session, item.uid, &root, parsed.leaves) }
        let raw = GmailMessage(id: id, threadId: id, labelIds: Array(Self.labels(found.map { ($0.box, $0.flags) })),
                               internalDate: "\(Int64((item.internalDate?.timeIntervalSince1970 ?? 0) * 1000))",
                               payload: root)
        var message = try await MIME.message(from: raw, includeBody: includeBody) { _ in throw ProviderError.notFound }
        if message.references.isEmpty { message.references = root.header("In-Reply-To") }
        message.threadID = try store.threadID(accountID, messageID: message.messageIDHeader,
                                              references: message.references,
                                              inReplyTo: root.header("In-Reply-To"), fallback: id)
        if let body = message.bodyText {
            message.snippet = String(body.prefix(600).split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(200))
        }
        return message
    }

    /// Fetches the text parts into the tree.
    private func fill(_ session: IMAPSession, _ uid: Int64, _ part: inout GmailMessage.Part,
                      _ leaves: [String: IMAPMIME.Leaf]) async throws {
        let type = part.mimeType ?? ""
        if (part.filename ?? "").isEmpty, ["text/plain", "text/html", "text/calendar"].contains(type),
           let section = part.partId, let leaf = leaves[section], section.allSatisfy({ $0.isNumber || $0 == "." }) {
            let fetched = try await session.fetch(UIDSet([uid]), "BODY.PEEK[\(section)]<0.\(Self.textLimit)>")
            if let bytes = fetched.messages.first?.sections[section] {
                part.body?.data = OAuth.base64URL(IMAPMIME.decode(bytes, encoding: leaf.encoding))
            }
        }
        guard var children = part.parts else { return }
        for index in children.indices { try await fill(session, uid, &children[index], leaves) }
        part.parts = children
    }

    /// The first place of a message, selected.
    private func select(_ session: IMAPSession, message id: String) async throws -> Found {
        guard let found = try await verified(session, [id])[id]?.first else { throw ProviderError.notFound }
        try await session.select(found.box.id)
        return found
    }

    public func header(_ name: String, of messageID: String) async throws -> String {
        try await locked { session in
            let found = try await select(session, message: messageID)
            let item = try await session.fetch(UIDSet([found.location.uid]), "BODY.PEEK[HEADER]").messages.first
            return IMAPMIME.headers(item?.sections["HEADER"] ?? [])
                .first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value ?? ""
        }
    }

    public func attachment(_ wanted: Attachment, of messageID: String) async throws -> AttachmentContent {
        try await locked { session in
            let found = try await select(session, message: messageID)
            let uid = UIDSet([found.location.uid])
            let section = wanted.partID
            guard !section.isEmpty, section.allSatisfy({ $0.isNumber || $0 == "." }),
                  let structure = try await session.fetch(uid, "BODYSTRUCTURE").messages.first?.structure,
                  let leaf = IMAPMIME.parts(structure)?.leaves[section] else { throw ProviderError.notFound }
            var bytes: [UInt8] = []
            let chunk = 8 << 20
            while true {
                let item = try await session.fetch(uid, "BODY.PEEK[\(section)]<\(bytes.count).\(chunk)>").messages.first
                guard let piece = item?.sections[section] else { throw ProviderError.notFound }
                bytes += piece
                guard bytes.count <= Self.attachmentLimit else { throw ProviderError.badRequest("attachment too large") }
                if piece.count < chunk { break }
            }
            return AttachmentContent(data: IMAPMIME.decode(bytes, encoding: leaf.encoding))
        }
    }

    // MARK: Actions

    public func apply(_ change: PendingChange) async throws -> Set<String> {
        try await locked(final: true) { session in
            guard var places = try await verified(session, [change.messageID])[change.messageID], !places.isEmpty
            else { throw ProviderError.notFound }
            var set: [String] = [], clear: [String] = []
            if change.add.contains("UNREAD") { clear.append("\\Seen") }
            if change.remove.contains("UNREAD") { set.append("\\Seen") }
            if change.add.contains("STARRED") { set.append("\\Flagged") }
            if change.remove.contains("STARRED") { clear.append("\\Flagged") }
            if !set.isEmpty || !clear.isEmpty {
                for index in places.indices {
                    let place = places[index]
                    try await session.select(place.box.id)
                    let uid = UIDSet([place.location.uid])
                    if !set.isEmpty { try await session.store(uid, "+FLAGS", set.joined(separator: " ")) }
                    if !clear.isEmpty { try await session.store(uid, "-FLAGS", clear.joined(separator: " ")) }
                    places[index].flags.formUnion(set.map { $0.lowercased() })
                    places[index].flags.subtract(clear.map { $0.lowercased() })
                }
            }
            try await move(session, change, &places)
            return Self.labels(places.map { ($0.box, $0.flags) })
        }
    }

    private func move(_ session: IMAPSession, _ change: PendingChange, _ places: inout [Found]) async throws {
        let boxes = try await folders(session)
        func role(_ role: MailboxRole) throws -> ServerMailbox {
            guard let box = boxes.first(where: { $0.role == role }) else {
                throw ProviderError.badRequest("the server has no \(role.rawValue) folder")
            }
            return box
        }
        func ids(of labels: [String]) -> [String] {
            labels.compactMap { label in boxes.first { Self.label($0) == label }?.id }
        }
        let add = Set(change.add), remove = Set(change.remove)
        let removed = Set(ids(of: change.remove))
        let folder = change.add.first { $0.hasPrefix(Self.labelPrefix) }
        let target: ServerMailbox
        if add.contains("TRASH") {
            target = try role(.trash)
        } else if add.contains("SPAM") {
            target = try role(.spam)
        } else if let folder {
            guard let box = boxes.first(where: { Self.labelPrefix + $0.id == folder }) else {
                throw ProviderError.badRequest("that folder is gone")
            }
            target = box
        } else if add.contains("INBOX") {
            target = try role(.inbox)
        } else if add.contains("SENT") {
            target = try role(.sent)
        } else if remove.contains("TRASH") || remove.contains("SPAM") {
            let mine = try store.message(accountID, change.messageID)?.participants[.from]?.first?.email == accountID
            let from = try store.origin(accountID, change.messageID)
            target = try boxes.first { $0.id == from } ?? (mine ? role(.sent) : role(.inbox))
        } else if remove.contains("INBOX") || change.remove.contains(where: { $0.hasPrefix(Self.labelPrefix) }) {
            guard places.contains(where: { removed.contains($0.box.id) }) else { return }
            target = try role(.archive)
        } else {
            return
        }
        let everything = add.contains("TRASH") || add.contains("SPAM")
        // A thread is filed or comes back whole, but the owner's own mail stays in Sent and a draft in Drafts.
        let movable = everything ? places : places.filter { $0.box.role != .sent && $0.box.role != .drafts }
        guard !movable.isEmpty else { return }
        if everything, !places.contains(where: { $0.box.role == .trash || $0.box.role == .spam }), let from = places.first {
            try store.setOrigin(accountID, change.messageID, from.box.id)
        }
        var moving = movable.filter { $0.box.id != target.id && (everything || removed.contains($0.box.id)) }
        // Adding a folder alone moves the message there.
        if moving.isEmpty && !everything && !places.contains(where: { $0.box.id == target.id }),
           let first = movable.first { moving = [first] }
        for place in moving {
            let moved = try await move(session, change.messageID, place, to: target)
            places.removeAll { $0.location == place.location }
            places.insert(moved, at: 0)
        }
    }

    private func move(_ session: IMAPSession, _ id: String, _ place: Found, to target: ServerMailbox) async throws -> Found {
        let header = try store.message(accountID, id)?.messageIDHeader ?? ""
        let destination = try await session.select(target.id)
        var there: [Int64] = []
        // Without MOVE a copy may be there from a try that did not finish.
        if !session.has("MOVE") && !header.isEmpty {
            there = try await present(session, [.raw("HEADER Message-ID "), .string(header)])
        }
        try await session.select(place.box.id)
        var uids: [Int64] = []
        if there.isEmpty {
            uids = try await session.move(UIDSet([place.location.uid]), to: target.id)
        } else {
            try await session.delete(UIDSet([place.location.uid]))
            uids = there
        }
        if uids.isEmpty && !header.isEmpty {
            try await session.select(target.id)
            uids = try await present(session, [.raw("HEADER Message-ID "), .string(header)])
        }
        guard let uid = uids.max() else {
            // Where it landed is unknown: the next listing of the target finds it, by the old place.
            return Found(box: target, location: ServerLocation(mailboxID: target.id), flags: place.flags)
        }
        try await session.select(target.id)
        let location = ServerLocation(mailboxID: target.id, uidValidity: destination.uidValidity, uid: uid,
                                      flags: Self.flagText(place.flags))
        // Listed while the old place is there, so that mail without a Message-ID keeps its stand-in key.
        if try await listing(session, destination, [uid]).first?.id != id {
            try store.setLocation(accountID, id, at: location)
        }
        moved.insert(Self.draftID(location))
        try store.removeLocations(accountID, [place.location])
        return Found(box: target, location: location, flags: place.flags)
    }

    // MARK: Drafts

    private static func draftID(_ location: ServerLocation) -> String {
        "\(location.mailboxID)|\(location.uidValidity)|\(location.uid)"
    }

    private static func parseDraft(_ id: String) -> ServerLocation? {
        let parts = id.split(separator: "|", omittingEmptySubsequences: false)
        guard parts.count >= 3, let validity = Int64(parts[parts.count - 2]), let uid = Int64(parts[parts.count - 1]),
              uid > 0 else { return nil }
        return ServerLocation(mailboxID: parts.dropLast(2).joined(separator: "|"), uidValidity: validity, uid: uid)
    }

    /// RFC 5322 with a date, which Gmail would add by itself and SMTP servers may not.
    static func dated(_ message: Data, at date: Date) -> Data {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        return Data("Date: \(formatter.string(from: date))\r\n".utf8) + message
    }

    public func saveDraft(id: String?, message: OutgoingMessage) async throws -> RemoteDraft {
        let data = Self.dated(message.data(), at: Date())
        let header = message.draft.rfcMessageID
        return try await locked(final: true) { session in
            guard let drafts = try await box(.drafts, session) else {
                throw ProviderError.badRequest("the server has no drafts folder")
            }
            let added = try await session.append(Array(data), to: drafts.id, flags: "\\Draft \\Seen")
            let selected = try await session.select(drafts.id)
            let location: ServerLocation
            if let added {
                location = ServerLocation(mailboxID: drafts.id, uidValidity: added.validity, uid: added.uid)
            } else {
                guard let uid = try await present(session, [.raw("HEADER Message-ID "), .string(header)]).max()
                else { throw ProviderError.http(0, "the saved draft is not there") }
                location = ServerLocation(mailboxID: drafts.id, uidValidity: selected.uidValidity, uid: uid)
            }
            // No header here: each version is a new message, or its text would never be read again.
            let local = try store.localID(accountID, at: location, messageID: "")
            if let id, let old = Self.parseDraft(id), old != location { try await remove(session, old) }
            return RemoteDraft(id: Self.draftID(location), messageID: local)
        }
    }

    /// False when it is not there.
    @discardableResult
    private func remove(_ session: IMAPSession, _ draft: ServerLocation) async throws -> Bool {
        guard try await folders(session).contains(where: { $0.id == draft.mailboxID && $0.role == .drafts }) else { return false }
        let selected = try await session.select(draft.mailboxID)
        guard selected.uidValidity == draft.uidValidity,
              try await present(session, [.raw("UID \(draft.uid)")]).contains(draft.uid) else { return false }
        try await session.delete(UIDSet([draft.uid]))
        try store.removeLocations(accountID, [draft])
        return true
    }

    public func draftID(holding messageID: String) async throws -> String? {
        try await locked { session in
            try await verified(session, [messageID])[messageID]?.first { $0.box.role == .drafts }
                .map { Self.draftID($0.location) }
        }
    }

    public func deleteDraft(_ id: String) async throws {
        guard let draft = Self.parseDraft(id) else { throw ProviderError.notFound }
        try await locked { session in
            if try await !remove(session, draft) { throw ProviderError.notFound }
        }
    }

    // MARK: Sending

    /// Gmail files what it sends by itself.
    static func savesSent(_ host: String) -> Bool {
        ["smtp.gmail.com", "smtp.googlemail.com"].contains(host.lowercased())
    }

    public func send(draftID: String?, message: @Sendable () throws -> OutgoingMessage) async throws {
        guard let smtp = server.smtp else { throw ProviderError.notSent("no SMTP server") }
        let outgoing = try message()
        let date = Date()
        let secret = try tokens.refreshToken(accountID + "#smtp") ?? tokens.refreshToken(accountID)
        guard let secret else { throw ProviderError.notSent("no password") }
        try await SMTPClient.submit(Self.dated(outgoing.data(includingBcc: false), at: date), from: outgoing.from.email,
                                    to: outgoing.recipients.map(\.email), endpoint: smtp, password: secret, dial: dial)
        // It is out. Nothing that fails from here on may look like a failed send.
        var kept = Self.savesSent(smtp.host)
        let copy = Self.dated(outgoing.data(), at: date)
        for _ in 0..<2 where !kept {
            kept = (try? await file(copy, header: outgoing.draft.rfcMessageID)) != nil
        }
        // Without a copy in Sent the draft is what is left of the text.
        if kept, let draftID, let draft = Self.parseDraft(draftID) {
            _ = try? await locked { session in try await remove(session, draft) }
        }
    }

    /// Keeps a copy in Sent, unless the server has put one there itself.
    private func file(_ data: Data, header: String) async throws {
        // A server that files its own copy does so right after the submission.
        try await Task.sleep(for: .seconds(1))
        try await locked { session in
            guard let sent = try await box(.sent, session) else { return }
            try await session.select(sent.id)
            if try await present(session, [.raw("HEADER Message-ID "), .string(header)]).isEmpty {
                _ = try await session.append(Array(data), to: sent.id, flags: "\\Seen")
            }
        }
    }

    /// Only a copy in Sent proves anything; nothing proves that it did not go out.
    public func sendStatus(draftID: String?, rfcMessageID: String) async throws -> SendStatus {
        try await locked { session in
            guard let sent = try await box(.sent, session) else { return .unknown }
            try await session.select(sent.id)
            let found = try await present(session, [.raw("HEADER Message-ID "), .string(rfcMessageID)])
            return found.isEmpty ? .unknown : .sent
        }
    }

    // MARK: Search

    /// IMAP criteria for the query, or nil when no message can match.
    static func criteria(_ query: SearchQuery, email: String, labels: [String: String])
        -> (args: [IMAPArg], only: Set<String>?, without: Set<String>) {
        var args: [IMAPArg] = []
        var only: Set<String>?
        var without: Set<String> = []
        func restrict(_ mailbox: String?, _ negated: Bool) {
            let one = Set(mailbox.map { [$0] } ?? [])
            if negated { without.formUnion(one) } else { only = (only ?? one).intersection(one) }
        }
        for (index, term) in query.terms.enumerated() {
            let written = query.written[index]
            var key: [IMAPArg] = []
            func text(_ name: String, _ value: String) { key = [.raw(name + " "), .string(value)] }
            switch term.kind {
            case .text: text("TEXT", written)
            case .person(let role, _): text(role == .from ? "FROM" : role == .cc ? "CC" : "TO", written)
            case .me(let role): text(role == .from ? "FROM" : role == .cc ? "CC" : "TO", email)
            case .subject: text("SUBJECT", written)
            case .filename: text("TEXT", written)
            case .attachment: key = [.raw("HEADER Content-Type multipart/mixed")]
            case .label(let name): restrict(labels[name], term.negated); continue
            case .system(let id):
                if id == "UNREAD" { key = [.raw("UNSEEN")] }
                else if id == "STARRED" { key = [.raw("FLAGGED")] }
                else { restrict(labels[id], term.negated); continue }
            case .date(let before, let time):
                key = [.raw("\(before ? "BEFORE" : "SINCE") \(since(Date(timeIntervalSince1970: time)))")]
            }
            if !args.isEmpty { args.append(.raw(" ")) }
            if term.negated { args.append(.raw("NOT ")) }
            args += key
        }
        return (args, only, without)
    }

    public func search(_ query: SearchQuery, limit: Int) async throws -> [String] {
        try await locked { session in
            var labels: [String: String] = [:]
            let boxes = try await folders(session)
            for box in boxes {
                labels[SearchQuery.labelKey(box.name)] = box.id
                if let id = Self.label(box) { labels[id] = box.id }
            }
            let (args, only, without) = Self.criteria(query, email: email, labels: labels)
            var found: [Seen] = []
            for box in boxes where (only?.contains(box.id) ?? true) && !without.contains(box.id) {
                let wanted = switch query.scope {
                case .live: box.role != .trash && box.role != .spam
                case .trash: box.role == .trash
                case .spam: box.role == .spam
                case .anywhere: true
                }
                guard wanted else { continue }
                let selected = try await session.select(box.id)
                let uids = try await present(session, args).sorted().suffix(limit)
                found += try await listing(session, selected, Array(uids))
            }
            var ids: [String] = []
            for item in found.sorted(by: { $0.date > $1.date }) where ids.count < limit && !ids.contains(item.id) {
                ids.append(item.id)
            }
            return ids
        }
    }

    public func signature(_ email: String) async throws -> String { "" }
}

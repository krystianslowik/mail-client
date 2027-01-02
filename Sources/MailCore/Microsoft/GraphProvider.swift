import Foundation
import GRDB

/// Microsoft 365 and Outlook.com through Microsoft Graph. Ids are asked for as immutable, so the
/// Graph id is the local id and no places are kept. Changes are one delta query per folder; its
/// delta link is the `mailbox.cursor`.
actor GraphProvider: MailProvider {
    struct Folder: Sendable {
        var id: String
        /// The whole path.
        var name: String
        var role: MailboxRole
        /// The label a message in it carries.
        var label: String?
        /// Listed as a folder of the account.
        var listed: Bool
    }

    /// When the last round started, and the newest mail received that it saw.
    private struct Cursor: Codable { var since: Double; var seen: Double? }
    private struct ListToken: Codable { var folder: String; var link: String? }

    /// Well-known folder names; display names are in the mailbox's language.
    private static let wellKnown: [(name: String, role: MailboxRole)] = [
        ("inbox", .inbox), ("sentitems", .sent), ("drafts", .drafts), ("deleteditems", .trash),
        ("junkemail", .spam), ("archive", .archive), ("outbox", .other),
    ]
    private static let recent: TimeInterval = 90 * 86_400
    /// The first delta round of a folder is its full listing, and tells what changed since the recent mail was read.
    nonisolated var rechecked: TimeInterval? { Self.recent }
    private static let stateFields = "id,parentFolderId,isRead,isDraft,flag,from"
    private static let fields = stateFields + ",hasAttachments,receivedDateTime,sentDateTime,subject,bodyPreview,"
        + "from,sender,toRecipients,ccRecipients,bccRecipients,replyTo,internetMessageId,internetMessageHeaders"
    /// PidTagInternetReferences and PidTagInReplyToId.
    private static let threadProperties = "singleValueExtendedProperties($filter=id eq 'String 0x1039' or id eq 'String 0x1042')"
    /// A request may carry 4 MB. Above this, with the MIME in base64, files go to the draft one by one.
    static let requestLimit = 3_500_000
    static let singleLimit = 3_000_000
    static let fileLimit = 150_000_000
    /// A part of an upload; Outlook takes less than 4 MB at a time.
    static let chunk = 3_276_800

    nonisolated let capabilities: ProviderCapabilities
    private let accountID: String
    private let email: String
    private let store: MailStore
    private let graph: GraphClient
    private let now: @Sendable () -> Date
    private var folders: [String: Folder] = [:]
    /// Parents that are in no folder shown, as the recoverable items.
    private var unknown: Set<String> = []
    /// The last page of a full listing, which already says what a header fetch would ask.
    private var page: [String: GraphMessage] = [:]

    init(accountID: String, email: String, capabilities: ProviderCapabilities, store: MailStore,
         transport: any HTTPTransport, tokens: any AccessTokenProvider,
         sleep: @escaping @Sendable (Double) async throws -> Void = { try await Task.sleep(for: .seconds($0)) },
         now: @escaping @Sendable () -> Date = Date.init) {
        self.accountID = accountID
        self.email = email
        self.capabilities = capabilities
        self.store = store
        graph = GraphClient(transport: transport, tokens: tokens, sleep: sleep)
        self.now = now
    }

    // MARK: Folders

    private func all(_ path: String) async throws -> [GraphFolder] {
        var result: [GraphFolder] = []
        var link: String? = path
        while let next = link {
            let page: GraphPage<GraphFolder> = try await graph.get(next)
            result += page.value
            link = page.nextLink
        }
        return result
    }

    @discardableResult
    private func refreshFolders() async throws -> [String: Folder] {
        struct Known: Decodable { var id: String }
        let found: [Known?] = try await graph.batch(Self.wellKnown.map { "/me/mailFolders/\($0.name)?$select=id" })
        var roles: [String: (name: String, role: MailboxRole)] = [:]
        for (item, known) in zip(found, Self.wellKnown) where item != nil {
            roles[item!.id] = known
        }
        guard roles.values.contains(where: { $0.role == .inbox }) else { throw ProviderError.http(404, "no inbox") }

        try store.setMissing(accountID, .archive, !roles.values.contains { $0.role == .archive })

        let select = GraphClient.query([("$top", "100"), ("$select", "id,displayName,childFolderCount")])
        var result: [String: Folder] = [:]
        var queue = try await all("/me/mailFolders" + select).map { (folder: $0, path: "", bin: MailboxRole.other) }
        while let (item, path, bin) = queue.popLast() {
            // A search folder shows messages that are elsewhere.
            if item.type?.hasSuffix("mailSearchFolder") == true || result[item.id] != nil { continue }
            let name = path + (item.displayName ?? item.id)
            let known = roles[item.id]
            var role = known?.role ?? .other
            // What is under Deleted Items or Junk is binned.
            if bin != .other { role = bin }
            let label: String? = switch role {
            case .inbox: "INBOX"
            case .sent: "SENT"
            case .drafts: "DRAFT"
            case .trash: "TRASH"
            case .spam: "SPAM"
            case .archive: nil
            case .other: known == nil ? item.id : nil
            }
            result[item.id] = Folder(id: item.id, name: name, role: role, label: label,
                                     listed: role == .other && known == nil)
            if (item.childFolderCount ?? 0) > 0 {
                let children = try await all("/me/mailFolders/\(GraphClient.segment(item.id))/childFolders" + select)
                let inherited = role == .trash || role == .spam ? role : bin
                queue += children.map { (folder: $0, path: name + "/", bin: inherited) }
            }
        }
        let saved = Dictionary(try store.mailboxes(accountID).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for folder in result.values {
            var box = saved[folder.id] ?? ServerMailbox(id: folder.id, name: folder.name, role: folder.role)
            // Moved into or out of the bin: its messages change labels without changing themselves, so
            // it is listed again. Stored, so a failed run does it again.
            if box.role != folder.role { box.cursor = nil }
            box.name = folder.name
            box.role = folder.role
            try store.saveMailbox(accountID, box)
        }
        folders = result
        return result
    }

    private func known() async throws -> [String: Folder] {
        folders.isEmpty ? try await refreshFolders() : folders
    }

    private func folder(_ role: MailboxRole) async throws -> Folder {
        guard let folder = try await known().values.filter({ $0.role == role })
            .min(by: { $0.name.count < $1.name.count }) else {
            throw ProviderError.badRequest("the mailbox has no \(role.rawValue) folder")
        }
        return folder
    }

    /// The labels of a message; nil when it is somewhere that is not shown, as the recoverable items.
    private func labelIDs(_ message: GraphMessage) async throws -> Set<String>? {
        guard let parent = message.parentFolderId else { return nil }
        if try await known()[parent] == nil, !unknown.contains(parent) {
            try await refreshFolders()
            if folders[parent] == nil { unknown.insert(parent) }
        }
        guard let folder = folders[parent] else { return nil }
        var labels: Set<String> = []
        if let label = folder.label { labels.insert(label) }
        if message.isDraft == true {
            labels.insert("DRAFT")
        } else if isMine(message) {
            // Wherever it is filed or thrown, as with Gmail.
            labels.insert("SENT")
        }
        if message.isRead == false { labels.insert("UNREAD") }
        if message.flag?.flagStatus == "flagged" { labels.insert("STARRED") }
        return labels
    }

    private func isMine(_ message: GraphMessage) -> Bool {
        message.from?.emailAddress?.address?.caseInsensitiveCompare(email) == .orderedSame
    }

    func labels() async throws -> [MailLabel] {
        unknown = []
        return try await refreshFolders().values.filter(\.listed).sorted { $0.name < $1.name }
            .map { MailLabel(id: $0.id, name: $0.name, isSystem: false, kind: .folder) }
    }

    /// Outlook categories would need access to the mailbox settings, so labels stay on this Mac.
    func createLabel(_ name: String, kind: LabelKind) async throws -> MailLabel {
        guard kind == .folder else { return .local(name, kind: kind) }
        let created: GraphFolder = try await graph.send("POST", "/me/mailFolders", json: ["displayName": name])
        try await refreshFolders()
        return MailLabel(id: created.id, name: created.displayName ?? name, isSystem: false, kind: .folder)
    }

    // MARK: Listing and changes

    func startCursor() async throws -> String {
        try await refreshFolders()
        return Self.json(Cursor(since: now().timeIntervalSince1970))
    }

    private static func json<T: Encodable>(_ value: T) -> String {
        String(decoding: (try? JSONEncoder().encode(value)) ?? Data(), as: UTF8.self)
    }

    private static func deltaPath(_ folder: String, headers: Bool = true) -> String {
        "/me/mailFolders/\(GraphClient.segment(folder))/messages/delta" + GraphClient.query(
            headers ? [("$select", fields), ("$expand", threadProperties)]
                : [("$select", stateFields + ",receivedDateTime")])
    }

    func list(_ scope: ListScope, pageToken: String?, pageSize: Int) async throws -> MessagePage {
        do {
            if scope == .all { return try await listAll(pageToken: pageToken, pageSize: pageSize) }
            var path = pageToken
            if path == nil {
                var items = [("$select", "id,parentFolderId"), ("$top", String(pageSize)),
                             ("$orderby", "receivedDateTime desc")]
                switch scope {
                case .recent:
                    let since = ISO8601DateFormatter().string(from: now().addingTimeInterval(-Self.recent))
                    items.insert(("$filter", "receivedDateTime ge \(since)"), at: 0)
                    path = "/me/messages"
                case .trash, .spam:
                    let folder = try await folder(scope == .trash ? .trash : .spam)
                    path = "/me/mailFolders/\(GraphClient.segment(folder.id))/messages"
                case .all: break
                }
                path = (path ?? "") + GraphClient.query(items)
            }
            let page: GraphPage<GraphMessage> = try await graph.get(path!, pageSize: pageSize)
            let folders = try await known()
            let ids = page.value.filter { $0.parentFolderId.map { folders[$0] != nil } ?? true }.map(\.id)
            return MessagePage(ids: ids, nextPageToken: page.nextLink)
        } catch ProviderError.historyExpired {
            // The engine restarts a listing on this one only.
            throw ProviderError.badRequest("the page is no longer valid")
        }
    }

    /// The first delta round of each folder, one folder after another, so it resumes where it stopped.
    private func listAll(pageToken: String?, pageSize: Int) async throws -> MessagePage {
        let folders = try await known()
        // The inbox first.
        let order = folders.values.sorted { ($0.role == .inbox ? 0 : 1, $0.id) < ($1.role == .inbox ? 0 : 1, $1.id) }
        var token = ListToken(folder: order[0].id)
        if let pageToken {
            guard let stored = try? JSONDecoder().decode(ListToken.self, from: Data(pageToken.utf8)),
                  folders[stored.folder] != nil else { throw ProviderError.badRequest("unknown page") }
            token = stored
        }
        let page: GraphPage<GraphMessage>
        do {
            page = try await graph.get(token.link ?? Self.deltaPath(token.folder), pageSize: pageSize)
        } catch ProviderError.badRequest where token.link == nil {
            // Should delta refuse the headers, they are fetched one by one instead.
            page = try await graph.get(Self.deltaPath(token.folder, headers: false), pageSize: pageSize)
        }
        self.page = Dictionary(page.value.filter { $0.removed == nil }.map { ($0.id, $0) }, uniquingKeysWith: { _, b in b })
        let ids = page.value.filter { $0.removed == nil }.map(\.id)
        if let next = page.nextLink {
            return MessagePage(ids: ids, nextPageToken: Self.json(ListToken(folder: token.folder, link: next)))
        }
        guard let delta = page.deltaLink else { throw ProviderError.http(500, "delta without a link") }
        if var box = try store.mailboxes(accountID).first(where: { $0.id == token.folder }) {
            box.cursor = delta
            try store.saveMailbox(accountID, box)
        }
        let index = order.firstIndex { $0.id == token.folder }!
        return MessagePage(ids: ids, nextPageToken: index + 1 < order.count
            ? Self.json(ListToken(folder: order[index + 1].id)) : nil)
    }

    func changes(since cursor: String) async throws -> ChangeSet {
        guard let last = try? JSONDecoder().decode(Cursor.self, from: Data(cursor.utf8)) else {
            throw ProviderError.historyExpired
        }
        unknown = []
        let started = now().timeIntervalSince1970
        let folders = try await refreshFolders()
        let boxes = try store.mailboxes(accountID)
        var present: [String: GraphMessage] = [:]
        // A move says `@removed` in one folder, so it is not a deletion: `currentLabels` decides.
        var changed: Set<String> = []
        var cursors: [String: String] = [:]
        for box in boxes where folders[box.id] != nil {
            var link: String? = box.cursor ?? Self.deltaPath(box.id)
            while let next = link {
                let page: GraphPage<GraphMessage> = try await graph.get(next, pageSize: 200)
                for item in page.value {
                    changed.insert(item.id)
                    if item.removed == nil { present[item.id] = item }
                }
                link = page.nextLink
                if link == nil {
                    guard let delta = page.deltaLink else { throw ProviderError.http(500, "delta without a link") }
                    cursors[box.id] = delta
                }
            }
        }
        for box in boxes where folders[box.id] == nil {
            let binned = box.role == .trash ? "TRASH" : box.role == .spam ? "SPAM" : nil
            let stored = try store.messageIDs(accountID, labeled: binned ?? box.id)
            changed.formUnion(stored)
            // Kept until no message carries its label, so that a failed run looks again.
            if stored.isEmpty || binned != nil { try store.removeMailbox(accountID, box.id) }
        }

        // New: received after the newest one seen, or lately and not stored with its body.
        let watermark = last.seen ?? last.since
        let dated = present.values.filter { $0.receivedDateTime != nil }
        let lately = dated.filter { $0.date.timeIntervalSince1970 >= last.since - 600 }.map(\.id)
        let stored = try store.knownIDs(accountID, among: lately)
        let headers = try store.headersOnly(accountID, among: Array(stored))
        let added = Set(lately).subtracting(stored.subtracting(headers))
            .union(dated.filter { $0.date.timeIntervalSince1970 > watermark }.map(\.id))
        let seen = dated.map { $0.date.timeIntervalSince1970 }.reduce(watermark, max)
        return ChangeSet(added: added, changed: changed, cursor: Self.json(Cursor(since: started, seen: seen)),
                         mailboxCursors: cursors)
    }

    // MARK: Messages

    private static func messagePath(_ id: String, _ items: [(String, String)]) -> String {
        "/me/messages/\(GraphClient.segment(id))" + GraphClient.query(items)
    }

    func messages(_ ids: [String], includeBody: Bool) async throws -> [Message] {
        let items = [("$select", Self.fields + (includeBody ? ",body" : "")), ("$expand", Self.threadProperties)]
        var cached: [String: GraphMessage] = [:]
        if !includeBody {
            for id in ids { if let item = page[id], item.internetMessageHeaders != nil { cached[id] = item } }
        }
        let missing = ids.filter { cached[$0] == nil }
        let fetched: [GraphMessage?] = try await graph.batch(missing.map { Self.messagePath($0, items) })
        for (id, item) in zip(missing, fetched) { if let item { cached[id] = item } }
        let found = ids.map { cached[$0] }
        var result: [Message] = []
        for raw in found.compactMap({ $0 }) {
            guard let labels = try await labelIDs(raw) else { continue }
            var message = try parse(raw, labels: labels, includeBody: includeBody)
            if includeBody {
                do {
                    // `hasAttachments` does not count pictures shown inside the text.
                    if raw.hasAttachments == true || message.bodyHTML?.contains("cid:") == true {
                        message.attachments = try await attachments(raw.id)
                    }
                    // Exchange lists no attachment for the calendar part of meeting mail.
                    if !message.calendarMethod.isEmpty, !message.attachments.contains(where: {
                        $0.mimeType == "text/calendar" || $0.filename.lowercased().hasSuffix(".ics")
                    }) {
                        message.attachments.append(Attachment(partID: Self.calendarPartID, filename: "invite.ics",
                                                              mimeType: "text/calendar", size: 0,
                                                              attachmentID: Self.calendarPartID))
                    }
                    message.partsComplete = true
                } catch ProviderError.notFound {
                    continue
                }
            }
            result.append(message)
        }
        return result
    }

    private func parse(_ raw: GraphMessage, labels: Set<String>, includeBody: Bool) throws -> Message {
        var participants: [ParticipantRole: [Address]] = [:]
        let lists: [(ParticipantRole, [GraphMessage.Recipient])] = [
            (.from, [raw.from ?? raw.sender].compactMap { $0 }), (.to, raw.toRecipients ?? []),
            (.cc, raw.ccRecipients ?? []), (.bcc, raw.bccRecipients ?? []), (.replyTo, raw.replyTo ?? []),
        ]
        for (role, list) in lists {
            let addresses = list.compactMap { item -> Address? in
                guard let email = item.emailAddress?.address, !email.isEmpty else { return nil }
                let name = item.emailAddress?.name ?? ""
                return Address(name: name.caseInsensitiveCompare(email) == .orderedSame ? "" : name,
                               email: email.lowercased())
            }
            if !addresses.isEmpty { participants[role] = addresses }
        }
        func first(_ name: String, _ tag: String) -> String {
            let header = raw.header(name)
            return header.isEmpty ? raw.property(tag) : header
        }
        let messageID = raw.internetMessageId ?? raw.header("Message-ID")
        let references = first("References", "0x1039"), inReplyTo = first("In-Reply-To", "0x1042")
        // By the headers, not by `conversationId`, which also joins by subject.
        let thread = try store.threadID(accountID, messageID: messageID, references: references,
                                        inReplyTo: inReplyTo, fallback: raw.id)
        var message = Message(id: raw.id, threadID: thread, date: raw.date, subject: raw.subject ?? "",
                              snippet: raw.bodyPreview ?? "", labelIDs: labels, participants: participants,
                              messageIDHeader: messageID,
                              references: references.isEmpty ? inReplyTo : references,
                              listID: raw.header("List-Id"), listUnsubscribe: raw.header("List-Unsubscribe"))
        message.autoSubmitted = raw.header("Auto-Submitted")
        message.precedence = raw.header("Precedence")
        if includeBody {
            message.calendarMethod = Self.calendarMethod(raw.type)
            let content = raw.body?.content ?? ""
            if raw.body?.contentType?.lowercased() == "html" {
                message.bodyHTML = content
                message.bodyText = HTMLText.plain(content)
            } else {
                message.bodyText = content
            }
        }
        return message
    }

    private static let attachmentFields = "id,name,contentType,size,isInline"

    /// Stands for the calendar part inside the message's MIME.
    static let calendarPartID = "mime-calendar"

    private static func calendarMethod(_ type: String?) -> String {
        switch type?.split(separator: ".").last {
        case "eventMessageRequest": "REQUEST"
        case "eventMessageResponse": "REPLY"
        case "eventMessage": "CANCEL"
        default: ""
        }
    }

    private func attachments(_ id: String) async throws -> [Attachment] {
        let base = "/me/messages/\(GraphClient.segment(id))/attachments"
        var cast = true
        var link: String? = base + GraphClient.query([
            ("$select", Self.attachmentFields + ",microsoft.graph.fileAttachment/contentId"),
        ])
        var items: [GraphAttachment] = []
        while let next = link {
            let page: GraphPage<GraphAttachment>
            do {
                page = try await graph.get(next)
            } catch ProviderError.badRequest where cast && items.isEmpty {
                // Without the cast; the ids of inline pictures are then asked for one by one.
                cast = false
                link = base + GraphClient.query([("$select", Self.attachmentFields)])
                continue
            }
            items += page.value
            link = page.nextLink
        }
        var result: [Attachment] = []
        for var item in items {
            // A link to a file in the cloud has no bytes here.
            if item.type?.hasSuffix("referenceAttachment") == true { continue }
            let isItem = item.type?.hasSuffix("itemAttachment") == true
            if !cast && !isItem && item.isInline == true {
                let whole: GraphAttachment = try await graph.get(base + "/" + GraphClient.segment(item.id))
                item.contentId = whole.contentId
            }
            var name = item.name ?? ""
            if name.isEmpty { name = "attachment.bin" }
            if isItem && !name.lowercased().hasSuffix(".eml") { name += ".eml" }
            result.append(Attachment(
                partID: item.id, filename: name,
                mimeType: isItem ? "message/rfc822" : (item.contentType ?? "application/octet-stream").lowercased(),
                size: item.size ?? 0, attachmentID: item.id,
                contentID: (item.contentId ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "<> "))))
        }
        return result
    }

    func currentLabels(_ ids: [String]) async throws -> [String: Set<String>] {
        let found: [GraphMessage?] = try await graph.batch(ids.map { Self.messagePath($0, [("$select", Self.stateFields)]) })
        var result: [String: Set<String>] = [:]
        for (id, raw) in zip(ids, found) {
            if let raw, let labels = try await labelIDs(raw) { result[id] = labels }
        }
        return result
    }

    private func state(_ id: String) async throws -> GraphMessage {
        try await graph.get(Self.messagePath(id, [("$select", Self.stateFields)]))
    }

    func apply(_ change: PendingChange) async throws -> Set<String> {
        var raw = try await state(change.messageID)
        let add = Set(change.add), remove = Set(change.remove)
        var patch: [String: Any] = [:]
        if add.contains("UNREAD") { patch["isRead"] = false }
        if remove.contains("UNREAD") { patch["isRead"] = true }
        if add.contains("STARRED") { patch["flag"] = ["flagStatus": "flagged"] }
        if remove.contains("STARRED") { patch["flag"] = ["flagStatus": "notFlagged"] }
        if !patch.isEmpty {
            raw = try await graph.send("PATCH", Self.messagePath(change.messageID, []), json: patch)
        }

        let folders = try await known()
        let current = raw.parentFolderId.flatMap { folders[$0] }
        // What was sent or is being written stays there: a thread is filed without one's replies
        // leaving Sent Items. It can still be thrown away, and comes back.
        let fixed = current?.role == .sent || current?.role == .drafts
        let binned = current?.role == .trash || current?.role == .spam
        var destination: String?
        if add.contains("TRASH") {
            destination = try await folder(.trash).id
        } else if fixed {
            destination = nil
        } else if add.contains("SPAM") {
            destination = try await folder(.spam).id
        } else if binned && (remove.contains("TRASH") || remove.contains("SPAM")) {
            let mine = isMine(raw)
            if add.contains("INBOX") && !mine {
                destination = try await folder(.inbox).id
            } else if let before = try store.origin(accountID, change.messageID), folders[before] != nil {
                destination = before
            } else {
                destination = try await folder(mine ? .sent : .inbox).id
            }
        } else if let other = change.add.first(where: { folders[$0]?.listed == true }) {
            destination = other
        } else if add.contains("INBOX") {
            destination = try await folder(.inbox).id
        } else if change.add.contains(where: { !["UNREAD", "STARRED", "SENT", "DRAFT"].contains($0) }) {
            // A folder that is no longer there.
            throw ProviderError.badRequest("no such folder")
        } else if (remove.contains("INBOX") && current?.role == .inbox)
                    || (current?.listed == true && remove.contains(current!.id)) {
            destination = try await folder(.archive).id
        }
        if let current, !binned, add.contains("TRASH") || add.contains("SPAM") { try store.setOrigin(accountID, change.messageID, current.id) }
        if let destination, destination != raw.parentFolderId {
            do {
                raw = try await graph.send("POST", "/me/messages/\(GraphClient.segment(change.messageID))/move",
                                           json: ["destinationId": destination])
            } catch ProviderError.notFound {
                // The message or the folder; only the first may delete it here.
                _ = try await state(change.messageID)
                throw ProviderError.badRequest("no such folder")
            }
        }
        guard let labels = try await labelIDs(raw) else { throw ProviderError.notFound }
        return labels
    }

    func header(_ name: String, of messageID: String) async throws -> String {
        let raw: GraphMessage = try await graph.get(Self.messagePath(messageID, [("$select", "id,internetMessageHeaders")]))
        return raw.header(name)
    }

    func attachment(_ wanted: Attachment, of messageID: String) async throws -> AttachmentContent {
        let id = wanted.attachmentID ?? wanted.partID
        if id == Self.calendarPartID {
            let mime = try await graph.perform("GET", "/me/messages/\(GraphClient.segment(messageID))/$value")
            // Empty when there is none, so that forwarding the mail does not fail over it.
            return AttachmentContent(data: MIMEPart.calendar(mime) ?? Data())
        }
        return AttachmentContent(data: try await graph.perform(
            "GET", "/me/messages/\(GraphClient.segment(messageID))/attachments/\(GraphClient.segment(id))/$value"))
    }

    // MARK: Drafts and send

    /// Whether the id is still a draft. An immutable id stays with the message after it is sent.
    private func isDraft(_ id: String) async throws -> Bool {
        try await state(id).isDraft == true
    }

    /// From MIME, which keeps Message-ID, In-Reply-To and References. A draft is replaced by a new
    /// one, made completely before the old one goes.
    func saveDraft(id: String?, message: OutgoingMessage) async throws -> RemoteDraft {
        if let id { guard try await isDraft(id) else { throw ProviderError.notFound } }
        let size = message.files.reduce(0) { $0 + $1.data.count }
        if message.files.contains(where: { $0.data.count > Self.fileLimit }) {
            throw ProviderError.badRequest("an attachment is larger than 150 MB")
        }
        // Measured as sent; the first test only spares building a huge message.
        var inline = size <= Self.requestLimit
        var mime = OutgoingMessage(draft: message.draft, from: message.from, files: inline ? message.files : []).data()
        if inline && !message.files.isEmpty && (mime.count + 2) / 3 * 4 > Self.requestLimit {
            inline = false
            mime = OutgoingMessage(draft: message.draft, from: message.from, files: []).data()
        }
        let data = try await graph.perform("POST", "/me/messages", body: Data(mime.base64EncodedString().utf8),
                                           contentType: "text/plain", repeatable: false)
        let created = try JSONDecoder().decode(GraphMessage.self, from: data)
        if !inline {
            do {
                for file in message.files { try await add(file, to: created.id) }
            } catch {
                try? await remove(created.id)
                throw error
            }
        }
        // A leftover copy is better than a failure that would make yet another one.
        if let id, id != created.id { try? await remove(id) }
        return RemoteDraft(id: created.id, messageID: created.id)
    }

    private func add(_ file: OutgoingMIME.File, to id: String) async throws {
        let path = "/me/messages/\(GraphClient.segment(id))/attachments"
        let type = OutgoingMIME.clean(file.mimeType)
        if file.data.count < Self.singleLimit {
            let body = try JSONSerialization.data(withJSONObject: [
                "@odata.type": "#microsoft.graph.fileAttachment", "name": file.filename, "contentType": type,
                "contentBytes": file.data.base64EncodedString(),
            ])
            try await graph.perform("POST", path, body: body, repeatable: false)
            return
        }
        struct Session: Decodable { var uploadUrl: String }
        let session: Session = try await graph.send("POST", path + "/createUploadSession", json: [
            "AttachmentItem": ["attachmentType": "file", "name": file.filename, "size": file.data.count,
                               "contentType": type] as [String: Any],
        ])
        guard let url = GraphClient.allowed(session.uploadUrl, hosts: GraphClient.uploadHosts) else {
            throw ProviderError.badRequest("upload link outside Outlook")
        }
        var start = 0, attempt = 0
        while start < file.data.count {
            let end = min(start + Self.chunk, file.data.count)
            // The address carries its own permission: no token goes with it.
            var request = HTTPRequest(method: "PUT", url: url, headers: [
                "Content-Type": "application/octet-stream",
                "Content-Range": "bytes \(start)-\(end - 1)/\(file.data.count)",
            ], body: file.data.subdata(in: file.data.startIndex + start..<file.data.startIndex + end))
            request.timeout = 180
            let response = try await graph.transport.send(request)
            switch response.status {
            case 200..<300:
                start = end
                attempt = 0
            case 429, 503, 504:
                attempt += 1
                guard attempt <= 6 else { throw ProviderError.http(response.status, "upload") }
                try await graph.wait(response.headers["retry-after"], attempt: attempt)
            default:
                throw ProviderError.http(response.status, "upload")
            }
        }
    }

    /// Only ever for a draft of this app: it does not go to Deleted Items where that can be avoided.
    private func remove(_ id: String) async throws {
        let path = "/me/messages/\(GraphClient.segment(id))"
        do {
            try await graph.perform("POST", path + "/permanentDelete", body: Data())
        } catch ProviderError.badRequest {
            try await graph.perform("DELETE", path)
        } catch ProviderError.http(let status, _) where status == 403 || status == 405 || status == 501 {
            try await graph.perform("DELETE", path)
        }
    }

    func draftID(holding messageID: String) async throws -> String? {
        do { return try await isDraft(messageID) ? messageID : nil } catch ProviderError.notFound { return nil }
    }

    func deleteDraft(_ id: String) async throws {
        // Sent mail keeps the draft's id, so look before removing.
        guard try await isDraft(id) else { throw ProviderError.notFound }
        try await remove(id)
    }

    func send(draftID: String?, message: @Sendable () throws -> OutgoingMessage) async throws {
        guard let draftID else { throw ProviderError.notSent("no draft") }
        do {
            guard try await isDraft(draftID) else { throw ProviderError.notFound }
        } catch let error as ProviderError where error == .notFound {
            throw error
        } catch let error as AuthError {
            throw error
        } catch {
            throw ProviderError.notSent("\(error)")
        }
        do {
            try await graph.perform("POST", "/me/messages/\(GraphClient.segment(draftID))/send", body: Data(),
                                    repeatable: false)
        } catch ProviderError.http(429, let text) {
            throw ProviderError.notSent(text)
        } catch ProviderError.http(403, let text) {
            // Refused, e.g. the address may not be sent as.
            throw ProviderError.badRequest(text)
        } catch let error as URLError where [.notConnectedToInternet, .cannotConnectToHost, .cannotFindHost,
                                             .dnsLookupFailed, .secureConnectionFailed].contains(error.code) {
            throw ProviderError.notSent(error.localizedDescription)
        }
    }

    /// Only proof counts as sent, and a draft that is still there proves nothing.
    func sendStatus(draftID: String?, rfcMessageID: String) async throws -> SendStatus {
        if let draftID {
            do {
                if try await state(draftID).isDraft == false { return .sent }
            } catch ProviderError.notFound {}
        }
        let sent = try await folder(.sent)
        let filter = "internetMessageId eq '\(rfcMessageID.replacingOccurrences(of: "'", with: "''"))'"
        let page: GraphPage<GraphMessage> = try await graph.get(
            "/me/mailFolders/\(GraphClient.segment(sent.id))/messages"
                + GraphClient.query([("$filter", filter), ("$select", "id"), ("$top", "1")]))
        return page.value.isEmpty ? .unknown : .sent
    }

    // MARK: Search

    func search(_ query: SearchQuery, limit: Int) async throws -> [String] {
        let folders = try await known()
        var items = [("$select", Self.stateFields), ("$top", String(min(max(limit, 25), 250)))]
        let words = query.kql(me: email)
        if !words.isEmpty {
            // `$search` takes no order; answers come newest first.
            items.insert(("$search", "\"" + words.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"") + "\""), at: 0)
        }
        var link: String? = "/me/messages" + GraphClient.query(items)
        var result: [String] = []
        var pages = 0
        while let next = link, result.count < limit, pages < 8 {
            let page: GraphPage<GraphMessage> = try await graph.get(next)
            for raw in page.value {
                guard let parent = raw.parentFolderId, folders[parent] != nil,
                      let labels = try await labelIDs(raw), query.matches(labels: labels, folders: folders) else { continue }
                result.append(raw.id)
            }
            link = page.nextLink
            pages += 1
        }
        return Array(result.prefix(limit))
    }

    func signature(_ email: String) async throws -> String { "" }
}

extension SearchQuery {
    /// What `$search` can say, in Keyword Query Language. Labels and flags are checked afterwards.
    func kql(me: String) -> String {
        func safe(_ text: String) -> String { text.filter { !"\"\\():".contains($0) } }
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        return terms.compactMap { term -> String? in
            let clause: String
            func all(_ property: String, _ words: [String]) -> String {
                words.map { property + safe($0) }.joined(separator: " AND ")
            }
            switch term.kind {
            case .text(let words, let phrase):
                clause = phrase ? "\"" + safe(words.joined(separator: " ")) + "\"" : all("", words)
            case .person(let role, let words): clause = all(role.rawValue + ":", words)
            case .me(let role): clause = role.rawValue + ":" + safe(me)
            case .subject(let words): clause = all("subject:", words)
            case .filename(let name): clause = "attachment:" + safe(name)
            case .attachment: clause = "hasAttachments:true"
            case .date(let before, let time):
                clause = "received" + (before ? "<" : ">=") + day.string(from: Date(timeIntervalSince1970: time))
            case .label, .system: return nil
            }
            return (term.negated ? "NOT (" : "(") + clause + ")"
        }.joined(separator: " AND ")
    }

    fileprivate func matches(labels: Set<String>, folders: [String: GraphProvider.Folder]) -> Bool {
        switch scope {
        case .live: if !labels.isDisjoint(with: ["TRASH", "SPAM"]) { return false }
        case .trash: if !labels.contains("TRASH") { return false }
        case .spam: if !labels.contains("SPAM") { return false }
        case .anywhere: break
        }
        return terms.allSatisfy { term in
            switch term.kind {
            case .system(let id): labels.contains(id) != term.negated
            case .label(let key):
                labels.contains { folders[$0].map { Self.labelKey($0.name) == key } ?? false } != term.negated
            default: true
            }
        }
    }
}

extension MailStore {
    /// The stored messages that carry a server label.
    func messageIDs(_ accountID: String, labeled label: String) throws -> Set<String> {
        try db.read { db in
            try String.fetchSet(db, sql: "SELECT message_id FROM message_label WHERE account_id = ? AND label_id = ?",
                                arguments: [accountID, label])
        }
    }
}

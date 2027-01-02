import Foundation

/// Gmail as a provider. Its message ids do not change, so they are the local ids.
extension GmailClient: WorkerMailProvider {
    private static let parallel = 8

    public var capabilities: ProviderCapabilities { ProviderKind.gmail.capabilities }

    public func createLabel(_ name: String, kind: LabelKind) async throws -> MailLabel {
        var label = try await createLabel(name)
        label.kind = kind
        return label
    }

    public func startCursor() async throws -> String { try await profile().historyId }

    public func list(_ scope: ListScope, pageToken: String?, pageSize: Int) async throws -> MessagePage {
        let label: String? = switch scope {
        case .trash: "TRASH"
        case .spam: "SPAM"
        case .recent, .all: nil
        }
        let list = try await listMessages(query: scope == .recent ? "newer_than:90d" : nil, pageToken: pageToken,
                                          pageSize: pageSize, label: label, includeSpamTrash: true)
        return MessagePage(ids: (list.messages ?? []).map(\.id), nextPageToken: list.nextPageToken)
    }

    public func changes(since cursor: String) async throws -> ChangeSet {
        var result = ChangeSet(cursor: cursor)
        var partial: Set<String> = []
        var token: String?
        repeat {
            let page = try await history(since: cursor, pageToken: token)
            for record in page.history ?? [] {
                for (changes, present) in [(record.labelsAdded, true), (record.labelsRemoved, false)] {
                    for change in changes ?? [] {
                        // Without the labels it is only known that something changed.
                        guard let labels = change.labelIds else { partial.insert(change.message.id); continue }
                        for label in labels { result.effects[change.message.id, default: [:]][label] = present }
                    }
                }
                result.added.formUnion((record.messagesAdded ?? []).map(\.message.id))
                result.deleted.formUnion((record.messagesDeleted ?? []).map(\.message.id))
                result.changed.formUnion(((record.labelsAdded ?? []) + (record.labelsRemoved ?? [])).map(\.message.id))
            }
            result.cursor = page.historyId
            token = page.nextPageToken
        } while token != nil
        for id in partial { result.effects[id] = nil }
        return result
    }

    public func messages(_ ids: [String], includeBody: Bool) async throws -> [Message] {
        try await parse(try await raw(ids, format: includeBody ? .full : .metadata), includeBody: includeBody)
    }

    public func currentLabels(_ ids: [String]) async throws -> [String: Set<String>] {
        var labels: [String: Set<String>] = [:]
        for raw in try await raw(ids, format: .minimal) { labels[raw.id] = Set(raw.labelIds ?? []) }
        return labels
    }

    public func apply(_ change: PendingChange) async throws -> Set<String> {
        let add = change.add.filter { $0 != "TRASH" }, remove = change.remove.filter { $0 != "TRASH" }
        var labels: Set<String> = []
        if change.add.contains("TRASH") || change.remove.contains("TRASH") {
            labels = try await setTrashed(change.messageID, change.add.contains("TRASH"))
            if add.isEmpty && remove.isEmpty { return labels }
        }
        return try await modify(change.messageID, add: add, remove: remove)
    }

    public func applyToAll(_ messageIDs: [String], add: [String], remove: [String]) async throws -> Bool {
        guard !add.contains("TRASH"), !remove.contains("TRASH") else { return false }
        try await modifyAll(messageIDs, add: add, remove: remove)
        return true
    }

    public func header(_ name: String, of messageID: String) async throws -> String {
        try await message(messageID, format: .metadata).payload?.header(name) ?? ""
    }

    public func attachment(_ wanted: Attachment, of messageID: String) async throws -> AttachmentContent {
        if let id = wanted.attachmentID {
            do { return AttachmentContent(data: try await attachmentData(message: messageID, attachment: id)) }
            catch ProviderError.notFound {}
            catch ProviderError.badRequest {}
        }
        // The stored id went stale, or a small part came inside the message: ask for it again.
        guard let item = try await raw([messageID], format: .full).first else { throw ProviderError.notFound }
        var queue = item.payload.map { [$0] } ?? []
        while let part = queue.popLast() {
            if part.partId == wanted.partID, let data = part.body?.data.flatMap({ Data(base64URL: $0) }) {
                return AttachmentContent(data: data)
            }
            queue += part.parts ?? []
        }
        guard let fresh = try await parse([item], includeBody: true).first,
              let part = fresh.attachments.first(where: { $0.partID == wanted.partID }), let id = part.attachmentID
        else { throw ProviderError.notFound }
        return AttachmentContent(data: try await attachmentData(message: messageID, attachment: id), refreshed: fresh)
    }

    public func saveDraft(id: String?, message: OutgoingMessage) async throws -> RemoteDraft {
        // Gmail delivers to Bcc and strips the header from what others receive.
        let saved = try await saveDraft(id: id, raw: message.data(), threadID: message.draft.threadID)
        return RemoteDraft(id: saved.id, messageID: saved.message.id)
    }

    public func draftID(holding messageID: String) async throws -> String? {
        var token: String?
        repeat {
            let page = try await drafts(pageToken: token)
            if let found = page.drafts?.first(where: { $0.message.id == messageID }) { return found.id }
            token = page.nextPageToken
        } while token != nil
        return nil
    }

    public func send(draftID: String?, message: @Sendable () throws -> OutgoingMessage) async throws {
        guard let draftID else { throw ProviderError.notSent("no draft") }
        try await sendDraft(id: draftID)
    }

    /// Only a message in Sent proves a vanished draft went out.
    public func sendStatus(draftID: String?, rfcMessageID: String) async throws -> SendStatus {
        if let draftID, try await draftExists(draftID) { return .notSent }
        let found = try await listMessages(query: "rfc822msgid:\(rfcMessageID) in:sent", pageToken: nil, pageSize: 1)
        return found.messages?.isEmpty == false ? .sent : .unknown
    }

    public func search(_ query: SearchQuery, limit: Int) async throws -> [String] {
        let list = try await listMessages(query: query.gmail, pageToken: nil, pageSize: limit,
                                          includeSpamTrash: query.scope != .live)
        return (list.messages ?? []).map(\.id)
    }

    private func parse(_ items: [GmailMessage], includeBody: Bool) async throws -> [Message] {
        var messages: [Message] = []
        for item in items {
            do {
                messages.append(try await MIME.message(from: item, includeBody: includeBody) {
                    try await attachmentData(message: item.id, attachment: $0)
                })
            } catch ProviderError.notFound {
                // Deleted between the two requests.
            }
        }
        return messages
    }

    /// Bounded parallel fetch. A message deleted in the meantime is skipped.
    private func raw(_ ids: [String], format: Format) async throws -> [GmailMessage] {
        try await withThrowingTaskGroup(of: GmailMessage?.self) { group in
            var next = 0
            var result: [GmailMessage] = []
            func add() {
                guard next < ids.count else { return }
                let id = ids[next]
                next += 1
                group.addTask {
                    do { return try await message(id, format: format) } catch ProviderError.notFound { return nil }
                }
            }
            for _ in 0..<Self.parallel { add() }
            while let message = try await group.next() {
                if let message { result.append(message) }
                add()
            }
            return result
        }
    }
}

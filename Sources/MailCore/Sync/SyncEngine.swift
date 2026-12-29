import Foundation

/// Syncs one account. The server is the source of truth; queued local changes are kept apart.
public actor SyncEngine {
    /// Reported after each saved page of a full sync.
    public struct Progress: Sendable {
        public var phase: SyncState.Phase
        public var processed: Int
    }

    private let progress: @Sendable (Progress) -> Void
    let accountID: String
    let store: MailStore
    let client: GmailClient
    let pageSize: Int
    private let parallel = 8
    let now: @Sendable () -> Date
    private let arrived: @Sendable ([Message]) -> Void

    public init(accountID: String, store: MailStore, client: GmailClient, pageSize: Int = 100,
                progress: @escaping @Sendable (Progress) -> Void = { _ in },
                now: @escaping @Sendable () -> Date = Date.init,
                worker: @escaping @Sendable () -> WorkerClient? = { nil },
                arrived: @escaping @Sendable ([Message]) -> Void = { _ in }) {
        self.arrived = arrived
        self.worker = worker
        self.now = now
        self.progress = progress
        self.accountID = accountID
        self.store = store
        self.client = client
        self.pageSize = pageSize
    }

    private let worker: @Sendable () -> WorkerClient?
    private var running: Task<Void, any Error>?
    private var again = false

    /// Actors are re-entrant at every await, so overlapping calls share one run. A call that arrives
    /// during a run makes it go round once more, which picks up changes queued meanwhile.
    public func sync() async throws {
        if let running {
            again = true
            return try await running.value
        }
        let task = Task {
            repeat {
                again = false
                try await once()
            } while again
        }
        running = task
        defer { running = nil }
        try await task.value
    }

    /// Fetches the body of a message stored with headers only.
    public func loadBody(_ messageID: String) async throws {
        guard let message = try await fetch([messageID], format: .full).first else { return }
        try store.save(accountID, message)
    }

    /// List-Unsubscribe-Post is not stored; it is asked for when the reader wants out.
    public func unsubscribePost(_ messageID: String) async throws -> String {
        try await client.message(messageID, format: .metadata).payload?.header("List-Unsubscribe-Post") ?? ""
    }

    /// The bytes of an attachment of a stored message.
    public func attachment(_ messageID: String, _ wanted: Attachment) async throws -> Data {
        if let id = wanted.attachmentID {
            do { return try await client.attachmentData(message: messageID, attachment: id) } catch GmailError.notFound {}
            catch GmailError.badRequest {}
        }
        // The stored id went stale, or a small part came inside the message: ask for it again.
        guard let item = try await raw([messageID], format: .full).first else { throw GmailError.notFound }
        var queue = item.payload.map { [$0] } ?? []
        while let part = queue.popLast() {
            if part.partId == wanted.partID, let data = part.body?.data.flatMap({ Data(base64URL: $0) }) { return data }
            queue += part.parts ?? []
        }
        guard let fresh = try await parse([item], format: .full).first,
              let part = fresh.attachments.first(where: { $0.partID == wanted.partID }), let id = part.attachmentID
        else { throw GmailError.notFound }
        try store.save(accountID, fresh)
        return try await client.attachmentData(message: messageID, attachment: id)
    }

    /// Puts the attachments of a message into a draft, as a forward does.
    public func copyAttachments(of messageID: String, to draftID: String) async throws {
        // Asked for again only when what is stored may lack parts.
        if try store.message(accountID, messageID)?.partsComplete != true { try await loadBody(messageID) }
        guard let message = try store.message(accountID, messageID) else { throw GmailError.notFound }
        var files: [(filename: String, mimeType: String, data: Data)] = []
        for part in message.attachments {
            files.append((part.filename, part.mimeType, try await attachment(messageID, part)))
        }
        try store.attachAwaited(draftID, files)
    }

    /// Makes a draft written elsewhere editable here. Editing keeps its text, not its formatting.
    public func importDraft(messageID: String) async throws -> Draft {
        if let known = try store.drafts(accountID: accountID).first(where: { $0.gmailMessageID == messageID }) {
            return known
        }
        var token: String?
        var remote: GmailClient.DraftRef?
        repeat {
            let page = try await client.drafts(pageToken: token)
            remote = page.drafts?.first { $0.message.id == messageID }
            token = page.nextPageToken
        } while remote == nil && token != nil
        guard let remote, let message = try await fetch([messageID], format: .full).first else {
            throw GmailError.notFound
        }
        var draft = Draft(accountID: accountID, threadID: message.threadID,
                          to: message.participants[.to] ?? [], cc: message.participants[.cc] ?? [],
                          bcc: message.participants[.bcc] ?? [], subject: message.subject,
                          body: message.bodyText ?? "", references: message.references)
        draft.inReplyTo = message.references.split(separator: " ").last.map(String.init) ?? ""
        draft.gmailDraftID = remote.id
        draft.gmailMessageID = messageID
        draft.syncedVersion = 1
        var saved = try store.saveDraft(draft)
        if !message.attachments.isEmpty {
            try store.setAwaiting(saved.id, messageID)
            try await copyAttachments(of: messageID, to: saved.id)
            saved = try store.draft(saved.id) ?? saved
            // What Gmail has already contains them.
            try store.setRemoteDraft(saved.id, accountID: accountID, draftID: remote.id, messageID: messageID,
                                     version: saved.version)
            saved = try store.draft(saved.id) ?? saved
        }
        return saved
    }

    private func once() async throws {
        // First what the worker already did, so that nothing is done twice.
        await handOver()
        // Before the network: what is due comes back even offline.
        try store.wakeSnoozed(accountID, now: now())
        do {
            try store.saveLabels(accountID, try await client.labels())
            try await push()
            try await Outbox(accountID: accountID, store: store, client: client, now: now).run()
            await handOver()
            let fresh = try await pull()
            try await applyRules(then: fresh)
            // After the new mail is announced: a large or failing listing must not hold that up.
            try await listBins()
            try store.setNeedsLogin(accountID, false)
        } catch AuthError.reauthorizationRequired {
            try store.setNeedsLogin(accountID, true)
            throw AuthError.reauthorizationRequired
        }
    }

    /// The worker being away must not stop the mail; what it holds simply stays held.
    private func handOver() async {
        guard let worker = worker(), let account = try? store.accounts().first(where: { $0.id == accountID }) else { return }
        var handover = Handover(accountID: accountID, email: account.email, store: store, worker: worker)
        handover.now = now
        try? await handover.run(enabled: account.worker)
    }

    /// The next sync does not see this mail as new, so it is announced even when a rule or upload fails.
    private func applyRules(then fresh: [Message]) async throws {
        let client = client
        let runner = RuleRunner(store: store) { _, name in try await client.createLabel(name) }
        let changed: Bool
        do { changed = try await runner.run(accountID) } catch {
            announce(fresh)
            throw error
        }
        announce(fresh)
        if changed { try await push() }
    }

    /// Reports new mail that is still unread in the inbox after the rules have had their say.
    private func announce(_ fresh: [Message]) {
        let still = fresh.compactMap { try? store.message(accountID, $0.id) }
            .filter { $0.labelIDs.isSuperset(of: ["INBOX", "UNREAD"]) }
        if !still.isEmpty { arrived(still) }
    }

    /// Uploads queued label changes.
    private func push() async throws {
        for change in try store.pendingChanges(accountID) {
            do {
                let labels = try await upload(change)
                try store.acknowledge(accountID, change, serverLabels: labels)
            } catch GmailError.notFound {
                try store.applyDeletion(accountID, change.messageID)
            } catch GmailError.badRequest(let reason) {
                // Permanent, e.g. the label was deleted elsewhere.
                try store.reject(accountID, change, reason: reason)
            }
            // Other errors stop the sync and keep the queue for the next run.
        }
    }

    /// One queued change, as the calls Gmail has for it. Returns the labels the message then has.
    private func upload(_ change: PendingChange) async throws -> Set<String> {
        let add = change.add.filter { $0 != "TRASH" }, remove = change.remove.filter { $0 != "TRASH" }
        var labels: Set<String> = []
        if change.add.contains("TRASH") || change.remove.contains("TRASH") {
            labels = try await client.setTrashed(change.messageID, change.add.contains("TRASH"))
            if add.isEmpty && remove.isEmpty { return labels }
        }
        return try await client.modify(change.messageID, add: add, remove: remove)
    }

    /// Returns the new mail worth announcing.
    private func pull() async throws -> [Message] {
        let state = try store.syncState(accountID)
        if let history = state.historyID, state.fullSync == nil {
            do {
                return try await incremental(since: history)
            } catch GmailError.historyExpired {
                // The cursor expired. This is a normal path, not a failure.
                try store.markArrivalsSince(accountID)
                _ = try await start()
            }
        }
        var fullSync = try store.syncState(accountID).fullSync
        if fullSync == nil { fullSync = try await start() }
        try await full(fullSync!)
        // Replay what arrived while the listing ran.
        guard let history = try store.syncState(accountID).historyID else { return [] }
        return try await incremental(since: history)
    }

    private func start() async throws -> SyncState.FullSync {
        // Read the cursor before listing, so nothing falls between the two.
        let profile = try await client.profile()
        return try store.beginFullSync(accountID, startHistoryID: profile.historyId)
    }

    /// Recent mail with bodies first, then metadata for everything else.
    private func full(_ sync: SyncState.FullSync) async throws {
        var phase = sync.phase
        var token = sync.pageToken
        var processed = 0 // in this run, per phase
        while true {
            let list: GmailClient.MessageList
            do {
                list = try await client.listMessages(
                    query: phase == .recent ? "newer_than:90d" : nil, pageToken: token, pageSize: pageSize,
                    includeSpamTrash: true)
            } catch GmailError.badRequest where token != nil {
                token = nil // A stored page token expired: restart this phase.
                continue
            }
            let ids = (list.messages ?? []).map(\.id)
            let done = try store.ids(accountID, among: ids, generation: sync.generation)
            let messages = try await fetch(ids.filter { !done.contains($0) },
                                           format: phase == .recent ? .full : .metadata)
            processed += ids.count
            progress(Progress(phase: phase, processed: processed))
            token = list.nextPageToken
            let finished = token == nil && phase == .all
            if token == nil {
                phase = .all
                processed = 0
            }
            try store.savePage(accountID, messages: messages, generation: sync.generation,
                               nextPhase: phase, nextPageToken: token)
            if finished { break }
        }
        try store.finishFullSync(accountID, sync: sync)
    }

    /// Once, for a mailbox synced before spam and trash were listed. The history cursor stays.
    private func listBins() async throws {
        guard try !store.binsListed(accountID) else { return }
        for label in ["TRASH", "SPAM"] {
            var token: String?
            repeat {
                let list = try await client.listMessages(query: nil, pageToken: token, pageSize: pageSize,
                                                         label: label, includeSpamTrash: true)
                let ids = (list.messages ?? []).map(\.id)
                let known = try store.knownIDs(accountID, among: ids)
                for message in try await fetch(ids.filter { !known.contains($0) }, format: .metadata) {
                    try store.save(accountID, message)
                }
                token = list.nextPageToken
            } while token != nil
        }
        try store.setBinsListed(accountID)
    }

    private func incremental(since: String) async throws -> [Message] {
        var added: Set<String> = [], relabeled: Set<String> = [], deleted: Set<String> = []
        var token: String?
        var latest = since
        repeat {
            let page = try await client.history(since: since, pageToken: token)
            for record in page.history ?? [] {
                added.formUnion((record.messagesAdded ?? []).map(\.message.id))
                deleted.formUnion((record.messagesDeleted ?? []).map(\.message.id))
                relabeled.formUnion(((record.labelsAdded ?? []) + (record.labelsRemoved ?? [])).map(\.message.id))
            }
            latest = page.historyId
            token = page.nextPageToken
        } while token != nil

        let changed = added.union(relabeled).subtracting(deleted)
        var known = try store.knownIDs(accountID, among: Array(changed))
        // A search may have stored new mail with its headers only; it still is new.
        known.subtract(try store.headersOnly(accountID, among: Array(known.intersection(added))))
        let new = try await fetch(Array(changed.subtracting(known)), format: .full)
        // Current labels are read from the server, so record order does not matter and replays are harmless.
        var labels: [String: Set<String>] = [:]
        for raw in try await raw(Array(known), format: .minimal) { labels[raw.id] = Set(raw.labelIds ?? []) }
        let gone = known.subtracting(labels.keys)
        try store.applyChanges(accountID, upserts: new, labels: labels, deleted: deleted.union(gone), historyID: latest,
                               arrived: added)
        try store.dropStaleDrafts(accountID, deletedMessages: deleted.union(gone))
        // Only mail that is new, unread and in the inbox; never one's own, a draft or a backfill.
        let fresh = new.filter {
            added.contains($0.id) && $0.labelIDs.isSuperset(of: ["INBOX", "UNREAD"])
                && $0.labelIDs.isDisjoint(with: ["SENT", "DRAFT", "SPAM", "TRASH"])
        }
        return fresh.sorted { $0.date < $1.date }
    }

    func fetch(_ ids: [String], format: GmailClient.Format) async throws -> [Message] {
        try await parse(try await raw(ids, format: format), format: format)
    }

    private func parse(_ items: [GmailMessage], format: GmailClient.Format) async throws -> [Message] {
        var messages: [Message] = []
        for item in items {
            let client = client
            do {
                messages.append(try await MIME.message(from: item, includeBody: format == .full) {
                    try await client.attachmentData(message: item.id, attachment: $0)
                })
            } catch GmailError.notFound {
                // Deleted between the two requests.
            }
        }
        return messages
    }

    /// Bounded parallel fetch. A message deleted in the meantime is skipped.
    private func raw(_ ids: [String], format: GmailClient.Format) async throws -> [GmailMessage] {
        let client = client
        return try await withThrowingTaskGroup(of: GmailMessage?.self) { group in
            var next = 0
            var result: [GmailMessage] = []
            func add() {
                guard next < ids.count else { return }
                let id = ids[next]
                next += 1
                group.addTask {
                    do { return try await client.message(id, format: format) } catch GmailError.notFound { return nil }
                }
            }
            for _ in 0..<parallel { add() }
            while let message = try await group.next() {
                if let message { result.append(message) }
                add()
            }
            return result
        }
    }
}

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
    let client: any MailProvider
    let pageSize: Int
    let now: @Sendable () -> Date
    private let arrived: @Sendable ([Message]) -> Void

    public init(accountID: String, store: MailStore, client: any MailProvider, pageSize: Int = 100,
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
    private var tidied: (days: Int, at: Date)?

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
        guard let message = try await fetch([messageID], includeBody: true).first else { return }
        try store.save(accountID, message)
    }

    /// List-Unsubscribe-Post is not stored; it is asked for when the reader wants out.
    public func unsubscribePost(_ messageID: String) async throws -> String {
        try await client.header("List-Unsubscribe-Post", of: messageID)
    }

    /// The bytes of an attachment of a stored message.
    public func attachment(_ messageID: String, _ wanted: Attachment) async throws -> Data {
        let content = try await client.attachment(wanted, of: messageID)
        if let fresh = content.refreshed { try store.save(accountID, fresh) }
        return content.data
    }

    /// Puts the attachments of a message into a draft, as a forward does.
    public func copyAttachments(of messageID: String, to draftID: String) async throws {
        // Asked for again only when what is stored may lack parts.
        if try store.message(accountID, messageID)?.partsComplete != true { try await loadBody(messageID) }
        guard let message = try store.message(accountID, messageID) else { throw ProviderError.notFound }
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
        guard let remote = try await client.draftID(holding: messageID),
              let message = try await fetch([messageID], includeBody: true).first else {
            throw ProviderError.notFound
        }
        var draft = Draft(accountID: accountID, threadID: message.threadID,
                          to: message.participants[.to] ?? [], cc: message.participants[.cc] ?? [],
                          bcc: message.participants[.bcc] ?? [], subject: message.subject,
                          body: (message.bodyText ?? "").unixLines, references: message.references)
        draft.inReplyTo = message.references.split(separator: " ").last.map(String.init) ?? ""
        // Begun from another address of the account, it goes on from that one.
        if let from = message.participants[.from]?.first?.email.lowercased(), try store.aliases()[accountID]?.contains(from) == true {
            draft.sender = from
        }
        draft.gmailDraftID = remote
        draft.gmailMessageID = messageID
        draft.syncedVersion = 1
        var saved = try store.saveDraft(draft)
        if !message.attachments.isEmpty {
            try store.setAwaiting(saved.id, messageID)
            try await copyAttachments(of: messageID, to: saved.id)
            saved = try store.draft(saved.id) ?? saved
            // What Gmail has already contains them.
            try store.setRemoteDraft(saved.id, accountID: accountID, draftID: remote, messageID: messageID,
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
            var unsent = try await sendOut()
            await handOver()
            let fresh = try await pull()
            // A thread that an answer brought back is not snoozed any more, before anybody archives it.
            try store.wakeSnoozed(accountID, now: now())
            // Only now: an answer may have come while the Mac slept.
            try store.checkFollowUps(accountID, now: now())
            try await applyRules(then: fresh)
            // Days are what it counts, so once an hour is enough; a part that was full has more behind it.
            let after = try store.tidySettings().days
            if let days = after, tidied.map({ $0.days != days || now() >= $0.at.addingTimeInterval(3_600) }) ?? true {
                if try store.tidyByAge(accountID, now: now()) { try await push() } else { tidied = (days, now()) }
            }
            // The rest of a long queue, a part at a time: what the owner writes meanwhile goes out, and new mail comes in.
            while try !store.pendingChanges(accountID).isEmpty {
                try await push()
                unsent = try await sendOut() ?? unsent
                try await applyRules(then: try await pull())
            }
            // After the new mail is announced: a large or failing listing must not hold that up.
            try await listBins()
            try store.setNeedsLogin(accountID, false)
            if let unsent { throw unsent }
        } catch AuthError.reauthorizationRequired {
            try store.setNeedsLogin(accountID, true)
            throw AuthError.reauthorizationRequired
        }
    }

    /// Mail that cannot go out (the SMTP server is away) must not hold up what comes in.
    private func sendOut() async throws -> ProviderError? {
        do { try await Outbox(accountID: accountID, store: store, client: client, now: now).run() }
        catch let error as ProviderError {
            guard case .notSent = error else { throw error }
            return error
        }
        return nil
    }

    /// The worker being away must not stop the mail; what it holds simply stays held.
    private func handOver() async {
        guard let worker = worker(), let account = try? store.accounts().first(where: { $0.id == accountID }) else { return }
        var handover = Handover(accountID: accountID, email: account.email, store: store, worker: worker)
        handover.now = now
        try? await handover.run(enabled: account.worker && client.capabilities.contains(.worker))
    }

    /// The next sync does not see this mail as new, so it is announced even when a rule or upload fails.
    private func applyRules(then fresh: [Message]) async throws {
        let client = client
        let runner = RuleRunner(store: store) { _, name, kind in try await client.createLabel(name, kind: kind) }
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

    /// So many changes go one by one before anything else gets its turn.
    private static let singles = 100

    /// Uploads queued label changes. Local labels stay here.
    private func push() async throws {
        let local = try store.localLabelIDs(accountID)
        // What is left after this goes one by one.
        try await pushInBulk(store.pendingChanges(accountID), local: local)
        for change in try store.pendingChanges(accountID).prefix(Self.singles) {
            do {
                var remote = change
                remote.add.removeAll { local.contains($0) }
                remote.remove.removeAll { local.contains($0) }
                let labels = remote.add.isEmpty && remote.remove.isEmpty ? nil : try await client.apply(remote)
                try store.acknowledge(accountID, change, serverLabels: labels)
            } catch ProviderError.notFound {
                try store.applyDeletion(accountID, change.messageID)
            } catch ProviderError.badRequest(let reason) {
                // Permanent, e.g. the label was deleted elsewhere. Local labels are not refused with it.
                var mine = change
                mine.add.removeAll { !local.contains($0) }
                mine.remove.removeAll { !local.contains($0) }
                if !mine.add.isEmpty || !mine.remove.isEmpty {
                    try store.acknowledge(accountID, mine, serverLabels: nil)
                }
                try store.reject(accountID, change, reason: reason)
            }
            // Other errors stop the sync and keep the queue for the next run.
        }
    }

    /// Fewer equal changes than this are not worth a call of their own.
    private static let bulk = 20

    private func pushInBulk(_ changes: [PendingChange], local: Set<String>) async throws {
        guard changes.count >= Self.bulk else { return }
        var groups: [[Set<String>]: [PendingChange]] = [:]
        for change in changes where local.isDisjoint(with: change.add + change.remove) {
            groups[[Set(change.add), Set(change.remove)], default: []].append(change)
        }
        for (labels, group) in groups where group.count >= Self.bulk {
            for start in stride(from: 0, to: group.count, by: 1000) {
                let part = group[start..<min(start + 1000, group.count)]
                do {
                    guard try await client.applyToAll(part.map(\.messageID), add: labels[0].sorted(), remove: labels[1].sorted()) else { return }
                } catch ProviderError.badRequest, ProviderError.notFound {
                    // One bad id refuses them all: each is asked about alone.
                    continue
                }
                for change in part {
                    try store.acknowledge(accountID, change, serverLabels: store.expected(accountID, change))
                }
            }
        }
    }

    /// Returns the new mail worth announcing.
    private func pull() async throws -> [Message] {
        let state = try store.syncState(accountID)
        if let history = state.historyID, state.fullSync == nil {
            do {
                return try await incremental(since: history)
            } catch ProviderError.historyExpired {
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
        let cursor = try await client.startCursor()
        return try store.beginFullSync(accountID, startHistoryID: cursor)
    }

    /// Recent mail with bodies first, then metadata for everything else.
    private func full(_ sync: SyncState.FullSync) async throws {
        var phase = sync.phase
        var token = sync.pageToken
        var processed = 0 // in this run, per phase
        while true {
            let list: MessagePage
            do {
                list = try await client.list(phase == .recent ? .recent : .all, pageToken: token, pageSize: pageSize)
            } catch ProviderError.badRequest where token != nil {
                token = nil // A stored page token expired: restart this phase.
                continue
            }
            let ids = list.ids
            let done = try store.ids(accountID, among: ids, generation: sync.generation)
            let messages = try await fetch(ids.filter { !done.contains($0) }, includeBody: phase == .recent)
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
        if let window = client.rechecked {
            // Two weeks more: a listing may have been interrupted for days.
            let recent = try store.ids(accountID, since: now().addingTimeInterval(-window - 14 * 86_400), generation: sync.generation)
            for start in stride(from: 0, to: recent.count, by: 500) {
                let part = Array(recent[start..<min(start + 500, recent.count)])
                let labels = try await client.currentLabels(part)
                try store.applyChanges(accountID, upserts: [], labels: labels, deleted: Set(part).subtracting(labels.keys),
                                       historyID: sync.startHistoryID)
            }
        }
        try store.finishFullSync(accountID, sync: sync)
    }

    /// Once, for a mailbox synced before spam and trash were listed. The history cursor stays.
    private func listBins() async throws {
        guard try !store.binsListed(accountID) else { return }
        for scope in [ListScope.trash, .spam] {
            var token: String?
            repeat {
                let list = try await client.list(scope, pageToken: token, pageSize: pageSize)
                let known = try store.knownIDs(accountID, among: list.ids)
                for message in try await fetch(list.ids.filter { !known.contains($0) }, includeBody: false) {
                    try store.save(accountID, message)
                }
                token = list.nextPageToken
            } while token != nil
        }
        try store.setBinsListed(accountID)
    }

    private func incremental(since: String) async throws -> [Message] {
        let delta = try await client.changes(since: since)
        let added = delta.added, deleted = delta.deleted

        let changed = added.union(delta.changed).subtracting(deleted)
        var known = try store.knownIDs(accountID, among: Array(changed))
        // A search may have stored new mail with its headers only; it still is new.
        known.subtract(try store.headersOnly(accountID, among: Array(known.intersection(added))))
        let new = try await fetch(Array(changed.subtracting(known)), includeBody: true)
        // Current labels are read from the server, so record order does not matter and replays are harmless.
        // Our own changes come back as news. Asking about each would take as long as sending them one by one.
        let told = delta.effects.filter { known.contains($0.key) && !added.contains($0.key) }
        known.subtract(Set(told.keys).subtracting(try store.news(accountID, told)))
        let labels = known.isEmpty ? [:] : try await client.currentLabels(Array(known))
        let gone = known.subtracting(labels.keys)
        try store.applyChanges(accountID, upserts: new, labels: labels, deleted: deleted.union(gone),
                               historyID: delta.cursor, arrived: added, mailboxCursors: delta.mailboxCursors)
        try store.dropStaleDrafts(accountID, deletedMessages: deleted.union(gone))
        // Only mail that is new, unread and in the inbox; never one's own, a draft or a backfill.
        let fresh = new.filter {
            added.contains($0.id) && $0.labelIDs.isSuperset(of: ["INBOX", "UNREAD"])
                && $0.labelIDs.isDisjoint(with: ["SENT", "DRAFT", "SPAM", "TRASH"])
        }
        return fresh.sorted { $0.date < $1.date }
    }

    func fetch(_ ids: [String], includeBody: Bool) async throws -> [Message] {
        ids.isEmpty ? [] : try await client.messages(ids, includeBody: includeBody)
    }
}

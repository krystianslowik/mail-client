import Foundation

/// Uploads drafts and sends the due ones. Runs inside the account's sync, so there is one at a time.
struct Outbox {
    let accountID: String
    let store: MailStore
    let client: any MailProvider
    var now: @Sendable () -> Date = Date.init
    /// Longer than one request can take.
    static let patience: TimeInterval = 120
    static let stale: TimeInterval = 86_400

    func run() async throws {
        for remote in try store.draftDeletions(accountID) {
            do { try await client.deleteDraft(remote) } catch ProviderError.notFound {}
            try store.deletedDraft(accountID, remote)
        }
        for id in try store.unresolvedSends(accountID, before: now().addingTimeInterval(-Self.patience)) {
            try await resolve(id)
        }
        var unsent: ProviderError?
        for draft in try store.drafts(accountID: accountID) where draft.state == .queued && draft.workerJob == nil {
            // A message days past its time is no longer what was meant: the owner decides again.
            if let due = draft.sendAt, due < now().addingTimeInterval(-Self.stale) {
                try store.setSendState(draft.id, .failed, error: "missed")
                continue
            }
            // Waiting for later: the server needs the copy before the worker can be given it.
            if serverDrafts, let due = draft.sendAt, due > now().addingTimeInterval(Handover.soon),
               draft.version > draft.syncedVersion {
                do { try await upload(draft) } catch ProviderError.badRequest(let reason) {
                    try store.setSendState(draft.id, .failed, error: reason)
                }
                continue
            }
            // One that cannot go now must not hold up the others.
            do { try await send(draft.id) } catch let error as ProviderError {
                guard case .notSent = error else { throw error }
                unsent = unsent ?? error
            }
        }
        for draft in try store.dirtyDrafts(accountID) where serverDrafts {
            do { try await upload(draft) } catch ProviderError.badRequest(let reason) {
                try store.setSendState(draft.id, .failed, error: reason)
            }
        }
        if let unsent { throw unsent }
    }

    private var serverDrafts: Bool { client.capabilities.contains(.serverDrafts) }

    private func message(_ draft: Draft) throws -> OutgoingMessage {
        let account = try store.accounts().first { $0.id == accountID }
        let files = try draft.files.map {
            OutgoingMIME.File(filename: $0.filename, mimeType: $0.mimeType, data: try store.fileData($0.id))
        }
        let from = Address(name: try store.ownName(accountID), email: draft.sender.isEmpty ? account?.email ?? accountID : draft.sender)
        return OutgoingMessage(draft: draft, from: from, files: files)
    }

    private func upload(_ draft: Draft, orNew: Bool = true) async throws {
        let outgoing = try message(draft)
        let saved: RemoteDraft
        do {
            saved = try await client.saveDraft(id: draft.gmailDraftID, message: outgoing)
        } catch ProviderError.notFound where orNew && draft.gmailDraftID != nil {
            // Removed elsewhere, but changed here since: keep what was written.
            saved = try await client.saveDraft(id: nil, message: outgoing)
        }
        try store.setRemoteDraft(draft.id, accountID: accountID, draftID: saved.id,
                                 messageID: saved.messageID, version: draft.version)
    }

    private func send(_ id: String) async throws {
        guard try store.claimSend(id, now: now()), var draft = try store.draft(id) else { return }
        do {
            // Also when nothing changed here: the server sends its own copy, and that may have been
            // edited or deleted elsewhere since. What goes out is what this app shows.
            if serverDrafts {
                if draft.gmailDraftID != nil, draft.version <= draft.syncedVersion {
                    do { try await upload(draft, orNew: false) } catch ProviderError.notFound {
                        // Deleted elsewhere, or sent from there: that is asked first.
                        return try await settle(draft, draftID: nil)
                    }
                } else { try await upload(draft) }
                guard let fresh = try store.draft(id) else { return }
                draft = fresh
            }
        } catch ProviderError.badRequest(let reason) {
            return try store.setSendState(id, .failed, error: reason)
        } catch {
            // Nothing was sent yet.
            try store.setSendState(id, .queued)
            throw error
        }
        let remote = serverDrafts ? draft.gmailDraftID : nil
        if serverDrafts && remote == nil { return try store.setSendState(id, .queued) }
        do {
            let ready = draft
            try await client.send(draftID: remote) { try message(ready) }
            try store.sent(id, at: now())
        } catch ProviderError.badRequest(let reason) {
            try store.setSendState(id, .failed, error: reason)
        } catch ProviderError.notSent(let reason) {
            try store.setSendState(id, .queued)
            throw ProviderError.notSent(reason)
        } catch ProviderError.notFound {
            try await settle(draft, draftID: nil)
        }
        // Anything else stays `sending` until `resolve` can ask what happened.
    }

    private func resolve(_ id: String) async throws {
        guard let draft = try store.draft(id) else { return }
        if serverDrafts && draft.gmailDraftID == nil { return try store.setSendState(id, .queued) }
        try await settle(draft, draftID: draft.gmailDraftID)
    }

    /// Without proof that it went out it is never sent again on its own.
    private func settle(_ draft: Draft, draftID: String?) async throws {
        switch try await client.sendStatus(draftID: draftID, rfcMessageID: draft.rfcMessageID) {
        case .sent: try store.sent(draft.id, at: min(now(), draft.sendAt ?? now()))
        case .notSent: try store.setSendState(draft.id, .queued)
        case .unknown:
            try store.setSendState(draft.id, .failed, error: "unconfirmed")
            // The server has no copy: when the owner says to send it all the same, a new one is made.
            try store.forgetRemoteDraft(draft.id)
        }
    }
}

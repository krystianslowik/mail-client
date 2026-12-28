import Foundation

/// Uploads drafts and sends the due ones. Runs inside the account's sync, so there is one at a time.
struct Outbox {
    let accountID: String
    let store: MailStore
    let client: GmailClient
    var now: @Sendable () -> Date = Date.init
    /// Longer than one request can take.
    static let patience: TimeInterval = 120
    static let stale: TimeInterval = 86_400

    func run() async throws {
        for remote in try store.draftDeletions(accountID) {
            do { try await client.deleteDraft(remote) } catch GmailError.notFound {}
            try store.deletedDraft(accountID, remote)
        }
        for id in try store.unresolvedSends(accountID, before: now().addingTimeInterval(-Self.patience)) {
            try await resolve(id)
        }
        for draft in try store.drafts(accountID: accountID) where draft.state == .queued && draft.workerJob == nil {
            // A message days past its time is no longer what was meant: the owner decides again.
            if let due = draft.sendAt, due < now().addingTimeInterval(-Self.stale) {
                try store.setSendState(draft.id, .failed, error: "missed")
                continue
            }
            // Waiting for later: Gmail needs the copy before the worker can be given it.
            if let due = draft.sendAt, due > now().addingTimeInterval(Handover.soon), draft.version > draft.syncedVersion {
                do { try await upload(draft) } catch GmailError.badRequest(let reason) {
                    try store.setSendState(draft.id, .failed, error: reason)
                }
                continue
            }
            try await send(draft.id)
        }
        for draft in try store.dirtyDrafts(accountID) {
            do { try await upload(draft) } catch GmailError.badRequest(let reason) {
                try store.setSendState(draft.id, .failed, error: reason)
            }
        }
    }

    private func upload(_ draft: Draft) async throws {
        let account = try store.accounts().first { $0.id == accountID }
        let files = try draft.files.map {
            OutgoingMIME.File(filename: $0.filename, mimeType: $0.mimeType, data: try store.fileData($0.id))
        }
        let raw = OutgoingMIME.build(draft, from: Address(email: account?.email ?? accountID), files: files)
        let saved: GmailClient.DraftRef
        do {
            saved = try await client.saveDraft(id: draft.gmailDraftID, raw: raw, threadID: draft.threadID)
        } catch GmailError.notFound where draft.gmailDraftID != nil {
            // Removed elsewhere, but changed here since: keep what was written.
            saved = try await client.saveDraft(id: nil, raw: raw, threadID: draft.threadID)
        }
        try store.setRemoteDraft(draft.id, accountID: accountID, draftID: saved.id,
                                 messageID: saved.message.id, version: draft.version)
    }

    private func send(_ id: String) async throws {
        guard try store.claimSend(id, now: now()), var draft = try store.draft(id) else { return }
        do {
            if draft.gmailDraftID == nil || draft.version > draft.syncedVersion {
                try await upload(draft)
                guard let fresh = try store.draft(id) else { return }
                draft = fresh
            }
        } catch GmailError.badRequest(let reason) {
            return try store.setSendState(id, .failed, error: reason)
        } catch {
            // Nothing was sent yet.
            try store.setSendState(id, .queued)
            throw error
        }
        guard let remote = draft.gmailDraftID else { return try store.setSendState(id, .queued) }
        do {
            try await client.sendDraft(id: remote)
            try store.sent(id)
        } catch GmailError.badRequest(let reason) {
            try store.setSendState(id, .failed, error: reason)
        } catch GmailError.notFound {
            try await settle(draft)
        }
        // Anything else stays `sending` until `resolve` can ask what happened.
    }

    private func resolve(_ id: String) async throws {
        guard let draft = try store.draft(id) else { return }
        guard let remote = draft.gmailDraftID else { return try store.setSendState(id, .queued) }
        if try await client.draftExists(remote) {
            // Still a draft, so it did not go out.
            try store.setSendState(id, .queued)
        } else {
            try await settle(draft)
        }
    }

    /// The draft is gone from Gmail. Only a sent message with its id proves it went out; without
    /// that proof it is never sent again on its own.
    private func settle(_ draft: Draft) async throws {
        let found = try await client.listMessages(query: "rfc822msgid:\(draft.rfcMessageID) in:sent",
                                                  pageToken: nil, pageSize: 1)
        if found.messages?.isEmpty == false {
            try store.sent(draft.id)
        } else {
            try store.setSendState(draft.id, .failed, error: "unconfirmed")
        }
    }
}

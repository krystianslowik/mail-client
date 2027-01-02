import Foundation
import GRDB

/// Gives due work to the worker and learns how it ended. From the moment a job is offered until the
/// worker says what became of it, this Mac does not send that message itself.
public struct Handover: Sendable {
    let accountID: String
    let email: String
    let store: MailStore
    let worker: WorkerClient
    var now: @Sendable () -> Date = Date.init
    /// Sooner than this the app sends it itself.
    static let soon: TimeInterval = 120

    public init(accountID: String, email: String, store: MailStore, worker: WorkerClient) {
        self.accountID = accountID
        self.email = email.lowercased()
        self.store = store
        self.worker = worker
    }

    /// Before the local wake and send: what the worker already did must be known first.
    public func run(enabled: Bool) async throws {
        for job in try store.workerCancels() {
            _ = try await worker.cancel(job)
            try store.cancelled(job)
        }
        for draft in try store.drafts(accountID: accountID) where draft.state == .queued {
            if let job = draft.workerJob {
                try await follow(draft, job, enabled: enabled)
            } else if enabled, !store.held.contains(draft.id), let due = draft.sendAt, due > now().addingTimeInterval(Self.soon),
                      draft.gmailDraftID != nil, draft.syncedVersion >= draft.version {
                let job = UUID().uuidString
                // Written down before the request: if the answer is lost, neither side guesses.
                guard try store.offer(draft.id, job: job) else { continue }
                var offered = draft
                offered.workerJob = job
                try await follow(offered, job, enabled: true)
            }
        }
        for snooze in try store.workerSnoozes(accountID) {
            if let job = snooze.job {
                let status = try await worker.get(job)
                switch status?.state {
                case .done: try store.wokenElsewhere(accountID, snooze.thread)
                case nil, .cancelled, .failed: try store.setSnoozeJob(accountID, snooze.thread, nil)
                case .waiting, .sending: break
                }
            } else if enabled, snooze.due > now().addingTimeInterval(Self.soon) {
                let job = UUID().uuidString
                try store.setSnoozeJob(accountID, snooze.thread, job)
                do {
                    _ = try await worker.put(WorkerJob(id: job, account: email, kind: .snooze, due: snooze.due,
                                                       thread: snooze.thread))
                } catch let error where Self.refused(error) {
                    try store.setSnoozeJob(accountID, snooze.thread, nil)
                }
            }
        }
    }

    private static func refused(_ error: any Error) -> Bool {
        switch error as? WorkerError {
        case .unknownAccount, .http(400): true
        default: false
        }
    }

    private func follow(_ draft: Draft, _ job: String, enabled: Bool) async throws {
        var status = try await worker.get(job)
        if status == nil {
            guard enabled, let due = draft.sendAt, let remote = draft.gmailDraftID, let message = draft.gmailMessageID
            else {
                // It never arrived and is not to be offered again.
                _ = try await worker.cancel(job)
                return try store.takeBack(draft.id)
            }
            do {
                status = try await worker.put(WorkerJob(id: job, account: email, kind: .send, due: due, draft: remote,
                                                        message: message, rfcMessageID: draft.rfcMessageID))
            } catch let error where Self.refused(error) {
                // A clear no: the worker does not have it, so this Mac sends it.
                return try store.takeBack(draft.id)
            }
        }
        switch status!.state {
        case .done: try store.sent(draft.id, at: min(now(), draft.sendAt ?? now()))
        case .failed: try store.failedByWorker(draft.id, status?.error)
        case .cancelled: try store.takeBack(draft.id)
        case .waiting, .sending:
            if !enabled { _ = try await release(draft.id) }
        }
    }

    /// Takes a waiting message back before it is changed here. False when it is too late.
    public func release(_ draftID: String) async throws -> Bool {
        guard let draft = try store.draft(draftID) else { return false }
        guard let job = draft.workerJob else { return true }
        let status = try await worker.cancel(job)
        switch status.state {
        case .cancelled:
            try store.takeBack(draftID)
            return true
        case .done:
            try store.sent(draftID, at: min(now(), draft.sendAt ?? now()))
            return false
        default:
            return false
        }
    }
}

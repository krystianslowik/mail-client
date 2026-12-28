import Foundation
import GRDB

/// What the app remembers about work it gave away.
extension MailStore {
    public func workerAddress() throws -> String {
        try db.read { db in try String.fetchOne(db, sql: "SELECT value FROM setting WHERE key = 'worker'") ?? "" }
    }

    public func saveWorkerAddress(_ address: String) throws {
        try write { db in
            try db.execute(sql: "INSERT OR REPLACE INTO setting (key, value) VALUES ('worker', ?)", arguments: [address])
        }
    }

    /// For a worker that cannot be reached: the message becomes a draft again. If the worker did send it,
    /// sending it once more would be the second time, so nothing goes out by itself.
    public func reclaim(_ draftID: String) throws {
        try write { db in
            try db.execute(sql: """
                INSERT OR IGNORE INTO worker_cancel (account_id, job_id)
                SELECT account_id, worker_job FROM draft WHERE id = ? AND worker_job IS NOT NULL
                """, arguments: [draftID])
            try db.execute(sql: """
                UPDATE draft SET state = 'editing', send_at = NULL, worker_job = NULL
                WHERE id = ? AND state = 'queued' AND worker_job IS NOT NULL
                """, arguments: [draftID])
        }
    }

    func offer(_ draftID: String, job: String) throws -> Bool {
        try write { db in
            try db.execute(sql: "UPDATE draft SET worker_job = ? WHERE id = ? AND state = 'queued' AND worker_job IS NULL",
                           arguments: [job, draftID])
            return db.changesCount == 1
        }
    }

    func takeBack(_ draftID: String) throws {
        try write { db in try db.execute(sql: "UPDATE draft SET worker_job = NULL WHERE id = ?", arguments: [draftID]) }
    }

    func failedByWorker(_ draftID: String, _ error: String?) throws {
        try write { db in
            try db.execute(sql: "UPDATE draft SET state = 'failed', send_at = NULL, error = ?, worker_job = NULL WHERE id = ?",
                           arguments: [error, draftID])
        }
    }

    func workerSnoozes(_ accountID: String) throws -> [(thread: String, due: Date, job: String?)] {
        try db.read { db in
            try Row.fetchAll(db, sql: "SELECT thread_id, wake_at, worker_job FROM snooze WHERE account_id = ?",
                             arguments: [accountID]).map {
                ($0["thread_id"], Date(timeIntervalSince1970: $0["wake_at"]), $0["worker_job"])
            }
        }
    }

    func setSnoozeJob(_ accountID: String, _ thread: String, _ job: String?) throws {
        try write { db in
            try db.execute(sql: "UPDATE snooze SET worker_job = ? WHERE account_id = ? AND thread_id = ?",
                           arguments: [job, accountID, thread])
        }
    }

    /// The worker already brought the thread back; the next sync shows it.
    func wokenElsewhere(_ accountID: String, _ thread: String) throws {
        try write { db in
            try db.execute(sql: "UPDATE snooze SET worker_job = NULL WHERE account_id = ? AND thread_id = ?",
                           arguments: [accountID, thread])
            try db.execute(sql: "DELETE FROM snooze WHERE account_id = ? AND thread_id = ?",
                           arguments: [accountID, thread])
        }
    }

    /// Of every account: a removed one leaves its cancels behind.
    func workerCancels() throws -> [String] {
        try db.read { db in try String.fetchAll(db, sql: "SELECT job_id FROM worker_cancel") }
    }

    func cancelled(_ job: String) throws {
        try write { db in
            try db.execute(sql: "DELETE FROM worker_cancel WHERE job_id = ?", arguments: [job])
        }
    }
}

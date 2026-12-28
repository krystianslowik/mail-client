import Foundation
import GRDB

/// The worker's jobs, on disk so that a restart forgets nothing.
public final class WorkerStore: Sendable {
    private let db: DatabaseQueue

    /// Nil keeps it in memory.
    public init(path: String? = nil) throws {
        db = try path.map { try DatabaseQueue(path: $0) } ?? DatabaseQueue()
        try db.write { db in
            try db.execute(sql: """
                CREATE TABLE IF NOT EXISTS job (
                  id TEXT PRIMARY KEY, body TEXT, due REAL NOT NULL, state TEXT NOT NULL, error TEXT,
                  updated REAL NOT NULL
                )
                """)
        }
    }

    func status(_ id: String) throws -> WorkerStatus? {
        try db.read { db in try Self.status(db, id) }
    }

    private static func status(_ db: Database, _ id: String) throws -> WorkerStatus? {
        try Row.fetchOne(db, sql: "SELECT state, error FROM job WHERE id = ?", arguments: [id]).map {
            WorkerStatus(WorkerJob.State(rawValue: $0["state"]) ?? .failed, error: $0["error"])
        }
    }

    /// Takes a new job, or a new time for one that still waits. Anything else keeps its state.
    func put(_ job: WorkerJob) throws -> WorkerStatus {
        let body = String(decoding: try JSONEncoder().encode(job), as: UTF8.self)
        return try db.write { db in
            try db.execute(sql: """
                INSERT INTO job (id, body, due, state, updated) VALUES (?1, ?2, ?3, 'waiting', ?4)
                ON CONFLICT(id) DO UPDATE SET body = ?2, due = ?3, updated = ?4 WHERE state = 'waiting'
                """, arguments: [job.id, body, job.due.timeIntervalSince1970, Date().timeIntervalSince1970])
            return try Self.status(db, job.id)!
        }
    }

    /// Cancels what still waits. An unknown id is remembered as cancelled, so a late hand-over of it
    /// does nothing.
    func cancel(_ id: String) throws -> WorkerStatus {
        try db.write { db in
            try db.execute(sql: """
                INSERT INTO job (id, due, state, updated) VALUES (?1, 0, 'cancelled', ?2)
                ON CONFLICT(id) DO UPDATE SET state = 'cancelled', updated = ?2 WHERE state IN ('waiting', 'failed')
                """, arguments: [id, Date().timeIntervalSince1970])
            return try Self.status(db, id)!
        }
    }

    /// Jobs that are due, and sends whose outcome was never written down.
    func open(_ now: Date) throws -> [(job: WorkerJob, state: WorkerJob.State)] {
        try db.read { db in
            try Row.fetchAll(db, sql: """
                SELECT body, state FROM job WHERE (state = 'waiting' AND due <= ?) OR state = 'sending' ORDER BY due
                """, arguments: [now.timeIntervalSince1970]).map {
                (try JSONDecoder().decode(WorkerJob.self, from: Data(($0["body"] as String).utf8)),
                 WorkerJob.State(rawValue: $0["state"]) ?? .failed)
            }
        }
    }

    /// True for the one caller that moved the job from `from`.
    @discardableResult
    func move(_ id: String, from: WorkerJob.State, to: WorkerJob.State, error: String? = nil) throws -> Bool {
        try db.write { db in
            try db.execute(sql: "UPDATE job SET state = ?, error = ?, updated = ? WHERE id = ? AND state = ?",
                           arguments: [to.rawValue, error, Date().timeIntervalSince1970, id, from.rawValue])
            return db.changesCount == 1
        }
    }
}

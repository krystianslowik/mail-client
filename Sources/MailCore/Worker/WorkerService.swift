import Foundation

/// The worker: takes jobs over HTTP and carries them out when due.
public actor WorkerService {
    public static let version = "1"
    /// A send this long past its time is not what was meant any more.
    static let stale: TimeInterval = 86_400

    private let store: WorkerStore
    private let secret: String
    private let accounts: [String: any WorkerMailProvider]
    private var running = false

    public init(store: WorkerStore, secret: String, accounts: [String: any WorkerMailProvider]) {
        self.store = store
        self.secret = secret
        self.accounts = accounts
    }

    private struct Health: Encodable {
        var version: String
        var accounts: [String]
    }

    /// Header names are lowercase.
    public func respond(method: String, path: String, headers: [String: String], body: Data) -> HTTPResponse {
        // For a liveness check, which has no secret and learns nothing.
        if method == "GET" && path == "/live" { return HTTPResponse(status: 200) }
        guard !secret.isEmpty, Secret.same(headers["authorization"] ?? "", "Bearer \(secret)") else {
            return HTTPResponse(status: 401)
        }
        func json(_ value: some Encodable) -> HTTPResponse {
            HTTPResponse(status: 200, headers: ["content-type": "application/json"],
                         body: (try? JSONEncoder().encode(value)) ?? Data())
        }
        if method == "GET" && path == "/health" {
            return json(Health(version: Self.version, accounts: accounts.keys.sorted()))
        }
        guard path.hasPrefix("/jobs/") else { return HTTPResponse(status: 404) }
        let id = String(path.dropFirst("/jobs/".count))
        do {
            switch method {
            case "GET":
                return try store.status(id).map { json($0) } ?? HTTPResponse(status: 404)
            case "PUT":
                guard let job = try? JSONDecoder().decode(WorkerJob.self, from: body), job.id == id, job.isValid else {
                    return HTTPResponse(status: 400)
                }
                guard accounts[job.account] != nil else { return HTTPResponse(status: 422) }
                return json(try store.put(job))
            case "DELETE":
                return json(try store.cancel(id))
            default:
                return HTTPResponse(status: 405)
            }
        } catch {
            return HTTPResponse(status: 500)
        }
    }

    /// Carries out what is due. One run at a time.
    public func run(now: Date = Date()) async {
        if running { return }
        running = true
        defer { running = false }
        for (job, state) in (try? store.open(now)) ?? [] {
            guard let client = accounts[job.account] else { continue }
            do {
                switch (job.kind, state) {
                case (.send, .sending): try await resolve(job, client)
                case (.send, _): try await send(job, client, now: now)
                case (.snooze, _): try await wake(job, client)
                }
            } catch {
                // Left as it is and tried again. Nothing here prints mail.
                print("job \(job.id): \(error)")
            }
        }
    }

    private func send(_ job: WorkerJob, _ client: any WorkerMailProvider, now: Date) async throws {
        guard let draft = job.draft else { return }
        if job.due < now.addingTimeInterval(-Self.stale) {
            try store.move(job.id, from: .waiting, to: .failed, error: "missed")
            return
        }
        // Changed elsewhere since it was handed over: its owner decides again.
        guard try await client.draftMessageID(draft) == job.message else {
            try store.move(job.id, from: .waiting, to: .failed, error: "changed")
            return
        }
        // Written down before the request, and only if no cancel came in between.
        guard try store.move(job.id, from: .waiting, to: .sending) else { return }
        do {
            try await client.send(draftID: draft) { throw ProviderError.notSent("the worker holds no copy") }
        } catch ProviderError.badRequest(let reason) {
            try store.move(job.id, from: .sending, to: .failed, error: reason)
            return
        }
        try store.move(job.id, from: .sending, to: .done)
    }

    /// A send whose answer never came: only a message in Sent proves it went out.
    private func resolve(_ job: WorkerJob, _ client: any WorkerMailProvider) async throws {
        guard let draft = job.draft, let id = job.rfcMessageID else { return }
        switch try await client.sendStatus(draftID: draft, rfcMessageID: id) {
        case .notSent: try store.move(job.id, from: .sending, to: .waiting)
        case .sent: try store.move(job.id, from: .sending, to: .done)
        case .unknown: try store.move(job.id, from: .sending, to: .failed, error: "unconfirmed")
        }
    }

    private func wake(_ job: WorkerJob, _ client: any WorkerMailProvider) async throws {
        guard let thread = job.thread else { return }
        do {
            let messages = try await client.threadLabels(thread)
            let live = messages.filter { $0.labels.isDisjoint(with: ["TRASH", "SPAM", "DRAFT"]) }
            // A thread that is back by itself is left alone.
            if !live.contains(where: { $0.labels.contains("INBOX") }) {
                for message in live {
                    _ = try await client.apply(PendingChange(messageID: message.id, add: ["INBOX"], remove: [], throughSequence: 0))
                }
                if let last = live.last(where: { !$0.labels.contains("SENT") }) ?? live.last {
                    _ = try await client.apply(PendingChange(messageID: last.id, add: ["UNREAD"], remove: [], throughSequence: 0))
                }
            }
        } catch ProviderError.notFound {}
        try store.move(job.id, from: .waiting, to: .done)
    }
}

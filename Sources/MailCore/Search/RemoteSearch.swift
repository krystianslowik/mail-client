import Foundation

extension SyncEngine {
    /// The messages the server finds for the query, newest first, at most one page. Those unknown
    /// here are stored with their headers.
    public func search(_ query: String) async throws -> [String] {
        let ids = try await client.search(SearchQuery(query, now: now()), limit: pageSize)
        let known = try store.knownIDs(accountID, among: ids)
        let missing = try await fetch(ids.filter { !known.contains($0) }, includeBody: false)
        try Task.checkCancellation()
        for message in missing { try store.saveFound(accountID, message) }
        return ids
    }
}

/// Search on the server: the query in several accounts at once.
public enum RemoteSearch {
    public struct Outcome: Sendable, Equatable {
        /// Message ids by account.
        public var hits: [String: [String]]
        /// An account did not answer; `hits` has the others.
        public var failed: Bool
        public init(hits: [String: [String]], failed: Bool) {
            self.hits = hits
            self.failed = failed
        }
    }

    public static func run(_ query: String, engines: [String: SyncEngine]) async -> Outcome {
        await withTaskGroup(of: (String, [String]?).self) { group in
            for (account, engine) in engines {
                group.addTask { (account, try? await engine.search(query)) }
            }
            var outcome = Outcome(hits: [:], failed: false)
            for await (account, ids) in group {
                if let ids { outcome.hits[account] = ids } else { outcome.failed = true }
            }
            return outcome
        }
    }
}

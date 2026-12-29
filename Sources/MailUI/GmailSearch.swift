import Foundation
import MailCore

/// "Search all of Gmail": only recent mail has its text on this Mac.
public enum RemoteSearchState: Equatable, Sendable {
    case idle, searching, done, failed
}

extension MailModel {
    /// The row at the end of the results; nil when there is nothing more to ask.
    public var remoteSearchRow: String? {
        guard let search, !SearchQuery(search).isEmpty, !accounts.isEmpty else { return nil }
        return switch remoteSearch {
        case .idle: text.searchGmail
        case .searching: text.searchingGmail
        case .failed: text.gmailSearchFailed
        case .done: nil
        }
    }

    public func searchGmail() {
        guard let search, !SearchQuery(search).isEmpty, !accounts.isEmpty,
              remoteSearch == .idle || remoteSearch == .failed else { return }
        remoteSearch = .searching
        remoteRequest += 1
        onEffect(.searchGmail(search, accountIDs: scope.map { [$0] } ?? accounts.map(\.id), request: remoteRequest))
        onChange()
    }

    /// The answer. One for a query that is no longer on screen is dropped.
    public func remoteSearched(_ request: Int, _ outcome: RemoteSearch.Outcome) {
        guard request == remoteRequest, remoteSearch == .searching else { return }
        remoteHits = outcome.hits
        remoteSearch = outcome.failed ? .failed : .done
        reload()
    }

    func forgetRemoteSearch() {
        if remoteSearch == .searching { onEffect(.cancelGmailSearch) }
        remoteSearch = .idle
        remoteHits = [:]
        remoteRequest += 1
        enteredResult = nil
    }

    /// Adds Gmail's finds to the local ones, newest first.
    func addRemoteHits(_ query: String) throws {
        guard !remoteHits.isEmpty else { return }
        let listed = Set(threads.map(\.key))
        let more = try store.hits(remoteHits, for: query).filter { !listed.contains($0.key) }
        guard !more.isEmpty else { return }
        remoteAdded = more.count
        threads = (threads + more).sorted { $0.date > $1.date }
    }
}

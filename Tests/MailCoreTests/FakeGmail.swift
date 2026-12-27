import Foundation
@testable import MailCore

/// An in-memory Gmail: enough of the REST surface to drive the sync engine. All data is synthetic.
final class FakeGmail: HTTPTransport, @unchecked Sendable {
    struct Mail {
        var id: String
        var thread: String
        var labels: Set<String> = ["INBOX"]
        var subject = "Temat"
        var from = "Ala <ala@example.com>"
        var body = "treść"
        var recent = true
        var bodyInAttachment = false
    }

    private let lock = NSLock()
    var mail: [String: Mail] = [:]
    /// (history id, kind, message id)
    var history: [(Int, String, String)] = []
    var historyID = 100
    var oldestHistory = 0
    var pageSize = 2
    var revoked = false
    var requests: [String] = []
    /// Returns a status to fail a request with, once per non-nil answer.
    var intercept: ((String) -> Int?)?
    /// Runs before a request is answered; may mutate the mailbox.
    var before: ((String) -> Void)?

    func deliver(_ m: Mail) {
        mail[m.id] = m
        record("messagesAdded", m.id)
    }
    func delete(_ id: String) {
        mail[id] = nil
        record("messagesDeleted", id)
    }
    func relabel(_ id: String, _ labels: Set<String>) {
        mail[id]!.labels = labels
        record("labelsAdded", id)
    }
    private func record(_ kind: String, _ id: String) {
        historyID += 1
        history.append((historyID, kind, id))
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        lock.withLock { handle(request) }
    }

    private func handle(_ request: HTTPRequest) -> HTTPResponse {
        let parts = URLComponents(url: request.url, resolvingAgainstBaseURL: false)!
        let query = Dictionary((parts.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        if parts.host == "oauth2.googleapis.com" {
            return revoked ? json(["error": "invalid_grant"], 400) : json(["access_token": "a", "expires_in": 3600])
        }
        let path = String(parts.path.dropFirst("/gmail/v1/users/me".count))
        requests.append(path + (parts.query.map { "?" + $0 } ?? ""))
        before?(requests.last!)
        if let status = intercept?(requests.last!) { return HTTPResponse(status: status, body: Data("error".utf8)) }
        switch path {
        case "/profile": return json(["emailAddress": "me@example.com", "historyId": String(historyID)])
        case "/labels": return json(["labels": [["id": "INBOX", "name": "INBOX", "type": "system"],
                                               ["id": "Label_1", "name": "engagements-fde/Acme", "type": "user"]]])
        case "/messages":
            var ids = mail.keys.sorted()
            if query["q"] != nil { ids = ids.filter { mail[$0]!.recent } }
            let start = Int(query["pageToken"] ?? "0") ?? 0
            var result: [String: Any] = ["messages": ids.dropFirst(start).prefix(pageSize).map { ["id": $0] }]
            if start + pageSize < ids.count { result["nextPageToken"] = String(start + pageSize) }
            return json(result)
        case "/history":
            let since = Int(query["startHistoryId"]!)!
            if since < oldestHistory { return json([:], 404) }
            let records = history.filter { $0.0 > since }
            let start = Int(query["pageToken"] ?? "0") ?? 0
            var result: [String: Any] = [
                "historyId": String(historyID),
                "history": records.dropFirst(start).prefix(pageSize).map { [$0.1: [["message": ["id": $0.2]]]] },
            ]
            if start + pageSize < records.count { result["nextPageToken"] = String(start + pageSize) }
            return json(result)
        default:
            let segments = path.split(separator: "/").map(String.init)
            guard segments.count >= 2, var m = mail[segments[1]] else { return json([:], 404) }
            if segments.last == "modify" {
                let change = try! JSONDecoder().decode([String: [String]].self, from: request.body!)
                m.labels.formUnion(change["addLabelIds"] ?? [])
                m.labels.subtract(change["removeLabelIds"] ?? [])
                mail[m.id] = m
                record("labelsAdded", m.id)
                return json(["id": m.id, "labelIds": Array(m.labels)])
            }
            var result: [String: Any] = ["id": m.id, "threadId": m.thread, "labelIds": Array(m.labels),
                                         "snippet": String(m.body.prefix(40)), "internalDate": "1700000000000"]
            if query["format"] != "minimal" {
                var payload: [String: Any] = ["mimeType": "text/plain",
                    "headers": [["name": "Subject", "value": m.subject], ["name": "From", "value": m.from]]]
                if query["format"] == "full" {
                    let data = Data(m.body.utf8).base64EncodedString()
                        .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
                    payload["body"] = m.bodyInAttachment
                        ? ["attachmentId": "body", "size": m.body.utf8.count]
                        : ["data": data, "size": m.body.utf8.count]
                }
                result["payload"] = payload
            }
            return json(result)
        }
    }

    private func json(_ object: [String: Any], _ status: Int = 200) -> HTTPResponse {
        HTTPResponse(status: status, body: try! JSONSerialization.data(withJSONObject: object))
    }
}

struct StaticToken: AccessTokenProvider {
    func accessToken() async throws -> String { "a" }
    func invalidate() async {}
}

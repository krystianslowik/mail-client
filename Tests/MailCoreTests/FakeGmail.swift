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
        var date = 1_700_000_000
        /// Extra MIME parts, as Gmail describes them.
        var parts: [[String: Any]] = []
    }

    /// What `q` finds; nil leaves the rules below.
    var matching: ((String) -> [String])?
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
    /// The request is carried out, then the connection drops before the answer.
    var loseAnswer: ((String) -> Bool)?
    /// Draft id to the id of its current message.
    var drafts: [String: String] = [:]
    /// Raw messages that went out, in order.
    var sent: [String] = []
    /// Labels made through the API, id to name.
    var madeLabels: [String: String] = [:]
    private var raws: [String: String] = [:]
    private var counter = 0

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
    /// Sizes of the calls that changed many messages, and the labels those told of in the history.
    var batches: [Int] = []
    private var told: [Int: [String]] = [:]

    private func record(_ kind: String, _ id: String) {
        historyID += 1
        history.append((historyID, kind, id))
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        let (response, lost) = lock.withLock {
            let response = handle(request)
            return (response, loseAnswer?(request.method + " " + (requests.last ?? "")) == true)
        }
        if lost { throw URLError(.networkConnectionLost) }
        return response
    }

    private func draft(_ request: HTTPRequest, _ path: String) -> HTTPResponse {
        let segments = path.split(separator: "/").map(String.init)
        if request.method == "GET", segments.count == 1 {
            return json(["drafts": drafts.sorted { $0.key < $1.key }.map { ["id": $0.key, "message": ["id": $0.value]] }])
        }
        if path == "/drafts/send" {
            let id = try! JSONDecoder().decode([String: String].self, from: request.body!)["id"]!
            guard let message = drafts.removeValue(forKey: id), let old = mail[message] else { return json([:], 404) }
            sent.append(raws[message]!)
            delete(message)
            counter += 1
            let out = "sent-\(counter)"
            raws[out] = raws[message]
            deliver(Mail(id: out, thread: old.thread, labels: ["SENT"], body: old.body))
            return json(["id": out, "threadId": old.thread])
        }
        let id = segments.count > 1 ? segments[1] : nil
        if let id, drafts[id] == nil { return json([:], 404) }
        switch request.method {
        case "GET": return json(["id": id!, "message": ["id": drafts[id!]!]])
        case "DELETE":
            delete(drafts.removeValue(forKey: id!)!)
            return HTTPResponse(status: 204)
        default:
            let body = String(decoding: request.body!, as: UTF8.self)
            let start = body.range(of: "Content-Type: message/rfc822\r\n\r\n")!.upperBound
            let end = body.range(of: "\r\n--upload-", options: .backwards)!.lowerBound
            let raw = String(body[start..<end])
            counter += 1
            let message = "draft-msg-\(counter)"
            let draftID = id ?? "r\(counter)"
            let previous = drafts[draftID]
            let thread = previous.flatMap { mail[$0]?.thread }
                ?? body.range(of: #"(?<="threadId":")[^"]+"#, options: .regularExpression).map { String(body[$0]) }
                ?? "thread-\(counter)"
            if let previous { delete(previous) }
            drafts[draftID] = message
            raws[message] = raw
            deliver(Mail(id: message, thread: thread, labels: ["DRAFT"], body: "szkic"))
            return json(["id": draftID, "message": ["id": message, "threadId": thread]])
        }
    }

    private func handle(_ request: HTTPRequest) -> HTTPResponse {
        let parts = URLComponents(url: request.url, resolvingAgainstBaseURL: false)!
        let query = Dictionary((parts.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        if parts.host == "oauth2.googleapis.com" {
            return revoked ? json(["error": "invalid_grant"], 400) : json(["access_token": "a", "expires_in": 3600])
        }
        let path = String(parts.path.replacingOccurrences(of: "/upload", with: "").dropFirst("/gmail/v1/users/me".count))
        requests.append(path + (parts.query.map { "?" + $0 } ?? ""))
        before?(requests.last!)
        if let status = intercept?(requests.last!) { return HTTPResponse(status: status, body: Data("error".utf8)) }
        if path.hasPrefix("/drafts") { return draft(request, path) }
        switch path {
        case "/profile": return json(["emailAddress": "me@example.com", "historyId": String(historyID)])
        case "/labels":
            if request.method == "POST" {
                let body = try! JSONSerialization.jsonObject(with: request.body!) as! [String: Any]
                let id = "Label_\(madeLabels.count + 2)"
                madeLabels[id] = (body["name"] as! String)
                return json(["id": id, "name": madeLabels[id]!, "type": "user"])
            }
            return json(["labels": [["id": "INBOX", "name": "INBOX", "type": "system"],
                                    ["id": "Label_1", "name": "engagements-fde/Acme", "type": "user"]]
                                   + madeLabels.map { ["id": $0.key, "name": $0.value, "type": "user"] }])
        case "/messages":
            var ids = mail.keys.sorted()
            if query["includeSpamTrash"] != "true" { ids = ids.filter { mail[$0]!.labels.isDisjoint(with: ["SPAM", "TRASH"]) } }
            if let label = query["labelIds"] { ids = ids.filter { mail[$0]!.labels.contains(label) } }
            if let q = query["q"], let found = matching?(q) {
                ids = ids.filter { found.contains($0) }
            } else if let q = query["q"], q.hasPrefix("rfc822msgid:") {
                let wanted = q.dropFirst("rfc822msgid:".count).prefix { $0 != " " }
                ids = ids.filter { mail[$0]!.labels.contains("SENT") && raws[$0]?.contains("Message-ID: " + wanted) == true }
            } else if query["q"] != nil {
                ids = ids.filter { mail[$0]!.recent }
            }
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
                "history": records.dropFirst(start).prefix(pageSize).map { entry in
                    var change: [String: Any] = ["message": ["id": entry.2]]
                    if let labels = told[entry.0] { change["labelIds"] = labels }
                    return [entry.1: [change]]
                },
            ]
            if start + pageSize < records.count { result["nextPageToken"] = String(start + pageSize) }
            return json(result)
        case _ where path.hasPrefix("/labels/"):
            let id = String(path.dropFirst("/labels/".count))
            guard madeLabels[id] != nil else { return json([:], 404) }
            if request.method == "DELETE" {
                madeLabels[id] = nil
                for key in mail.keys { mail[key]!.labels.remove(id) }
                return HTTPResponse(status: 204, body: Data())
            }
            let body = try! JSONSerialization.jsonObject(with: request.body!) as! [String: String]
            madeLabels[id] = body["name"]
            return json(["id": id, "name": body["name"]!, "type": "user"])
        case "/messages/batchModify":
            struct Batch: Decodable { var ids: [String]; var addLabelIds: [String]; var removeLabelIds: [String] }
            let batch = try! JSONDecoder().decode(Batch.self, from: request.body!)
            batches.append(batch.ids.count)
            for id in batch.ids {
                mail[id]?.labels.formUnion(batch.addLabelIds)
                mail[id]?.labels.subtract(batch.removeLabelIds)
                record("labelsRemoved", id)
                told[historyID] = batch.removeLabelIds
            }
            return HTTPResponse(status: 204, body: Data())
        case _ where path.hasPrefix("/threads/"):
            let thread = String(path.dropFirst("/threads/".count))
            let messages = mail.values.filter { $0.thread == thread }.sorted { ($0.date, $0.id) < ($1.date, $1.id) }
            guard !messages.isEmpty else { return json([:], 404) }
            return json(["messages": messages.map { ["id": $0.id, "labelIds": Array($0.labels)] }])
        default:
            let segments = path.split(separator: "/").map(String.init)
            guard segments.count >= 2, var m = mail[segments[1]] else { return json([:], 404) }
            if segments.last == "trash" || segments.last == "untrash" {
                if segments.last == "trash" {
                    m.labels.insert("TRASH")
                    m.labels.remove("INBOX")
                } else {
                    m.labels.remove("TRASH")
                }
                mail[m.id] = m
                record("labelsAdded", m.id)
                return json(["id": m.id, "labelIds": Array(m.labels)])
            }
            if segments.last == "modify" {
                let change = try! JSONDecoder().decode([String: [String]].self, from: request.body!)
                m.labels.formUnion(change["addLabelIds"] ?? [])
                m.labels.subtract(change["removeLabelIds"] ?? [])
                mail[m.id] = m
                record("labelsAdded", m.id)
                return json(["id": m.id, "labelIds": Array(m.labels)])
            }
            var result: [String: Any] = ["id": m.id, "threadId": m.thread, "labelIds": Array(m.labels),
                                         "snippet": String(m.body.prefix(40)), "internalDate": String(m.date * 1000)]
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
                if !m.parts.isEmpty {
                    let text: [String: Any] = ["mimeType": "text/html", "body": payload.removeValue(forKey: "body") ?? [:]]
                    payload["mimeType"] = "multipart/related"
                    payload["parts"] = [text] + m.parts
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

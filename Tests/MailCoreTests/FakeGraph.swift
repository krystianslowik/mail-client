import Foundation
@testable import MailCore

/// Microsoft Graph in memory, answering in the documented shapes. All data is synthetic.
final class FakeGraph: HTTPTransport, @unchecked Sendable {
    struct Mail {
        var id: String
        var folder: String
        var header: String
        var references = ""
        /// Where Exchange keeps them for sent mail and drafts: no internet headers.
        var asProperties = false
        var unread = false
        var flagged = false
        var draft = false
        var from = "Ola@example.com"
        var received = "2026-12-20T10:00:00Z"
        var html = "<p>tekst</p>"
        var attachments: [[String: Any]] = []
        var mime = ""
        var type: String?
    }

    static let base = "https://graph.microsoft.com/v1.0"
    private let lock = NSLock()
    var folders: [(id: String, name: String, parent: String?)] = [
        ("f-inbox", "Skrzynka odbiorcza", nil), ("f-sent", "Elementy wysłane", nil), ("f-drafts", "Wersje robocze", nil),
        ("f-deleted", "Elementy usunięte", nil), ("f-junk", "Junk", nil), ("f-archive", "Archive", nil),
        ("f-proj", "Projekty", nil), ("f-sub", "Alfa", "f-proj"),
    ]
    let wellKnown = ["inbox": "f-inbox", "sentitems": "f-sent", "drafts": "f-drafts", "deleteditems": "f-deleted",
                     "junkemail": "f-junk", "archive": "f-archive"]
    var mails: [String: Mail] = [:]
    /// Ids that left a folder, or arrived or changed in it, since the last delta link.
    private var log: [String: [(id: String, removed: Bool)]] = [:]
    var requests: [HTTPRequest] = []
    /// Answers given instead of the next requests whose address contains the key.
    var failures: [(match: String, response: HTTPResponse)] = []
    /// Ids that the next `$batch` answers with 429.
    var throttled: Set<String> = []
    var uploadURL = "https://outlook.office.com/api/v2.0/Users('u')/Messages('m')/AttachmentSessions('s')?authtoken=x"
    var sendKeepsDraft = false
    private var counter = 0

    func add(_ mail: Mail) {
        lock.withLock {
            mails[mail.id] = mail
            log[mail.folder, default: []].append((mail.id, false))
        }
    }

    func move(_ id: String, to folder: String) { lock.withLock { moveLocked(id, to: folder) } }

    func delete(_ id: String) {
        lock.withLock {
            guard let mail = mails.removeValue(forKey: id) else { return }
            log[mail.folder, default: []].append((id, true))
        }
    }

    private func moveLocked(_ id: String, to folder: String) {
        guard let old = mails[id]?.folder else { return }
        mails[id]!.folder = folder
        log[old, default: []].append((id, true))
        log[folder, default: []].append((id, false))
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        lock.withLock {
            requests.append(request)
            let address = request.url.absoluteString
            if let index = failures.firstIndex(where: { address.contains($0.match) }) {
                return failures.remove(at: index).response
            }
            return answer(request.method, request.url, request.body, request.headers)
        }
    }

    private func json(_ object: Any, _ status: Int = 200) -> HTTPResponse {
        HTTPResponse(status: status, body: try! JSONSerialization.data(withJSONObject: object))
    }

    private func object(_ mail: Mail) -> [String: Any] {
        var result: [String: Any] = [
            "id": mail.id, "parentFolderId": mail.folder, "isRead": !mail.unread, "isDraft": mail.draft,
            "flag": ["flagStatus": mail.flagged ? "flagged" : "notFlagged"], "receivedDateTime": mail.received,
            "subject": "Temat", "bodyPreview": "tekst", "hasAttachments": mail.attachments.contains { $0["isInline"] as? Bool != true },
            "internetMessageId": mail.header,
            "from": ["emailAddress": ["name": "Ola Test", "address": mail.from]],
            "toRecipients": [["emailAddress": ["name": "me@example.com", "address": "me@example.com"]]],
            "body": ["contentType": "html", "content": mail.html],
        ]
        if let type = mail.type { result["@odata.type"] = type }
        if mail.asProperties {
            result["singleValueExtendedProperties"] = [["id": "String 0x1039", "value": mail.references]]
        } else {
            result["internetMessageHeaders"] = [["name": "References", "value": mail.references],
                                                ["name": "List-Id", "value": "<lista.example.com>"]]
        }
        return result
    }

    private func answer(_ method: String, _ url: URL, _ body: Data?, _ headers: [String: String]) -> HTTPResponse {
        if url.host == "outlook.office.com" {
            let range = headers["Content-Range"]!.split(separator: " ")[1].split(separator: "/")
            let last = Int(range[0].split(separator: "-")[1])! + 1 == Int(range[1])!
            return json(["nextExpectedRanges": []], last ? 201 : 200)
        }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        let query = Dictionary((components.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        let path = components.path.dropFirst("/v1.0".count).split(separator: "/").map(String.init)
        let input = body.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]

        if path == ["$batch"] {
            let items = input!["requests"] as! [[String: Any]]
            return json(["responses": Array(items.map { item -> [String: Any] in
                let id = item["id"] as! String
                let inner = URL(string: Self.base + (item["url"] as! String).replacingOccurrences(of: " ", with: "%20"))!
                if let found = throttled.first(where: { inner.path.hasSuffix("/" + $0) }) {
                    throttled.remove(found)
                    return ["id": id, "status": 429, "headers": ["Retry-After": "7"], "body": ["error": ["code": "TooManyRequests"]]]
                }
                let response = answer("GET", inner, nil, [:])
                return ["id": id, "status": response.status, "body": try! JSONSerialization.jsonObject(with: response.body)]
            }.reversed())])
        }
        let missing = json(["error": ["code": "ErrorItemNotFound"]], 404)
        if path == ["me", "mailFolders"] {
            if method == "POST" {
                let name = input!["displayName"] as! String
                if folders.contains(where: { $0.name == name }) { return json(["error": ["code": "ErrorFolderExists"]], 409) }
                folders.append(("f-new", name, nil))
                return json(["id": "f-new", "displayName": name], 201)
            }
            return json(["value": folderObjects(nil)])
        }
        if path.count == 3, path[1] == "mailFolders" {
            guard let id = wellKnown[path[2]] else { return missing }
            return json(["id": id])
        }
        if path.count == 4, path[3] == "childFolders" { return json(["value": folderObjects(path[2])]) }
        if path.count == 5, path[4] == "delta" { return delta(path[2], query) }
        if path.count == 4, path[1] == "mailFolders", path[3] == "messages" {
            var found = mails.values.filter { $0.folder == path[2] }
            if let filter = query["$filter"], filter.hasPrefix("internetMessageId eq '") {
                found = found.filter { filter == "internetMessageId eq '\($0.header)'" }
            }
            return json(["value": found.sorted { $0.id < $1.id }.map(object)])
        }
        if path == ["me", "messages"] {
            if method == "POST" {
                counter += 1
                var mail = Mail(id: "draft-\(counter)", folder: "f-drafts", header: "", draft: true)
                mail.mime = String(decoding: Data(base64Encoded: body!)!, as: UTF8.self)
                mail.header = mail.mime.components(separatedBy: "\r\n").first { $0.hasPrefix("Message-ID: ") }!
                    .replacingOccurrences(of: "Message-ID: ", with: "")
                mail.asProperties = true
                mails[mail.id] = mail
                log["f-drafts", default: []].append((mail.id, false))
                return json(object(mail), 201)
            }
            return json(["value": mails.values.sorted { $0.id < $1.id }.map(object)])
        }
        guard path.count >= 3, path[1] == "messages", let mail = mails[path[2]] else { return missing }
        switch (method, path.count > 3 ? path[3] : "") {
        case ("GET", ""): return json(object(mail))
        case ("GET", "$value"): return HTTPResponse(status: 200, body: Data(mail.mime.utf8))
        case ("PATCH", ""):
            if let read = input!["isRead"] as? Bool { mails[mail.id]!.unread = !read }
            if let flag = input!["flag"] as? [String: String] { mails[mail.id]!.flagged = flag["flagStatus"] == "flagged" }
            log[mail.folder, default: []].append((mail.id, false))
            return json(object(mails[mail.id]!))
        case ("DELETE", ""), ("POST", "permanentDelete"):
            mails[mail.id] = nil
            log[mail.folder, default: []].append((mail.id, true))
            return HTTPResponse(status: 204)
        case ("POST", "move"):
            guard folders.contains(where: { $0.id == input!["destinationId"] as! String }) else { return missing }
            moveLocked(mail.id, to: input!["destinationId"] as! String)
            return json(object(mails[mail.id]!), 201)
        case ("POST", "send"):
            if !sendKeepsDraft {
                mails[mail.id]!.draft = false
                moveLocked(mail.id, to: "f-sent")
            }
            return HTTPResponse(status: 202)
        case ("GET", "attachments") where path.count == 4: return json(["value": mail.attachments])
        case ("GET", "attachments"): return HTTPResponse(status: 200, body: Data("plik \(path[4])".utf8))
        case ("POST", "attachments") where path.count == 4:
            mails[mail.id]!.attachments.append(["id": "a-new", "name": input!["name"]!])
            return json(["id": "a-new"], 201)
        case ("POST", "attachments"): return json(["uploadUrl": uploadURL, "nextExpectedRanges": ["0-"]], 201)
        default: return missing
        }
    }

    private func folderObjects(_ parent: String?) -> [[String: Any]] {
        folders.filter { $0.parent == parent }.map { folder in
            ["id": folder.id, "displayName": folder.name,
             "childFolderCount": folders.filter { $0.parent == folder.id }.count]
        }
    }

    /// `$skiptoken` pages the first round, one message each; `$deltatoken` is a place in the log.
    private func delta(_ folder: String, _ query: [String: String]) -> HTTPResponse {
        let base = Self.base + "/me/mailFolders/\(folder)/messages/delta"
        let link = base + "?$deltatoken=\(log[folder]?.count ?? 0)"
        if let token = query["$deltatoken"].flatMap(Int.init) {
            let value = (log[folder] ?? []).dropFirst(token).map { entry -> [String: Any] in
                if !entry.removed, let mail = mails[entry.id] {
                    var full = object(mail)
                    full["internetMessageHeaders"] = nil
                    return full
                }
                return ["id": entry.id, "@removed": ["reason": "deleted"]]
            }
            return json(["value": value, "@odata.deltaLink": link])
        }
        let all = mails.values.filter { $0.folder == folder }.sorted { $0.id < $1.id }
        let skip = query["$skiptoken"].flatMap(Int.init) ?? 0
        var result: [String: Any] = ["value": all.dropFirst(skip).prefix(1).map(object)]
        if skip + 1 < all.count {
            result["@odata.nextLink"] = base + "?$skiptoken=\(skip + 1)"
        } else {
            result["@odata.deltaLink"] = link
        }
        return json(result)
    }
}

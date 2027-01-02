import Foundation

public protocol AccessTokenProvider: Sendable {
    func accessToken() async throws -> String
    /// The server rejected the cached token.
    func invalidate() async
}

public struct GmailClient: Sendable {
    let transport: any HTTPTransport
    let tokens: any AccessTokenProvider
    let sleep: @Sendable (Double) async throws -> Void
    private let base = "https://gmail.googleapis.com/gmail/v1/users/me"
    private let uploadBase = "https://gmail.googleapis.com/upload/gmail/v1/users/me"

    public init(transport: any HTTPTransport, tokens: any AccessTokenProvider,
                sleep: @escaping @Sendable (Double) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) {
        self.transport = transport
        self.tokens = tokens
        self.sleep = sleep
    }

    public struct Profile: Decodable, Sendable { public var emailAddress: String; public var historyId: String }
    struct Ref: Decodable, Sendable { var id: String }
    struct MessageList: Decodable { var messages: [Ref]?; var nextPageToken: String? }
    struct LabelList: Decodable { var labels: [Label]?; struct Label: Decodable { var id: String; var name: String; var type: String? } }
    struct History: Decodable {
        var history: [Record]?
        var nextPageToken: String?
        var historyId: String
        struct Record: Decodable {
            var messagesAdded: [Change]?
            var messagesDeleted: [Change]?
            var labelsAdded: [Change]?
            var labelsRemoved: [Change]?
        }
        struct Change: Decodable { var message: Ref; var labelIds: [String]? }
    }

    public func profile() async throws -> Profile { try await get("/profile") }

    public func labels() async throws -> [MailLabel] {
        let list: LabelList = try await get("/labels")
        return (list.labels ?? []).map { MailLabel(id: $0.id, name: $0.name, isSystem: $0.type == "system", kind: .label) }
    }

    /// Gmail leaves spam and trash out of a listing unless asked.
    func listMessages(query: String?, pageToken: String?, pageSize: Int, label: String? = nil,
                      includeSpamTrash: Bool = false) async throws -> MessageList {
        var items = [("maxResults", String(pageSize))]
        if let label { items.append(("labelIds", label)) }
        if includeSpamTrash { items.append(("includeSpamTrash", "true")) }
        if let query { items.append(("q", query)) }
        if let pageToken { items.append(("pageToken", pageToken)) }
        return try await get("/messages", items)
    }

    func history(since: String, pageToken: String?) async throws -> History {
        var items = [("startHistoryId", since), ("maxResults", "500")]
        if let pageToken { items.append(("pageToken", pageToken)) }
        do { return try await get("/history", items) } catch GmailError.notFound { throw GmailError.historyExpired }
    }

    enum Format: String { case full, metadata, minimal }

    func message(_ id: String, format: Format) async throws -> GmailMessage {
        try await get("/messages/\(id)", [("format", format.rawValue)])
    }

    func attachmentData(message: String, attachment: String) async throws -> Data {
        struct Body: Decodable { var data: String }
        let body: Body = try await get("/messages/\(message)/attachments/\(attachment)")
        guard let data = Data(base64URL: body.data) else { throw GmailError.badRequest("attachment encoding") }
        return data
    }

    func modify(_ id: String, add: [String], remove: [String]) async throws -> Set<String> {
        let payload = try JSONEncoder().encode(["addLabelIds": add, "removeLabelIds": remove])
        let result: GmailMessage = try await request("POST", "/messages/\(id)/modify", [], payload)
        return Set(result.labelIds ?? [])
    }

    /// At most 1000 messages. The answer is empty.
    func modifyAll(_ ids: [String], add: [String], remove: [String]) async throws {
        let payload = try JSONEncoder().encode(["ids": ids, "addLabelIds": add, "removeLabelIds": remove])
        _ = try await perform("POST", base + "/messages/batchModify", payload)
    }

    /// The trash has calls of its own: Gmail does not promise that `modify` takes the TRASH label.
    func setTrashed(_ id: String, _ trashed: Bool) async throws -> Set<String> {
        let result: GmailMessage = try await request("POST", "/messages/\(id)/\(trashed ? "trash" : "untrash")", [], Data())
        return Set(result.labelIds ?? [])
    }

    public func createLabel(_ name: String) async throws -> MailLabel {
        struct Created: Decodable { var id: String; var name: String }
        let payload = try JSONEncoder().encode(["name": name])
        let created: Created = try await request("POST", "/labels", [], payload)
        return MailLabel(id: created.id, name: created.name, isSystem: false, kind: .label)
    }

    public func renameLabel(_ id: String, to name: String) async throws {
        _ = try await perform("PATCH", base + "/labels/\(id)", try JSONEncoder().encode(["name": name]))
    }

    /// Gmail takes it off every message at once. The messages stay.
    public func deleteLabel(_ id: String) async throws {
        do { _ = try await perform("DELETE", base + "/labels/\(id)", nil) } catch GmailError.notFound {}
    }

    /// The signature set in Gmail for this address, as HTML. `gmail.modify` covers reading it.
    public func signature(_ email: String) async throws -> String {
        struct SendAs: Decodable { var signature: String? }
        guard let address = email.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else {
            throw GmailError.badRequest(email)
        }
        let sendAs: SendAs = try await get("/settings/sendAs/\(address)")
        return sendAs.signature ?? ""
    }

    // MARK: Drafts

    struct DraftRef: Decodable, Sendable {
        var id: String
        var message: Ref
        struct Ref: Decodable, Sendable { var id: String; var threadId: String? }
    }
    struct DraftList: Decodable { var drafts: [DraftRef]?; var nextPageToken: String? }

    /// Creates the draft, or replaces the message of an existing one (which gets a new message id).
    /// Never repeated after a server error: a repeated create would leave two drafts.
    func saveDraft(id: String?, raw: Data, threadID: String?) async throws -> DraftRef {
        var metadata: [String: Any] = [:]
        if let threadID { metadata["threadId"] = threadID }
        let boundary = "upload-\(UUID().uuidString)"
        var body = Data("--\(boundary)\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n".utf8)
        body += try JSONSerialization.data(withJSONObject: ["message": metadata])
        body += Data("\r\n--\(boundary)\r\nContent-Type: message/rfc822\r\n\r\n".utf8)
        body += raw
        body += Data("\r\n--\(boundary)--".utf8)
        let data = try await perform(id == nil ? "POST" : "PUT", uploadBase + "/drafts" + (id.map { "/" + $0 } ?? "")
            + "?uploadType=multipart", body, contentType: "multipart/related; boundary=\(boundary)",
            repeatable: id != nil)
        return try JSONDecoder().decode(DraftRef.self, from: data)
    }

    /// Sends once. Any error other than a clear refusal leaves it unknown whether the mail went out.
    func sendDraft(id: String) async throws {
        _ = try await perform("POST", base + "/drafts/send", try JSONEncoder().encode(["id": id]), repeatable: false)
    }

    /// The message a draft holds now; it changes with every edit. Nil when the draft is gone.
    public func draftMessageID(_ id: String) async throws -> String? {
        struct Held: Decodable { var message: DraftRef.Ref }
        do {
            let held: Held = try await get("/drafts/\(id)", [("format", "minimal")])
            return held.message.id
        } catch GmailError.notFound {
            return nil
        }
    }

    /// The labels of each message of a thread, oldest first.
    public func threadLabels(_ id: String) async throws -> [(id: String, labels: Set<String>)] {
        struct Reply: Decodable {
            struct Item: Decodable { var id: String; var labelIds: [String]? }
            var messages: [Item]?
        }
        let reply: Reply = try await get("/threads/\(id)", [("format", "minimal")])
        return (reply.messages ?? []).map { ($0.id, Set($0.labelIds ?? [])) }
    }

    func draftExists(_ id: String) async throws -> Bool {
        do {
            _ = try await perform("GET", base + "/drafts/\(id)?format=minimal", nil)
            return true
        } catch GmailError.notFound { return false }
    }

    public func deleteDraft(_ id: String) async throws {
        _ = try await perform("DELETE", base + "/drafts/\(id)", nil)
    }

    func drafts(pageToken: String?) async throws -> DraftList {
        try await get("/drafts", [("maxResults", "100")] + (pageToken.map { [("pageToken", $0)] } ?? []))
    }

    private func get<T: Decodable>(_ path: String, _ query: [(String, String)] = []) async throws -> T {
        try await request("GET", path, query, nil)
    }

    private func request<T: Decodable>(_ method: String, _ path: String, _ query: [(String, String)],
                                       _ body: Data?) async throws -> T {
        let suffix = query.isEmpty ? "" : "?" + formEncode(query)
        return try JSONDecoder().decode(T.self, from: try await perform(method, base + path + suffix, body))
    }

    /// One call with token refresh and backoff. Returns the body, which may be empty.
    /// `repeatable: false` is for calls that must not run twice: only a rate limit is retried.
    private func perform(_ method: String, _ address: String, _ body: Data?,
                         contentType: String = "application/json", repeatable: Bool = true) async throws -> Data {
        guard let url = URL(string: address) else { throw GmailError.badRequest(address) }
        var attempt = 0
        var refreshed = false
        while true {
            var headers = ["Authorization": "Bearer \(try await tokens.accessToken())"]
            if body != nil { headers["Content-Type"] = contentType }
            let response = try await transport.send(HTTPRequest(method: method, url: url, headers: headers, body: body))
            let text = String(decoding: response.body.prefix(2000), as: UTF8.self)
            let limited = response.status == 429 || (response.status == 403 && text.contains("ateLimitExceeded"))
            switch response.status {
            case 200..<300:
                return response.body
            case 401 where !refreshed:
                refreshed = true
                await tokens.invalidate()
            case 404:
                throw GmailError.notFound
            case 400:
                throw GmailError.badRequest(text)
            case _ where limited || (repeatable && [500, 502, 503, 504].contains(response.status)):
                attempt += 1
                guard attempt <= 6 else { throw GmailError.http(response.status, text) }
                let advised = response.headers["retry-after"].flatMap(Double.init)
                try await sleep(advised ?? min(pow(2, Double(attempt - 1)), 32) + Double.random(in: 0..<1))
            default:
                throw GmailError.http(response.status, text)
            }
        }
    }
}

import Foundation

public enum GmailError: Error, Equatable {
    case notFound
    /// The history cursor is too old: a full sync is needed.
    case historyExpired
    case badRequest(String)
    case http(Int, String)
}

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
        struct Change: Decodable { var message: Ref }
    }

    public func profile() async throws -> Profile { try await get("/profile") }

    func labels() async throws -> [MailLabel] {
        let list: LabelList = try await get("/labels")
        return (list.labels ?? []).map { MailLabel(id: $0.id, name: $0.name, isSystem: $0.type == "system", kind: .label) }
    }

    func listMessages(query: String?, pageToken: String?, pageSize: Int) async throws -> MessageList {
        var items = [("maxResults", String(pageSize))]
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
        return Data(base64URL: body.data) ?? Data()
    }

    func modify(_ id: String, add: [String], remove: [String]) async throws -> Set<String> {
        let payload = try JSONEncoder().encode(["addLabelIds": add, "removeLabelIds": remove])
        let result: GmailMessage = try await request("POST", "/messages/\(id)/modify", [], payload)
        return Set(result.labelIds ?? [])
    }

    public func createLabel(_ name: String) async throws -> MailLabel {
        struct Created: Decodable { var id: String; var name: String }
        let payload = try JSONEncoder().encode(["name": name])
        let created: Created = try await request("POST", "/labels", [], payload)
        return MailLabel(id: created.id, name: created.name, isSystem: false, kind: .label)
    }

    private func get<T: Decodable>(_ path: String, _ query: [(String, String)] = []) async throws -> T {
        try await request("GET", path, query, nil)
    }

    private func request<T: Decodable>(_ method: String, _ path: String, _ query: [(String, String)],
                                       _ body: Data?) async throws -> T {
        let suffix = query.isEmpty ? "" : "?" + formEncode(query)
        guard let url = URL(string: base + path + suffix) else { throw GmailError.badRequest(path) }
        var attempt = 0
        var refreshed = false
        while true {
            var headers = ["Authorization": "Bearer \(try await tokens.accessToken())"]
            if body != nil { headers["Content-Type"] = "application/json" }
            let response = try await transport.send(HTTPRequest(method: method, url: url, headers: headers, body: body))
            let text = String(decoding: response.body.prefix(2000), as: UTF8.self)
            switch response.status {
            case 200..<300:
                return try JSONDecoder().decode(T.self, from: response.body)
            case 401 where !refreshed:
                refreshed = true
                await tokens.invalidate()
            case 404:
                throw GmailError.notFound
            case 400:
                throw GmailError.badRequest(text)
            case _ where [429, 500, 502, 503, 504].contains(response.status)
                || (response.status == 403 && text.contains("ateLimitExceeded")):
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

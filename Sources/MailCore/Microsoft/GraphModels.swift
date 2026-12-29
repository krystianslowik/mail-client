import Foundation

/// Response shapes of Microsoft Graph v1.0. Delta answers carry only what changed, so everything
/// but the id is optional.
struct GraphPage<Item: Decodable & Sendable>: Decodable, Sendable {
    var value: [Item]
    var nextLink: String?
    var deltaLink: String?

    enum CodingKeys: String, CodingKey {
        case value, nextLink = "@odata.nextLink", deltaLink = "@odata.deltaLink"
    }
}

struct GraphMessage: Decodable, Sendable {
    struct Removed: Decodable, Sendable { var reason: String? }
    struct Flag: Decodable, Sendable { var flagStatus: String? }
    struct Body: Decodable, Sendable { var contentType: String?; var content: String? }
    struct Recipient: Decodable, Sendable {
        struct Email: Decodable, Sendable { var name: String?; var address: String? }
        var emailAddress: Email?
    }
    struct Header: Decodable, Sendable { var name: String; var value: String? }
    struct Property: Decodable, Sendable { var id: String; var value: String? }

    var id: String
    /// Present for derived types only, such as `#microsoft.graph.eventMessageRequest`.
    var type: String?
    var removed: Removed?
    var parentFolderId: String?
    var isRead: Bool?
    var isDraft: Bool?
    var flag: Flag?
    var hasAttachments: Bool?
    var receivedDateTime: String?
    var sentDateTime: String?
    var subject: String?
    var bodyPreview: String?
    var body: Body?
    var from: Recipient?
    var sender: Recipient?
    var toRecipients: [Recipient]?
    var ccRecipients: [Recipient]?
    var bccRecipients: [Recipient]?
    var replyTo: [Recipient]?
    var internetMessageId: String?
    var internetMessageHeaders: [Header]?
    var singleValueExtendedProperties: [Property]?

    enum CodingKeys: String, CodingKey {
        case id, type = "@odata.type", removed = "@removed", parentFolderId, isRead, isDraft, flag, hasAttachments, receivedDateTime,
             sentDateTime, subject, bodyPreview, body, from, sender, toRecipients, ccRecipients, bccRecipients,
             replyTo, internetMessageId, internetMessageHeaders, singleValueExtendedProperties
    }

    func header(_ name: String) -> String {
        internetMessageHeaders?.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value ?? ""
    }

    /// A MAPI property, asked for because sent mail and drafts have no internet headers.
    func property(_ tag: String) -> String {
        singleValueExtendedProperties?.first { $0.id.lowercased().hasSuffix(tag.lowercased()) }?.value ?? ""
    }

    var date: Date {
        let text = receivedDateTime ?? sentDateTime ?? ""
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text) ?? Date(timeIntervalSince1970: 0)
    }
}

struct GraphFolder: Decodable, Sendable {
    var id: String
    var type: String?
    var displayName: String?
    var childFolderCount: Int?

    enum CodingKeys: String, CodingKey {
        case id, type = "@odata.type", displayName, childFolderCount
    }
}

struct GraphAttachment: Decodable, Sendable {
    var id: String
    var type: String?
    var name: String?
    var contentType: String?
    var size: Int?
    var isInline: Bool?
    var contentId: String?

    enum CodingKeys: String, CodingKey {
        case id, type = "@odata.type", name, contentType, size, isInline, contentId
    }
}

/// The answer to `$batch`.
struct GraphBatch<Body: Decodable & Sendable>: Decodable, Sendable {
    struct Item: Decodable, Sendable {
        var id: String
        var status: Int
        var headers: [String: String]?
        /// Read for a 200 only: an error has another shape.
        var body: Body?

        enum CodingKeys: String, CodingKey { case id, status, headers, body }
        init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            id = try values.decode(String.self, forKey: .id)
            status = try values.decode(Int.self, forKey: .status)
            headers = try values.decodeIfPresent([String: String].self, forKey: .headers)
            body = status == 200 ? try values.decode(Body.self, forKey: .body) : nil
        }
    }
    var responses: [Item]
}

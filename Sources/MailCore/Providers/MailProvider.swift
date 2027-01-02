import Foundation

/// What every provider throws. Anything else (a network error, say) stops the sync and keeps the
/// queue for the next run.
public enum ProviderError: Error, Equatable {
    case notFound
    /// The cursor is too old or no longer valid: a full sync is needed.
    case historyExpired
    /// Refused for good. A queued change that meets it is dropped, a send is marked failed.
    case badRequest(String)
    /// `http(409, _)` from `createLabel` means the name is taken.
    case http(Int, String)
    /// From `send` only: certainly nothing was transmitted, so it may be tried again.
    case notSent(String)
}

/// The name from the time there was only Gmail.
public typealias GmailError = ProviderError

public enum ListScope: Sendable, Equatable {
    /// Mail of the last 90 days, stored with bodies.
    case recent
    /// Everything, spam and trash included.
    case all
    case trash, spam
}

public struct MessagePage: Sendable, Equatable {
    /// Local message ids.
    public var ids: [String]
    /// Opaque; nil after the last page.
    public var nextPageToken: String?
    public init(ids: [String], nextPageToken: String? = nil) {
        self.ids = ids
        self.nextPageToken = nextPageToken
    }
}

/// What happened since a cursor, as local message ids.
public struct ChangeSet: Sendable, Equatable {
    /// New to the account. Only these count as arrivals for rules and notifications.
    public var added: Set<String>
    /// Labels may have changed, moves included.
    public var changed: Set<String>
    /// What the server says became of the labels, for changes it tells in full: message, label, present.
    public var effects: [String: [String: Bool]] = [:]
    /// Gone from the account altogether, not merely moved.
    public var deleted: Set<String>
    /// Opaque. Stored once everything above is, so a quit in between asks again.
    public var cursor: String
    /// `mailbox.cursor` values, stored together with `cursor`. Keys are mailbox ids.
    public var mailboxCursors: [String: String]

    public init(added: Set<String> = [], changed: Set<String> = [], deleted: Set<String> = [], cursor: String,
                mailboxCursors: [String: String] = [:]) {
        self.added = added
        self.changed = changed
        self.deleted = deleted
        self.cursor = cursor
        self.mailboxCursors = mailboxCursors
    }
}

/// A draft as a message to hand to the server.
public struct OutgoingMessage: Sendable {
    public var draft: Draft
    public var from: Address
    public var files: [OutgoingMIME.File]

    public init(draft: Draft, from: Address, files: [OutgoingMIME.File]) {
        self.draft = draft
        self.from = from
        self.files = files
    }

    /// RFC 5322. SMTP sends it without the Bcc header and names those in the envelope.
    public func data(includingBcc: Bool = true) -> Data {
        var draft = draft
        if !includingBcc { draft.bcc = [] }
        return OutgoingMIME.build(draft, from: from, files: files)
    }

    /// The SMTP envelope.
    public var recipients: [Address] { draft.recipients }
}

/// A draft the server holds.
public struct RemoteDraft: Sendable, Equatable {
    public var id: String
    /// The local id of the message that now holds it.
    public var messageID: String
    public init(id: String, messageID: String) {
        self.id = id
        self.messageID = messageID
    }
}

public enum SendStatus: Sendable, Equatable {
    case sent
    /// Certainly did not go out, so it may be sent again.
    case notSent
    /// No proof either way: the owner decides, nothing is sent again on its own.
    case unknown
}

public struct AttachmentContent: Sendable {
    public var data: Data
    /// The message as read again, to be stored, when the stored one was out of date.
    public var refreshed: Message?
    public init(data: Data, refreshed: Message? = nil) {
        self.data = data
        self.refreshed = refreshed
    }
}

/// One account on its server. See docs/providers.md.
///
/// Message ids are local and stable. Labels are the common model: `INBOX`, `SENT`, `DRAFT`, `SPAM`,
/// `TRASH`, `UNREAD`, `STARRED` and the ids of `labels()`.
public protocol MailProvider: Sendable {
    var capabilities: ProviderCapabilities { get }
    /// How far back mail has to be asked about once more when a full listing ends, because what
    /// happened to it meanwhile is never reported. Nil where the cursor is older than the listing.
    var rechecked: TimeInterval? { get }

    /// The server's labels and folders. Local labels are not among them.
    func labels() async throws -> [MailLabel]
    func createLabel(_ name: String, kind: LabelKind) async throws -> MailLabel

    /// For labels only. A server whose folders hold the mail has neither.
    func renameLabel(_ id: String, to name: String) async throws
    func deleteLabel(_ id: String) async throws

    /// The cursor of this moment. Read before a full listing, so nothing falls between the two.
    func startCursor() async throws -> String
    /// Newest first. A `badRequest` with a page token restarts that listing.
    func list(_ scope: ListScope, pageToken: String?, pageSize: Int) async throws -> MessagePage
    func changes(since cursor: String) async throws -> ChangeSet

    /// Those gone meanwhile are left out. Without the body only headers are filled.
    func messages(_ ids: [String], includeBody: Bool) async throws -> [Message]
    /// The labels each message has now. An id left out is gone.
    func currentLabels(_ ids: [String]) async throws -> [String: Set<String>]
    /// Archive, trash, spam, star, read, move and labels, all as labels added and removed. Returns
    /// the server labels the message then has. Local labels never reach this.
    func apply(_ change: PendingChange) async throws -> Set<String>
    /// The same change for many messages in one call. False when the server has none such.
    func applyToAll(_ messageIDs: [String], add: [String], remove: [String]) async throws -> Bool

    /// One header that is not stored.
    func header(_ name: String, of messageID: String) async throws -> String
    func attachment(_ wanted: Attachment, of messageID: String) async throws -> AttachmentContent

    /// Creates the draft, or replaces the one with this id (the returned ids may differ).
    func saveDraft(id: String?, message: OutgoingMessage) async throws -> RemoteDraft
    /// The draft that holds the message, for one written elsewhere.
    func draftID(holding messageID: String) async throws -> String?
    func deleteDraft(_ id: String) async throws
    /// Sends once. `draftID` is nil only without `.serverDrafts`; `message` is built on demand.
    func send(draftID: String?, message: @Sendable () throws -> OutgoingMessage) async throws
    /// What became of a send that was not confirmed. `draftID` is nil when there is no draft to
    /// look at.
    func sendStatus(draftID: String?, rfcMessageID: String) async throws -> SendStatus

    /// At most `limit` local ids, newest first.
    func search(_ query: SearchQuery, limit: Int) async throws -> [String]
    /// The signature set on the server, as HTML. Asked for only with `.serverSignature`.
    func signature(_ email: String) async throws -> String
}

extension MailProvider {
    public var rechecked: TimeInterval? { nil }
    public func applyToAll(_ messageIDs: [String], add: [String], remove: [String]) async throws -> Bool { false }
    public func renameLabel(_ id: String, to name: String) async throws { throw ProviderError.badRequest("labels cannot be renamed here") }
    public func deleteLabel(_ id: String) async throws { throw ProviderError.badRequest("labels cannot be deleted here") }
}

/// What the worker needs besides. Gmail only.
public protocol WorkerMailProvider: MailProvider {
    /// The message a draft holds now; nil when the draft is gone.
    func draftMessageID(_ id: String) async throws -> String?
    /// The labels of each message of a thread, oldest first.
    func threadLabels(_ id: String) async throws -> [(id: String, labels: Set<String>)]
}

import Foundation

public struct Address: Sendable, Equatable {
    public var name: String
    public var email: String
    public init(name: String = "", email: String) {
        self.name = name
        self.email = email
    }
}

public enum ParticipantRole: String, Sendable, CaseIterable {
    case from, to, cc, bcc, replyTo
}

public struct Attachment: Sendable, Equatable {
    public var partID: String
    public var filename: String
    public var mimeType: String
    public var size: Int
    public var attachmentID: String?
    /// For inline images referenced as cid:.
    public var contentID: String = ""

    public init(partID: String, filename: String, mimeType: String, size: Int, attachmentID: String?,
                contentID: String = "") {
        self.partID = partID
        self.filename = filename
        self.mimeType = mimeType
        self.size = size
        self.attachmentID = attachmentID
        self.contentID = contentID
    }
}

/// One message as the server has it. `labelIDs` are the server labels; `id` is local and stable.
public struct Message: Sendable, Equatable {
    public var id: String
    public var threadID: String
    public var date: Date
    public var subject: String
    public var snippet: String
    public var labelIDs: Set<String>
    public var participants: [ParticipantRole: [Address]]
    /// Threading and rule inputs. Stored now because a later backfill means a full resync.
    public var messageIDHeader: String
    public var references: String
    public var listID: String
    public var listUnsubscribe: String
    /// Mark machine-sent mail; rules read them.
    public var autoSubmitted: String = ""
    public var precedence: String = ""
    /// nil when only metadata was fetched.
    public var bodyText: String?
    public var bodyHTML: String?
    public var attachments: [Attachment]
    /// Read by a full parse, so `attachments` lists every part. False for headers only, and for
    /// what an earlier build stored.
    public var partsComplete = false
    /// The METHOD of the text/calendar part, in capitals; empty when there is none.
    public var calendarMethod = ""
    /// Sent by a machine, by its own account of itself.
    public var isAutomatic: Bool {
        let auto = autoSubmitted.lowercased()
        return !auto.isEmpty && auto != "no" || ["bulk", "junk", "auto_reply"].contains(precedence.lowercased())
    }

    public init(id: String, threadID: String, date: Date, subject: String = "", snippet: String = "",
                labelIDs: Set<String> = [], participants: [ParticipantRole: [Address]] = [:],
                messageIDHeader: String = "", references: String = "", listID: String = "",
                listUnsubscribe: String = "", bodyText: String? = nil, bodyHTML: String? = nil,
                attachments: [Attachment] = []) {
        self.id = id
        self.threadID = threadID
        self.date = date
        self.subject = subject
        self.snippet = snippet
        self.labelIDs = labelIDs
        self.participants = participants
        self.messageIDHeader = messageIDHeader
        self.references = references
        self.listID = listID
        self.listUnsubscribe = listUnsubscribe
        self.bodyText = bodyText
        self.bodyHTML = bodyHTML
        self.attachments = attachments
    }
}

/// How this app treats a Gmail label. Gmail itself only knows labels.
public enum LabelKind: String, Sendable {
    /// Where a thread lives after it leaves the inbox. At most one per thread.
    case folder
    /// What a thread is about. Any number.
    case label
}

public struct MailLabel: Sendable, Equatable {
    public var id: String
    public var name: String
    public var isSystem: Bool
    public var kind: LabelKind
    /// Kept on this Mac only; the server never hears of it.
    public var isLocal = false

    public init(id: String, name: String, isSystem: Bool, kind: LabelKind) {
        self.id = id
        self.name = name
        self.isSystem = isSystem
        self.kind = kind
    }

    /// A label of an account whose server has none.
    public static func local(_ name: String, kind: LabelKind) -> MailLabel {
        var label = MailLabel(id: "local:\(UUID().uuidString)", name: name, isSystem: false, kind: kind)
        label.isLocal = true
        return label
    }

    /// Names are how labels of different accounts are told apart and merged.
    public static func sameName(_ a: String, _ b: String) -> Bool { a.lowercased() == b.lowercased() }
}

public struct Account: Sendable, Equatable {
    public var id: String
    public var email: String
    public var needsLogin: Bool
    /// Order of adding. Picks the colour and the symbol unless chosen.
    public var slot: Int
    public var name = ""
    public var color: Int?
    public var symbol: Int?
    public var signature = ""
    /// Whether rules may send this account's mail to a model.
    public var ai = false
    /// Whether an agent on this Mac may read this account and write drafts in it.
    public var agent = false
    /// Whether the worker does this account's snoozes and later sends while the Mac is off.
    public var worker = false
    /// Set when the account is added and never changed.
    public var kind = ProviderKind.gmail
    public var server = ServerSettings()
}

public struct ThreadSummary: Sendable, Equatable {
    public var accountID: String
    public var threadID: String
    public var subject: String
    public var snippet: String
    public var from: String
    public var date: Date
    public var messageCount: Int
    public var unread: Bool
    /// Stands for the account owner in `participants`; the window says it in its language.
    public static let me = ""
    /// First names in order of appearance.
    public var participants: [String]
    public var labelIDs: Set<String>
    /// The first sender who is not the reader, for the square beside the row.
    public var peerName: String?
    public var peerEmail: String?

    public init(accountID: String, threadID: String, subject: String, snippet: String, from: String, date: Date,
                messageCount: Int, unread: Bool, participants: [String], labelIDs: Set<String>) {
        self.accountID = accountID
        self.threadID = threadID
        self.subject = subject
        self.snippet = snippet
        self.from = from
        self.date = date
        self.messageCount = messageCount
        self.unread = unread
        self.participants = participants
        self.labelIDs = labelIDs
    }
}

public struct ThreadKey: Hashable, Sendable {
    public var accountID: String
    public var threadID: String
    public init(_ accountID: String, _ threadID: String) {
        self.accountID = accountID
        self.threadID = threadID
    }
}

extension ThreadSummary {
    public var key: ThreadKey { ThreadKey(accountID, threadID) }
}

public enum Mailbox: Hashable, Sendable {
    case inbox, sent, drafts
    /// A folder or a label, matched by name so that "all accounts" can merge them.
    case named(String)
    /// The inbox threads of one split, by its id.
    case split(String)
    /// Threads with a question a model could not answer.
    case review
    /// Threads put away until later.
    case snoozed
    /// Threads waiting for an answer.
    case followUps
    /// What is not finished; the model lists it in groups.
    case looseEnds
    /// Every thread with people of one company, by its domain.
    case company(String)
    /// Messages waiting for their time to be sent.
    case scheduled
    case starred
    /// Everything except trash and spam.
    case allMail
    case spam, trash

    /// The label of a mailbox that holds what every other view leaves out.
    public var binLabel: String? {
        switch self {
        case .trash: "TRASH"
        case .spam: "SPAM"
        default: nil
        }
    }
}

/// What a local action actually changed, per message, so that undo is exact.
public struct LabelChange: Sendable, Equatable {
    public var accountID: String
    public var messageID: String
    public var added: Set<String>
    public var removed: Set<String>
}

public struct PushFailure: Sendable, Equatable {
    public var messageID: String
    public var reason: String
}

public struct SyncState: Sendable, Equatable {
    public enum Phase: String, Sendable { case recent, all }
    /// Cursor for history.list. nil until the first full sync completes.
    public var historyID: String?
    /// Set while a full sync runs; persisted so an interrupted sync resumes.
    public var fullSync: FullSync?

    public struct FullSync: Sendable, Equatable {
        public var startHistoryID: String
        public var generation: Int
        public var phase: Phase
        public var pageToken: String?
    }
}

public struct PendingChange: Sendable, Equatable {
    public var messageID: String
    public var add: [String]
    public var remove: [String]
    /// Changes queued after this sequence number survive an acknowledgement.
    public var throughSequence: Int64
}

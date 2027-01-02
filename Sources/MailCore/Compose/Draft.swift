import Foundation

/// Mail being written. Stored locally first; Gmail gets a copy in the background.
public struct Draft: Sendable, Equatable, Identifiable {
    public enum State: String, Sendable {
        case editing
        /// Waiting for `sendAt`; can still be taken back.
        case queued
        /// Handed to Gmail; the answer is not known yet.
        case sending
        case failed
    }

    public struct File: Sendable, Equatable, Identifiable {
        public var id: Int64
        public var filename: String
        public var mimeType: String
        public var size: Int
    }

    public var id: String
    public var accountID: String
    /// One of the account's other addresses; empty for its own.
    public var sender = ""
    public var threadID: String?
    public var to: [Address]
    public var cc: [Address]
    public var bcc: [Address]
    public var subject: String
    /// What the user writes.
    public var body: String
    /// The earlier message as quoted text, sent after the body.
    public var quote: String
    public var inReplyTo: String
    public var references: String
    public var rfcMessageID: String
    public var gmailDraftID: String?
    public var gmailMessageID: String?
    public var state: State = .editing
    public var sendAt: Date?
    /// Set while the worker has the sending of it.
    public var workerJob: String?
    public var error: String?
    /// Grows with every change of content. A writer that read an older one is refused.
    public var version: Int = 1
    public var syncedVersion: Int = 0
    public var files: [File] = []
    /// Set while a forward's attachments are not here yet.
    public var awaiting: String?
    public var updated = Date()
    /// The wait for an answer that starts when this goes out, and the one address of To it is for.
    public var followUp: FollowUpDelay?
    public var followUpFrom = ""

    public init(id: String = UUID().uuidString, accountID: String, threadID: String? = nil, to: [Address] = [],
                cc: [Address] = [], bcc: [Address] = [], subject: String = "", body: String = "", quote: String = "",
                inReplyTo: String = "", references: String = "") {
        self.id = id
        self.accountID = accountID
        self.threadID = threadID
        self.to = to
        self.cc = cc
        self.bcc = bcc
        self.subject = subject
        self.body = body
        self.quote = quote
        self.inReplyTo = inReplyTo
        self.references = references
        rfcMessageID = "<\(UUID().uuidString.lowercased())@\(accountID.split(separator: "@").last ?? "localhost")>"
    }

    public var recipients: [Address] { to + cc + bcc }

    /// Nothing worth keeping.
    public var isBlank: Bool {
        recipients.isEmpty && files.isEmpty && inReplyTo.isEmpty
            && subject.trimmingCharacters(in: .whitespaces).isEmpty
            && body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

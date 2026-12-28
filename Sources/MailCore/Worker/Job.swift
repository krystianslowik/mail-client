import Foundation

/// What the app hands to the worker: ids and a time, never the text of mail.
public struct WorkerJob: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable { case send, snooze }
    public enum State: String, Codable, Sendable {
        case waiting, sending, done, failed, cancelled
    }

    public var id: String
    public var account: String
    public var kind: Kind
    public var due: Date
    /// The Gmail draft, the message it held when handed over, and the Message-ID it goes out with.
    public var draft: String?
    public var message: String?
    public var rfcMessageID: String?
    public var thread: String?

    public init(id: String, account: String, kind: Kind, due: Date, draft: String? = nil, message: String? = nil,
                rfcMessageID: String? = nil, thread: String? = nil) {
        self.id = id
        self.account = account
        self.kind = kind
        self.due = due
        self.draft = draft
        self.message = message
        self.rfcMessageID = rfcMessageID
        self.thread = thread
    }

    var isValid: Bool {
        guard !id.isEmpty, id.count <= 64, id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else {
            return false
        }
        switch kind {
        case .send: return draft != nil && message != nil && rfcMessageID != nil
        case .snooze: return thread?.isEmpty == false
        }
    }
}

public struct WorkerStatus: Codable, Sendable, Equatable {
    public var state: WorkerJob.State
    public var error: String?
    public init(_ state: WorkerJob.State, error: String? = nil) {
        self.state = state
        self.error = error
    }
}

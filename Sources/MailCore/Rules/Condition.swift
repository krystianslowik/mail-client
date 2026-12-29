import Foundation

/// The answer of a condition. `unknown` when the mail needed to decide is not here, or the
/// condition is of a kind this version does not know; it never counts as a match.
public enum Match: Sendable, Equatable {
    case yes, no, unknown

    static func of(_ value: Bool) -> Match { value ? .yes : .no }
}

/// One test of a thread, shared by rules, splits and the dry run.
public struct Condition: Codable, Sendable, Equatable {
    public enum Field: String, CaseIterable, Sendable {
        case from, fromAddress, fromDomain, to, toMe, subject, body, attachment, list, automated, label, internalOnly, ai
    }

    /// A name rather than a `Field`, so that a kind from a newer version survives being read.
    public var kind: String
    public var value: String
    /// For a question to a model: what it chooses from. None means yes or no.
    public var options: [String]?

    public init(_ field: Field, _ value: String = "", options: [String]? = nil) {
        kind = field.rawValue
        self.value = value
        self.options = options
    }

    /// Under this an answer is kept.
    public var question: String { Self.question(value, options ?? []) }

    static func question(_ text: String, _ options: [String]) -> String {
        ([text] + options).joined(separator: "\u{1F}")
    }

    public var field: Field? { Field(rawValue: kind) }

    /// Whether the body and attachments have to be loaded to answer.
    var readsBody: Bool { field == .body || field == .attachment || field == .ai }

    /// Fields that are tested as they are, without a value to type.
    public static func needsValue(_ field: Field) -> Bool {
        switch field {
        case .from, .fromAddress, .fromDomain, .to, .subject, .body, .label, .ai: true
        case .toMe, .attachment, .list, .automated, .internalOnly: false
        }
    }
}

/// What conditions look at.
public struct Facts: Sendable {
    /// The message that decides: the one that arrived, or the latest of the thread.
    public var message: Message
    /// Everyone on any message of the thread.
    public var everyone: [Address]
    /// Names of the labels and folders of the thread.
    public var labels: [String]
    /// The address of the account the thread is in.
    public var own: String
    /// What a model or the owner has answered about the message, by question.
    public var answers: [String: String] = [:]

    public init(message: Message, everyone: [Address], labels: [String], own: String) {
        self.message = message
        self.everyone = everyone
        self.labels = labels
        self.own = own
    }

    /// Domains anyone can have an address at; sharing one says nothing about being colleagues.
    /// Whether everybody can get an address there, so sharing it says nothing about a company.
    public static func isPublicAddress(_ email: String) -> Bool {
        publicDomains.contains(email.split(separator: "@").last.map { $0.lowercased() } ?? "")
    }

    static let publicDomains: Set<String> = [
        "gmail.com", "googlemail.com", "outlook.com", "hotmail.com", "live.com", "yahoo.com", "icloud.com", "me.com",
        "proton.me", "protonmail.com", "wp.pl", "o2.pl", "onet.pl", "interia.pl", "op.pl", "gazeta.pl",
    ]

    static func domain(_ email: String) -> String {
        email.split(separator: "@").last.map { $0.lowercased() } ?? ""
    }

    /// The domain itself or a subdomain of it, never a mere ending of the text.
    static func within(_ domain: String, _ parent: String) -> Bool {
        domain == parent || domain.hasSuffix("." + parent)
    }

    var hasBody: Bool { message.bodyText != nil || message.bodyHTML != nil }

    public func test(_ condition: Condition) -> Match {
        guard let field = condition.field else { return .unknown }
        let wanted = Folding.fold(condition.value.trimmingCharacters(in: .whitespaces))
        if Condition.needsValue(field) && wanted.isEmpty { return .no }
        func contains(_ text: String) -> Bool { Folding.fold(text).contains(wanted) }
        let from = message.participants[.from] ?? []
        let recipients = [ParticipantRole.to, .cc, .bcc].flatMap { message.participants[$0] ?? [] }
        let loaded = message.bodyText != nil || message.bodyHTML != nil
        switch field {
        case .from: return .of(from.contains { contains($0.email) || contains($0.name) })
        // The whole address: "ola@" must not take "karola@" with it.
        case .fromAddress: return .of(from.contains { Folding.fold($0.email) == wanted })
        case .fromDomain:
            let parent = wanted.hasPrefix("@") ? String(wanted.dropFirst()) : wanted
            return .of(from.contains { Self.within(Self.domain($0.email), parent) })
        case .to: return .of(recipients.contains { contains($0.email) || contains($0.name) })
        case .toMe: return .of(recipients.contains { $0.email.lowercased() == own.lowercased() })
        case .subject: return .of(contains(message.subject))
        case .body:
            guard loaded else { return .unknown }
            return .of(contains(message.bodyText ?? HTMLText.plain(message.bodyHTML ?? "")))
        case .attachment:
            // Attachments are stored together with the body.
            guard loaded else { return .unknown }
            return .of(message.attachments.contains { $0.contentID.isEmpty && (wanted.isEmpty || contains($0.filename)) })
        // Not List-Id: internal group mail has one too.
        case .list: return .of(!message.listUnsubscribe.isEmpty)
        case .automated:
            let auto = message.autoSubmitted.lowercased()
            return .of(!auto.isEmpty && auto != "no" || ["bulk", "junk", "auto_reply"].contains(message.precedence.lowercased()))
        case .label:
            return .of(labels.contains { name in
                let name = Folding.fold(name)
                return name == wanted || name.hasPrefix(wanted + "/")
            })
        case .ai:
            guard let answer = answers[condition.question] else { return .unknown }
            let options = condition.options ?? []
            if options.isEmpty { return answer == "yes" ? .yes : answer == "no" ? .no : .unknown }
            return options.contains(answer) ? .yes : answer == "none" ? .no : .unknown
        case .internalOnly:
            let domain = Self.domain(own)
            guard !Self.publicDomains.contains(domain), !everyone.isEmpty else { return .no }
            return .of(everyone.allSatisfy { Self.within(Self.domain($0.email), domain) })
        }
    }

    /// All of them, or any of them. No conditions match nothing.
    public func test(_ conditions: [Condition], any: Bool) -> Match {
        guard !conditions.isEmpty else { return .no }
        let answers = conditions.map(test)
        if any {
            if answers.contains(.yes) { return .yes }
            return answers.contains(.unknown) ? .unknown : .no
        }
        if answers.contains(.no) { return .no }
        return answers.contains(.unknown) ? .unknown : .yes
    }
}

import Foundation
import GRDB

/// Someone in the mail on this Mac, for completing a recipient.
public struct Contact: Sendable, Equatable {
    public var address: Address
    /// The user has written to them.
    public var written: Bool
    /// Messages to them when `written`, otherwise messages they appear in.
    public var count: Int
    public var last: Date

    public init(address: Address, written: Bool, count: Int, last: Date) {
        self.address = address
        self.written = written
        self.count = count
        self.last = last
    }
}

extension MailStore {
    /// The name that goes with the newest message that had one.
    private static let newestName = "MAX(CASE WHEN p.name <> '' THEN printf('%020.3f', m.date) || p.name END) AS name"

    static let writtenContactsSQL = """
        SELECT p.email AS email, COUNT(*) AS count, MAX(m.date) AS last, \(newestName)
        FROM message_label l
          CROSS JOIN message m ON m.account_id = l.account_id AND m.id = l.message_id
          CROSS JOIN participant p ON p.account_id = l.account_id AND p.message_id = l.message_id
        WHERE l.label_id = 'SENT' AND p.role IN ('to', 'cc', 'bcc')
        GROUP BY p.email
        """

    /// Spam must not get to suggest itself.
    static let seenContactsSQL = """
        SELECT p.email AS email, COUNT(*) AS count, MAX(m.date) AS last, \(newestName)
        FROM participant p
          CROSS JOIN message m ON m.account_id = p.account_id AND m.id = p.message_id
        WHERE p.role IN ('from', 'to', 'cc') AND (p.account_id, p.message_id) NOT IN
          (SELECT account_id, message_id FROM effective_label WHERE label_id IN ('SPAM', 'TRASH', 'DRAFT'))
        GROUP BY p.email
        """

    /// Everyone across all accounts, unordered. Reads the whole mailbox, so not for the main thread.
    public func contacts() throws -> [Contact] {
        try db.read { db in
            let own = try Set(String.fetchAll(db, sql: "SELECT lower(email) FROM account"))
            var found: [String: Contact] = [:]
            func add(_ sql: String, written: Bool) throws {
                let rows = try Row.fetchCursor(db, sql: sql)
                while let row = try rows.next() {
                    let email: String = row["email"]
                    guard found[email] == nil, written || !own.contains(email) else { continue }
                    let name = (row["name"] as String?).map { String($0.dropFirst(20)) } ?? ""
                    let address = Address(name: Address.plainName(name), email: email)
                    guard address.isValid else { continue }
                    found[email] = Contact(address: address, written: written, count: row["count"],
                                           last: Date(timeIntervalSince1970: row["last"]))
                }
            }
            try add(Self.writtenContactsSQL, written: true)
            try add(Self.seenContactsSQL, written: false)
            return Array(found.values)
        }
    }
}

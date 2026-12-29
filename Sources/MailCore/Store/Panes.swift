import Foundation
import GRDB

/// Column widths the owner dragged to; nil keeps the design's own.
public struct PaneWidths: Codable, Equatable, Sendable {
    public var panel: Double?
    public var list: Double?
    public init(panel: Double? = nil, list: Double? = nil) {
        self.panel = panel
        self.list = list
    }
}

extension MailStore {
    public func paneWidths() throws -> PaneWidths {
        let body = try db.read { db in try String.fetchOne(db, sql: "SELECT value FROM setting WHERE key = 'panes'") }
        return body.flatMap { try? JSONDecoder().decode(PaneWidths.self, from: Data($0.utf8)) } ?? PaneWidths()
    }

    public func save(_ widths: PaneWidths) throws {
        let body = String(decoding: try JSONEncoder().encode(widths), as: UTF8.self)
        try write { db in
            try db.execute(sql: "INSERT OR REPLACE INTO setting (key, value) VALUES ('panes', ?)", arguments: [body])
        }
    }
}

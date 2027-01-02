import Foundation

/// Which folder plays which part, and what each is called here.
enum IMAPFolders {
    /// Holding everything or copies of others; listing them would double the mail.
    private static let skipped: Set<String> = ["\\noselect", "\\nonexistent", "\\all", "\\flagged", "\\important"]

    private static let marked: [String: MailboxRole] = [
        "\\sent": .sent, "\\drafts": .drafts, "\\trash": .trash, "\\junk": .spam, "\\archive": .archive,
    ]

    /// Names to offer when the server marks no folder. Only offered: the owner confirms.
    private static let usual: [MailboxRole: [String]] = [
        .sent: ["sent", "sent items", "sent messages", "wysłane", "elementy wysłane"],
        .drafts: ["drafts", "szkice", "wersje robocze", "kopie robocze"],
        .trash: ["trash", "deleted items", "deleted messages", "kosz", "elementy usunięte"],
        .spam: ["junk", "spam", "junk e-mail", "wiadomości-śmieci", "niechciane"],
        .archive: ["archive", "archives", "archiwum"],
    ]

    static func usable(_ folders: [IMAPFolder]) -> [IMAPFolder] {
        folders.filter { $0.attributes.isDisjoint(with: skipped) }
    }

    /// The name to show: decoded, with "/" between levels.
    static func name(_ folder: IMAPFolder, under prefix: String = "") -> String {
        // Where every folder is under "INBOX.", saying so each time tells nobody anything.
        if !prefix.isEmpty, folder.wire.hasPrefix(prefix), folder.wire.count > prefix.count {
            return name(IMAPFolder(wire: String(folder.wire.dropFirst(prefix.count)), delimiter: folder.delimiter, attributes: folder.attributes))
        }
        let decoded = ModifiedUTF7.decode(folder.wire)
        return folder.delimiter.isEmpty || folder.delimiter == "/" ? decoded
            : decoded.replacingOccurrences(of: folder.delimiter, with: "/")
    }

    /// Roles by mailbox. What the server says wins; `chosen` fills the rest.
    static func roles(_ folders: [IMAPFolder], chosen: [MailboxRole: String]) -> [String: MailboxRole] {
        var roles: [String: MailboxRole] = [:], taken: Set<MailboxRole> = []
        for folder in folders {
            if folder.wire == "INBOX" {
                roles[folder.wire] = .inbox
                taken.insert(.inbox)
            } else if let role = folder.attributes.compactMap({ marked[$0] }).first, !taken.contains(role) {
                roles[folder.wire] = role
                taken.insert(role)
            }
        }
        for (role, wire) in chosen where !taken.contains(role) && roles[wire] == nil
            && folders.contains(where: { $0.wire == wire }) {
            roles[wire] = role
            taken.insert(role)
        }
        return roles
    }

    static func suggested(_ folders: [IMAPFolder]) -> [MailboxRole: String] {
        var result = [MailboxRole: String]()
        let marked = roles(folders, chosen: [:])
        for (role, names) in usual where !marked.values.contains(role) {
            result[role] = folders.first {
                marked[$0.wire] == nil && names.contains(name($0).split(separator: "/").last.map { $0.lowercased() } ?? "")
            }?.wire
        }
        return result
    }
}

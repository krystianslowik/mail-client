import Foundation

/// Local files. Mail is stored unencrypted and relies on FileVault, so the directory is private to the user.
public struct AppPaths: Sendable {
    public let database: URL
    public let config: URL

    public init() throws {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let data = home.appendingPathComponent("Library/Application Support/mail-client", isDirectory: true)
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        database = data.appendingPathComponent("mail.db")
        config = home.appendingPathComponent(".config/mail-client/config.json")
    }
}

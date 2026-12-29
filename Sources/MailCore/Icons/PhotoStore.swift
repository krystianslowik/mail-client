import Crypto
import Foundation

/// Why there are no colleague photos.
public enum PhotoProblem: Error, Equatable, Sendable {
    case consumer, refused, blocked, apiDisabled, noDirectory, wrongAccount, expired, unreachable

    static func of(_ error: any Error) -> PhotoProblem {
        switch error {
        case let problem as PhotoProblem: problem
        case AuthError.denied(let why): why == "admin_policy_enforced" || why == "org_internal" ? .blocked : .refused
        case AuthError.missingScope, AuthError.stateMismatch, is LoopbackListener.Failure: .refused
        case AuthError.reauthorizationRequired: .expired
        default: .unreachable
        }
    }

    /// What the People API meant by an answer other than 200.
    static func of(status: Int, body: Data) -> PhotoProblem {
        struct Answer: Decodable {
            struct Failure: Decodable {
                struct Detail: Decodable { var reason: String? }
                var message: String?
                var status: String?
                var details: [Detail]?
            }
            var error: Failure
        }
        let error = (try? JSONDecoder().decode(Answer.self, from: body))?.error
        let reasons = error?.details?.compactMap(\.reason) ?? []
        let message = error?.message ?? ""
        if reasons.contains("SERVICE_DISABLED") || message.contains("has not been used") { return .apiDisabled }
        if reasons.contains("ACCESS_TOKEN_SCOPE_INSUFFICIENT") || status == 401 { return .expired }
        if error?.status == "FAILED_PRECONDITION" || message.contains("domain user") { return .consumer }
        return status == 403 ? .noDirectory : .unreachable
    }
}

/// Colleagues' photos from the Google Workspace directory, kept on disk.
///
/// It has its own token store: nothing here reads or writes the token that mail uses.
public actor PhotoStore {
    public static let keychainService = "dev.slowik.mail-client.photos"
    static let listLife: TimeInterval = 86_400
    static let imageLife: TimeInterval = 7 * 86_400
    static let retry: TimeInterval = 3_600
    static let largest = 200_000
    static let pages = 20

    public enum Refresh: Equatable, Sendable {
        case unchanged, updated
        case failed(PhotoProblem)
    }

    private struct Index: Codable {
        var fetched: Date
        /// Address, lowercased, to the address of the picture.
        var people: [String: String]
    }

    private let directory: URL
    private let api: any HTTPTransport
    /// Must not follow redirects: they would leave the hosts that are allowed.
    private let images: any HTTPTransport
    private let tokens: any TokenStore
    private let now: @Sendable () -> Date
    private let room: Int
    private var indexes: [String: Index] = [:]
    private var tried: [String: Date] = [:]
    private var busy: Set<String> = []
    /// Grows when an account is removed, so work in flight writes nothing back.
    private var removals: [String: Int] = [:]

    public init(directory: URL, api: any HTTPTransport, images: any HTTPTransport, tokens: any TokenStore,
                room: Int = 20_000_000, now: @escaping @Sendable () -> Date = Date.init) {
        self.directory = directory
        self.api = api
        self.images = images
        self.tokens = tokens
        self.room = room
        self.now = now
    }

    /// Only Workspace accounts have a directory; these surely are not.
    public static func isConsumer(_ email: String) -> Bool {
        ["gmail.com", "googlemail.com"].contains(email.split(separator: "@").last.map { $0.lowercased() } ?? "")
    }

    public nonisolated func isOn(_ account: String) -> Bool {
        FileManager.default.fileExists(atPath: indexFile(account).path)
    }

    /// Ends the consent the reader gave in the browser. Nothing is kept unless the directory answers.
    public func enable(_ account: String, oauth: OAuth, redirect query: [String: String],
                       for attempt: OAuth.Attempt) async throws {
        let removal = removals[account, default: 0]
        do {
            guard !Self.isConsumer(account) else { throw PhotoProblem.consumer }
            let granted = try await oauth.exchange(redirect: query, for: attempt)
            guard Self.email(granted.identity) == account.lowercased() else { throw PhotoProblem.wrongAccount }
            let people = try await list(granted.access)
            try Task.checkCancellation()
            guard removals[account, default: 0] == removal, let refresh = granted.refresh else { throw CancellationError() }
            try tokens.save(refresh, for: account)
            try write(Index(fetched: now(), people: people), account)
            tried[account] = nil
        } catch let error as CancellationError {
            throw error
        } catch {
            throw PhotoProblem.of(error)
        }
    }

    /// Reads the directory again once a day. A failure keeps what is there and waits an hour.
    public func refresh(_ account: String, oauth: OAuth) async -> Refresh {
        guard let index = index(account), now().timeIntervalSince(index.fetched) >= Self.listLife,
              tried[account].map({ now().timeIntervalSince($0) >= Self.retry }) ?? true,
              busy.insert(account).inserted else { return .unchanged }
        defer { busy.remove(account) }
        tried[account] = now()
        let removal = removals[account, default: 0]
        do {
            guard let refresh = try tokens.refreshToken(account) else { throw PhotoProblem.expired }
            let access = try await oauth.refresh(refresh, requiring: OAuth.directoryScope)
            if let rotated = access.refresh, removals[account, default: 0] == removal {
                try tokens.save(rotated, for: account)
            }
            let people = try await list(access.access)
            guard removals[account, default: 0] == removal else { return .unchanged }
            try write(Index(fetched: now(), people: people), account)
            prune(account)
            return .updated
        } catch {
            let problem = PhotoProblem.of(error)
            // No network says nothing about the permission.
            return problem == .unreachable ? .unchanged : .failed(problem)
        }
    }

    /// Nil when the directory has no picture of this address.
    public func photo(_ account: String, _ email: String) async -> Data? {
        guard let address = index(account)?.people[email.lowercased()], let url = Self.allowed(address) else { return nil }
        let file = folder(account).appendingPathComponent(Self.name(address))
        if let written = Self.modified(file), now().timeIntervalSince(written) < Self.imageLife,
           let saved = try? Data(contentsOf: file) {
            return saved.isEmpty ? nil : saved
        }
        let removal = removals[account, default: 0]
        guard let response = try? await images.send(HTTPRequest(method: "GET", url: url)),
              response.status == 200 || response.status == 404,
              removals[account, default: 0] == removal, index(account) != nil else { return nil }
        let data = response.status == 200 && response.body.count <= Self.largest ? response.body : Data()
        try? data.write(to: file, options: .atomic)
        try? FileManager.default.setAttributes([.modificationDate: now()], ofItemAtPath: file.path)
        prune(account)
        return data.isEmpty ? nil : data
    }

    /// The permission and the pictures of one account. Google is not asked to revoke: that would end mail too.
    public func remove(_ account: String) throws {
        removals[account, default: 0] += 1
        indexes[account] = nil
        tried[account] = nil
        try? FileManager.default.removeItem(at: folder(account))
        try tokens.delete(account)
    }

    private func list(_ access: String) async throws -> [String: String] {
        struct Page: Decodable {
            struct Person: Decodable {
                struct Email: Decodable { var value: String? }
                struct Photo: Decodable {
                    var url: String?
                    var `default`: Bool?
                }
                var emailAddresses: [Email]?
                var photos: [Photo]?
            }
            var people: [Person]?
            var nextPageToken: String?
        }
        var found: [String: String] = [:]
        var next: String?
        for _ in 0..<Self.pages {
            var query = [("readMask", "emailAddresses,photos"), ("sources", "DIRECTORY_SOURCE_TYPE_DOMAIN_PROFILE"),
                         ("pageSize", "1000")]
            if let next { query.append(("pageToken", next)) }
            let url = URL(string: "https://people.googleapis.com/v1/people:listDirectoryPeople?" + formEncode(query))!
            let response = try await api.send(HTTPRequest(method: "GET", url: url,
                                                          headers: ["Authorization": "Bearer \(access)"]))
            guard response.status == 200 else { throw PhotoProblem.of(status: response.status, body: response.body) }
            let page = try JSONDecoder().decode(Page.self, from: response.body)
            for person in page.people ?? [] {
                // A default picture is a drawn letter; ours are as good.
                guard let photo = person.photos?.first(where: { $0.default != true })?.url,
                      Self.allowed(photo) != nil else { continue }
                for email in person.emailAddresses?.compactMap(\.value) ?? [] { found[email.lowercased()] = photo }
            }
            next = page.nextPageToken
            if next?.isEmpty != false { break }
        }
        return found
    }

    /// Google's photo hosts over https, at the size drawn. Anything else is nil.
    static func allowed(_ address: String) -> URL? {
        guard var parts = URLComponents(string: address), parts.scheme == "https",
              parts.user == nil, parts.password == nil, parts.port == nil,
              parts.host?.lowercased().hasSuffix(".googleusercontent.com") == true else { return nil }
        // Addresses end in "=s100" or take "sz".
        if let size = parts.path.range(of: "=s[0-9]+(-c)?$", options: .regularExpression) {
            parts.path.replaceSubrange(size, with: "=s96-c")
        } else {
            parts.queryItems = (parts.queryItems ?? []).filter { $0.name != "sz" } + [URLQueryItem(name: "sz", value: "96")]
        }
        return parts.url
    }

    /// The address in an ID token. It came straight from Google's token endpoint, so it is not verified again.
    private static func email(_ token: String?) -> String? {
        struct Claims: Decodable { var email: String? }
        let parts = token?.split(separator: ".") ?? []
        guard parts.count == 3 else { return nil }
        var text = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        text += String(repeating: "=", count: (4 - text.count % 4) % 4)
        guard let data = Data(base64Encoded: text) else { return nil }
        return (try? JSONDecoder().decode(Claims.self, from: data))?.email?.lowercased()
    }

    /// File names are hashes: neither an address nor a URL can name a path.
    private nonisolated static func name(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private nonisolated func folder(_ account: String) -> URL {
        directory.appendingPathComponent(Self.name(account))
    }

    private nonisolated func indexFile(_ account: String) -> URL {
        folder(account).appendingPathComponent("index.json")
    }

    private func index(_ account: String) -> Index? {
        if let index = indexes[account] { return index }
        let read = (try? Data(contentsOf: indexFile(account))).flatMap { try? JSONDecoder().decode(Index.self, from: $0) }
        indexes[account] = read
        return read
    }

    private func write(_ index: Index, _ account: String) throws {
        try FileManager.default.createDirectory(at: folder(account), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(index).write(to: indexFile(account), options: .atomic)
        indexes[account] = index
    }

    private static func modified(_ file: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
    }

    /// Drops expired pictures, then the oldest until the rest fit.
    private func prune(_ account: String) {
        let folder = folder(account)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        var kept: [(file: URL, written: Date, size: Int)] = []
        for name in names where name != "index.json" {
            let file = folder.appendingPathComponent(name)
            let written = Self.modified(file) ?? .distantPast
            if now().timeIntervalSince(written) >= Self.imageLife {
                try? FileManager.default.removeItem(at: file)
            } else {
                let size = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int
                kept.append((file, written, size ?? 0))
            }
        }
        var total = kept.reduce(0) { $0 + $1.size }
        for entry in kept.sorted(by: { $0.written < $1.written }) where total > room {
            try? FileManager.default.removeItem(at: entry.file)
            total -= entry.size
        }
    }
}

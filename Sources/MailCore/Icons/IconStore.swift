import Foundation

/// Company icons from DuckDuckGo, kept on disk. The service learns the domain and nothing else.
public actor IconStore {
    static let life: TimeInterval = 30 * 86_400
    static let largest = 200_000

    private let directory: URL
    private let transport: any HTTPTransport
    private let now: @Sendable () -> Date

    public init(directory: URL, transport: any HTTPTransport, now: @escaping @Sendable () -> Date = Date.init) {
        self.directory = directory
        self.transport = transport
        self.now = now
    }

    /// Nil when there is none. That is remembered too; a failed request is not.
    public func icon(_ domain: String) async -> Data? {
        guard SenderDomain.of("a@" + domain) == domain else { return nil }
        let file = directory.appendingPathComponent(domain)
        if let saved = try? Data(contentsOf: file),
           let written = try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date,
           now().timeIntervalSince(written) < Self.life {
            return saved.isEmpty ? nil : saved
        }
        guard let url = URL(string: "https://icons.duckduckgo.com/ip3/\(domain).ico"),
              let response = try? await transport.send(HTTPRequest(method: "GET", url: url)),
              response.status == 200 || response.status == 404 else { return nil }
        let data = response.status == 200 && response.body.count <= Self.largest ? response.body : Data()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        try? data.write(to: file, options: .atomic)
        return data.isEmpty ? nil : data
    }
}

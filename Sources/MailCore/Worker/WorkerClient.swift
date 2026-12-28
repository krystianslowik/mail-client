import Foundation

public enum WorkerError: Error, Equatable {
    case unauthorized
    /// The worker has no token for this account.
    case unknownAccount
    case http(Int)
}

public struct WorkerClient: Sendable {
    let base: URL
    let secret: String
    let transport: any HTTPTransport

    /// Plain HTTP would put the secret on the network, so it is allowed only to this machine.
    public init?(address: String, secret: String, transport: any HTTPTransport) {
        guard let url = URL(string: address.trimmingCharacters(in: .whitespaces)), let host = url.host,
              url.scheme == "https" || (url.scheme == "http" && ["127.0.0.1", "localhost"].contains(host)),
              !secret.isEmpty else { return nil }
        base = url
        self.secret = secret
        self.transport = transport
    }

    private func call(_ method: String, _ path: String, body: Data? = nil) async throws -> HTTPResponse {
        var request = HTTPRequest(method: method, url: base.appendingPathComponent(path),
                                  headers: ["Authorization": "Bearer \(secret)", "Content-Type": "application/json"],
                                  body: body)
        request.timeout = 10
        let response = try await transport.send(request)
        switch response.status {
        case 200, 404: return response
        case 401: throw WorkerError.unauthorized
        case 422: throw WorkerError.unknownAccount
        default: throw WorkerError.http(response.status)
        }
    }

    private func status(_ response: HTTPResponse) throws -> WorkerStatus {
        guard response.status == 200 else { throw WorkerError.http(response.status) }
        return try JSONDecoder().decode(WorkerStatus.self, from: response.body)
    }

    public func put(_ job: WorkerJob) async throws -> WorkerStatus {
        try status(try await call("PUT", "jobs/\(job.id)", body: try JSONEncoder().encode(job)))
    }

    /// Nil when the worker has never heard of it.
    public func get(_ id: String) async throws -> WorkerStatus? {
        let response = try await call("GET", "jobs/\(id)")
        return response.status == 404 ? nil : try status(response)
    }

    public func cancel(_ id: String) async throws -> WorkerStatus {
        try status(try await call("DELETE", "jobs/\(id)"))
    }

    /// The accounts the worker can act for.
    public func health() async throws -> [String] {
        struct Health: Decodable { var accounts: [String] }
        let response = try await call("GET", "health")
        guard response.status == 200 else { throw WorkerError.http(response.status) }
        return try JSONDecoder().decode(Health.self, from: response.body).accounts
    }
}

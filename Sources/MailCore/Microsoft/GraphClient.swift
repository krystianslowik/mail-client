import Foundation

/// At most four requests of one mailbox run at a time, which is Outlook's limit. A batch runs four
/// of its own, so it takes every place. First come, first served.
private actor GraphGate {
    private var free = 4
    private var waiting: [(cost: Int, turn: CheckedContinuation<Void, Never>)] = []

    func enter(_ cost: Int) async {
        if waiting.isEmpty && free >= cost {
            free -= cost
            return
        }
        await withCheckedContinuation { waiting.append((cost, $0)) }
    }

    func leave(_ cost: Int) {
        free += cost
        while let next = waiting.first, next.cost <= free {
            free -= next.cost
            waiting.removeFirst().turn.resume()
        }
    }
}

/// Microsoft Graph over HTTP: token, immutable ids, throttling (the throttled request waits), and
/// which addresses may be followed.
struct GraphClient: Sendable {
    static let base = "https://graph.microsoft.com/v1.0"
    /// The hosts an upload session may point to. It gets no token.
    static let uploadHosts: Set<String> = ["outlook.office.com", "outlook.office365.com", "outlook.live.com"]

    let transport: any HTTPTransport
    let tokens: any AccessTokenProvider
    let sleep: @Sendable (Double) async throws -> Void
    private let gate = GraphGate()

    init(transport: any HTTPTransport, tokens: any AccessTokenProvider,
         sleep: @escaping @Sendable (Double) async throws -> Void) {
        self.transport = transport
        self.tokens = tokens
        self.sleep = sleep
    }

    static func allowed(_ address: String, hosts: Set<String>) -> URL? {
        guard let url = URL(string: address), url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(), hosts.contains(host),
              url.user == nil, url.password == nil, url.port == nil || url.port == 443 else { return nil }
        return url
    }

    /// One path segment.
    static func segment(_ id: String) -> String {
        id.addingPercentEncoding(withAllowedCharacters: .formValue) ?? ""
    }

    static func query(_ items: [(String, String)]) -> String {
        items.isEmpty ? "" : "?" + formEncode(items)
    }

    static func prefer(_ pageSize: Int?) -> String {
        "IdType=\"ImmutableId\"" + (pageSize.map { ", odata.maxpagesize=\($0)" } ?? "")
    }

    func get<T: Decodable & Sendable>(_ address: String, pageSize: Int? = nil) async throws -> T {
        try JSONDecoder().decode(T.self, from: try await perform("GET", address, pageSize: pageSize))
    }

    func send<T: Decodable & Sendable>(_ method: String, _ address: String, json: Any) async throws -> T {
        let body = try JSONSerialization.data(withJSONObject: json)
        return try JSONDecoder().decode(T.self, from: try await perform(method, address, body: body))
    }

    /// `address` is a path under v1.0, or a whole link the server gave, which must be Graph's own.
    /// `repeatable: false` is for calls that must not run twice: only a rate limit is retried.
    @discardableResult
    func perform(_ method: String, _ address: String, body: Data? = nil, contentType: String = "application/json",
                 pageSize: Int? = nil, repeatable: Bool = true) async throws -> Data {
        let whole = address.hasPrefix("/") ? Self.base + address : address
        guard let url = Self.allowed(whole, hosts: ["graph.microsoft.com"]) else {
            throw ProviderError.badRequest("link outside Microsoft Graph")
        }
        var attempt = 0
        var refreshed = false
        while true {
            var headers = ["Authorization": "Bearer \(try await tokens.accessToken())", "Prefer": Self.prefer(pageSize)]
            if body != nil { headers["Content-Type"] = contentType }
            var request = HTTPRequest(method: method, url: url, headers: headers, body: body)
            if (body?.count ?? 0) > 1_000_000 { request.timeout = 180 }
            let cost = address == "/$batch" ? 4 : 1
            await gate.enter(cost)
            let response: HTTPResponse
            do {
                response = try await transport.send(request)
                await gate.leave(cost)
            } catch {
                await gate.leave(cost)
                throw error
            }
            let text = String(decoding: response.body.prefix(2000), as: UTF8.self)
            // An expired delta state comes as one of several 4xx.
            let lower = text.lowercased()
            if (400..<500).contains(response.status), response.status != 429,
               lower.contains("syncstate") || lower.contains("resyncrequired") {
                throw ProviderError.historyExpired
            }
            switch response.status {
            case 200..<300:
                return response.body
            case 401 where !refreshed:
                refreshed = true
                await tokens.invalidate()
            case 404:
                throw ProviderError.notFound
            case 410:
                throw ProviderError.historyExpired
            case 400, 413:
                throw ProviderError.badRequest(text)
            case 429, 500, 502, 503, 504:
                attempt += 1
                guard attempt <= 6, repeatable || response.status == 429 else {
                    throw ProviderError.http(response.status, text)
                }
                try await wait(response.headers["retry-after"], attempt: attempt)
            default:
                throw ProviderError.http(response.status, text)
            }
        }
    }

    func wait(_ advised: String?, attempt: Int) async throws {
        let seconds = advised.flatMap(Double.init).map { min(max($0, 0), 300) }
        try await sleep(seconds ?? min(pow(2, Double(attempt - 1)), 32) + Double.random(in: 0..<1))
    }

    /// GETs in batches of twenty. The result is in the order of `paths`; nil means the server said
    /// 404. Any other failure throws, so that nothing is taken for gone that is not.
    func batch<T: Decodable & Sendable>(_ paths: [String]) async throws -> [T?] {
        var results = [T?](repeating: nil, count: paths.count)
        var start = 0
        while start < paths.count {
            var open = Array(start..<min(start + 20, paths.count))
            var attempt = 0
            while !open.isEmpty {
                let requests = open.map {
                    ["id": String($0), "method": "GET", "url": paths[$0], "headers": ["Prefer": Self.prefer(nil)]] as [String: Any]
                }
                let reply: GraphBatch<T> = try await send("POST", "/$batch", json: ["requests": requests])
                var again: [Int] = []
                var advised: Double?
                var answered: Set<Int> = []
                for item in reply.responses {
                    guard let index = Int(item.id), open.contains(index) else { continue }
                    answered.insert(index)
                    switch item.status {
                    case 200: results[index] = item.body
                    case 404: break
                    case 429, 500, 502, 503, 504:
                        again.append(index)
                        let header = item.headers?.first { $0.key.lowercased() == "retry-after" }?.value
                        if let seconds = header.flatMap(Double.init) { advised = max(advised ?? 0, seconds) }
                    default:
                        throw ProviderError.http(item.status, "batch")
                    }
                }
                guard answered.count == open.count else { throw ProviderError.http(500, "incomplete batch") }
                open = again.sorted()
                if !open.isEmpty {
                    attempt += 1
                    guard attempt <= 6 else { throw ProviderError.http(429, "batch") }
                    try await wait(advised.map { String($0) }, attempt: attempt)
                }
            }
            start += 20
        }
        return results
    }
}

import Foundation
#if canImport(Glibc)
import Glibc
#else
import Darwin
#endif

/// A small HTTP server on the loopback address: one request per connection.
public final class LocalServer: @unchecked Sendable {
    public struct Failure: Error, Sendable { public let what: String }

    public let port: Int
    private let fd: Int32
    private let lock = NSLock()
    private var stopped = false
    public typealias Handler = @Sendable (_ method: String, _ path: String, _ headers: [String: String],
                                          _ body: Data) async -> HTTPResponse
    private let handler: @Sendable (Int) -> Handler
    private let queue = DispatchQueue(label: "mail-client.agent", attributes: .concurrent)
    /// Bounds how many connections are served at once.
    private let slots = DispatchSemaphore(value: 8)

    static let headerLimit = 16_384, bodyLimit = 2_000_000

    /// The agent's server, on this Mac only. `port` 0 takes a free one.
    public convenience init(port: Int, service: @escaping @Sendable (_ port: Int) -> MCPService) throws {
        try self.init(port: port, host: "127.0.0.1") { port in
            { method, path, headers, body in
                await service(port).respond(method: method, path: path, headers: headers, body: body)
            }
        }
    }

    public convenience init(port: Int, host: String, handle: @escaping Handler) throws {
        try self.init(port: port, host: host) { _ in handle }
    }

    private init(port: Int, host: String, handler: @escaping @Sendable (Int) -> Handler) throws {
        #if canImport(Glibc)
        let socket = Glibc.socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        #else
        let socket = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        #endif
        guard socket >= 0 else { throw Failure(what: "socket") }
        var on: Int32 = 1
        setsockopt(socket, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(UInt16(port).bigEndian)
        address.sin_addr.s_addr = inet_addr(host)
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let ready = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(socket, $0, length) == 0 && listen(socket, 16) == 0 && getsockname(socket, $0, &length) == 0
            }
        }
        guard ready else {
            close(socket)
            throw Failure(what: "port \(port)")
        }
        fd = socket
        self.port = Int(UInt16(bigEndian: address.sin_port))
        self.handler = handler
        let thread = Thread { [weak self] in
            while true {
                let client = accept(socket, nil, nil)
                if client < 0 {
                    if errno == EINTR || errno == ECONNABORTED { continue }
                    return
                }
                guard let self else {
                    close(client)
                    return
                }
                self.slots.wait()
                self.queue.async { self.serve(client) }
            }
        }
        thread.start()
    }

    deinit { stop() }

    /// Safe to call twice: a number closed again may by then be someone else's descriptor.
    public func stop() {
        lock.lock()
        defer { lock.unlock() }
        if stopped { return }
        stopped = true
        // Wakes the accept call; closing alone does not on every system.
        shutdown(fd, Int32(SHUT_RDWR))
        close(fd)
    }

    private func serve(_ client: Int32) {
        var limit = timeval(tv_sec: 10, tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(client, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        #if !canImport(Glibc)
        // A client that hangs up must not end the app.
        var on: Int32 = 1
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        #endif
        guard let request = Self.read(client) else {
            finish(client, HTTPResponse(status: 400))
            return
        }
        let handle = handler(port)
        Task {
            let response = await handle(request.method, request.path, request.headers, request.body)
            self.queue.async { self.finish(client, response) }
        }
    }

    private func finish(_ client: Int32, _ response: HTTPResponse) {
        var head = "HTTP/1.1 \(response.status) -\r\nconnection: close\r\ncontent-length: \(response.body.count)\r\n"
        for (name, value) in response.headers { head += "\(name): \(value)\r\n" }
        var data = Data((head + "\r\n").utf8)
        data.append(response.body)
        data.withUnsafeBytes { bytes in
            var sent = 0
            while sent < bytes.count {
                #if canImport(Glibc)
                let count = send(client, bytes.baseAddress! + sent, bytes.count - sent, Int32(MSG_NOSIGNAL))
                #else
                let count = send(client, bytes.baseAddress! + sent, bytes.count - sent, 0)
                #endif
                if count <= 0 { break }
                sent += count
            }
        }
        shutdown(client, Int32(SHUT_WR))
        close(client)
        slots.signal()
    }

    private static func read(_ client: Int32) -> (method: String, path: String, headers: [String: String], body: Data)? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 8192)
        let deadline = Date().addingTimeInterval(20)
        func more() -> Bool {
            let count = recv(client, &buffer, buffer.count, 0)
            guard count > 0, Date() < deadline else { return false }
            data.append(contentsOf: buffer[0..<count])
            return true
        }
        let blank = Data("\r\n\r\n".utf8)
        while data.range(of: blank) == nil {
            guard data.count < headerLimit, more() else { return nil }
        }
        guard let end = data.range(of: blank) else { return nil }
        var lines = String(decoding: data[data.startIndex..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let first = lines.removeFirst().split(separator: " ")
        guard first.count == 3 else { return nil }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { return nil }
            let name = line[..<colon].lowercased()
            // Two hosts or two lengths mean two readings of one request.
            if headers[name] != nil && ["host", "content-length", "authorization", "origin"].contains(name) { return nil }
            headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        guard headers["transfer-encoding"] == nil else { return nil }
        let length = headers["content-length"].map { Int($0) ?? -1 } ?? 0
        guard length >= 0, length <= bodyLimit else { return nil }
        let start = end.upperBound - data.startIndex
        while data.count - start < length {
            guard more() else { return nil }
        }
        let body = Data(data.dropFirst(start).prefix(length))
        return (String(first[0]), String(first[1].prefix { $0 != "?" }), headers, body)
    }
}

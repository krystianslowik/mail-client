import Foundation
#if canImport(Glibc)
import Glibc
#else
import Darwin
#endif

/// One-shot HTTP listener on 127.0.0.1 for the OAuth redirect.
public final class LoopbackListener: @unchecked Sendable {
    public struct Failure: Error { public let message: String }
    private let descriptor: Int32
    public let port: UInt16

    public var redirectURI: String { "http://127.0.0.1:\(port)/callback" }

    public init() throws {
        #if canImport(Glibc)
        let fd = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        #else
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        #endif
        guard fd >= 0 else { throw Failure(message: "socket") }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        address.sin_port = 0
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, length) == 0 && listen(fd, 4) == 0 && getsockname(fd, $0, &length) == 0
            }
        }
        guard bound else {
            close(fd)
            throw Failure(message: "bind")
        }
        descriptor = fd
        port = UInt16(bigEndian: address.sin_port)
    }

    deinit { close(descriptor) }

    /// Blocks until the browser calls /callback. Other requests get 404.
    public func waitForRedirect(done: String, timeout: TimeInterval = 300) throws -> [String: String] {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            try Task.checkCancellation()
            var ready = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            if poll(&ready, 1, 500) <= 0 { continue }
            let client = accept(descriptor, nil, nil)
            if client < 0 { continue }
            defer { close(client) }
            var patience = timeval(tv_sec: 5, tv_usec: 0)
            setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &patience, socklen_t(MemoryLayout<timeval>.size))
            var buffer = [UInt8](repeating: 0, count: 8192)
            let count = recv(client, &buffer, buffer.count, 0)
            guard count > 0 else { continue }
            let line = String(decoding: buffer[0..<count], as: UTF8.self).prefix { $0 != "\r" && $0 != "\n" }
            let parts = line.split(separator: " ")
            guard parts.count >= 2, parts[0] == "GET", parts[1].hasPrefix("/callback?"),
                  let items = URLComponents(string: "http://127.0.0.1" + parts[1])?.queryItems else {
                reply(client, "404 Not Found", "")
                continue
            }
            reply(client, "200 OK", done)
            return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        }
        throw Failure(message: "timed out waiting for the browser")
    }

    private func reply(_ client: Int32, _ status: String, _ body: String) {
        let response = "HTTP/1.1 \(status)\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
        _ = response.withCString { send(client, $0, strlen($0), 0) }
    }
}

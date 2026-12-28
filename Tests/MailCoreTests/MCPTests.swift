import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Glibc)
import Glibc
#else
import Darwin
#endif
import Testing
@testable import MailCore

private func server() throws -> LocalServer {
    try LocalServer(port: 0) { port in
        MCPService(port: port, token: "t0ken", tools: [AgentTool(name: "echo", about: "", schema: #"{"type":"object"}"#)]) {
            _, arguments in AgentResult(String(decoding: arguments, as: UTF8.self))
        }
    }
}

/// Writes the pieces one after another and returns what came back.
private func raw(_ port: Int, _ pieces: [String]) -> String {
    #if canImport(Glibc)
    let fd = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
    #else
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    #endif
    defer { close(fd) }
    var address = sockaddr_in()
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = in_port_t(UInt16(port).bigEndian)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    let connected = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
    }
    guard connected == 0 else { return "" }
    for piece in pieces {
        _ = piece.withCString { send(fd, $0, strlen($0), 0) }
        usleep(20_000)
    }
    var data = Data(), buffer = [UInt8](repeating: 0, count: 4096)
    while true {
        let count = recv(fd, &buffer, buffer.count, 0)
        if count <= 0 { break }
        data.append(contentsOf: buffer[0..<count])
    }
    return String(decoding: data, as: UTF8.self)
}

private func request(_ port: Int, _ body: String, method: String = "POST", host: String? = nil,
                     origin: String? = nil, token: String = "t0ken") -> String {
    var head = "\(method) /mcp HTTP/1.1\r\nHost: \(host ?? "127.0.0.1:\(port)")\r\nAuthorization: Bearer \(token)\r\n"
    if let origin { head += "Origin: \(origin)\r\n" }
    return head + "Content-Length: \(body.utf8.count)\r\n\r\n" + body
}

@Suite(.serialized) struct MCPTests {
    private let initialize = #"{"jsonrpc":"2.0","id":"a","method":"initialize","params":{"protocolVersion":"2025-06-18"}}"#

    @Test func theHandshakeSurvivesABodyInPieces() throws {
        let s = try server()
        defer { s.stop() }
        let whole = request(s.port, initialize)
        let half = whole.index(whole.startIndex, offsetBy: whole.count - 30)
        let answer = raw(s.port, [String(whole[..<half]), String(whole[half...])])
        #expect(answer.hasPrefix("HTTP/1.1 200"))
        #expect(answer.contains(#""protocolVersion":"2025-06-18""#) && answer.contains(#""id":"a""#))
    }

    @Test func onlyThisMacWithTheTokenGetsIn() throws {
        let s = try server()
        defer { s.stop() }
        func status(_ text: String) -> String { String(raw(s.port, [text]).prefix(12)) }
        #expect(status(request(s.port, initialize, host: "evil.example:\(s.port)")) == "HTTP/1.1 403")
        #expect(status(request(s.port, initialize, origin: "https://evil.example")) == "HTTP/1.1 403")
        #expect(status(request(s.port, initialize, token: "t0keN")) == "HTTP/1.1 401")
        #expect(status(request(s.port, "", method: "GET")) == "HTTP/1.1 405")
        #expect(status("POST /mcp HTTP/1.1\r\nHost: a\r\nHost: b\r\n\r\n") == "HTTP/1.1 400")
        #expect(status("POST /mcp HTTP/1.1\r\nContent-Length: 999999999\r\n\r\n") == "HTTP/1.1 400")
        #expect(status(request(s.port, #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)) == "HTTP/1.1 202")
    }

    @Test func toolsAreListedAndCalled() throws {
        let s = try server()
        defer { s.stop() }
        func ask(_ body: String) -> String { raw(s.port, [request(s.port, body)]) }
        #expect(ask(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#).contains(#""name":"echo""#))
        let called = ask(#"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"echo","arguments":{"x":1}}}"#)
        #expect(called.contains(#"{\"x\":1}"#) && called.contains(#""isError":false"#))
        #expect(ask(#"{"jsonrpc":"2.0","id":3,"method":"server/discover"}"#).contains("-32601"))
        #expect(ask(#"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"send"}}"#).contains("-32602"))
    }
}

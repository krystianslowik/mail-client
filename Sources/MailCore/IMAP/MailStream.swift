import Foundation
import NIOCore
import NIOPosix
import NIOSSL

/// Why a mail connection failed. Server text is kept short and without control characters.
public enum MailWireError: Error, Equatable, CustomStringConvertible, LocalizedError {
    case closed
    case timedOut
    /// The connection could not be made or TLS failed, certificate checks included.
    case tls(String)
    case connect(String)
    case protocolError(String)

    public var errorDescription: String? { description }

    public var description: String {
        switch self {
        case .closed: "The server closed the connection"
        case .timedOut: "The server did not answer in time"
        case .tls(let reason): "Secure connection failed: \(reason)"
        case .connect(let reason): "Could not connect: \(reason)"
        case .protocolError(let reason): "Unexpected answer: \(reason)"
        }
    }
}

/// Bytes to and from one server.
public protocol MailStream: AnyObject, Sendable {
    /// The next bytes that arrive, never empty.
    func receive() async throws -> [UInt8]
    func send(_ bytes: [UInt8]) async throws
    /// Turns the connection into TLS. The certificate and the name are checked.
    func startTLS() async throws
    func close()
}

/// Opens a connection. With `.tls` it is encrypted from the first byte.
public typealias MailDial = @Sendable (ServerSettings.Endpoint) async throws -> any MailStream

/// Extra trust for tests against a server with its own authority. Never read from settings.
public struct MailTrust: Sendable {
    var rootsFile: String?
    public init(rootsFile: String? = nil) { self.rootsFile = rootsFile }

    public static let system = MailTrust()
}

/// TCP with TLS through SwiftNIO. Certificates are always verified, names included.
public enum NIOMail {
    public static func dial(_ trust: MailTrust = .system) -> MailDial {
        { endpoint in
            var configuration = TLSConfiguration.makeClientConfiguration()
            configuration.minimumTLSVersion = .tlsv12
            if let file = trust.rootsFile { configuration.trustRoots = .file(file) }
            let context = try NIOSSLContext(configuration: configuration)
            let inbox = Inbox()
            let host = endpoint.host, implicit = endpoint.security == .tls
            let channel: any Channel
            do {
                channel = try await ClientBootstrap(group: MultiThreadedEventLoopGroup.singleton)
                    .connectTimeout(.seconds(20))
                    .channelInitializer { channel in
                        channel.eventLoop.makeCompletedFuture {
                            let pipeline = channel.pipeline.syncOperations
                            if implicit { try pipeline.addHandler(NIOConnection.tlsHandler(context, host)) }
                            try pipeline.addHandler(inbox)
                        }
                    }
                    .connect(host: host, port: endpoint.port).get()
            } catch {
                throw MailWireError.connect("\(host):\(endpoint.port) \(error)")
            }
            return NIOConnection(channel: channel, inbox: inbox, context: context, host: host)
        }
    }
}

private final class NIOConnection: MailStream {
    private let channel: any Channel
    private let inbox: Inbox
    private let context: NIOSSLContext
    private let host: String

    init(channel: any Channel, inbox: Inbox, context: NIOSSLContext, host: String) {
        self.channel = channel
        self.inbox = inbox
        self.context = context
        self.host = host
    }

    deinit { channel.close(promise: nil) }

    static func tlsHandler(_ context: NIOSSLContext, _ host: String) throws -> NIOSSLClientHandler {
        // An address is not a server name; NIOSSL then checks the certificate against the address.
        var address4 = in_addr(), address6 = in6_addr()
        let numeric = inet_pton(AF_INET, host, &address4) == 1 || inet_pton(AF_INET6, host, &address6) == 1
        return try NIOSSLClientHandler(context: context, serverHostname: numeric ? nil : host)
    }

    func receive() async throws -> [UInt8] {
        let promise = channel.eventLoop.makePromise(of: [UInt8].self)
        let inbox = inbox, channel = channel
        channel.eventLoop.execute { inbox.next(promise, channel: channel) }
        return try await withTaskCancellationHandler {
            try await promise.futureResult.get()
        } onCancel: {
            channel.close(promise: nil)
        }
    }

    func send(_ bytes: [UInt8]) async throws {
        do {
            try await channel.writeAndFlush(channel.allocator.buffer(bytes: bytes)).get()
        } catch let error as NIOSSLError {
            throw MailWireError.tls("\(error)")
        } catch {
            throw MailWireError.closed
        }
    }

    func startTLS() async throws {
        let channel = channel, context = context, host = host, inbox = inbox
        try await channel.eventLoop.submit {
            // Whatever is already here came in the clear and must not be read as protected.
            guard inbox.isUntouched else { throw MailWireError.tls("unexpected data before TLS") }
            try channel.pipeline.syncOperations.addHandler(Self.tlsHandler(context, host), position: .first)
        }.get()
    }

    func close() { channel.close(promise: nil) }
}

/// Holds what arrived until it is asked for. All of it runs on the channel's event loop.
private final class Inbox: ChannelInboundHandler, @unchecked Sendable {
    typealias InboundIn = ByteBuffer

    private var chunks: [[UInt8]] = []
    private var held = 0
    private var waiting: EventLoopPromise<[UInt8]>?
    private var timer: Scheduled<Void>?
    private var failure: MailWireError?

    /// More than any one answer may hold: a server that pushes this much unasked is cut off.
    private static let limit = 128 << 20
    private static let patience = TimeAmount.seconds(90)

    var isUntouched: Bool { chunks.isEmpty && failure == nil }

    func next(_ promise: EventLoopPromise<[UInt8]>, channel: any Channel) {
        if !chunks.isEmpty {
            let chunk = chunks.removeFirst()
            held -= chunk.count
            return promise.succeed(chunk)
        }
        if let failure { return promise.fail(failure) }
        if !channel.isActive { return promise.fail(MailWireError.closed) }
        if let waiting { waiting.fail(MailWireError.closed) }
        waiting = promise
        timer = channel.eventLoop.scheduleTask(in: Self.patience) { [weak self] in
            self?.end(.timedOut)
            channel.close(promise: nil)
        }
    }

    private func take() -> EventLoopPromise<[UInt8]>? {
        timer?.cancel()
        timer = nil
        defer { waiting = nil }
        return waiting
    }

    private func end(_ error: MailWireError) {
        failure = failure ?? error
        take()?.fail(failure!)
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        var buffer = unwrapInboundIn(data)
        guard let bytes = buffer.readBytes(length: buffer.readableBytes), !bytes.isEmpty else { return }
        if let promise = take() { return promise.succeed(bytes) }
        held += bytes.count
        guard held <= Self.limit else {
            end(.protocolError("too much data"))
            return context.close(promise: nil)
        }
        chunks.append(bytes)
    }

    func errorCaught(context: ChannelHandlerContext, error: any Error) {
        // A server that drops the line without a TLS goodbye is just gone.
        if let ssl = error as? NIOSSLError, case .uncleanShutdown = ssl { end(.closed) }
        else if error is NIOSSLError || error is BoringSSLError || error is NIOSSLExtraError { end(.tls("\(error)")) }
        else { end(.closed) }
        context.close(promise: nil)
    }

    func channelInactive(context: ChannelHandlerContext) {
        end(.closed)
        context.fireChannelInactive()
    }
}

/// Lines and counted blocks from a stream, with a ceiling on each.
struct MailReader {
    let stream: any MailStream
    private var buffer: [UInt8] = []
    private var start = 0

    init(_ stream: any MailStream) { self.stream = stream }

    var isEmpty: Bool { start >= buffer.count }

    private mutating func fill() async throws {
        if start > 0 {
            buffer.removeFirst(start)
            start = 0
        }
        buffer += try await stream.receive()
    }

    /// Without the line ending.
    mutating func line(limit: Int) async throws -> [UInt8] {
        var scanned = 0
        while true {
            if let end = buffer[(start + scanned)...].firstIndex(of: 10) {
                guard end - start <= limit else { throw MailWireError.protocolError("line too long") }
                var line = Array(buffer[start..<end])
                if line.last == 13 { line.removeLast() }
                start = end + 1
                return line
            }
            scanned = buffer.count - start
            guard scanned <= limit else { throw MailWireError.protocolError("line too long") }
            try await fill()
        }
    }

    mutating func bytes(_ count: Int) async throws -> [UInt8] {
        var result: [UInt8] = []
        result.reserveCapacity(count)
        while result.count < count {
            if isEmpty { try await fill() }
            let taken = min(count - result.count, buffer.count - start)
            result += buffer[start..<(start + taken)]
            start += taken
        }
        return result
    }
}

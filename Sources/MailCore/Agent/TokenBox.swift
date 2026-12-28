import Foundation

/// The server's token, replaceable while it listens.
public final class TokenBox: @unchecked Sendable {
    private let lock = NSLock()
    private var token: String
    public init(_ token: String) { self.token = token }
    public var value: String {
        get { lock.lock(); defer { lock.unlock() }; return token }
        set { lock.lock(); defer { lock.unlock() }; token = newValue }
    }
}

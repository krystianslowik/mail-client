import Foundation
#if canImport(Security)
import Security
#endif

/// Refresh tokens, one per account.
public protocol TokenStore: Sendable {
    func refreshToken(_ accountID: String) throws -> String?
    func save(_ token: String, for accountID: String) throws
    func delete(_ accountID: String) throws
}

public final class MemoryTokenStore: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [String: String] = [:]
    public init() {}
    public func refreshToken(_ accountID: String) -> String? { lock.withLock { tokens[accountID] } }
    public func save(_ token: String, for accountID: String) { lock.withLock { tokens[accountID] = token } }
    public func delete(_ accountID: String) { lock.withLock { tokens[accountID] = nil } }
}

#if canImport(Security)
public struct KeychainTokenStore: TokenStore {
    public struct Failure: Error { public let status: OSStatus }
    let service: String
    public init(service: String = "dev.slowik.mail-client") { self.service = service }

    private func query(_ accountID: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: accountID]
    }

    public func refreshToken(_ accountID: String) throws -> String? {
        var request = query(accountID)
        request[kSecReturnData] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw Failure(status: status) }
        return String(decoding: data, as: UTF8.self)
    }

    public func save(_ token: String, for accountID: String) throws {
        let data = Data(token.utf8)
        var status = SecItemUpdate(query(accountID) as CFDictionary, [kSecValueData: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = query(accountID)
            item[kSecValueData] = data
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    public func delete(_ accountID: String) throws {
        let status = SecItemDelete(query(accountID) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure(status: status) }
    }
}
#endif

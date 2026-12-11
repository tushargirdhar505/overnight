import Foundation
import Security

/// Somewhere to keep one secret string.
public protocol SecretStore: Sendable {
    func read() throws -> String?
    func write(_ secret: String) throws
    func delete() throws
}

/// A generic password in the login keychain. That keychain is a file on this Mac, locked by
/// the login password, and never synced to iCloud. (The iCloud-capable keychain needs a paid
/// developer entitlement.) Other apps reading the item get a macOS prompt.
public struct KeychainStore: SecretStore {
    public struct Failure: Error, Equatable {
        public let status: OSStatus
    }

    public let service: String
    public let account: String

    public init(service: String, account: String) {
        self.service = service
        self.account = account
    }

    private var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
    }

    public func read() throws -> String? {
        var q = query
        q[kSecReturnData] = true
        q[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw Failure(status: status) }
        return String(data: data, encoding: .utf8)
    }

    public func write(_ secret: String) throws {
        try delete()
        var q = query
        q[kSecValueData] = Data(secret.utf8)
        q[kSecAttrLabel] = "Overnight: Telegram bot token"
        let status = SecItemAdd(q as CFDictionary, nil)
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    public func delete() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure(status: status) }
    }
}

import Foundation
import Security

/// What stays on this device after a sign-in. One Keychain item, readable
/// after the first unlock, never synced and never in a backup to another
/// device (stage 10, 2026-11-29: each device signs in on its own).
public struct StoredGoogle: Codable, Equatable, Sendable {
    /// The account's address; the main calendar's name when none was found.
    public var account: String
    /// nil after Google ended the sign-in: the name stays for "Sign In Again".
    public var refreshToken: String?
    /// The Secure Enclave key handle when the token is bound to this device.
    public var deviceKey: Data?
    /// What the sign-in check found: true bound, false not bound, nil unknown.
    public var dpopBound: Bool?
    public var lastCheck: Date?

    public init(account: String, refreshToken: String?, deviceKey: Data? = nil, dpopBound: Bool? = nil,
                lastCheck: Date? = nil) {
        self.account = account
        self.refreshToken = refreshToken
        self.deviceKey = deviceKey
        self.dpopBound = dpopBound
        self.lastCheck = lastCheck
    }
}

// The token never shows in a printout of this value.
extension StoredGoogle: CustomStringConvertible, CustomDebugStringConvertible {
    public var description: String {
        "StoredGoogle(token: \(refreshToken == nil ? "none" : "hidden"), key: \(deviceKey == nil ? "none" : "hidden"))"
    }
    public var debugDescription: String { description }
}

public protocol GoogleVault: Sendable {
    func read() throws -> StoredGoogle?
    func write(_ stored: StoredGoogle) throws
    func delete() throws
}

/// The Keychain item. On the Mac it goes to the data protection keychain,
/// the same kind as on iPhone, so the accessibility rule applies there too.
public struct KeychainVault: GoogleVault {
    let service: String
    let account: String

    public init(service: String = "de.ahodge.holds.google", account: String = "primary") {
        self.service = service
        self.account = account
    }

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecUseDataProtectionKeychain as String: true,
            kSecAttrSynchronizable as String: false,
        ]
    }

    public func read() throws -> StoredGoogle? {
        var search = query
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(search as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw GoogleError.keychain(status: status) }
        // An item Holds can't read back is treated as no sign-in.
        return try? JSONDecoder().decode(StoredGoogle.self, from: data)
    }

    public func write(_ stored: StoredGoogle) throws {
        let data = try JSONEncoder().encode(stored)
        let change: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = SecItemUpdate(query as CFDictionary, change as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw GoogleError.keychain(status: status) }
        var item = query
        item.merge(change) { _, new in new }
        let added = SecItemAdd(item as CFDictionary, nil)
        guard added == errSecSuccess else { throw GoogleError.keychain(status: added) }
    }

    public func delete() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw GoogleError.keychain(status: status) }
    }
}

/// For the tests.
public final class MemoryVault: GoogleVault, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: StoredGoogle?
    public private(set) var writes = 0

    public init(_ stored: StoredGoogle? = nil) { self.stored = stored }

    public func read() throws -> StoredGoogle? { lock.withLock { stored } }
    public func write(_ stored: StoredGoogle) throws {
        lock.withLock {
            self.stored = stored
            writes += 1
        }
    }
    public func delete() throws { lock.withLock { stored = nil } }
}

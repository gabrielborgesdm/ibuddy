public import Foundation
public import IBuddyCore
internal import Security

/// The real Keychain, shared between the app and its extensions through an access group.
public struct SystemKeychain: KeychainAccess {
    private let accessGroup: String?
    private let usesDataProtection: Bool
    private let items: any SecurityItems

    /// Creates a Keychain client.
    ///
    /// - Parameters:
    ///   - accessGroup: The Keychain access group shared by the app and its extensions, or
    ///     `nil` for the app's default group.
    ///   - usesDataProtection: Whether to use the data protection Keychain, which the app does. A command-line
    ///     tool that isn't signed with entitlements passes `false` to use the login Keychain.
    public init(accessGroup: String? = nil, usesDataProtection: Bool = true) {
        self.init(accessGroup: accessGroup, usesDataProtection: usesDataProtection, items: SystemSecurityItems())
    }

    /// Creates a Keychain client over `items`, which a test replaces to see the queries.
    init(accessGroup: String? = nil, usesDataProtection: Bool = true, items: any SecurityItems) {
        self.accessGroup = accessGroup
        self.usesDataProtection = usesDataProtection
        self.items = items
    }

    public func read(service: String, account: String) throws -> Data? {
        var query = baseQuery(service: service, account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = items.copyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess: return result as? Data
        case errSecItemNotFound: return nil
        default: throw KeychainError(status: status)
        }
    }

    public func write(_ data: Data?, service: String, account: String) throws {
        let query = baseQuery(service: service, account: account)
        guard let data else {
            let status = items.delete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else {
                throw KeychainError(status: status)
            }
            return
        }
        let update = [kSecValueData as String: data]
        var status = items.update(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var attributes = query
            attributes[kSecValueData as String] = data
            attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = items.add(attributes as CFDictionary)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    private func baseQuery(service: String, account: String) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        if usesDataProtection { query[kSecUseDataProtectionKeychain as String] = true }
        if let accessGroup { query[kSecAttrAccessGroup as String] = accessGroup }
        return query
    }
}

/// A Keychain call failed.
public struct KeychainError: Error, Sendable, Hashable {
    /// The `OSStatus` the Security framework returned.
    public let status: Int32

    init(status: OSStatus) { self.status = status }
}

/// The Security framework's item calls, so a test can see what the Keychain is asked.
protocol SecurityItems: Sendable {
    func copyMatching(_ query: CFDictionary, _ result: inout CFTypeRef?) -> OSStatus
    func update(_ query: CFDictionary, _ attributes: CFDictionary) -> OSStatus
    func add(_ attributes: CFDictionary) -> OSStatus
    func delete(_ query: CFDictionary) -> OSStatus
}

/// The real calls.
struct SystemSecurityItems: SecurityItems {
    func copyMatching(_ query: CFDictionary, _ result: inout CFTypeRef?) -> OSStatus {
        SecItemCopyMatching(query, &result)
    }
    func update(_ query: CFDictionary, _ attributes: CFDictionary) -> OSStatus { SecItemUpdate(query, attributes) }
    func add(_ attributes: CFDictionary) -> OSStatus { SecItemAdd(attributes, nil) }
    func delete(_ query: CFDictionary) -> OSStatus { SecItemDelete(query) }
}

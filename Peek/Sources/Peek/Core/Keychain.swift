// Small secrets that must be readable without Touch ID (alerts have to work while the Peek
// session is closed): the Telegram bot token and the key encrypting the attempts journal.
// The item's access list is bound to Peek's code signature.

import Foundation
import Security

enum Keychain {
    private static let service = "dev.peek.app"

    static func data(_ account: String) -> Data? { read(account).data }

    /// `status` tells "no such item" (errSecItemNotFound) apart from "not allowed to read it".
    static func read(_ account: String) -> (data: Data?, status: OSStatus) {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: account, kSecReturnData as String: true]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        return (status == errSecSuccess ? result as? Data : nil, status)
    }

    @discardableResult
    static func set(_ data: Data?, for account: String) -> Bool {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: account]
        guard let data else { return SecItemDelete(query as CFDictionary) == errSecSuccess }
        let update = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status != errSecItemNotFound { return status == errSecSuccess }
        return SecItemAdd(query.merging(update) { _, new in new } as CFDictionary, nil) == errSecSuccess
    }
}

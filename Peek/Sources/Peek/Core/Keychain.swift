// Only used to move secrets saved by v0.8 out of the login Keychain (see SecretStore). macOS
// may ask for the password one last time while this reads them.

import Foundation
import Security

enum Keychain {
    private static let service = "dev.peek.app"

    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    /// Asks only whether the item is there — never shows a prompt.
    static func contains(_ account: String) -> Bool {
        SecItemCopyMatching(query(account) as CFDictionary, nil) == errSecSuccess
    }

    /// Returns the item and removes it from the Keychain. Nil if absent or access was refused.
    static func take(_ account: String) -> Data? {
        var result: CFTypeRef?
        var read = query(account)
        read[kSecReturnData as String] = true
        guard SecItemCopyMatching(read as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        SecItemDelete(query(account) as CFDictionary)
        return data
    }
}

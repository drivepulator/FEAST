import Foundation
import Security

/// Your Gemini API key, in the iPhone's Keychain: on this phone only, not in backups, never in the app's files.
enum KeyStore {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.shon.feast.gemini",
        kSecAttrAccount as String: "api-key"
    ]

    static var key: String? {
        var q = query
        q[kSecReturnData as String] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data,
              let s = String(data: d, encoding: .utf8), !s.isEmpty else { return nil }
        return s
    }

    /// False when the Keychain refuses.
    @discardableResult
    static func save(_ key: String) -> Bool {
        delete()
        var q = query
        q[kSecValueData as String] = Data(key.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    static func delete() { SecItemDelete(query as CFDictionary) }
}

/// Whether photo meals can be used: a key is saved and you've agreed to what is sent.
enum PhotoMealAccess {
    static let agreedKey = "feast.photomeals.agreed"
    static var agreed: Bool { UserDefaults.standard.bool(forKey: agreedKey) }
    static var isReady: Bool { agreed && KeyStore.key != nil }

    static func remove() {
        KeyStore.delete()
        UserDefaults.standard.removeObject(forKey: agreedKey)
    }
}

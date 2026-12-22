import Foundation
import Security

enum DSHKeychain {
    private static let service = DSHConfig.keychainService

    @discardableResult
    static func set(_ value: String, for account: String) -> Bool {
        guard let data = value.data(using: .utf8) else { return false }
        remove(account: account)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    }

    static func get(_ account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func remove(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}

enum DSHAuthStore {
    static func loadServerURL() -> URL {
        if let value = DSHKeychain.get(DSHConfig.serverURLKey),
           let url = DSHConfig.normalizedServerURL(from: value) {
            return url
        }
        return DSHConfig.defaultServerURL
    }

    static func loadToken() -> String? {
        guard let token = DSHKeychain.get(DSHConfig.tokenKey), !token.isEmpty else { return nil }
        if let expiryText = DSHKeychain.get(DSHConfig.tokenExpiryKey), let expiry = Double(expiryText), expiry < Date().timeIntervalSince1970 * 1000 {
            return nil
        }
        return token
    }

    static func save(serverURL: URL, token: String, expiresAt: Double? = nil) {
        DSHKeychain.set(serverURL.absoluteString, for: DSHConfig.serverURLKey)
        DSHKeychain.set(token, for: DSHConfig.tokenKey)
        if let expiresAt { DSHKeychain.set(String(expiresAt), for: DSHConfig.tokenExpiryKey) } else { DSHKeychain.remove(account: DSHConfig.tokenExpiryKey) }
    }

    static func clear() {
        DSHKeychain.remove(account: DSHConfig.serverURLKey)
        DSHKeychain.remove(account: DSHConfig.tokenKey)
        DSHKeychain.remove(account: DSHConfig.tokenExpiryKey)
    }
}

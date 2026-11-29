import Foundation
import LocalAuthentication
import Security

enum Keychain {
    static let service = "com.ryanahmed.Regalia"

    @discardableResult
    static func save(_ value: String, for account: String, service: String = service) -> Bool {
        guard let data = value.data(using: .utf8) else { return false }
        let authenticationContext = LAContext()
        authenticationContext.interactionNotAllowed = true
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: service,
                                   kSecAttrAccount as String: account,
                                   kSecUseAuthenticationContext as String: authenticationContext]
        let deleteStatus = SecItemDelete(base as CFDictionary)
        guard deleteStatus == errSecSuccess || deleteStatus == errSecItemNotFound else { return false }
        var item = base
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    static func read(_ account: String, service: String = service) -> String? {
        let authenticationContext = LAContext()
        // A locked/protected item behaves as unavailable instead of prompting
        // for the macOS login password while the Search panel is being rendered.
        authenticationContext.interactionNotAllowed = true
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account,
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne,
                                    kSecUseAuthenticationContext as String: authenticationContext]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func delete(_ account: String, service: String = service) -> Bool {
        let authenticationContext = LAContext()
        authenticationContext.interactionNotAllowed = true
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account,
                                    kSecUseAuthenticationContext as String: authenticationContext]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}

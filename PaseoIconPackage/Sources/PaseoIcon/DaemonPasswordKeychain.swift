import Foundation
import PaseoIconCore
import Security

enum DaemonPasswordKeychain {
    // Include the connection address and TLS setting so a registry edit cannot
    // send a saved password to a different endpoint.
    static func account(hostId: String, webBaseURL: String) -> String {
        "\(hostId.count):\(hostId)\(webBaseURL)"
    }

    static func password(for account: String) throws -> String? {
        var query = item(for: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        try check(status)
        guard let data = value as? Data, let password = String(data: data, encoding: .utf8) else {
            throw KeychainError(status: errSecDecode)
        }
        return password
    }

    static func save(_ password: String, for account: String) throws {
        let query = item(for: account)
        let attributes = [kSecValueData as String: Data(password.utf8)]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            try check(SecItemAdd(query.merging(attributes) { _, value in value } as CFDictionary, nil))
        } else {
            try check(status)
        }
    }

    static func remove(for account: String) throws {
        let status = SecItemDelete(item(for: account) as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }

    private static func item(for account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "Paseo Icon daemon password",
            kSecAttrAccount as String: account,
        ]
    }

    private static func check(_ status: OSStatus) throws {
        if status != errSecSuccess { throw KeychainError(status: status) }
    }

    private struct KeychainError: MessageError {
        let status: OSStatus

        var message: String {
            SecCopyErrorMessageString(status, nil) as String? ?? L10n.format("Keychain error (%@)", status)
        }
    }
}

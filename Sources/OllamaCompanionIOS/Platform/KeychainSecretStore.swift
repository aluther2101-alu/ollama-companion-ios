#if canImport(Security)
import Foundation
import OllamaCompanionCore
import Security

public enum KeychainStoreError: LocalizedError {
    case unexpectedStatus(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .unexpectedStatus(let status):
            return "iOS-Keychain-Zugriff fehlgeschlagen (OSStatus \(status))."
        }
    }
}

/// Hardware-geschützte Speicherung von API-Keys und Basic-Auth-Passwörtern in der iOS Keychain
/// (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly` – kein iCloud-Sync, kein unverschlüsseltes Backup).
public final class KeychainSecretStore: SecretStoreProtocol, @unchecked Sendable {
    private let serviceName: String

    public init(serviceName: String = "de.localai.ollamacompanion.ios.profiles") {
        self.serviceName = serviceName
    }

    public func readSecret(forProfileId profileId: String) -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: profileId,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess,
              let data = item as? Data,
              let decoded = String(data: data, encoding: .utf8) else {
            return ""
        }
        return decoded
    }

    public func writeSecret(_ secret: String, forProfileId profileId: String) throws {
        if secret.isEmpty {
            deleteSecret(forProfileId: profileId)
            return
        }

        let secretData = Data(secret.utf8)
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: profileId
        ]

        let existingStatus = SecItemCopyMatching(baseQuery as CFDictionary, nil)
        if existingStatus == errSecSuccess {
            let attributesToUpdate: [String: Any] = [
                kSecValueData as String: secretData,
                kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            ]
            let updateStatus = SecItemUpdate(baseQuery as CFDictionary, attributesToUpdate as CFDictionary)
            guard updateStatus == errSecSuccess else {
                throw KeychainStoreError.unexpectedStatus(updateStatus)
            }
        } else {
            var addQuery = baseQuery
            addQuery[kSecValueData as String] = secretData
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            addQuery[kSecAttrSynchronizable as String] = kCFBooleanFalse
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw KeychainStoreError.unexpectedStatus(addStatus)
            }
        }
    }

    public func deleteSecret(forProfileId profileId: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: profileId
        ]
        SecItemDelete(query as CFDictionary)
    }
}
#endif

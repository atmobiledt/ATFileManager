// GPL-3.0-or-later. Stores unlocked 3105 package content keys in iOS Keychain.
import Foundation
import Security

enum AT3105ContentKeyStore {
    private static let service = "com.atmobiledt.ATFileManager.patch-content-keys"

    static func store(_ key: Data, packageID: UUID) throws {
        guard key.count == 32 else { throw AT3105PatchProjectError.invalidPackage }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: packageID.uuidString
        ]
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData as String] = key
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw AT3105PatchProjectError.invalidPackage }
    }

    static func load(packageID: UUID) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: packageID.uuidString,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    static func delete(packageID: UUID) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: packageID.uuidString
        ]
        SecItemDelete(query as CFDictionary)
    }
}

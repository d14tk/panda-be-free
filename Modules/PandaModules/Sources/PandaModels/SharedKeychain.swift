import Foundation
import Security

/// Small key-value store in a keychain group shared by app and widgets.
/// Replaces the App Group on installs signed without one, e.g. by Sideloadly with a free Apple ID.
enum SharedKeychain {
    private static let service = "com.pandabefree.shared"

    /// Default group of this process, read from an item that was added without naming one.
    /// Signed with a team wildcard, it is literally "TEAMID.*" for app and widgets alike;
    /// any other name below the team prefix is rejected.
    private static let accessGroup: String? = {
        let probe: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "com.pandabefree.probe",
            kSecAttrAccount: "probe",
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlock,
            kSecReturnAttributes: true,
        ]
        var result: CFTypeRef?
        var status = SecItemCopyMatching(probe as CFDictionary, &result)
        if status == errSecItemNotFound {
            status = SecItemAdd(probe as CFDictionary, &result)
        }
        guard status == errSecSuccess,
              let attributes = result as? [String: Any],
              let group = attributes[kSecAttrAccessGroup as String] as? String else { return nil }
        return group
    }()

    private static func query(_ key: String) -> [CFString: Any]? {
        guard let accessGroup else { return nil }
        return [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: key,
            kSecAttrAccessGroup: accessGroup,
        ]
    }

    static func data(forKey key: String) -> Data? {
        guard var query = query(key) else { return nil }
        query[kSecReturnData] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    static func set(_ data: Data?, forKey key: String) {
        guard var query = query(key) else { return }
        guard let data else {
            SecItemDelete(query as CFDictionary)
            return
        }
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData: data] as CFDictionary)
        if status == errSecItemNotFound {
            query[kSecValueData] = data
            // Widgets also refresh while the device is locked
            query[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
            SecItemAdd(query as CFDictionary, nil)
        }
    }
}

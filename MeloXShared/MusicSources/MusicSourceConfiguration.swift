import Foundation
import Security

enum MusicSourceConfiguration {
    private static func query(_ package: MusicSourcePackage) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "MeloX") + ".music-source",
         kSecAttrAccount as String: package.digest]
    }

    static func read(_ package: MusicSourcePackage) throws -> [String: String] {
        var request = query(package)
        request[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return [:] }
        guard status == errSecSuccess, let data = item as? Data else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
        return try JSONDecoder().decode([String: String].self, from: data)
    }

    static func save(_ values: [String: String], for package: MusicSourcePackage) throws {
        let request = query(package)
        var status: OSStatus
        if values.isEmpty {
            status = SecItemDelete(request as CFDictionary)
            if status == errSecItemNotFound { return }
        } else {
            let data = try JSONEncoder().encode(values)
            status = SecItemUpdate(request as CFDictionary, [kSecValueData: data] as CFDictionary)
            if status == errSecItemNotFound {
                var addition = request
                addition[kSecValueData as String] = data
                addition[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
                status = SecItemAdd(addition as CFDictionary, nil)
            }
        }
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
}

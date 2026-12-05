import Foundation
import Security

enum MusicSourceConfiguration {
    private enum Scope { case configuration, session }

    private static func query(_ package: MusicSourcePackage, _ scope: Scope) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "MeloX") + ".music-source",
         kSecAttrAccount as String: scope == .configuration ? package.digest : package.digest + ".session"]
    }

    struct Session: Codable {
        var authenticated = false
        var storage: [String: String] = [:]
    }

    static func session(for package: MusicSourcePackage) throws -> Session {
        guard let data = try readData(package, scope: .session) else { return Session() }
        return try JSONDecoder().decode(Session.self, from: data)
    }

    static func saveSession(_ session: Session?, for package: MusicSourcePackage) throws {
        try writeData(session.map { try JSONEncoder().encode($0) }, for: package, scope: .session)
    }

    static func read(_ package: MusicSourcePackage) throws -> [String: String] {
        guard let data = try readData(package, scope: .configuration) else { return [:] }
        return try JSONDecoder().decode([String: String].self, from: data)
    }

    private static func readData(_ package: MusicSourcePackage, scope: Scope) throws -> Data? {
        var request = query(package, scope)
        request[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
        return data
    }

    static func save(_ values: [String: String], for package: MusicSourcePackage) throws {
        try writeData(values.isEmpty ? nil : JSONEncoder().encode(values), for: package, scope: .configuration)
    }

    private static func writeData(_ data: Data?, for package: MusicSourcePackage, scope: Scope) throws {
        let request = query(package, scope)
        var status: OSStatus
        if let data {
            status = SecItemUpdate(request as CFDictionary, [kSecValueData: data] as CFDictionary)
            if status == errSecItemNotFound {
                var addition = request
                addition[kSecValueData as String] = data
                addition[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
                status = SecItemAdd(addition as CFDictionary, nil)
            }
        } else {
            status = SecItemDelete(request as CFDictionary)
            if status == errSecItemNotFound { return }
        }
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
}

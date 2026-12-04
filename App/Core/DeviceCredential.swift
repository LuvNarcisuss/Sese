import CryptoKit
import Foundation
import Security

struct DeviceCredential {
    let password: String

    var email: String {
        let digest = SHA256.hash(data: Data(password.utf8))
        let alias = digest.prefix(24).map { String(format: "%02x", $0) }.joined()
        return "\(alias)@device.citycommunity.invalid"
    }

    private static var item: [String: Any] {
        var service = "\(Bundle.main.bundleIdentifier ?? "com.sese.citycommunit").device-sign-in"
#if DEBUG && targetEnvironment(simulator) && SESE_LIVE_AUTH_ACCEPTANCE
        service = AcceptanceStorage.service(service)
#endif
        return [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: "device-credential"]
    }

#if DEBUG && targetEnvironment(simulator) && SESE_LIVE_AUTH_ACCEPTANCE
    static func installStagedAcceptanceCredential() throws {
        guard let scope = AcceptanceStorage.scope else { return }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("SeseLiveLegacy-" + scope + ".json")
        let data: Data
        do { data = try Data(contentsOf: file) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return }
        let seed = try JSONDecoder().decode(AcceptanceStorage.LegacySeed.self, from: data)
        guard seed.installationID.uuidString.lowercased() == scope, let bytes = seed.bytes,
              try storedInstallation(keyName: "installation-id", initial: scope) == scope else {
            throw CommunityError.credentialStorage
        }
        var key = item
        key[kSecValueData as String] = bytes
        key[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(key as CFDictionary, nil)
        guard status == errSecSuccess || status == errSecDuplicateItem,
              try existing()?.password == seed.deviceSeedHex else { throw CommunityError.credentialStorage }
        try FileManager.default.removeItem(at: file)
    }
#endif

    static func existing() throws -> Self? {
        var query = item
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let lookup = SecItemCopyMatching(query as CFDictionary, &value)
        if lookup == errSecSuccess {
            guard let data = value as? Data, data.count == 32 else { throw CommunityError.credentialStorage }
            return credential(from: data)
        }
        guard lookup == errSecItemNotFound else { throw CommunityError.credentialStorage }
        return nil
    }

    static func installationID() throws -> String {
        try storedInstallation(keyName: "installation-id")
    }

    static func installationID(for account: UUID) throws -> String {
        try storedInstallation(keyName: "installation-id." + account.uuidString.lowercased())
    }

    static func preserveLegacyInstallation(for account: UUID) throws {
        let previous = try installationID()
        _ = try storedInstallation(keyName: "installation-id." + account.uuidString.lowercased(), initial: previous)
    }

    private static func storedInstallation(keyName: String, initial: String? = nil) throws -> String {
        var key = item
        key[kSecAttrAccount as String] = keyName
        var query = key
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        func read() throws -> String? {
            var value: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &value)
            if status == errSecItemNotFound { return nil }
            guard status == errSecSuccess, let data = value as? Data,
                  let text = String(data: data, encoding: .utf8), UUID(uuidString: text) != nil else {
                throw CommunityError.credentialStorage
            }
            return text
        }
        if let existing = try read() { return existing }
        let id = initial ?? UUID().uuidString.lowercased()
        key[kSecValueData as String] = Data(id.utf8)
        key[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(key as CFDictionary, nil)
        guard status == errSecSuccess || status == errSecDuplicateItem,
              let stored = try read(), status == errSecDuplicateItem || id == stored else {
            throw CommunityError.credentialStorage
        }
        return stored
    }

    static func remove() {
        SecItemDelete(item as CFDictionary)
    }

    private static func credential(from data: Data) -> Self {
        DeviceCredential(password: data.map { String(format: "%02x", $0) }.joined())
    }
}

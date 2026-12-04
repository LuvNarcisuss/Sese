import Foundation
import Security

enum CommunityOrderRecoveryKey {
    private struct Order: Codable, Equatable {
        let id: UUID
        let member: UUID
        let reference: String
        let product: String
        let quantity: Int
        let installation: String
        let edition: String
        let contract: String
        let created: Date

        init(_ intent: WalletIntent) throws {
            guard intent.supportsSupplierDirect, let reference = intent.reference,
                  !reference.isEmpty else { throw WalletError.invalidLedger }
            id = intent.id
            member = intent.member
            self.reference = reference
            product = intent.product
            quantity = intent.quantity
            installation = intent.installation
            edition = intent.edition
            contract = intent.contract
            created = intent.created
        }

        var submittedIntent: WalletIntent {
            var intent = WalletIntent(id: id, member: member, source: .order, reference: reference,
                                      product: product, installation: installation, edition: edition, legacy: false)
            intent.contract = contract
            intent.quantity = quantity
            intent.supplierDirect = true
            intent.receiptCheckout = true
            intent.checkoutEnvironment = "Apple"
            intent.created = created
            intent.stage = .submitted
            return intent
        }
    }

    private static func item(_ id: UUID) -> [String: Any] {
        var service = "im.seex.sao2.community-order-recovery"
#if DEBUG && targetEnvironment(simulator) && SESE_LIVE_AUTH_ACCEPTANCE
        service = AcceptanceStorage.service(service)
#endif
        return [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: id.uuidString.lowercased()]
    }

    private static func read(_ id: UUID) throws -> Order? {
        var query = item(id)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = value as? Data,
              let order = try? JSONDecoder().decode(Order.self, from: data),
              order.id == id else { throw WalletError.invalidLedger }
        return order
    }

    // Store the original order before charging, so a redelivered payment can recover after reinstall.
    static func save(_ intent: WalletIntent) throws {
        let order = try Order(intent)
        var attributes = item(intent.id)
        attributes[kSecValueData as String] = try JSONEncoder().encode(order)
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(attributes as CFDictionary, nil)
        if status == errSecDuplicateItem, try read(intent.id) == order { return }
        guard status == errSecSuccess else { throw WalletError.invalidLedger }
    }

    static func load(_ id: UUID, for member: UUID) throws -> WalletIntent? {
        guard let order = try read(id) else { return nil }
        guard order.member == member else { throw WalletError.accountChanged }
        let intent = order.submittedIntent
        guard intent.supportsSupplierDirect else { throw WalletError.invalidLedger }
        return intent
    }

    static func remove(_ id: UUID) {
        SecItemDelete(item(id) as CFDictionary)
    }
}

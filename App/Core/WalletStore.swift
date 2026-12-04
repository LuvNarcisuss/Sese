import CoreFoundation
import CryptoKit
import Foundation

enum WalletJSON {
    static func isTrue(_ value: Any?) -> Bool {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return false }
        return number.boolValue
    }
    static func integer(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              ["c", "s", "i", "l", "q", "C", "S", "I", "L", "Q"].contains(String(cString: number.objCType)) else { return nil }
        return Int(number.stringValue)
    }
}

enum WalletFiles {
    static func directory() throws -> URL {
        let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
#if DEBUG && targetEnvironment(simulator) && SESE_LIVE_AUTH_ACCEPTANCE
        if let scope = AcceptanceStorage.scope {
            return root.appendingPathComponent("SeseLiveAuth/" + scope + "/Wallet", isDirectory: true)
        }
#endif
        return root.appendingPathComponent("CityCommunity/Wallet", isDirectory: true)
    }
}

protocol WalletStored: Codable { init() }

struct WalletStore<State: WalletStored> {
    let name: String
    private struct Snapshot: Codable {
        let schema: Int
        let generation: Int
        let bytes: Data
        let digest: Data
    }

    private func latest() throws -> (generation: Int, state: State) {
        let folder = try WalletFiles.directory()
        var found = false
        var best: (Int, State)?
        for suffix in [".current", ".backup"] {
            let bytes: Data
            do { bytes = try Data(contentsOf: folder.appendingPathComponent(name + suffix)) }
            catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError { continue }
            found = true
            guard let snapshot = try? JSONDecoder().decode(Snapshot.self, from: bytes), snapshot.schema == 1,
                  snapshot.generation > 0, Data(SHA256.hash(data: snapshot.bytes)) == snapshot.digest,
                  let state = try? JSONDecoder().decode(State.self, from: snapshot.bytes) else { continue }
            if best == nil || snapshot.generation > best!.0 { best = (snapshot.generation, state) }
        }
        if let best { return best }
        guard !found else { throw WalletError.invalidLedger }
        return (0, State())
    }

    func read() throws -> State { try latest().state }

    func update(_ edit: (inout State) throws -> Void) throws {
        var (generation, state) = try latest()
        try edit(&state)
        let bytes = try JSONEncoder().encode(state)
        generation += 1
        let snapshot = Snapshot(schema: 1, generation: generation, bytes: bytes, digest: Data(SHA256.hash(data: bytes)))
        let encoded = try JSONEncoder().encode(snapshot)
        let folder = try WalletFiles.directory()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for suffix in [".backup", ".current"] {
            var file = folder.appendingPathComponent(name + suffix)
            try encoded.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try file.setResourceValues(values)
        }
    }
}

enum WalletSpend: Codable {
    case build(BuiltDistrict)
    case unlock(String)
    var kind: String { if case .build = self { return "build" }; return "unlock" }
    var id: String {
        switch self {
        case .build(let district): return district.id.uuidString.lowercased()
        case .unlock(let id): return id
        }
    }
    var key: String { kind + "/" + id }
}

struct CloudWallet: WalletStored {
    var migrated = false
    var balance: Int?
    var balanceUpdatedAt: Date?
    var purchases: [WalletPurchase] = []
    var testDeliveries: Set<UUID>?
    var unlocks: [String: DistrictUnlock] = [:]
    var districts: [BuiltDistrict] = []
    var pending: [String: WalletSpend] = [:]
}

enum WalletSource: String, Codable { case local = "districtWallet", order = "communityOrder" }

enum SandboxCheckoutNotice: String, Codable, Error {
    case receiptRecorded
    case earlierOrder
    case supplierConfirmed

    var message: String? {
        switch self {
        case .receiptRecorded: return SandboxQueueReceipt.status
        case .earlierOrder: return "Apple verified a test purchase for an earlier order."
        case .supplierConfirmed: return nil
        }
    }
}
enum WalletStage: String, Codable { case prepared, submitted, deferred, paid, confirmed, finishing, completed, failed }

struct WalletIntent: Codable {
    static let currentContract = "im.seex.sao2/32948410/diamond-settlement/community-wallet-confirm-order"
    static let supplierDirectContract = "im.seex.sao2/32948410/supplier-direct/community-wallet-confirm-order"

    static func newSupplierDirectID() -> UUID {
        // A restored StoreKit payment can identify its original delivery route without the app container.
        var bytes = UUID().uuid
        bytes.6 = (bytes.6 & 0x0f) | 0x80
        return UUID(uuid: bytes)
    }

    static func isSupplierDirectID(_ id: UUID) -> Bool {
        id.uuid.6 >> 4 == 8 && id.uuid.8 & 0xc0 == 0x80
    }
    let id: UUID
    let member: UUID
    let source: WalletSource
    let reference: String?
    let product: String
    let installation: String
    let edition: String
    let legacy: Bool
    var localTest: Bool?
    var quantity = 1
    var contract = currentContract
    var matchesCurrentContract: Bool {
        if Self.isSupplierDirectID(id) || supplierDirect == true || contract == Self.supplierDirectContract {
            return supportsSupplierDirect || (hasSupplierOrderIdentity && localTest == true &&
                testCheckoutOnly == true && checkoutEnvironment == "Xcode")
        }
        return contract == Self.currentContract || contract == "com.sese.citycommunit/32948410/diamond-settlement/community-wallet-confirm-order"
    }
    var supplierDirect: Bool?
    var supplierDelivered: Bool?
    private var hasSupplierOrderIdentity: Bool {
        supplierDirect == true && contract == Self.supplierDirectContract && Self.isSupplierDirectID(id) &&
            source == .order && reference?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false &&
            !legacy && quantity == 1 && receiptCheckout == true
    }
    var supportsSupplierDirect: Bool {
        hasSupplierOrderIdentity && localTest != true && testCheckoutOnly != true && checkoutEnvironment == "Apple"
    }
    var isDeliveredSupplierOrder: Bool {
        supportsSupplierDirect && supplierDelivered == true && transaction?.isEmpty == false &&
            [.completed, .finishing].contains(stage)
    }
    var isDeliveredCommunityOrder: Bool {
        if isDeliveredSupplierOrder || isDeliveredSandboxOrder { return true }
        return source == .order && matchesCurrentContract && environment == "Production" &&
            localTest != true && transaction?.isEmpty == false && orderPacketFinalized == true &&
            [.completed, .finishing].contains(stage)
    }
    var externalTestOrderNeedsReview: Bool {
        source == .order && ["Sandbox", "Xcode"].contains(environment ?? "") &&
            (lastIssue == "test_order_review" || lastIssue == "test_recorded")
    }
    var isRecordedTestCheckout: Bool {
        source == .order && testCheckoutOnly == true && stage == .completed && transaction != nil &&
            ["Sandbox", "Xcode"].contains(environment ?? "") && acceptsEnvironment(environment ?? "") &&
            lastIssue == "test_checkout_complete"
    }
    var isRecordedSandboxPurchase: Bool {
        source == .local && environment == "Sandbox" && stage == .completed && transaction != nil &&
            lastIssue == "test_recorded" && (checkoutEnvironment == nil || acceptsEnvironment("Sandbox"))
    }
    func acceptsEnvironment(_ verified: String) -> Bool {
        if checkoutEnvironment == verified { return true }
        return receiptCheckout == true && checkoutEnvironment == "Apple" && ["Production", "Sandbox"].contains(verified)
    }
    var supportsSandboxFulfillment: Bool {
        supplierDirect != true && sandboxFulfillment == true && source == .order && reference?.isEmpty == false &&
            matchesCurrentContract && !legacy && localTest != true && testCheckoutOnly != true &&
            receiptCheckout == true && checkoutEnvironment == "Apple"
    }
    var isDeliveredSandboxOrder: Bool {
        supportsSandboxFulfillment && sandboxDelivered == true && environment == "Sandbox" &&
            transaction != nil && [.completed, .finishing].contains(stage)
    }
    var sandboxFulfillment: Bool?
    var sandboxDelivered: Bool?
    var checkoutEnvironment: String?
    var receiptCheckout: Bool?
    var testReceiptDigest: Data?
    // Set when checkout starts expressly as a store test with no supplier delivery.
    var testCheckoutOnly: Bool?
    var created = Date()
    var stage = WalletStage.prepared
    var transaction: String?
    var environment: String?
    var confirmedBalance: Int?
    var confirmedAt: Date?
    var orderSignature: String?
    var orderAppSignature: String?
    var orderPacketFinalized: Bool?
    var orderRefreshStarted: Bool?
    var orderReadyToFinish: Bool?
    var receipt: Data?
    var receiptBundleID: String?
    var evidenceVersion = 0
    var rejectedDigest: Data?
    var retryAfter: Date?
    var lastIssue: String?
    var sandboxNotice: SandboxCheckoutNotice?
}

struct WalletUnmatched: Codable {
    let transaction: String
    let environment: String?
    let product: String
    let observed: Date
}

struct SandboxQueueReceipt: Codable {
    let bundle: String
    let product: String
    let quantity: Int
    let purchaseDate: Date
    let digest: Data

    static let status = "Apple verified this test purchase. It was recorded without a diamond credit."
}

struct WalletJournal: WalletStored {
    var intents: [UUID: WalletIntent] = [:]
    var unmatched: [String: WalletUnmatched] = [:]
    // The signed sandbox record survives StoreKit queue removal, even after reinstall erased its original intent.
    var sandboxSignatures: [String: String]?
    var sandboxQueueReceipts: [String: SandboxQueueReceipt]?
    // Apple verified these receipts but has not identified their original reservation yet.
    var pendingSandboxReceipts: [String: Data]?
}

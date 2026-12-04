import Foundation

@main
struct CheckWalletReceipt {
    private static let bundle = "im.seex.sao2"
    private static let product = "test.pack"
    private static let transaction = "12345"

    private static func field(_ tag: UInt8, _ bytes: [UInt8]) -> [UInt8] {
        precondition(bytes.count <= 65_535)
        let length: [UInt8]
        switch bytes.count {
        case 0..<128: length = [UInt8(bytes.count)]
        case 128..<256: length = [0x81, UInt8(bytes.count)]
        default: length = [0x82, UInt8(bytes.count >> 8), UInt8(truncatingIfNeeded: bytes.count)]
        }
        return [tag] + length + bytes
    }

    private static func integer(_ value: Int) -> [UInt8] {
        let bytes = value < 128 ? [UInt8(value)] : [UInt8(value >> 8), UInt8(truncatingIfNeeded: value)]
        return field(2, bytes)
    }

    private static func text(_ value: String) -> [UInt8] { field(0x0c, Array(value.utf8)) }

    private static func attribute(_ type: Int, _ value: [UInt8]) -> [UInt8] {
        field(0x30, integer(type) + integer(1) + field(4, value))
    }

    private static func item(id: String = transaction, extra: [UInt8] = []) -> [UInt8] {
        let fields = attribute(1701, integer(1)) + attribute(1702, text(product)) + attribute(1703, text(id))
        return attribute(17, field(0x31, fields + extra))
    }

    private static func payload(_ items: [[UInt8]], extra: [UInt8] = []) -> [UInt8] {
        field(0x31, attribute(2, text(bundle)) + items.flatMap { $0 } + extra)
    }

    private static func envelope(_ payload: [UInt8], segmented: Bool = false) -> Data {
        let pkcs: [UInt8] = [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 7]
        let octets: [UInt8]
        if segmented {
            let split = payload.count / 2
            octets = [0x24, 0x80] + field(4, Array(payload[..<split])) + field(4, Array(payload[split...])) + [0, 0]
        } else {
            octets = field(4, payload)
        }
        let content = field(0x30, field(6, pkcs + [1]) + field(0xa0, octets))
        let unsigned = field(0x30, integer(1) + field(0x31, []) + content + field(0x31, []))
        return Data(field(0x30, field(6, pkcs + [2]) + field(0xa0, unsigned)))
    }

    @MainActor static func main() async throws {
        let payload = Self.payload([item(), item(id: "54321")])
        let receipt = envelope(payload)
        let arguments = CommandLine.arguments.dropFirst()
        if arguments.count == 2, arguments.first == "--write-payload", let path = arguments.last {
            try Data(payload).write(to: URL(fileURLWithPath: path))
            return
        }
        var count = 0
        func check(_ value: Bool, _ name: String) {
            precondition(value, name)
            count += 1
        }
        func matches(_ receipt: Data, id: String = transaction, sku: String = product, amount: Int = 1, app: String = bundle) -> Bool {
            WalletReceipt.matches(id, product: sku, quantity: amount, bundle: app, in: receipt)
        }
        check(matches(receipt), "Exact purchase")
        check(matches(envelope(payload, segmented: true)), "BER segmented payload")
        check(WalletReceipt.containsAny(["not-present", "54321"], in: receipt), "Historical purchase intersection")
        check(!WalletReceipt.containsAny([], in: receipt), "Empty historical ledger")
        check(!matches(receipt, id: "1234"), "Partial transaction ID")
        check(!matches(receipt, sku: "another.pack"), "Product mismatch")
        check(!matches(receipt, amount: 2), "Quantity mismatch")
        check(!matches(receipt, app: "another.app"), "Bundle mismatch")
        check(!matches(envelope(Self.payload([item(), item()]))), "Duplicate transaction")
        check(!matches(envelope(Self.payload([item(extra: attribute(1703, text(transaction)))]))), "Repeated transaction field")
        check(!matches(envelope(Self.payload([item(extra: attribute(1702, text(product)))]))), "Repeated product field")
        let emptyDate = attribute(1712, field(0x16, []))
        let cancelled = attribute(1712, field(0x16, Array("2026-01-02T03:04:05Z".utf8)))
        check(matches(envelope(Self.payload([item(extra: emptyDate)]))), "Empty App Store cancellation date")
        check(!matches(envelope(Self.payload([item(extra: cancelled)]))), "Cancelled transaction")
        check(!matches(envelope(Self.payload([item(extra: emptyDate + emptyDate)]))), "Repeated cancellation date")
        check(!matches(envelope(Self.payload([item(extra: emptyDate + cancelled)]))), "Conflicting cancellation dates")
        check(!matches(envelope(Self.payload([item(extra: attribute(1712, text("")))]))), "Wrong cancellation date type")
        check(!matches(envelope(Self.payload([item(extra: field(0x30, integer(1712)))]))), "Incomplete cancellation attribute")
        check(!matches(envelope(Self.payload([item()], extra: attribute(2, text(bundle))))), "Repeated bundle")
        check(!matches(receipt.dropLast()), "Truncated receipt")
        check(!matches(receipt + Data([0])), "Trailing bytes")
        check(!matches(Data(repeating: 0, count: 8_388_609)), "Oversized receipt")
        check(WalletStoreEnvironment.apple.accepts(previous: "Production"), "Resume a historical production intent")
        check(WalletStoreEnvironment.apple.accepts(previous: "Sandbox"), "Resume a historical sandbox intent")
        check(!WalletStoreEnvironment.apple.accepts(previous: "Xcode"), "Separate local testing from Apple")
        check(!WalletStoreEnvironment.xcode.accepts(previous: "Apple"), "Separate Apple from local testing")
        #if DEBUG && (targetEnvironment(simulator) || os(macOS))
        check(!WalletReceipt.isXcodeReceipt(for: bundle, in: receipt), "Unsigned payload cannot select local testing")
        check(!WalletReceipt.verifiedXcodePurchase(transaction, product: product, quantity: 1, bundle: bundle, in: receipt),
              "Unsigned payload cannot settle a local purchase")
        if !arguments.isEmpty {
            guard arguments.first == "--signer", arguments.count >= 3 else {
                fatalError("Use --signer <PKCS#1 public key file> <signed receipt files>")
            }
            let publicKey = try Data(contentsOf: URL(fileURLWithPath: arguments[arguments.startIndex + 1]))
            for path in arguments.dropFirst(2) {
                let signed = try Data(contentsOf: URL(fileURLWithPath: path))
                check(matches(signed), "Read the signed fixture")
                check(WalletReceipt.isSigned(by: publicKey, for: bundle, in: signed), "Verify the fixture signer")
                check(!WalletReceipt.isSigned(by: publicKey, for: "another.app", in: signed), "Reject a valid signature for another app")
                var edited = signed
                let sku = edited.range(of: Data(product.utf8))!
                edited[sku.lowerBound] ^= 1
                check(!WalletReceipt.isSigned(by: publicKey, for: bundle, in: edited), "Detect a changed signed purchase")
                check(!WalletReceipt.isXcodeReceipt(for: bundle, in: signed), "Reject the unrelated fixture key")
                check(!WalletReceipt.verifiedXcodePurchase(transaction, product: product, quantity: 1, bundle: bundle, in: signed),
                      "Reject a purchase from an unrelated fixture signer")
            }
        }
        #endif
        let retries = WalletReceiptRetries(delays: [0, 0])
        var reads = 0
        var available = false
        var deliveries = 0
        func checkDisk() {
            reads += 1
            if available { deliveries += 1 }
        }
        func drainTimers() async throws {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        retries.schedule(for: transaction, check: checkDisk)
        retries.schedule(for: transaction, check: checkDisk)
        try await drainTimers()
        check(reads == 1 && deliveries == 0, "Duplicate callbacks share a pending receipt check")
        available = true
        retries.schedule(for: transaction, check: checkDisk)
        try await drainTimers()
        check(reads == 2 && deliveries == 1, "A late file can be read by the next receipt check")
        retries.schedule(for: transaction, check: checkDisk)
        try await drainTimers()
        check(reads == 2, "Receipt checks expire after a bounded number of attempts")
        retries.schedule(for: "cancelled", check: checkDisk)
        retries.cancelPending(for: "cancelled")
        retries.schedule(for: "prior account", check: checkDisk)
        retries.retain([])
        try await drainTimers()
        check(reads == 2, "Finishing an order or switching accounts cancels its pending check")
        retries.schedule(for: transaction, check: checkDisk)
        try await drainTimers()
        check(reads == 3, "A new queue can check the transaction after an account change")
        print("\(count) StoreKit 1 receipt checks passed.")
    }
}

import Foundation
import CryptoKit
import Security

enum WalletStoreEnvironment: String {
    case apple = "Apple"
    case production = "Production"
    case sandbox = "Sandbox"
    case xcode = "Xcode"

    func accepts(previous: String) -> Bool {
        guard let previous = Self(rawValue: previous) else { return false }
        return self == previous || (self == .apple && (previous == .sandbox || previous == .production))
    }
}

@MainActor
final class WalletReceiptRetries {
    private let delays: [UInt64]
    private var attempts: [String: Int] = [:]
    private var pending: [String: Task<Void, Never>] = [:]

    init(delays: [UInt64] = [1, 3, 8, 20, 45, 90].map { $0 * 1_000_000_000 }) {
        self.delays = delays
    }

    func schedule(for transaction: String, check: @escaping @MainActor () -> Void) {
        let attempt = attempts[transaction, default: 0]
        guard pending[transaction] == nil, attempt < delays.count else { return }
        let delay = delays[attempt]
        attempts[transaction] = attempt + 1
        pending[transaction] = Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds: delay) } catch { return }
            guard let self, !Task.isCancelled else { return }
            pending[transaction] = nil
            check()
        }
    }

    func cancelPending(for transaction: String) {
        pending.removeValue(forKey: transaction)?.cancel()
    }

    func retain(_ transactions: Set<String>) {
        for transaction in Array(attempts.keys) where !transactions.contains(transaction) {
            cancelPending(for: transaction)
            attempts[transaction] = nil
        }
    }
}

/// Structural matching selects a receipt for the server. Only signature verification can authorize settlement.
enum WalletReceipt {
    private struct Field {
        let tag: UInt8
        let bytes: ArraySlice<UInt8>

        func children() -> [Field]? {
            var fields: [Field] = []
            var at = bytes.startIndex
            while at < bytes.endIndex {
                guard fields.count < 65_536, let field = Self.read(bytes, at: &at) else { return nil }
                fields.append(field)
            }
            return fields
        }

        static func read(_ input: ArraySlice<UInt8>, at index: inout Int, depth: Int = 0) -> Field? {
            guard depth < 16, index >= input.startIndex, input.endIndex - index >= 2 else { return nil }
            let tag = input[index]
            let size = input[index + 1]
            index += 2
            if size == 0x80 {
                // SignedData commonly uses BER containers with an end-of-contents marker.
                guard tag & 0x20 != 0 else { return nil }
                let begin = index
                while input.endIndex - index >= 2 {
                    if input[index] == 0, input[index + 1] == 0 {
                        let value = input[begin..<index]
                        index += 2
                        return Field(tag: tag, bytes: value)
                    }
                    guard Self.read(input, at: &index, depth: depth + 1) != nil else { return nil }
                }
                return nil
            }
            var length = Int(size)
            if size >= 128 {
                let width = Int(size & 127)
                guard (1...4).contains(width), input.endIndex - index >= width else { return nil }
                length = 0
                for _ in 0..<width { length = length * 256 + Int(input[index]); index += 1 }
            }
            guard input.endIndex - index >= length else { return nil }
            let contents = input[index..<(index + length)]
            index += length
            return Field(tag: tag, bytes: contents)
        }

        func octetContents(depth: Int = 0) -> ArraySlice<UInt8>? {
            if tag == 4 { return bytes }
            guard depth < 12, tag == 0x24, let segments = children() else { return nil }
            var joined: [UInt8] = []
            for segment in segments {
                guard let piece = segment.octetContents(depth: depth + 1) else { return nil }
                joined.append(contentsOf: piece)
            }
            return joined[...]
        }

        var integer: Int? {
            guard tag == 2, (1...4).contains(bytes.count), let first = bytes.first, first < 128 else { return nil }
            return bytes.reduce(0) { $0 * 256 + Int($1) }
        }

        func oid(_ identifier: [UInt8]) -> Bool {
            tag == 6 && bytes.elementsEqual(identifier)
        }

        func attribute(_ type: Int) -> Field? {
            guard tag == 0x30, let fields = children(), fields.count == 3, fields[0].integer == type,
                  fields[1].integer != nil, fields[2].tag == 4 else { return nil }
            return fields[2]
        }

        func single(_ tag: UInt8) -> Field? {
            guard let fields = children(), fields.count == 1, fields[0].tag == tag else { return nil }
            return fields[0]
        }
    }

    private static let pkcs: [UInt8] = [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01]

    private struct Envelope {
        let payload: ArraySlice<UInt8>
        let attributes: [Field]
        let signerInfos: Field

        func belongs(to bundle: String) -> Bool {
            !bundle.isEmpty && WalletReceipt.text(2, in: attributes) == bundle
        }
    }

    private static func envelope(_ receipt: Data) -> Envelope? {
        guard !receipt.isEmpty, receipt.count <= 8_388_608 else { return nil }
        let input = Array(receipt)[...]
        var at = input.startIndex
        guard let wrapper = Field.read(input, at: &at), at == input.endIndex, wrapper.tag == 0x30,
              let content = wrapper.children(), content.count == 2, content[0].oid(pkcs + [7, 2]), content[1].tag == 0xa0,
              let signed = content[1].single(0x30)?.children(), signed.count >= 4, signed[2].tag == 0x30,
              let signers = signed.last, signers.tag == 0x31,
              let capsule = signed[2].children(), capsule.count == 2, capsule[0].oid(pkcs + [7, 1]), capsule[1].tag == 0xa0,
              let segments = capsule[1].children(), segments.count == 1,
              let bytes = segments[0].octetContents(),
              let attributes = Field(tag: 4, bytes: bytes).single(0x31)?.children() else { return nil }
        return Envelope(payload: bytes, attributes: attributes, signerInfos: signers)
    }

    private static func value(_ type: Int, in attributes: [Field]) -> Field? {
        let matches = attributes.compactMap { $0.attribute(type) }
        guard matches.count == 1 else { return nil }
        return matches[0]
    }

    private static func text(_ type: Int, in attributes: [Field]) -> String? {
        guard let field = value(type, in: attributes)?.single(0x0c) else { return nil }
        return String(bytes: field.bytes, encoding: .utf8)
    }

    static func containsAny(_ transactions: Set<String>, in receipt: Data) -> Bool {
        guard !transactions.isEmpty, let receipt = envelope(receipt) else { return false }
        return receipt.attributes.contains { attribute in
            guard let item = attribute.attribute(17)?.single(0x31)?.children(),
                  let id = text(1703, in: item) else { return false }
            return transactions.contains(id)
        }
    }

    static func contains(_ transaction: String, in receipt: Data) -> Bool {
        containsAny([transaction], in: receipt)
    }

    private static func hasNoCancellationDate(_ attributes: [Field]) -> Bool {
        var found = false
        for attribute in attributes {
            var index = attribute.bytes.startIndex
            guard attribute.tag == 0x30,
                  let type = Field.read(attribute.bytes, at: &index)?.integer else { return false }
            guard type == 1712 else { continue }
            // App Store receipts may encode an absent cancellation date as an empty IA5String.
            guard !found, attribute.attribute(1712)?.single(0x16)?.bytes.isEmpty == true else { return false }
            found = true
        }
        return true
    }

    private static func matches(_ transaction: String, product: String, quantity: Int, bundle: String, envelope: Envelope) -> Bool {
        guard !transaction.isEmpty, !product.isEmpty, quantity > 0, envelope.belongs(to: bundle) else { return false }
        var found = false
        for attribute in envelope.attributes {
            guard let item = attribute.attribute(17)?.single(0x31)?.children() else { continue }
            let ids = item.compactMap { $0.attribute(1703) }
            guard ids.contains(where: { field in
                field.single(0x0c).map { String(bytes: $0.bytes, encoding: .utf8) == transaction } == true
            }) else { continue }
            guard !found, ids.count == 1, text(1702, in: item) == product,
                  value(1701, in: item)?.single(2)?.integer == quantity,
                  hasNoCancellationDate(item) else { return false }
            found = true
        }
        return found
    }

    static func matches(_ transaction: String, product: String, quantity: Int, bundle: String, in receipt: Data) -> Bool {
        guard let receipt = envelope(receipt) else { return false }
        return matches(transaction, product: product, quantity: quantity, bundle: bundle, envelope: receipt)
    }

    // PKCS#1 public key exported from Xcode's StoreKitTestCertificate.cer.
    // Local StoreKit testing uses this certificate instead of Apple's App Store chain.
    private static let xcodePublicKey = Data(base64Encoded: "MIIBCgKCAQEA23+QPCxzD9uXJkuTuwr4oSE+yGHZJMheH3U+2pPbMRqRgLm/5QzLPLsORGIm+gQptknnb+Ab5g1ozSVuw3YI9UoLrnp0PMSpC7PPYg/7tLz324ReKOtHDfHti6z1n7AJOKNue8smUAoa4YnRcnYLOUzLT27As1+3lbq5qF1KdKvvb0GlfgmNuj09zXBX2O3v1dp3yJMEHO8JiHhlzoHyjXLnBxpuJhL3MrENuziQawbE/A3llVDNkci6JfRYyYzhcdtKRfMtGZYDVoGmRO51d1tTz3isXbo+X1ArXCmM3cLXKhffIrTX5Hior6htp8HaaC1mzM8pC1As48L75l8SwQIDAQAB")!

    private enum Digest {
        case sha1, sha256

        init?(_ identifier: Field) {
            if identifier.oid([0x2b, 0x0e, 0x03, 0x02, 0x1a]) {
                self = .sha1
            } else if identifier.oid([0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x01]) {
                self = .sha256
            } else {
                return nil
            }
        }

        var signatureAlgorithm: SecKeyAlgorithm {
            self == .sha1 ? .rsaSignatureMessagePKCS1v15SHA1 : .rsaSignatureMessagePKCS1v15SHA256
        }

        func hash(_ payload: Data) -> Data {
            self == .sha1 ? Data(Insecure.SHA1.hash(data: payload)) : Data(SHA256.hash(data: payload))
        }
    }

    private static func signedAttribute(_ identifier: UInt8, in attributes: [Field], valueTag: UInt8) -> Field? {
        let values = attributes.compactMap { attribute -> Field? in
            guard attribute.tag == 0x30, let parts = attribute.children(), parts.count == 2,
                  parts[0].oid(pkcs + [9, identifier]), parts[1].tag == 0x31 else { return nil }
            return parts[1]
        }
        return values.count == 1 ? values[0].single(valueTag) : nil
    }

    private static func signedAttributesMessage(_ field: Field, payload: Data, digest: Digest) -> Data? {
        guard let attributes = field.children(),
              signedAttribute(3, in: attributes, valueTag: 6)?.oid(pkcs + [7, 1]) == true,
              let expected = signedAttribute(4, in: attributes, valueTag: 4),
              expected.bytes.elementsEqual(digest.hash(payload)) else { return nil }
        // RFC 5652 signs the DER SET OF tag, not the context-specific [0] tag in SignerInfo.
        var header: [UInt8] = [0x31]
        var length = field.bytes.count
        if length < 128 {
            header.append(UInt8(length))
        } else {
            var octets: [UInt8] = []
            while length > 0 {
                octets.append(UInt8(truncatingIfNeeded: length))
                length >>= 8
            }
            header.append(0x80 | UInt8(octets.count))
            header.append(contentsOf: octets.reversed())
        }
        var message = Data(header)
        message.append(contentsOf: field.bytes)
        return message
    }

    private static func signatureIsValid(_ receipt: Envelope, publicKey: Data) -> Bool {
        guard let fields = receipt.signerInfos.single(0x30)?.children(), fields.count >= 5,
              fields[2].tag == 0x30, let digestIdentifier = fields[2].children()?.first,
              let digest = Digest(digestIdentifier) else { return false }
        let hasSignedAttributes = fields[3].tag == 0xa0
        let signatureIndex = hasSignedAttributes ? 4 : 3
        guard fields.count > signatureIndex + 1, fields[signatureIndex].tag == 0x30,
              let rsa = fields[signatureIndex].children()?.first,
              rsa.oid(pkcs + [1, 1]) || rsa.oid(pkcs + [1, digest == .sha1 ? 5 : 11]),
              fields[signatureIndex + 1].tag == 4 else { return false }
        let attributes: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic]
        guard let key = SecKeyCreateWithData(publicKey as CFData, attributes as CFDictionary, nil) else { return false }
        let payload = Data(receipt.payload)
        let message: Data
        if hasSignedAttributes {
            guard let signed = signedAttributesMessage(fields[3], payload: payload, digest: digest) else { return false }
            message = signed
        } else {
            message = payload
        }
        return SecKeyVerifySignature(key, digest.signatureAlgorithm, message as CFData,
                                     Data(fields[signatureIndex + 1].bytes) as CFData, nil)
    }

    static func isSigned(by publicKey: Data, for bundle: String, in receipt: Data) -> Bool {
        guard let receipt = envelope(receipt) else { return false }
        return receipt.belongs(to: bundle) && signatureIsValid(receipt, publicKey: publicKey)
    }

    static func isXcodeReceipt(for bundle: String, in receipt: Data) -> Bool {
        isSigned(by: xcodePublicKey, for: bundle, in: receipt)
    }

#if DEBUG && (targetEnvironment(simulator) || os(macOS))
    static func verifiedXcodePurchase(_ transaction: String, product: String, quantity: Int, bundle: String, in receipt: Data) -> Bool {
        guard let receipt = envelope(receipt),
              matches(transaction, product: product, quantity: quantity, bundle: bundle, envelope: receipt) else { return false }
        return signatureIsValid(receipt, publicKey: xcodePublicKey)
    }
#endif
}

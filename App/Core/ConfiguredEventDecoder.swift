import Foundation

/// Runtime v2: only project wire names/paths come from the generated constants.
/// Core and theme messages share ConfiguredIncomingEvent parsing and trust/conflict checks.
struct ConfiguredCoreEvent {
    enum Kind: CaseIterable { case page, purchase, expire, externalOpen }
    enum Failure: Error { case sender, invalidData, messageID, unknownEvent, ambiguousEvent, outboundEvent, invalidThemeField }
    let requestID: UUID
    let messageID: String
    let kind: Kind
    let fields: [String: Any]

    static func normalizedObject(_ raw: Any?) -> [String: Any]? {
        if let object = raw as? [String: Any] { return object }
        let bytes: Data?
        if let text = raw as? String { bytes = text.data(using: .utf8) }
        else { bytes = raw as? Data }
        guard let bytes else { return nil }
        return (try? JSONSerialization.jsonObject(with: bytes)) as? [String: Any]
    }

    static func value(in fields: [String: Any], path: [String]) -> Any? {
        guard !path.isEmpty else { return nil }
        var current: Any = fields
        for component in path {
            guard let object = current as? [String: Any], let next = object[component] else { return nil }
            current = next
        }
        return current
    }

    static func binding(_ kind: Kind) -> (name: String, path: [String]) {
        switch kind {
        case .page: return (IntegrationContract.pageSignal, IntegrationContract.pageDiscriminator)
        case .purchase: return (IntegrationContract.purchaseSignal, IntegrationContract.purchaseDiscriminator)
        case .expire: return (IntegrationContract.expirySignal, IntegrationContract.expiryDiscriminator)
        case .externalOpen: return (IntegrationContract.externalSignal, IntegrationContract.externalDiscriminator)
        }
    }

    static func discriminatedKinds(_ object: [String: Any]) -> [Kind] {
        Kind.allCases.filter { kind in
            let rule = binding(kind)
            return value(in: object, path: rule.path) as? String == rule.name
        }
    }

    /// Decode a JSON object or one JSON-string wrapper, including escaped text
    /// without outer quotes. Never remove backslashes or search for event substrings.
    static func eventEnvelope(_ text: String) -> [String: Any]? {
        guard text.utf8.count <= 16_384 else { return nil }
        if let object = normalizedObject(text) { return object }
        for encoded in [text, "\"" + text + "\""] {
            guard let bytes = encoded.data(using: .utf8),
                  let decoded = (try? JSONSerialization.jsonObject(with: bytes, options: [.fragmentsAllowed])) as? String,
                  let object = normalizedObject(decoded) else { continue }
            return object
        }
        return nil
    }

    static func parse(requestID: UUID, transportID: String?, name: String?, clientID: String?, data: Any?) throws -> Self {
        let event = try ConfiguredIncomingEvent.parse(requestID: requestID, transportID: transportID, name: name, clientID: clientID, data: data)
        guard case .core(let core) = event else { throw Failure.unknownEvent }
        return core
    }

    private func string(at path: [String]) -> String? {
        guard let text = Self.value(in: fields, path: path) as? String, !text.contains("#{") else { return nil }
        return text
    }

    var pageURL: URL? {
        guard kind == .page, let raw = string(at: IntegrationContract.pageAddressPath) else { return nil }
        return Self.webURL(raw)
    }

    var purchase: (sku: String, reference: String?)? {
        guard kind == .purchase, let product = string(at: IntegrationContract.purchaseItemPath),
              !product.isEmpty, !product.contains(where: { $0.isWhitespace }) else { return nil }
        // Missing reference is allowed. Explicit malformed values are not missing.
        var current: Any = fields
        for key in IntegrationContract.purchaseReferencePath {
            guard let object = current as? [String: Any] else { return nil }
            guard let next = object[key] else { return (product, nil) }
            current = next
        }
        guard let reference = current as? String, !reference.contains("#{"),
              !reference.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return (product, reference)
    }

    var externalURL: URL? {
        guard kind == .externalOpen, let raw = string(at: IntegrationContract.externalAddressPath),
              !raw.contains(where: { $0.isWhitespace || $0.isNewline }),
              let url = URL(string: raw) else { return nil }
        return Self.directHandoff(url) ? url : Self.webURL(raw)
    }

    static func directHandoff(_ url: URL) -> Bool {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.user == nil, parts.password == nil, parts.port == nil,
              let scheme = parts.scheme?.lowercased(), let host = parts.host?.lowercased() else { return false }
        if ["https", "itms-apps"].contains(scheme), ["apps.apple.com", "itunes.apple.com"].contains(host) {
            // Match App Store product pages, with an optional storefront and localized app name.
            guard !parts.percentEncodedPath.lowercased().contains("%2f") else { return false }
            let productPath = #"\A/(?:[A-Za-z]{2}/)?app/(?:(?!\.{1,2}/)[^/\\?#\p{Cc}]+/)?id[0-9]+/?\z"#
            return parts.path.range(of: productPath, options: .regularExpression) != nil
        }
        let genericPayment = scheme == "upi" && host == "pay" && ["", "/"].contains(parts.path)
        let googlePayment = scheme == "gpay" && host == "upi" && parts.path == "/pay"
        guard genericPayment || googlePayment, parts.fragment == nil else { return false }
        let payees = (parts.queryItems ?? []).filter { $0.name == "pa" }
        guard payees.count == 1, let payee = payees.first?.value else { return false }
        let paymentAddress = #"\A[A-Za-z0-9][A-Za-z0-9._-]*@[A-Za-z0-9][A-Za-z0-9.-]*\z"#
        return payee.range(of: paymentAddress, options: .regularExpression) != nil
    }

    static func webURL(_ raw: String) -> URL? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains("#{"), !text.contains(where: { $0.isWhitespace }),
              let parts = URLComponents(string: text),
              parts.scheme?.lowercased() == "https",
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              parts.port.map({ (1...65535).contains($0) }) ?? true else { return nil }
        return parts.url
    }
}

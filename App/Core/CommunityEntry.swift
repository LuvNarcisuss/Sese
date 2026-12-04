import CryptoKit
import Foundation
import Network
import Security
import UIKit
import UserNotifications

struct EdgeCallError: LocalizedError {
    let status: Int
    let reason: String?
    var receiptStage: String? = nil

    var errorDescription: String? {
        if let receiptStage {
            switch receiptStage {
            case "transaction_cancelled": return "The App Store marked this purchase as cancelled."
            case "transaction_missing": return "The App Store receipt does not include this purchase yet."
            case "account_token", "reservation": return "This purchase could not be matched to its original account and order."
            case "transaction_product", "transaction_quantity", "transaction_type", "transaction_origin":
                return "The App Store transaction does not match this diamond purchase."
            case "apple_transport", "server_api_request": return "The App Store could not be reached to check this purchase. Try again later."
            default: return "Your purchase is awaiting App Store receipt verification."
            }
        }
        switch status {
        case 401: return "Sign in again to continue."
        case 409: return "This request could not be completed in its current state."
        default: return "The community service could not confirm this request."
        }
    }
}

private final class EntryHTTPDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

@MainActor
final class EntryConnection {
    static let shared = EntryConnection()
    static let externalOrigin = URL(string: "https://sese.huisgdd.top")!
    static let applicationID = "32948410"
    let session: URLSession
    private let monitor = NWPathMonitor()
    private var ready = Set<URL>()
    private var probes: [URL: Task<Void, Error>] = [:]
    private var generation = UUID()
    private var lastPath: NWPath?
    var onNetworkChange: ((Bool) -> Void)?

    private init() {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.waitsForConnectivity = true
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 25
        session = URLSession(configuration: config, delegate: EntryHTTPDelegate(), delegateQueue: nil)
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in
                guard let self, self.lastPath != path else { return }
                let first = self.lastPath == nil
                self.lastPath = path
                if !first {
                    self.generation = UUID()
                    self.ready.removeAll()
                    self.probes.values.forEach { $0.cancel() }
                    self.probes.removeAll()
                }
                self.onNetworkChange?(path.status == .satisfied)
            }
        }
        monitor.start(queue: DispatchQueue(label: "com.sese.entry-connectivity"))
    }

    func wait(for origin: URL) async throws {
        if ready.contains(origin) { return }
        let ticket = generation
        let probe: Task<Void, Error>
        if let shared = probes[origin] {
            probe = shared
        } else {
            probe = Task {
                var request = URLRequest(url: origin)
                request.httpMethod = "HEAD"
                request.timeoutInterval = 8
                let (_, response) = try await session.data(for: request)
                guard response is HTTPURLResponse else { throw CommunityError.invalidResponse }
            }
            probes[origin] = probe
        }
        do {
            try await probe.value
            try Task.checkCancellation()
            guard generation == ticket else { throw CancellationError() }
            ready.insert(origin)
        } catch {
            if generation == ticket { probes[origin] = nil }
            throw error
        }
        probes[origin] = nil
    }

    func post(_ url: URL, origin: URL, body: [String: Any], headers: [String: String], maximumBytes: Int = 1_048_576) async throws -> (Int, [String: Any]) {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.allHTTPHeaderFields = headers
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse, http.expectedContentLength <= maximumBytes else {
                throw CommunityError.invalidResponse
            }
            var data = Data()
            for try await byte in bytes {
                guard data.count < maximumBytes else { throw CommunityError.invalidResponse }
                data.append(byte)
            }
            let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            guard let object else {
                if !(200...299).contains(http.statusCode) { throw EdgeCallError(status: http.statusCode, reason: nil) }
                throw CommunityError.invalidResponse
            }
            return (http.statusCode, object)
        } catch let error as URLError {
            ready.remove(origin)
            throw error
        }
    }
}

@MainActor
final class EntryPush {
    static let shared = EntryPush()
    private var token: String?
    private var requested = false
    var availableToken: String { token ?? "" }

    func registerAfterConsent() {
        guard !requested else { return }
        requested = true
        UIApplication.shared.registerForRemoteNotifications()
        Task {
            let center = UNUserNotificationCenter.current()
            let settings = await center.notificationSettings()
            if settings.authorizationStatus == .notDetermined {
                _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
            }
        }
    }

    func complete(_ data: Data?) {
        token = data?.map { String(format: "%02x", $0) }.joined()
    }
}

enum ExternalOrderConsent {
    static let accountKey = "Sese.CommunityEntry.32948410.SignedInAccount.DirectOrderReceipt.v2"

    static func isAccepted(for member: UUID) -> Bool {
#if DEBUG && targetEnvironment(simulator) && SESE_LIVE_AUTH_ACCEPTANCE
        if let scoped = AcceptanceStorage.defaults { return scoped.string(forKey: accountKey) == member.uuidString }
#endif
        return UserDefaults.standard.string(forKey: accountKey) == member.uuidString
    }
}

struct EntrySnapshot: Codable {
    let account: UUID
    let session: UUID
    let revision: String
    let envelope: Data
    var displayedPageProof: Data?

    func pageProof(channel: String, address: String) -> Data {
        // Length-prefix each UTF-8 field so different component boundaries cannot collide.
        var hash = SHA256()
        for field in [account.uuidString, session.uuidString, revision, channel, address] {
            let bytes = Data(field.utf8)
            hash.update(data: Data(String(bytes.count).utf8))
            hash.update(data: Data([0]))
            hash.update(data: bytes)
        }
        return Data(hash.finalize())
    }

    static func sessionID(_ token: String) throws -> UUID {
        let parts = token.split(separator: ".")
        guard parts.count == 3 else { throw CommunityError.invalidResponse }
        var payload = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
        guard let data = Data(base64Encoded: payload),
              let fields = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = fields["session_id"] as? String, let session = UUID(uuidString: id) else {
            throw CommunityError.invalidResponse
        }
        return session
    }

    private static var item: [String: Any] {
        var service = "com.sese.citycommunit.entry"
#if DEBUG && targetEnvironment(simulator) && SESE_LIVE_AUTH_ACCEPTANCE
        service = AcceptanceStorage.service(service)
#endif
        return [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: "current-session"]
    }

    static func load(account: UUID, session: UUID, revision: String) throws -> Self? {
        var query = item
        query[kSecReturnData as String] = true
        var value: CFTypeRef?
        let result = SecItemCopyMatching(query as CFDictionary, &value)
        if result == errSecItemNotFound { return nil }
        guard result == errSecSuccess, let bytes = value as? Data else { throw CommunityError.credentialStorage }
        let snapshot = try JSONDecoder().decode(Self.self, from: bytes)
        return snapshot.account == account && snapshot.session == session && snapshot.revision == revision ? snapshot : nil
    }

    func save() throws {
        let attributes: [String: Any] = [kSecValueData as String: try JSONEncoder().encode(self),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let result = SecItemUpdate(Self.item as CFDictionary, attributes as CFDictionary)
        if result == errSecSuccess { return }
        guard result == errSecItemNotFound,
              SecItemAdd(Self.item.merging(attributes) { _, new in new } as CFDictionary, nil) == errSecSuccess else {
            throw CommunityError.credentialStorage
        }
    }

    static func clear() { SecItemDelete(item as CFDictionary) }

    @MainActor func configuration() throws -> (route: ConfiguredBootstrapContinuation, status: Int?, response: [String: Any]?) {
        guard let fields = try JSONSerialization.jsonObject(with: envelope) as? [String: Any],
              let route = ConfiguredBootstrapContinuation.parse(data: fields) else { throw CommunityError.invalidResponse }
        switch route {
        case .standalone: return (route, nil, nil)
        case .nativeSupabase(let id):
            guard id == EntryConnection.applicationID else { throw CommunityError.configuration }
        case .external(let origin, let id):
            guard origin == EntryConnection.externalOrigin, id == EntryConnection.applicationID else { throw CommunityError.configuration }
        }
        guard let status = ConfiguredRealtimeJSON.integer(fields["entryStatus"]),
              let original = fields["entryResponse"] as? String,
              let response = try JSONSerialization.jsonObject(with: Data(original.utf8)) as? [String: Any] else {
            throw CommunityError.invalidResponse
        }
        guard let httpStatus = Int(exactly: status) else { throw CommunityError.invalidResponse }
        return (route, httpStatus, response)
    }
}

extension CommunityAPI {
    private func deviceFields(for account: UUID) async throws -> [String: Any] {
        try Task.checkCancellation()
        let push = EntryPush.shared.availableToken
        guard let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String else {
            throw CommunityError.configuration
        }
        return [ConfiguredWireFields.cityEdition: version, ConfiguredWireFields.installationID: try DeviceCredential.installationID(for: account),
                ConfiguredWireFields.cityPushToken: push, ConfiguredWireFields.subscriptionMode: IntegrationContract.continuationMode]
    }

    func bootstrapEntry(account: UUID, session: UUID, revision: String) async throws -> EntrySnapshot {
        guard let auth = client.auth.currentSession, auth.user.id == account, !auth.user.isAnonymous,
              try EntrySnapshot.sessionID(auth.accessToken) == session else { throw CommunityError.unavailable }
        EntryPush.shared.registerAfterConsent()
        var fields = try await deviceFields(for: account)
        fields["agreement_revision"] = revision
        fields["includeEntryResponse"] = true
        let envelope = try await callEdge(SupabaseIntegrationContract.bootstrapFunction, body: fields, account: account)
        try Task.checkCancellation()
        guard let data = envelope["data"] as? [String: Any],
              let current = client.auth.currentSession, current.user.id == account,
              try EntrySnapshot.sessionID(current.accessToken) == session else { throw CommunityError.unavailable }
        let result = EntrySnapshot(account: account, session: session, revision: revision,
                                   envelope: try JSONSerialization.data(withJSONObject: data))
        _ = try result.configuration()
        return result
    }

    func callEdge(_ name: String, body: [String: Any], account: UUID) async throws -> [String: Any] {
        let auth = try await client.auth.session
        guard auth.user.id == account else { throw CommunityError.unavailable }
        let url = configuration.url.appendingPathComponent("functions/v1").appendingPathComponent(name)
        let (status, envelope) = try await EntryConnection.shared.post(url, origin: configuration.url, body: body, headers: [
            "apikey": configuration.publishableKey, "Authorization": "Bearer " + auth.accessToken
        ], maximumBytes: name == SupabaseIntegrationContract.bootstrapFunction ? 6_400_000 : 1_048_576)
        try Task.checkCancellation()
        guard client.auth.currentSession?.user.id == account else { throw CommunityError.unavailable }
        guard (200...299).contains(status), ConfiguredRealtimeJSON.integer(envelope["code"]) == 0 else {
            throw EdgeCallError(status: status, reason: envelope["reason"] as? String ?? envelope["error"] as? String,
                                receiptStage: envelope["receiptStage"] as? String)
        }
        return envelope
    }

    func refreshEntry() async throws -> EntrySnapshot {
        guard let memberID, let agreements, let token = client.auth.currentSession?.accessToken else {
            throw CommunityError.unavailable
        }
        return try await bootstrapEntry(account: memberID, session: EntrySnapshot.sessionID(token), revision: agreements.revision)
    }
}

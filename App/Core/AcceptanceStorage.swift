#if DEBUG && targetEnvironment(simulator) && SESE_LIVE_AUTH_ACCEPTANCE
import Foundation

/// A different UUID selects independent local storage while keeping the configured network services.
enum AcceptanceStorage {
    static let scope: String? = {
        guard let raw = ProcessInfo.processInfo.environment["SESE_QA_AUTH_SCOPE"] else { return nil }
        guard let id = UUID(uuidString: raw) else { preconditionFailure("Invalid QA storage scope.") }
        return id.uuidString.lowercased()
    }()

    static func service(_ original: String) -> String {
        scope.map { original + ".qa." + $0 } ?? original
    }

    static var defaults: UserDefaults? {
        guard let scope else { return nil }
        guard let defaults = UserDefaults(suiteName: "Sese.LiveAuth." + scope) else {
            preconditionFailure("QA preferences unavailable.")
        }
        return defaults
    }

    struct LegacySeed: Decodable {
        let deviceSeedHex: String
        let installationID: UUID

        var bytes: Data? {
            let hex = Array(deviceSeedHex.utf8)
            guard hex.count == 64, hex.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
            var data = Data()
            for i in stride(from: 0, to: hex.count, by: 2) {
                guard let byte = UInt8(String(decoding: hex[i...i+1], as: UTF8.self), radix: 16) else { return nil }
                data.append(byte)
            }
            return data
        }
    }
}
#endif

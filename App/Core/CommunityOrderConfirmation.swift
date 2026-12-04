import Foundation

enum CommunityOrderConfirmation {
    enum Failure: Error, Equatable {
        case invalidOrder, declined, uncertain
    }

    private static let endpoint = URL(string: "https://sese.huisgdd.top/community/wallet/confirm-order")!
    private static let maximumResponseSize = 16_384

    private struct Acknowledgement: Decodable {
        let code: Decimal
    }

    static func isValidOrderReference(_ value: String) -> Bool {
        !value.isEmpty && value.utf16.count <= 256 && value == value.trimmingCharacters(in: .whitespacesAndNewlines) &&
            !value.contains("#{") && value.rangeOfCharacter(from: .controlCharacters) == nil
    }

    static func isValidOrder(cityEdition: String, installationID: String, districtOrder: String) -> Bool {
        cityEdition.utf8.count <= 32 &&
            cityEdition.range(of: #"^[0-9]+(?:\.[0-9]+){0,3}\z"#, options: .regularExpression) != nil &&
            UUID(uuidString: installationID) != nil && isValidOrderReference(districtOrder)
    }

    static func submit(cityEdition: String, installationID: String, storeTransaction: String,
                       storeReceipt: Data, districtOrder: String,
                       using configuration: URLSessionConfiguration = .ephemeral) async throws {
        guard isValidOrder(cityEdition: cityEdition, installationID: installationID, districtOrder: districtOrder),
              let transaction = UInt64(storeTransaction), transaction > 0, String(transaction) == storeTransaction,
              !storeReceipt.isEmpty, storeReceipt.count <= 2_359_296 else { throw Failure.invalidOrder }

        let fields = [ConfiguredWireFields.cityEdition: cityEdition, ConfiguredWireFields.installationID: installationID,
                      ConfiguredWireFields.storeTransaction: storeTransaction, ConfiguredWireFields.storeReceipt: storeReceipt.base64EncodedString(),
                      ConfiguredWireFields.districtOrder: districtOrder]
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpShouldHandleCookies = false
        request.httpBody = try JSONEncoder().encode(fields)

        configuration.httpAdditionalHeaders = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = 12
        configuration.timeoutIntervalForResource = 18
        let session = URLSession(configuration: configuration, delegate: ConfirmationDelegate(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        let acknowledgement: Acknowledgement
        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse, http.url == endpoint,
                  (200..<300).contains(http.statusCode),
                  http.expectedContentLength <= Int64(maximumResponseSize) else { throw Failure.uncertain }
            var data = Data()
            for try await byte in bytes {
                guard data.count < maximumResponseSize else { throw Failure.uncertain }
                data.append(byte)
            }
            acknowledgement = try JSONDecoder().decode(Acknowledgement.self, from: data)
        } catch {
            // The supplier may already have credited the original order.
            throw Failure.uncertain
        }
        let integer = NSDecimalNumber(decimal: acknowledgement.code).int64Value
        guard Decimal(integer) == acknowledgement.code else { throw Failure.uncertain }
        guard integer == 0 else { throw Failure.declined }
    }

    private final class ConfirmationDelegate: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }

        func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            completionHandler(challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust
                              ? .performDefaultHandling : .cancelAuthenticationChallenge, nil)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            urlSession(session, didReceive: challenge, completionHandler: completionHandler)
        }
    }
}

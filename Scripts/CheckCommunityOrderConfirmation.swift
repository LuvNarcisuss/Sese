import Foundation

private final class SupplierProtocol: URLProtocol {
    enum Reply {
        case http(Int, String, [String: String] = [:])
        case redirect
        case timedOut
    }

    private static let lock = NSLock()
    private static var reply = Reply.http(500, "")
    private static var requests = [URLRequest]()

    static func reset(_ reply: Reply) {
        lock.withLock {
            self.reply = reply
            requests.removeAll()
        }
    }

    static var recorded: [URLRequest] { lock.withLock { requests } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let reply = Self.lock.withLock {
            Self.requests.append(request)
            return Self.reply
        }
        guard let url = request.url, url.host == "sese.huisgdd.top" else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        switch reply {
        case let .http(status, body, headers):
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        case .redirect:
            let target = URL(string: "https://redirect.invalid/receipt")!
            let response = HTTPURLResponse(url: url, statusCode: 307, httpVersion: "HTTP/1.1", headerFields: ["Location": target.absoluteString])!
            var redirected = request
            redirected.url = target
            client?.urlProtocol(self, wasRedirectedTo: redirected, redirectResponse: response)
        case .timedOut:
            client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
        }
    }
}

@main
struct CheckCommunityOrderConfirmation {
    private static let installation = "3BC55DD7-58CD-4C69-BCC1-EA08F24BB8C7"
    private static let receipt = Data("controlled Apple receipt for transport only".utf8)
    private static let transaction = "1234567890"
    private static let order = "original/order-01"

    private static func check(_ reply: SupplierProtocol.Reply, _ expected: CommunityOrderConfirmation.Failure?,
                              transaction: String = transaction, order: String = order) async throws {
        SupplierProtocol.reset(reply)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SupplierProtocol.self]
        configuration.httpAdditionalHeaders = ["Authorization": "forbidden", "Cookie": "forbidden", "apikey": "forbidden"]
        var failure: CommunityOrderConfirmation.Failure?
        do {
            try await CommunityOrderConfirmation.submit(cityEdition: "1.3.0", installationID: installation,
                storeTransaction: transaction, storeReceipt: receipt, districtOrder: order, using: configuration)
        } catch let error as CommunityOrderConfirmation.Failure { failure = error }
        precondition(failure == expected, "Unexpected supplier acknowledgement: \(String(describing: failure))")
        let requests = SupplierProtocol.recorded
        guard expected != .invalidOrder else { precondition(requests.isEmpty); return }
        precondition(requests.count == 1, "A response must not cause another order dispatch")
        let request = requests[0]
        precondition(request.url?.absoluteString == "https://sese.huisgdd.top/community/wallet/confirm-order" && request.httpMethod == "POST")
        precondition(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        for header in ["Authorization", "apikey", "Cookie", "X-Forwarded-For"] {
            precondition(request.value(forHTTPHeaderField: header) == nil)
        }
        let body: Data
        if let data = request.httpBody { body = data }
        else if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var bytes = [UInt8](repeating: 0, count: 2_048)
            let length = stream.read(&bytes, maxLength: bytes.count)
            precondition(length > 0)
            body = Data(bytes.prefix(length))
        } else { preconditionFailure("Missing request body") }
        let fields = try JSONDecoder().decode([String: String].self, from: body)
        precondition(fields == ["cityEdition": "1.3.0", "installationID": installation, "storeTransaction": transaction,
                                "storeReceipt": receipt.base64EncodedString(), "districtOrder": order])
    }

    static func main() async throws {
        precondition(CommunityOrderConfirmation.isValidOrder(cityEdition: "1.3.0", installationID: installation, districtOrder: order))
        for invalid in ["", " order", "order\n", "a\u{0}b", "#{order}", String(repeating: "a", count: 257)] {
            precondition(!CommunityOrderConfirmation.isValidOrderReference(invalid))
            precondition(!CommunityOrderConfirmation.isValidOrder(cityEdition: "1", installationID: installation, districtOrder: invalid))
        }
        precondition(!CommunityOrderConfirmation.isValidOrder(cityEdition: "1.x", installationID: installation, districtOrder: order))
        precondition(!CommunityOrderConfirmation.isValidOrder(cityEdition: "1.0", installationID: "invalid", districtOrder: order))
        try await check(.http(200, #"{"code":0,"message":"pay success"}"#), nil)
        try await check(.http(200, #"{"code":104}"#), .declined)
        for body in [#"{"code":false}"#, #"{"code":"0"}"#, #"{"code":0.25}"#, #"{"code":1e-900}"#,
                     #"{"code":-1e-120}"#, #"{"code":null}"#, "{}", "not JSON"] {
            try await check(.http(200, body), .uncertain)
        }
        try await check(.http(500, #"{"code":0}"#), .uncertain)
        try await check(.http(204, ""), .uncertain)
        try await check(.http(200, #"{"code":0}"#, ["Content-Length": "81920"]), .uncertain)
        try await check(.http(200, String(repeating: " ", count: 16_384) + #"{"code":0}"#), .uncertain)
        try await check(.redirect, .uncertain)
        try await check(.timedOut, .uncertain)
        try await check(.http(200, #"{"code":0}"#), .invalidOrder, transaction: "0")
        try await check(.http(200, #"{"code":0}"#), .invalidOrder, order: "")
        print("Direct supplier order confirmation passed 18 controlled HTTP and request boundary cases.")
    }
}

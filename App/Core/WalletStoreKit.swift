import Foundation
import StoreKit
import UIKit

extension SKProduct {
    var walletPrice: String? {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.locale = priceLocale
        return formatter.string(from: price)
    }
}

@MainActor
final class WalletStoreRequest: NSObject, SKProductsRequestDelegate {
    let id = UUID()
    enum Output { case products([SKProduct]), receipt }
    private var continuation: CheckedContinuation<Output, Error>?
    private var request: SKRequest?
    private var timeout: Task<Void, Never>?

    func run(_ request: SKRequest) async throws -> Output {
        try await withCheckedThrowingContinuation { waiting in
            self.continuation = waiting
            self.request = request
            request.delegate = self
            timeout = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                guard !Task.isCancelled else { return }
                self?.complete(.failure(URLError(.timedOut)), cancel: true)
            }
            request.start()
        }
    }

    nonisolated func productsRequest(_ request: SKProductsRequest, didReceive response: SKProductsResponse) {
        Task { @MainActor in self.complete(.success(.products(response.products))) }
    }
    nonisolated func requestDidFinish(_ request: SKRequest) {
        guard request is SKReceiptRefreshRequest else { return }
        Task { @MainActor in self.complete(.success(.receipt)) }
    }
    nonisolated func request(_ request: SKRequest, didFailWithError error: Error) {
        Task { @MainActor in self.complete(.failure(error)) }
    }

    private func complete(_ result: Result<Output, Error>, cancel: Bool = false) {
        guard let continuation else { return }
        self.continuation = nil
        timeout?.cancel()
        timeout = nil
        request?.delegate = nil
        if cancel { request?.cancel() }
        request = nil
        continuation.resume(with: result)
    }
}

extension Wallet {
    private func showTestCheckoutNotice(in cover: UIView, below spinner: UIActivityIndicatorView) {
        let label = Theme.label("Test purchase. Community diamonds are unavailable in the test store.", size: 15)
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        cover.backgroundColor = UIColor.black.withAlphaComponent(0.75)
        cover.addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: spinner.bottomAnchor, constant: 12),
            label.leadingAnchor.constraint(equalTo: cover.safeAreaLayoutGuide.leadingAnchor, constant: 20),
            label.trailingAnchor.constraint(equalTo: cover.safeAreaLayoutGuide.trailingAnchor, constant: -20)
        ])
        UIAccessibility.post(notification: .announcement, argument: label.text)
    }

    func request(_ request: SKRequest) async throws -> WalletStoreRequest.Output {
        let client = WalletStoreRequest()
        requestClients[client.id] = client
        defer { requestClients.removeValue(forKey: client.id) }
        return try await client.run(request)
    }

    private func products(_ ids: Set<String>) async throws -> [String: SKProduct] {
        guard case .products(let products) = try await request(SKProductsRequest(productIdentifiers: ids)) else {
            throw WalletError.productUnavailable
        }
        return products.reduce(into: [:]) { catalog, product in
            if ids.contains(product.productIdentifier), product.walletPrice != nil { catalog[product.productIdentifier] = product }
        }
    }

    func catalog() async throws -> [String: SKProduct] {
        try await products(Set(offers().map(\.productID)))
    }

    func buy(_ product: SKProduct, member: UUID, in scene: UIWindowScene) async throws -> String? {
        guard try offers().contains(where: { $0.productID == product.productIdentifier }) else { throw WalletError.invalidCatalog }
        return try await submit(product.productIdentifier, knownProduct: product, reference: nil, source: .local, member: member, in: scene)
    }

    func purchaseOrder(productID: String, reference: String?, member: UUID, in scene: UIWindowScene) async throws -> String? {
        guard account == member, scene.activationState == .foregroundActive else { throw WalletError.accountChanged }
        guard productID != WalletOffer.retiredProductID else { throw WalletError.productUnavailable }
        guard !productID.isEmpty, productID.count <= 255, reference.map({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.count <= 256 }) ?? true else { throw WalletError.invalidCatalog }
        let key = member.uuidString + "/" + (reference ?? productID)
        guard pendingCheckouts.insert(key).inserted else { throw WalletError.busy }
        defer { pendingCheckouts.remove(key) }
        guard ExternalOrderConsent.isAccepted(for: member) else { throw WalletError.orderConsentRequired }
        return try await submit(productID, knownProduct: nil, reference: reference, source: .order, member: member, in: scene)
    }

    private func checkoutEnvironment() async -> WalletStoreEnvironment {
        #if DEBUG && targetEnvironment(simulator)
        await identifyStoreKitSession()
        if localStoreKitSession { return .xcode }
        #endif
        // The first sandbox purchase may precede the first receipt. Reserve all Apple orders;
        // the verified transaction determines Production or Sandbox after StoreKit returns.
        return .apple
    }

    private typealias Checkout = (intent: WalletIntent, product: SKProduct)

    private func prepare(_ productID: String, knownProduct: SKProduct?, reference: String?, source: WalletSource, member: UUID) async throws -> Checkout {
        guard account == member else { throw WalletError.accountChanged }
        func checkPreviousTestOrder(_ intents: [UUID: WalletIntent].Values) throws {
            guard source == .order, let reference else { return }
            for intent in intents where intent.source == .order && intent.member == member && intent.reference == reference {
                if intent.externalTestOrderNeedsReview { throw WalletError.externalTestOrderReview }
                if intent.isRecordedTestCheckout { throw WalletError.testCheckoutRecorded }
            }
        }
        if source == .order, reference != nil {
            try checkPreviousTestOrder(journal.read().intents.values)
        }
        let environment = await checkoutEnvironment()
        try Task.checkCancellation()
        guard account == member else { throw WalletError.accountChanged }
        guard SKPaymentQueue.canMakePayments() else { throw WalletError.paymentsRestricted }
        let product: SKProduct
        if let knownProduct { product = knownProduct }
        else {
            guard let fetched = try await products([productID])[productID] else { throw WalletError.productUnavailable }
            product = fetched
        }
        try Task.checkCancellation()
        guard account == member else { throw WalletError.accountChanged }
        let existing = try journal.read().intents.values
        let matching = existing.filter { intent in
            let legacyEnvironment: WalletStoreEnvironment = intent.localTest == true ? .xcode : .production
            let storedEnvironment = intent.checkoutEnvironment ?? intent.environment ?? legacyEnvironment.rawValue
            return intent.member == member && intent.source == source && environment.accepts(previous: storedEnvironment)
        }
        // A recovery callback may have changed the order while StoreKit was fetching the product.
        try checkPreviousTestOrder(existing)
        if let reference, matching.contains(where: {
            $0.reference == reference && ![.failed, .prepared].contains($0.stage)
        }) {
            recover(for: member)
            throw WalletError.reconciliation
        }
        let samePack = matching.filter { $0.product == productID && $0.reference == reference }
        let queued = Set(SKPaymentQueue.default().transactions.compactMap { transaction -> UUID? in
            guard [.purchasing, .purchased, .deferred].contains(transaction.transactionState) else { return nil }
            return transaction.payment.applicationUsername.flatMap(UUID.init(uuidString:))
        })
        if samePack.contains(where: { $0.stage == .deferred || ($0.stage == .submitted &&
            (queued.contains($0.id) || Date().timeIntervalSince($0.created) < 90)) }) {
            throw WalletError.outcomeUnknown
        }
        let prepared = samePack.first {
            let reusable = $0.stage == .prepared || (reference != nil && $0.stage == .failed && $0.transaction == nil)
            return reusable && $0.matchesCurrentContract
        }
        guard let edition = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String, !edition.isEmpty else {
            throw WalletError.invalidCatalog
        }
        var intent = try prepared ?? WalletIntent(id: UUID(), member: member, source: source, reference: reference, product: productID,
                                   installation: DeviceCredential.installationID(), edition: edition, legacy: false, localTest: environment == .xcode)
        intent.checkoutEnvironment = environment.rawValue
        intent.receiptCheckout = true
        intent.testCheckoutOnly = source == .order && environment == .xcode ? true : nil
        try journal.update { $0.intents[intent.id] = intent }
        if environment == .apple {
            if source == .local, try !overlay(member).read().migrated {
                try await serialize(member) { try await self.migrate(member) }
            }
            try Task.checkCancellation()
            var body = context(intent)
            body["action"] = "prepare"
            _ = try await edge("district-wallet", body, member)
        }
        return (intent, product)
    }

    // Abandon an overdue preparation before add(payment). A late reservation can only be reused by the same intent.
    private func preparedIntent(_ productID: String, knownProduct: SKProduct?, reference: String?, source: WalletSource, member: UUID) async throws -> Checkout {
        let stream = AsyncThrowingStream<Checkout, Error> { continuation in
            let preparation = Task { @MainActor in
                do {
                    try await self.finishDeliveredTransactionsBeforeCheckout()
                    try Task.checkCancellation()
                    let checkout = try await self.prepare(productID, knownProduct: knownProduct, reference: reference, source: source, member: member)
                    // StoreKit may have delivered another old transaction during product lookup or reservation.
                    try await self.finishDeliveredTransactionsBeforeCheckout()
                    try Task.checkCancellation()
                    continuation.yield(checkout)
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            let deadline = Task {
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                if !Task.isCancelled { continuation.finish(throwing: URLError(.timedOut)) }
            }
            continuation.onTermination = { _ in preparation.cancel(); deadline.cancel() }
        }
        var results = stream.makeAsyncIterator()
        guard let checkout = try await results.next() else { throw CancellationError() }
        return checkout
    }

    private func submit(_ productID: String, knownProduct: SKProduct?, reference: String?, source: WalletSource, member: UUID, in scene: UIWindowScene) async throws -> String? {
        if source == .local, !SKPaymentQueue.canMakePayments() { throw WalletError.paymentsRestricted }
        guard account == member, scene.activationState == .foregroundActive else { throw WalletError.accountChanged }
        guard !checkingOut, waiting == nil else { throw WalletError.busy }
        guard let window = scene.windows.first(where: \.isKeyWindow) else { throw WalletError.accountChanged }
        let purchaseCover = UIView(frame: window.bounds)
        purchaseCover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        purchaseCover.backgroundColor = UIColor.black.withAlphaComponent(0.16)
        purchaseCover.accessibilityViewIsModal = true
        let spinner = UIActivityIndicatorView(style: .large)
        spinner.accessibilityLabel = "Processing purchase"
        spinner.translatesAutoresizingMaskIntoConstraints = false
        purchaseCover.addSubview(spinner)
        NSLayoutConstraint.activate([spinner.centerXAnchor.constraint(equalTo: purchaseCover.centerXAnchor),
                                     spinner.centerYAnchor.constraint(equalTo: purchaseCover.centerYAnchor)])
        window.addSubview(purchaseCover)
        spinner.startAnimating()
        defer { purchaseCover.removeFromSuperview() }
        checkingOut = true
        defer { checkingOut = false }
        let (intent, product) = try await preparedIntent(productID, knownProduct: knownProduct, reference: reference, source: source, member: member)
        let id = intent.id
        try Task.checkCancellation()
        guard account == member, scene.activationState == .foregroundActive else { throw WalletError.accountChanged }
        if intent.testCheckoutOnly == true { showTestCheckoutNotice(in: purchaseCover, below: spinner) }
        let payment = SKMutablePayment(product: product)
        payment.applicationUsername = id.uuidString.lowercased()
        payment.quantity = 1
        try journal.update { $0.intents[id]?.stage = .submitted }
        submittedPayments[id] = payment
        return try await withCheckedThrowingContinuation { continuation in
            waiting = (id, continuation)
            SKPaymentQueue.default().add(payment)
            interactionDeadline = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 90_000_000_000)
                guard !Task.isCancelled else { return }
                self?.endInteraction(id, result: .failure(WalletError.outcomeUnknown))
            }
        }
    }

    func context(_ intent: WalletIntent) -> [String: Any] {
        var body: [String: Any] = ["orderSource": intent.source.rawValue, "catalogPack": intent.product, "packQuantity": intent.quantity,
                                   "cityEdition": intent.edition, "installationID": intent.installation]
        if !intent.legacy { body["intentID"] = intent.id.uuidString.lowercased() }
        if let reference = intent.reference { body["districtOrder"] = reference }
        return body
    }

    func endInteraction(_ id: UUID, result: Result<String?, Error>) {
        guard let current = waiting, current.id == id else { return }
        waiting = nil
        interactionDeadline?.cancel()
        interactionDeadline = nil
        current.continuation.resume(with: result)
    }
}

extension Wallet: SKPaymentTransactionObserver {
    nonisolated func paymentQueue(_ queue: SKPaymentQueue, updatedTransactions transactions: [SKPaymentTransaction]) {
        Task { @MainActor in for transaction in transactions { self.handle(transaction) } }
    }

    nonisolated func paymentQueue(_ queue: SKPaymentQueue, removedTransactions transactions: [SKPaymentTransaction]) {
        Task { @MainActor in
            for transaction in transactions {
                let object = ObjectIdentifier(transaction)
                self.finishRequested.remove(object)
                let intentID = self.finishingIntents.removeValue(forKey: object) ?? transaction.payment.applicationUsername.flatMap(UUID.init(uuidString:))
                guard let id = intentID, let tid = transaction.transactionIdentifier else { continue }
                try? self.journal.update { state in
                    guard let intent = state.intents[id], intent.stage == .finishing, intent.transaction == tid,
                          intent.product == transaction.payment.productIdentifier else { return }
                    state.intents[id]?.stage = .completed
                }
            }
        }
    }

    func handle(_ transaction: SKPaymentTransaction) {
        let payment = transaction.payment
        let token = payment.applicationUsername.flatMap(UUID.init(uuidString:))
        let objectOwner = submittedPayments.first(where: { $0.value === payment })?.key
        switch transaction.transactionState {
        case .purchased:
            let key = ObjectIdentifier(transaction)
            guard !finishRequested.contains(key), transactionsInProgress.insert(key).inserted else { return }
            transactionTasks[key] = Task {
                let previousAccount = account
                await recoverPurchased(transaction, objectOwner: objectOwner, interactionID: objectOwner ?? token)
                transactionsInProgress.remove(key)
                transactionTasks.removeValue(forKey: key)
                // A sign-in can finish while an observer callback is verifying a launch transaction.
                if account != nil, previousAccount != account,
                   SKPaymentQueue.default().transactions.contains(where: { $0 === transaction }) {
                    handle(transaction)
                }
            }
        case .failed, .deferred:
            let key = ObjectIdentifier(transaction)
            guard !finishRequested.contains(key) else { return }
            do {
                let state = try journal.read()
                if let id = objectOwner ?? token, let intent = state.intents[id],
                   intent.transaction == nil, intent.product == payment.productIdentifier {
                    let deferred = transaction.transactionState == .deferred
                    try journal.update { $0.intents[id]?.stage = deferred ? .deferred : .failed }
                    let outcome: Result<String?, Error>
                    if deferred { outcome = .success(WalletError.pendingApproval.localizedDescription) }
                    else {
                        switch (transaction.error as? SKError)?.code {
                        case .paymentCancelled: outcome = .success(nil)
                        case .storeProductNotAvailable: outcome = .failure(WalletError.productUnavailable)
                        case .paymentNotAllowed: outcome = .failure(WalletError.paymentsRestricted)
                        default: outcome = .failure(transaction.error ?? WalletError.unavailable)
                        }
                    }
                    endInteraction(id, result: outcome)
                    if !deferred { submittedPayments.removeValue(forKey: id) }
                    notify(intent.member)
                }
                if transaction.transactionState == .failed {
                    finishRequested.insert(key)
                    SKPaymentQueue.default().finishTransaction(transaction)
                }
            } catch {
                if let id = objectOwner ?? token { endInteraction(id, result: .failure(error)) }
            }
        case .purchasing, .restored: break
        @unknown default: break
        }
    }
}

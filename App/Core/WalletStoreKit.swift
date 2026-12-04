import Foundation
import StoreKit
import UIKit

private struct SupplierOrderAlreadyDelivered: Error {}

final class WalletPurchasingOrder {
    // A conflicting observation stays unresolved for the lifetime of this particular transaction.
    let id: UUID?
    init(_ id: UUID?) { self.id = id }
}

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
        let label = Theme.label("This local test purchase will not add community diamonds.", size: 15)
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
        do {
            if let reference {
                try checkPreviousOrder(reference, productID: productID, member: member, in: journal.read().intents.values)
            }
            return try await submit(productID, knownProduct: nil, reference: reference, source: .order, member: member, in: scene)
        } catch is SupplierOrderAlreadyDelivered {
            recoverQueuedTransactions()
            return nil
        } catch WalletError.testCheckoutRecorded {
            return WalletError.testCheckoutRecorded.localizedDescription
        } catch let notice as SandboxCheckoutNotice {
            return notice.message
        }
    }

    private func checkoutEnvironment() async -> WalletStoreEnvironment {
        #if DEBUG && targetEnvironment(simulator)
        await identifyStoreKitSession()
        if localStoreKitSession { return .xcode }
        #endif
        // StoreKit can start an Apple purchase before the app has its first receipt.
        return .apple
    }

    private typealias Checkout = (intent: WalletIntent, product: SKProduct)

    private func checkUnfinishedPayments(for productID: String) throws {
        for transaction in SKPaymentQueue.default().transactions where transaction.payment.productIdentifier == productID {
            switch transaction.transactionState {
            case .purchased:
                handle(transaction)
                throw WalletError.previousPurchasePending
            case .deferred: throw WalletError.pendingApproval
            case .purchasing: throw WalletError.outcomeUnknown
            default: continue
            }
        }
    }

    private func checkPreviousOrder(_ reference: String, productID: String, member: UUID, in intents: [UUID: WalletIntent].Values) throws {
        let previous = intents.filter { $0.source == .order && $0.reference == reference }
        guard previous.allSatisfy({ $0.member == member && $0.product == productID && $0.matchesCurrentContract }) else {
            throw WalletError.reconciliation
        }
        if previous.contains(where: \.isDeliveredCommunityOrder) { throw SupplierOrderAlreadyDelivered() }
        for intent in previous {
            if intent.lastIssue == "sandbox_order_unconfirmed" {
                if let notice = intent.sandboxNotice { throw notice }
                throw WalletError.unconfirmedTestOrder
            }
            if intent.externalTestOrderNeedsReview { throw WalletError.externalTestOrderReview }
            if intent.isRecordedTestCheckout { throw WalletError.testCheckoutRecorded }
        }
    }

    private func prepare(_ productID: String, knownProduct: SKProduct?, reference: String?, source: WalletSource, member: UUID) async throws -> Checkout {
        guard account == member else { throw WalletError.accountChanged }
        if source == .order, let reference {
            try checkPreviousOrder(reference, productID: productID, member: member, in: journal.read().intents.values)
        }
        try checkUnfinishedPayments(for: productID)
        let environment = await checkoutEnvironment()
        try Task.checkCancellation()
        guard account == member else { throw WalletError.accountChanged }
        if source == .order, reference == nil, environment != .xcode { throw WalletError.invalidOrderReference }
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
        if source == .order, let reference { try checkPreviousOrder(reference, productID: productID, member: member, in: existing) }
        if let reference, let prior = matching.first(where: {
            $0.reference == reference && ($0.transaction != nil || ![.failed, .prepared].contains($0.stage))
        }) {
            if prior.supportsSupplierDirect {
                retryOrders(for: member)
                recoverQueuedTransactions()
                throw WalletError.previousPurchasePending
            }
            recover(for: member)
            throw WalletError.reconciliation
        }
        let samePack = matching.filter { $0.product == productID && $0.reference == reference }
        let queued = Set(SKPaymentQueue.default().transactions.compactMap { transaction -> UUID? in
            guard [.purchasing, .purchased, .deferred].contains(transaction.transactionState) else { return nil }
            return transaction.payment.applicationUsername.flatMap(UUID.init(uuidString:))
        })
        if samePack.contains(where: { $0.stage == .deferred || ($0.stage == .submitted &&
            (queued.contains($0.id) || ($0.sandboxNotice == nil && Date().timeIntervalSince($0.created) < 90))) }) {
            throw WalletError.outcomeUnknown
        }
        let prepared = samePack.first {
            let reusable = $0.stage == .prepared || (reference != nil && $0.stage == .failed && $0.transaction == nil)
            return reusable && $0.matchesCurrentContract
        }
        guard let edition = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String, !edition.isEmpty else {
            throw WalletError.invalidCatalog
        }
        let newSupplierOrder = prepared == nil && source == .order && reference != nil && environment == .apple
        var intent = try prepared ?? WalletIntent(id: newSupplierOrder ? WalletIntent.newSupplierDirectID() : UUID(),
                                   member: member, source: source, reference: reference, product: productID,
                                   installation: DeviceCredential.installationID(for: member), edition: edition, legacy: false, localTest: environment == .xcode)
        intent.checkoutEnvironment = environment.rawValue
        intent.receiptCheckout = true
        intent.testCheckoutOnly = source == .order && environment == .xcode ? true : nil
        if newSupplierOrder {
            intent.supplierDirect = true
            intent.contract = WalletIntent.supplierDirectContract
        }
        guard intent.matchesCurrentContract else { throw WalletError.reconciliation }
        if intent.supportsSupplierDirect {
            guard let originalOrder = intent.reference,
                  CommunityOrderConfirmation.isValidOrder(cityEdition: intent.edition, installationID: intent.installation,
                                                         districtOrder: originalOrder) else { throw WalletError.invalidOrderReference }
        }
        try journal.update { $0.intents[intent.id] = intent }
        if environment == .apple && !intent.supportsSupplierDirect {
            if source == .local, try !overlay(member).read().migrated {
                try await serialize(member) { try await self.migrate(member) }
            }
            try Task.checkCancellation()
            var body = context(intent)
            body["action"] = "prepare"
            if intent.supportsSandboxFulfillment { body["sandboxFulfillment"] = true }
            let reservation = try await edge("district-wallet", body, member)
            if intent.supportsSandboxFulfillment, !WalletJSON.isTrue(reservation["sandboxFulfillment"]) {
                throw WalletError.reconciliation
            }
        }
        return (intent, product)
    }

    // Abandon an overdue preparation before add(payment). A late reservation can only be reused by the same intent.
    private func preparedIntent(_ productID: String, knownProduct: SKProduct?, reference: String?, source: WalletSource, member: UUID) async throws -> Checkout {
        let stream = AsyncThrowingStream<Checkout, Error> { continuation in
            let preparation = Task { @MainActor in
                do {
                    try await self.finishDeliveredTransactionsBeforeCheckout(for: productID)
                    try Task.checkCancellation()
                    let checkout = try await self.prepare(productID, knownProduct: knownProduct, reference: reference, source: source, member: member)
                    // StoreKit may have delivered another old transaction during product lookup or reservation.
                    try await self.finishDeliveredTransactionsBeforeCheckout(for: productID)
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
        purchaseCover.backgroundColor = source == .order ? .clear : UIColor.black.withAlphaComponent(0.16)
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
        // StoreKit may have restored an older payment while this order was being reserved.
        try checkUnfinishedPayments(for: productID)
        if intent.testCheckoutOnly == true { showTestCheckoutNotice(in: purchaseCover, below: spinner) }
        let payment = SKMutablePayment(product: product)
        payment.applicationUsername = id.uuidString.lowercased()
        payment.quantity = 1
        if intent.supportsSupplierDirect { try CommunityOrderRecoveryKey.save(intent) }
        try journal.update { state in
            guard var current = state.intents[id], current.matchesCurrentContract, current.member == member,
                  current.source == source, current.product == productID, current.reference == reference,
                  current.transaction == nil, [.prepared, .failed].contains(current.stage) else { throw WalletError.reconciliation }
            current.stage = .submitted
            state.intents[id] = current
        }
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
        // StoreKit can mutate a transaction and replace its payment before the main queue handles it.
        let purchasing = transactions.compactMap { transaction -> (SKPaymentTransaction, SKPayment, UUID?)? in
            guard transaction.transactionState == .purchasing else { return nil }
            let payment = transaction.payment
            return (transaction, payment, payment.applicationUsername.flatMap(UUID.init(uuidString:)))
        }
        DispatchQueue.main.async {
            for (transaction, payment, token) in purchasing {
                _ = try? self.observedOwner(transaction, payment: payment, token: token, purchasing: true)
            }
            for transaction in transactions { self.handle(transaction) }
        }
    }

    nonisolated func paymentQueue(_ queue: SKPaymentQueue, removedTransactions transactions: [SKPaymentTransaction]) {
        Task { @MainActor in
            for transaction in transactions {
                let object = ObjectIdentifier(transaction)
                self.purchasingOrders.removeObject(forKey: transaction)
                self.finishRequested.remove(object)
                if let tid = transaction.transactionIdentifier { self.verificationErrors.removeValue(forKey: tid) }
                let intentID = self.finishingIntents.removeValue(forKey: object) ?? transaction.payment.applicationUsername.flatMap(UUID.init(uuidString:))
                guard let id = intentID, let tid = transaction.transactionIdentifier else { continue }
                do {
                    var removeRecoveryKey = false
                    try self.journal.update { state in
                        guard let intent = state.intents[id], [.finishing, .completed].contains(intent.stage),
                              intent.transaction == tid, intent.product == transaction.payment.productIdentifier,
                              intent.quantity == transaction.payment.quantity else { return }
                        guard !intent.supportsSupplierDirect || intent.isDeliveredSupplierOrder else { return }
                        removeRecoveryKey = intent.isDeliveredSupplierOrder ||
                            (intent.supplierDirect == true && intent.matchesCurrentContract && intent.isRecordedTestCheckout)
                        state.intents[id]?.stage = .completed
                    }
                    if removeRecoveryKey { CommunityOrderRecoveryKey.remove(id) }
                } catch {
                    // Retain the recovery key if the device could not commit the terminal state.
                }
            }
        }
    }

    private func observedOwner(_ transaction: SKPaymentTransaction, payment: SKPayment, token: UUID?, purchasing: Bool) throws -> UUID? {
        let submitted = submittedPayments.first(where: { $0.value === payment })?.key
        let remembered = purchasingOrders.object(forKey: transaction)
        if let remembered, remembered.id == nil { throw WalletError.reconciliation }
        let hints = Set([remembered?.id, submitted, token].compactMap { $0 })
        guard hints.contains(where: WalletIntent.isSupplierDirectID) else { return submitted }
        guard hints.count == 1, let id = hints.first else {
            purchasingOrders.setObject(WalletPurchasingOrder(nil), forKey: transaction)
            throw WalletError.reconciliation
        }
        if purchasing, remembered == nil { purchasingOrders.setObject(WalletPurchasingOrder(id), forKey: transaction) }
        return remembered?.id ?? submitted
    }

    func handle(_ transaction: SKPaymentTransaction) {
        let payment = transaction.payment
        let token = payment.applicationUsername.flatMap(UUID.init(uuidString:))
        let objectOwner: UUID?
        do { objectOwner = try observedOwner(transaction, payment: payment, token: token, purchasing: transaction.transactionState == .purchasing) }
        catch {
            if let tid = transaction.transactionIdentifier { verificationErrors[tid] = error }
            if let id = waiting?.id, submittedPayments[id] === payment || token == id { endInteraction(id, result: .failure(error)) }
            if transaction.transactionState == .failed, finishRequested.insert(ObjectIdentifier(transaction)).inserted {
                SKPaymentQueue.default().finishTransaction(transaction)
            }
            return
        }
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
                   intent.transaction == nil, intent.product == payment.productIdentifier,
                   intent.quantity == payment.quantity, objectOwner == nil || token == nil || objectOwner == token {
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
                    if !deferred {
                        submittedPayments.removeValue(forKey: id)
                        if intent.supportsSupplierDirect { CommunityOrderRecoveryKey.remove(id) }
                    }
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

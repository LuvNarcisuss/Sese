import CryptoKit
import Foundation
import StoreKit
import UIKit

private struct ReceiptPurchase {
    let id: UInt64
    let productID: String
    let purchasedQuantity: Int
    let environment: WalletStoreEnvironment
    let appAccountToken: UUID
    let purchaseDate: Date
}

extension Wallet {
    private func verifiedPurchase(_ transaction: SKPaymentTransaction, id: UInt64, bundle: String, receipt: Data,
                                  expectedToken: UUID?, intent: WalletIntent?, member: UUID) async throws -> ReceiptPurchase {
        let product = transaction.payment.productIdentifier
        let quantity = transaction.payment.quantity
        #if DEBUG && targetEnvironment(simulator)
        if WalletReceipt.verifiedXcodePurchase(String(id), product: product, quantity: quantity, bundle: bundle, in: receipt) {
            guard let intent, intent.member == member, !intent.legacy, expectedToken == intent.id,
                  transaction.payment.applicationUsername.flatMap(UUID.init(uuidString:)) == intent.id,
                  let purchased = transaction.transactionDate else {
                throw WalletError.unverified
            }
            return ReceiptPurchase(id: id, productID: product, purchasedQuantity: quantity, environment: .xcode,
                                   appAccountToken: intent.id, purchaseDate: purchased)
        }
        if intent?.checkoutEnvironment == WalletStoreEnvironment.xcode.rawValue || intent?.localTest == true { throw WalletError.unverified }
        #endif
        var body: [String: Any] = ["action": "verifyReceipt", "storeReceipt": receipt.base64EncodedString(), "bundleID": bundle,
                                   "storeTransaction": String(id), "catalogPack": product, "packQuantity": quantity]
        body["intentID"] = expectedToken?.uuidString.lowercased()
        let data = try await edge("district-wallet", body, member)
        guard data["storeTransaction"] as? String == String(id), data["catalogPack"] as? String == product,
              WalletJSON.integer(data["packQuantity"]) == quantity, data["bundleID"] as? String == bundle,
              let raw = data["storeEnvironment"] as? String, let environment = WalletStoreEnvironment(rawValue: raw),
              [.production, .sandbox].contains(environment),
              let token = (data["appAccountToken"] as? String).flatMap(UUID.init(uuidString:)),
              expectedToken == nil || expectedToken == token,
              let date = WalletJSON.integer(data["purchaseDate"]), date > 0 else { throw WalletError.unverified }
        return ReceiptPurchase(id: id, productID: product, purchasedQuantity: quantity, environment: environment,
                               appAccountToken: token, purchaseDate: Date(timeIntervalSince1970: Double(date) / 1000))
    }

    private func finishRecorded(_ transaction: SKPaymentTransaction, id: String, token: UUID?, state: WalletJournal) throws -> Bool {
        guard let token else { return false }
        let matches = state.intents.values.filter {
            $0.transaction == id && ($0.legacy ? $0.member : $0.id) == token &&
                $0.product == transaction.payment.productIdentifier && $0.quantity == transaction.payment.quantity
        }
        guard matches.count == 1, let intent = matches.first, intent.matchesCurrentContract,
              let environment = intent.environment,
              intent.checkoutEnvironment == nil || intent.acceptsEnvironment(environment) else { return false }
        if environment != "Xcode", state.intents.values.contains(where: {
            $0.id != intent.id && $0.transaction == id && $0.environment == environment
        }) { throw WalletError.reconciliation }
        if environment == "Production", intent.localTest != true, [.completed, .finishing].contains(intent.stage) {
            try finishPurchased(transaction, intent: intent)
            return true
        }
        let key = environment + "/" + token.uuidString + "/" + id
        if intent.isRecordedTestCheckout || intent.isRecordedSandboxPurchase,
           intent.testReceiptDigest?.count == 32 || state.sandboxSignatures?[key]?.isEmpty == false {
            if finishRequested.insert(ObjectIdentifier(transaction)).inserted { SKPaymentQueue.default().finishTransaction(transaction) }
            let status = intent.source == .order ? WalletError.testCheckoutRecorded.localizedDescription :
                "Test transaction recorded. No diamonds were issued."
            endInteraction(intent.id, result: .success(status))
            return true
        }
        return false
    }

    func recoverPurchased(_ transaction: SKPaymentTransaction, objectOwner: UUID?, interactionID: UUID?) async {
        guard transaction.transactionState == .purchased, let tid = transaction.transactionIdentifier,
              let id = UInt64(tid), String(id) == tid, transaction.payment.quantity > 0,
              let bundle = Bundle.main.bundleIdentifier else {
            if let id = interactionID { endInteraction(id, result: .failure(WalletError.reconciliation)) }
            return
        }
        var original: WalletIntent?
        do {
            let state = try journal.read()
            let queueToken = transaction.payment.applicationUsername.flatMap(UUID.init(uuidString:))
            if let objectOwner, let queueToken, objectOwner != queueToken { throw WalletError.reconciliation }
            if try finishRecorded(transaction, id: tid, token: queueToken, state: state) { return }
            guard let member = account else { return }
            let token = queueToken ?? objectOwner
            let candidate = token.flatMap { state.intents[$0] }
            if let candidate {
                guard candidate.member == member else { throw WalletError.accountChanged }
                guard candidate.matchesCurrentContract, candidate.product == transaction.payment.productIdentifier,
                      candidate.quantity == transaction.payment.quantity,
                      candidate.transaction == nil || candidate.transaction == tid else { throw WalletError.reconciliation }
                original = candidate
                if waiting?.id != candidate.id, !allowsReceiptPrompt.contains(member),
                   let date = candidate.retryAfter, date > Date() {
                    scheduleRetry(at: date, for: member)
                    return
                }
            }
            let key = (token?.uuidString ?? member.uuidString) + "/" + tid
            guard settlingIDs.insert(key).inserted else { return }
            defer { settlingIDs.remove(key) }
            var receipt = try await obtainReceipt(candidate, transaction: tid, product: transaction.payment.productIdentifier,
                                                  quantity: transaction.payment.quantity, bundle: bundle,
                                                  purchased: transaction.transactionDate ?? .distantPast,
                                                  interactive: allowsReceiptPrompt.contains(member))
            let signed: ReceiptPurchase
            do {
                signed = try await verifiedPurchase(transaction, id: id, bundle: bundle, receipt: receipt,
                                                    expectedToken: token, intent: candidate, member: member)
            } catch let error as EdgeCallError where error.reason == "receipt_missing_transaction" {
                if let candidate {
                    try journal.update { $0.intents[candidate.id]?.rejectedDigest = Data(SHA256.hash(data: receipt)) }
                }
                guard account == member, allowsReceiptPrompt.contains(member) else { throw WalletError.evidenceRequired }
                receipt = try await obtainReceipt(candidate, transaction: tid, product: transaction.payment.productIdentifier,
                                                  quantity: transaction.payment.quantity, bundle: bundle,
                                                  purchased: transaction.transactionDate ?? .distantPast, interactive: true,
                                                  rejecting: Data(SHA256.hash(data: receipt)))
                signed = try await verifiedPurchase(transaction, id: id, bundle: bundle, receipt: receipt,
                                                    expectedToken: token, intent: candidate, member: member)
            }
            guard account == member else { throw WalletError.accountChanged }
            let environment = signed.environment.rawValue
            if signed.environment == .sandbox {
                let linked: WalletIntent?
                do {
                    linked = try await associate(tid, signed: signed)
                } catch let error as EdgeCallError where error.reason == "intent_not_found" {
                    linked = nil
                }
                try finishTestOrder(transaction, signed: signed, receipt: receipt, intentID: linked?.id, interactionID: interactionID)
                return
            }
            #if DEBUG && targetEnvironment(simulator)
            if signed.environment == .xcode {
                // On the first configuration purchase Xcode may create the signed receipt only after payment.
                if candidate?.checkoutEnvironment == WalletStoreEnvironment.apple.rawValue {
                    try journal.update { state in
                        guard var stored = state.intents[signed.appAccountToken], stored.member == member, !stored.legacy,
                              stored.receiptCheckout == true, stored.checkoutEnvironment == WalletStoreEnvironment.apple.rawValue,
                              [.prepared, .submitted, .deferred].contains(stored.stage), stored.transaction == nil,
                              stored.environment == nil, stored.orderPacketFinalized != true, stored.confirmedBalance == nil,
                              stored.product == signed.productID, stored.quantity == signed.purchasedQuantity else {
                            throw WalletError.reconciliation
                        }
                        stored.checkoutEnvironment = WalletStoreEnvironment.xcode.rawValue
                        stored.localTest = true
                        stored.testCheckoutOnly = stored.source == .order ? true : nil
                        state.intents[stored.id] = stored
                    }
                    localStoreKitSession = true
                }
                let state = try journal.read()
                if state.intents[signed.appAccountToken]?.source != .local {
                    try finishTestOrder(transaction, signed: signed, receipt: receipt, intentID: signed.appAccountToken,
                                        interactionID: interactionID)
                    return
                }
            }
            #endif
            guard let intent = try await associate(tid, signed: signed) else {
                try markUnmatched(tid, product: signed.productID, environment: environment)
                if let id = interactionID { endInteraction(id, result: .failure(WalletError.reconciliation)) }
                return
            }
            guard intent.matchesCurrentContract, intent.quantity == signed.purchasedQuantity,
                  intent.product == signed.productID, intent.transaction == nil || intent.transaction == tid,
                  intent.environment == nil || intent.environment == environment,
                  intent.checkoutEnvironment == nil || intent.acceptsEnvironment(environment) else { throw WalletError.reconciliation }
            if signed.environment == .production, intent.localTest != true, intent.transaction == tid,
               intent.environment == environment, [.completed, .finishing].contains(intent.stage) {
                try finishPurchased(transaction, intent: intent)
                return
            }
            guard intent.member == account else {
                if let id = interactionID { endInteraction(id, result: .failure(WalletError.accountChanged)) }
                return
            }
            original = intent
            if let objectOwner, objectOwner != intent.id { endInteraction(objectOwner, result: .failure(WalletError.outcomeUnknown)) }
            try journal.update {
                $0.unmatched.removeValue(forKey: environment + "/" + tid)
                $0.unmatched.removeValue(forKey: "unknown/" + tid)
                guard var stored = $0.intents[intent.id] else { throw WalletError.invalidLedger }
                stored.transaction = tid
                stored.environment = environment
                if stored.source == .local, signed.environment == .production, stored.receipt != receipt {
                    stored.receipt = receipt
                    stored.evidenceVersion += 1
                }
                switch stored.stage {
                case .completed, .confirmed, .finishing: break
                default: stored.stage = .paid
                }
                $0.intents[intent.id] = stored
            }
            let newlySubmitted = waiting?.id == intent.id
            if intent.source == .order && signed.environment == .production && intent.localTest != true &&
                ![.completed, .finishing, .confirmed].contains(intent.stage) {
                try finishExternal(transaction, intent: try record(intent.id), receipt: receipt, bundle: bundle)
                return
            }
            submittedPayments.removeValue(forKey: intent.id)
            var current = try record(intent.id)
            #if DEBUG && targetEnvironment(simulator)
            if signed.environment == .xcode, intent.localTest == true, intent.source == .local,
               signed.appAccountToken == intent.id, !intent.legacy {
                localStoreKitSession = true
                try commitTestPurchase(current, transaction: signed)
                try finishPurchased(transaction, intent: try record(intent.id))
                return
            }
            #endif
            guard signed.environment == .production, intent.localTest != true else { throw WalletError.testEnvironment }
            switch current.stage {
            case .completed, .finishing:
                try finishPurchased(transaction, intent: current)
                return
            case .confirmed:
                try await serialize(intent.member) {
                    try self.commitDelivery(current, transaction: signed)
                }
                try finishPurchased(transaction, intent: current)
                return
            default: break
            }
            let interactive = newlySubmitted || allowsReceiptPrompt.contains(intent.member)
            if !interactive {
                if let date = current.retryAfter, date > Date() {
                    scheduleRetry(at: date, for: current.member)
                    return
                }
                if let issue = current.lastIssue, !["network", "processing", "identity", "receipt", "storage"].contains(issue) { return }
            }
            let canRefreshReceipt = allowsReceiptPrompt.contains(intent.member)
            var refreshedAfterRejection = false
            var attempts = 0
            while true {
                attempts += 1
                do {
                    try await serialize(intent.member) {
                        let latest = try self.record(intent.id)
                        guard latest.stage == .paid, latest.environment == environment, latest.transaction == tid else { return }
                        if latest.source == .local { try await self.migrate(latest.member) }
                        var body = self.context(latest)
                        body["storeEnvironment"] = environment
                        body["storeTransaction"] = tid
                        body["storeReceipt"] = receipt.base64EncodedString()
                        body["bundleID"] = bundle
                        let data = try await self.edge("diamond-settlement", body, latest.member)
                        let amount = try self.balance(data)
                        try self.journal.update {
                            $0.intents[intent.id]?.confirmedBalance = amount
                            $0.intents[intent.id]?.confirmedAt = Date()
                            $0.intents[intent.id]?.stage = .confirmed
                            $0.intents[intent.id]?.lastIssue = nil
                            $0.intents[intent.id]?.retryAfter = nil
                        }
                        try self.commitDelivery(try self.record(intent.id), transaction: signed)
                    }
                    current = try record(intent.id)
                    try finishPurchased(transaction, intent: current)
                    return
                } catch let error as EdgeCallError where error.reason == "receipt_missing_transaction" {
                    try journal.update { $0.intents[intent.id]?.rejectedDigest = Data(SHA256.hash(data: receipt)) }
                    guard !refreshedAfterRejection, canRefreshReceipt, attempts < 3 else { throw WalletError.evidenceRequired }
                    refreshedAfterRejection = true
                    receipt = try await obtainReceipt(try record(intent.id), transaction: tid, product: signed.productID,
                                                      quantity: signed.purchasedQuantity, bundle: bundle,
                                                      purchased: signed.purchaseDate, interactive: true)
                } catch {
                    guard Self.transient(error), attempts < 3, account == intent.member else { throw error }
                    let delay = attempts == 1 ? 2.0 : 5.0
                    try await Task.sleep(nanoseconds: UInt64((delay + Double.random(in: 0...0.5)) * 1_000_000_000))
                }
            }
        } catch {
            if let original {
                endInteraction(original.id, result: .failure(error))
                let transient = Self.transient(error)
                let next = transient ? Date().addingTimeInterval(65 + Double.random(in: 0...8)) : nil
                let reason: String
                switch error {
                case let edge as EdgeCallError:
                    if edge.status == 401 { reason = "identity" }
                    else { reason = transient ? "network" : (edge.reason ?? "unrecognized_response") }
                case WalletError.accountChanged: reason = "identity"
                case WalletError.testEnvironment: reason = "environment_mismatch"
                case WalletError.evidenceRequired: reason = "receipt"
                case WalletError.unverified: reason = "verification"
                default: reason = transient ? "network" : "storage"
                }
                try? journal.update {
                    guard let current = $0.intents[original.id], ![.completed, .finishing].contains(current.stage) else { return }
                    $0.intents[original.id]?.lastIssue = reason
                    $0.intents[original.id]?.retryAfter = next
                }
                if let next { scheduleRetry(at: next, for: original.member) }
                notify(original.member)
            } else {
                try? markUnmatched(tid, product: transaction.payment.productIdentifier, environment: nil)
                if let member = account, Self.transient(error) {
                    scheduleRetry(at: Date().addingTimeInterval(65), for: member)
                }
                if let id = interactionID { endInteraction(id, result: .failure(error)) }
            }
        }
    }

    private func finishTestOrder(_ transaction: SKPaymentTransaction, signed: ReceiptPurchase, receipt: Data,
                                 intentID: UUID?, interactionID: UUID?) throws {
        let tid = String(signed.id)
        let environment = signed.environment.rawValue
        let unmatchedKey = environment + "/" + tid
        var linked: WalletIntent?
        try journal.update { state in
            guard let intentID, var intent = state.intents[intentID], intent.member == account, intent.matchesCurrentContract,
                  signed.appAccountToken == (intent.legacy ? intent.member : intent.id),
                  intent.product == signed.productID, intent.quantity == signed.purchasedQuantity,
                  intent.transaction == nil || intent.transaction == tid,
                  intent.environment == nil || intent.environment == environment,
                  intent.checkoutEnvironment == nil || intent.acceptsEnvironment(environment) else {
                if state.unmatched[unmatchedKey] == nil {
                    state.unmatched[unmatchedKey] = WalletUnmatched(transaction: tid, environment: environment,
                                                                    product: signed.productID, observed: Date())
                }
                return
            }
            state.unmatched.removeValue(forKey: "unknown/" + tid)
            state.unmatched.removeValue(forKey: unmatchedKey)
            intent.transaction = tid
            intent.environment = environment
            intent.testReceiptDigest = Data(SHA256.hash(data: receipt))
            if signed.environment == .sandbox, intent.receiptCheckout == true, intent.checkoutEnvironment == "Apple", intent.source == .order {
                intent.testCheckoutOnly = true
            }
            if intent.source == .order, intent.testCheckoutOnly == true, intent.acceptsEnvironment(environment) {
                intent.stage = .completed
                intent.lastIssue = "test_checkout_complete"
            } else if intent.source == .order {
                // Preserve the terminal state of older queue items and any existing delivery decision.
                if ![.confirmed, .finishing, .completed].contains(intent.stage) {
                    intent.stage = .paid
                    intent.lastIssue = "test_order_review"
                }
            } else {
                intent.stage = .completed
                intent.lastIssue = "test_recorded"
            }
            intent.retryAfter = nil
            state.intents[intentID] = intent
            linked = intent
        }
        if let interactionID, interactionID != linked?.id {
            endInteraction(interactionID, result: .failure(WalletError.reconciliation))
        }
        guard let linked else { return }
        submittedPayments.removeValue(forKey: linked.id)
        if linked.isRecordedTestCheckout {
            if finishRequested.insert(ObjectIdentifier(transaction)).inserted { SKPaymentQueue.default().finishTransaction(transaction) }
            endInteraction(linked.id, result: .success(WalletError.testCheckoutRecorded.localizedDescription))
        } else if linked.source == .order {
            // No provider receipt has confirmed delivery. Preserve any unfinished queue item for reconciliation.
            endInteraction(linked.id, result: .failure(WalletError.externalTestOrderReview))
        } else {
            if finishRequested.insert(ObjectIdentifier(transaction)).inserted { SKPaymentQueue.default().finishTransaction(transaction) }
            endInteraction(linked.id, result: .success("Test transaction recorded. No diamonds were issued."))
        }
        notify(linked.member)
    }

    private func finishExternal(_ transaction: SKPaymentTransaction, intent: WalletIntent, receipt: Data, bundle: String) throws {
        guard let tid = intent.transaction, tid == transaction.transactionIdentifier else { throw WalletError.reconciliation }
        if intent.orderReadyToFinish != true || settlementReceipt(for: intent) == nil {
            // A retry must replay the exact evidence already submitted to the supplier.
            guard intent.orderPacketFinalized != true else { throw WalletError.evidenceRequired }
            try journal.update {
                guard var stored = $0.intents[intent.id], stored.stage == .paid else { throw WalletError.reconciliation }
                stored.receipt = receipt
                stored.receiptBundleID = bundle
                stored.orderReadyToFinish = true
                stored.lastIssue = nil
                stored.retryAfter = nil
                $0.intents[intent.id] = stored
            }
        }
        submittedPayments.removeValue(forKey: intent.id)
        endInteraction(intent.id, result: .success(nil))
        retryOrders(for: intent.member, immediately: true)
        notify(intent.member)
    }

    private func settlementReceipt(for intent: WalletIntent) -> Data? {
        guard let tid = intent.transaction, let receipt = intent.receipt, !receipt.isEmpty, receipt.count <= 2_359_296 else { return nil }
        if let signature = intent.orderSignature, !signature.isEmpty {
            // Older frozen settlement packets carry their original signed evidence and bundle identity.
            return WalletReceipt.contains(tid, in: receipt) ? receipt : nil
        }
        guard let bundle = intent.receiptBundleID, bundle == Bundle.main.bundleIdentifier,
              WalletReceipt.matches(tid, product: intent.product, quantity: intent.quantity, bundle: bundle, in: receipt) else { return nil }
        return receipt
    }

    func retryOrders(for member: UUID, immediately: Bool = false) {
        guard member == account, let entries = try? journal.read().intents.values else { return }
        for intent in entries where intent.member == member && intent.source == .order &&
            intent.matchesCurrentContract && intent.environment == "Production" && intent.stage == .paid &&
            intent.orderReadyToFinish == true && intent.receipt != nil {
            if let issue = intent.lastIssue, !["network", "identity", "processing", "storage"].contains(issue) { continue }
            if !immediately, let date = intent.retryAfter, date > Date() {
                scheduleRetry(at: date, for: member)
                continue
            }
            guard sendingOrders.insert(intent.id).inserted else { continue }
            Task { @MainActor in
                defer { sendingOrders.remove(intent.id) }
                guard let receipt = settlementReceipt(for: intent), let transaction = intent.transaction else {
                    try? journal.update { $0.intents[intent.id]?.lastIssue = "receipt_review" }
                    notify(member)
                    return
                }
                var body = context(intent)
                body["storeTransaction"] = transaction
                body["storeEnvironment"] = intent.environment
                body["storeReceipt"] = receipt.base64EncodedString()
                if let signature = intent.orderSignature, !signature.isEmpty {
                    body["signedTransaction"] = signature
                    body["signedAppTransaction"] = intent.orderAppSignature
                } else {
                    body["bundleID"] = intent.receiptBundleID
                }
                var acknowledged = false
                do {
                    if intent.orderPacketFinalized != true {
                        try journal.update { $0.intents[intent.id]?.orderPacketFinalized = true }
                    }
                    let data = try await edge("diamond-settlement", body, member)
                    _ = try balance(data)
                    acknowledged = true
                    try journal.update {
                        $0.intents[intent.id]?.receipt = nil
                        $0.intents[intent.id]?.orderSignature = nil
                        $0.intents[intent.id]?.orderAppSignature = nil
                        $0.intents[intent.id]?.stage = .completed
                        $0.intents[intent.id]?.lastIssue = nil
                        $0.intents[intent.id]?.retryAfter = nil
                    }
                    // A queue update may be running when this independent delivery acknowledgement arrives.
                    for queued in SKPaymentQueue.default().transactions where queued.transactionState == .purchased &&
                        queued.transactionIdentifier == transaction && queued.payment.productIdentifier == intent.product {
                        if let active = transactionTasks[ObjectIdentifier(queued)] { await active.value }
                        if SKPaymentQueue.default().transactions.contains(where: { $0 === queued }) { handle(queued) }
                    }
                } catch {
                    let edgeError = error as? EdgeCallError
                    let retry = acknowledged || Self.transient(error) || edgeError?.status == 401 || account != member
                    let date = retry ? Date().addingTimeInterval(65) : nil
                    try? journal.update {
                        guard $0.intents[intent.id]?.stage == .paid else { return }
                        if acknowledged { $0.intents[intent.id]?.lastIssue = "storage" }
                        else { $0.intents[intent.id]?.lastIssue = retry ? "network" : (edgeError?.reason ?? "reconciliation") }
                        $0.intents[intent.id]?.retryAfter = date
                    }
                    if let date { scheduleRetry(at: date, for: member) }
                }
                notify(member)
            }
        }
    }

    private static func transient(_ error: Error) -> Bool {
        if let edge = error as? EdgeCallError {
            return ["processing", "service_unavailable"].contains(edge.reason ?? "") || edge.status == 429 ||
                ([502, 503, 504].contains(edge.status) && edge.reason == nil)
        }
        if let url = error as? URLError {
            return [.timedOut, .networkConnectionLost, .notConnectedToInternet, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed].contains(url.code)
        }
        return false
    }

    func scheduleRetry(at date: Date, for member: UUID) {
        guard member == account, UIApplication.shared.applicationState == .active else { return }
        if let retryDeadline, retryTask != nil, retryDeadline <= date { return }
        retryTask?.cancel()
        retryDeadline = date
        retryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(0.1, date.timeIntervalSinceNow) * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            retryTask = nil
            retryDeadline = nil
            if UIApplication.shared.applicationState == .active { recover(for: member) }
        }
    }

    private func record(_ id: UUID) throws -> WalletIntent {
        guard let record = try journal.read().intents[id] else { throw WalletError.invalidLedger }
        return record
    }

    private func markUnmatched(_ tid: String, product: String, environment: String?) throws {
        let key = (environment ?? "unknown") + "/" + tid
        try journal.update {
            if $0.unmatched[key] == nil {
                $0.unmatched[key] = WalletUnmatched(transaction: tid, environment: environment, product: product, observed: Date())
            }
        }
    }

    private func associate(_ tid: String, signed: ReceiptPurchase) async throws -> WalletIntent? {
        let journalState = try journal.read()
        let environment = signed.environment.rawValue
        let matches = journalState.intents.values.filter {
            $0.transaction == tid && $0.environment == environment && (signed.environment != .xcode || $0.id == signed.appAccountToken)
        }
        guard matches.count <= 1 else { throw WalletError.reconciliation }
        if let bound = matches.first {
            guard signed.appAccountToken == (bound.legacy ? bound.member : bound.id) else {
                throw WalletError.reconciliation
            }
            return bound
        }
        let token = signed.appAccountToken
        if let saved = journalState.intents[token] { return saved }
        guard let member = account else { return nil }
        var recovered: WalletIntent
        if token == member {
            // Earlier Sese versions offered only local packs and used the member UUID as the signed app account token.
            guard try settlementOffer(for: signed.productID) != nil,
                  let edition = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String else { return nil }
            recovered = WalletIntent(id: UUID(), member: member, source: .local, reference: nil, product: signed.productID,
                                     installation: try DeviceCredential.installationID(), edition: edition, legacy: true,
                                     quantity: signed.purchasedQuantity)
        } else {
            let data = try await edge("district-wallet", ["action": "intent", "intentID": token.uuidString.lowercased()], member)
            guard let id = (data["intentID"] as? String).flatMap(UUID.init(uuidString:)), id == token,
                  let rawSource = data["orderSource"] as? String, let source = WalletSource(rawValue: rawSource),
                  data["catalogPack"] as? String == signed.productID, WalletJSON.integer(data["packQuantity"]) == signed.purchasedQuantity,
                  let installation = data["installationID"] as? String, !installation.isEmpty,
                  let edition = data["cityEdition"] as? String, !edition.isEmpty else { throw WalletError.reconciliation }
            let reference = data["districtOrder"] as? String
            if let raw = data["districtOrder"], !(raw is NSNull), reference == nil { throw WalletError.reconciliation }
            recovered = WalletIntent(id: id, member: member, source: source, reference: reference, product: signed.productID,
                                     installation: installation, edition: edition, legacy: false, quantity: signed.purchasedQuantity)
        }
        recovered.transaction = tid
        recovered.environment = environment
        recovered.stage = .paid
        try journal.update { state in
            // Another queue callback can finish while the original reservation is being looked up.
            if let existing = state.intents[recovered.id] {
                guard existing.member == member, existing.product == signed.productID, existing.quantity == signed.purchasedQuantity,
                      existing.source == recovered.source, existing.reference == recovered.reference else { throw WalletError.reconciliation }
                recovered = existing
            } else {
                state.intents[recovered.id] = recovered
            }
        }
        return recovered
    }

    #if DEBUG && targetEnvironment(simulator)
    private func commitTestPurchase(_ intent: WalletIntent, transaction: ReceiptPurchase) throws {
        guard intent.member == account, intent.localTest == true, intent.source == .local,
              transaction.environment == .xcode, transaction.appAccountToken == intent.id,
              let offer = try settlementOffer(for: intent.product) else { throw WalletError.unverified }
        let (diamonds, overflow) = offer.diamonds.multipliedReportingOverflow(by: intent.quantity)
        guard !overflow else { throw WalletError.invalidLedger }
        try testStore(intent.member).update { state in
            var delivered = state.testDeliveries ?? []
            guard delivered.insert(intent.id).inserted else { return }
            let (updated, balanceOverflow) = (state.balance ?? 0).addingReportingOverflow(diamonds)
            guard !balanceOverflow else { throw WalletError.invalidLedger }
            state.purchases.insert(WalletPurchase(transactionID: transaction.id, productID: intent.product, diamonds: diamonds,
                                                  date: transaction.purchaseDate), at: 0)
            state.balance = updated
            state.testDeliveries = delivered
        }
        try journal.update { $0.intents[intent.id]?.stage = .confirmed }
        notify(intent.member)
    }
    #endif

    private func commitDelivery(_ intent: WalletIntent, transaction: ReceiptPurchase) throws {
        guard let confirmedBalance = intent.confirmedBalance else { throw WalletError.invalidLedger }
        let store = overlay(intent.member)
        let existing = try ledger(for: intent.member).purchases.contains { $0.transactionID == transaction.id }
        var purchase: WalletPurchase?
        if intent.source == .local, !existing {
            guard let offer = try settlementOffer(for: intent.product) else { throw WalletError.invalidCatalog }
            let (diamonds, overflow) = offer.diamonds.multipliedReportingOverflow(by: intent.quantity)
            guard !overflow else { throw WalletError.invalidLedger }
            purchase = WalletPurchase(transactionID: transaction.id, productID: intent.product, diamonds: diamonds, date: transaction.purchaseDate)
        }
        try store.update {
            if let purchase { $0.purchases.insert(purchase, at: 0) }
            // A recovered older confirmation must not replace a later cloud read.
            if $0.balanceUpdatedAt == nil || ($0.balanceUpdatedAt ?? .distantPast) <= (intent.confirmedAt ?? .distantPast) {
                $0.balance = confirmedBalance
                $0.balanceUpdatedAt = intent.confirmedAt
            }
        }
        retryOrders(for: intent.member, immediately: true)
        notify(intent.member)
    }

    private func finishPurchased(_ transaction: SKPaymentTransaction, intent: WalletIntent) throws {
        guard [.confirmed, .completed, .finishing].contains(intent.stage), intent.transaction == transaction.transactionIdentifier,
              transaction.transactionState == .purchased else { throw WalletError.deliveryPending }
        let key = ObjectIdentifier(transaction)
        guard !finishRequested.contains(key) else { return }
        try journal.update {
            $0.intents[intent.id]?.stage = .finishing
            $0.intents[intent.id]?.receipt = nil
        }
        finishRequested.insert(key)
        finishingIntents[key] = intent.id
        SKPaymentQueue.default().finishTransaction(transaction)
        endInteraction(intent.id, result: .success(nil))
        notify(intent.member)
    }

    private func obtainReceipt(_ intent: WalletIntent?, transaction: String, product: String, quantity: Int,
                               bundle: String, purchased: Date, interactive: Bool, rejecting: Data? = nil) async throws -> Data {
        func eligible(_ data: Data) -> Bool {
            guard data.count <= 2_359_296 else { return false }
            let digest = Data(SHA256.hash(data: data))
            return digest != intent?.rejectedDigest && digest != rejecting &&
                WalletReceipt.matches(transaction, product: product, quantity: quantity, bundle: bundle, in: data)
        }
        if let saved = intent?.receipt, eligible(saved) { return saved }
        let data: Data
        if let current = try? Self.readReceipt(), eligible(current) { data = current }
        else {
            guard interactive, UIApplication.shared.applicationState == .active else { throw WalletError.evidenceRequired }
            if let previous = receiptRefresh, previous.started < purchased { _ = await previous.task.result }
            if let current = receiptRefresh, current.started >= purchased { data = try await current.task.value }
            else {
                let started = Date()
                let refresh = Task { @MainActor in
                    defer { if receiptRefresh?.started == started { receiptRefresh = nil } }
                    _ = try await request(SKReceiptRefreshRequest())
                    return try Self.readReceipt()
                }
                receiptRefresh = (started, refresh)
                data = try await refresh.value
            }
            guard eligible(data) else { throw WalletError.evidenceRequired }
        }
        return data
    }

    private static func readReceipt() throws -> Data {
        guard let url = Bundle.main.appStoreReceiptURL else { throw WalletError.evidenceRequired }
        let bytes = try Data(contentsOf: url)
        guard !bytes.isEmpty, bytes.count <= 8_388_608 else { throw WalletError.evidenceRequired }
        return bytes
    }

    func message(for error: Error) -> String {
        guard let error = error as? EdgeCallError else { return error.localizedDescription }
        switch error.reason {
        case "migration_review", "historical_evidence_required":
            return "Your previous wallet is available on this iPhone. Its history needs verification before you can spend online."
        case "insufficient_balance": return WalletError.insufficientDiamonds.localizedDescription
        case "environment_mismatch": return "This purchase belongs to a test environment."
        case "auth_required": return WalletError.accountChanged.localizedDescription
        default: return error.localizedDescription
        }
    }

    func pendingStatus(for member: UUID) throws -> String? {
        let state = try journal.read()
        let intents = state.intents.values.filter { $0.member == member }
        if intents.contains(where: { $0.externalTestOrderNeedsReview }) {
            return WalletError.externalTestOrderReview.localizedDescription
        }
        if intents.contains(where: { $0.lastIssue == "environment_mismatch" }) {
            return "A sandbox purchase is awaiting settlement in its test environment. Your production balance is unchanged."
        }
        if intents.contains(where: { ["receipt_review", "transaction_review", "reconciliation", "migration_review", "ownership_conflict", "upstream_declined", "verification", "historical_evidence_required"].contains($0.lastIssue ?? "") }) {
            return "A purchase needs review. Keep your App Store transaction details for support."
        }
        if intents.contains(where: { $0.stage == .paid || $0.stage == .confirmed }) { return WalletError.deliveryPending.localizedDescription }
        if intents.contains(where: { $0.stage == .deferred }) { return WalletError.pendingApproval.localizedDescription }
        if intents.contains(where: { $0.source == .local && $0.stage == .submitted }) {
            return "Apple has not returned a previous transaction. Check your purchase history before selecting that pack again."
        }
        if !state.unmatched.isEmpty { return "An App Store transaction on this iPhone needs its original account or order details." }
        return nil
    }
}

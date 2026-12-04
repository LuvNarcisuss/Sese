import CoreFoundation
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

private enum ReceiptVerification {
    case bound(ReceiptPurchase)
    case sandboxQueueOnly(Date)
}

extension Wallet {
    private func verifiedPurchase(_ transaction: SKPaymentTransaction, id: UInt64, bundle: String, receipt: Data,
                                  expectedToken: UUID?, intent: WalletIntent?, member: UUID) async throws -> ReceiptVerification {
        let product = transaction.payment.productIdentifier
        let quantity = transaction.payment.quantity
        #if DEBUG && targetEnvironment(simulator)
        if WalletReceipt.verifiedXcodePurchase(String(id), product: product, quantity: quantity, bundle: bundle, in: receipt) {
            guard let intent, intent.member == member, !intent.legacy, expectedToken == intent.id,
                  transaction.payment.applicationUsername.flatMap(UUID.init(uuidString:)) == intent.id,
                  let purchased = transaction.transactionDate else {
                throw WalletError.unverified
            }
            return .bound(ReceiptPurchase(id: id, productID: product, purchasedQuantity: quantity, environment: .xcode,
                                          appAccountToken: intent.id, purchaseDate: purchased))
        }
        if intent?.checkoutEnvironment == WalletStoreEnvironment.xcode.rawValue || intent?.localTest == true { throw WalletError.unverified }
        #endif
        // Earlier sandbox-only checkouts may predate server-side reservations.
        let legacyTest = intent?.testCheckoutOnly == true && intent?.checkoutEnvironment == "Sandbox" &&
            intent?.externalTestOrderNeedsReview == false && intent?.id == expectedToken
        var body: [String: Any] = ["action": "verifyReceipt", "storeReceipt": receipt.base64EncodedString(), "bundleID": bundle,
                                   "storeTransaction": String(id), "catalogPack": product, "packQuantity": quantity]
        if !legacyTest { body["sandboxQueueRecovery"] = true }
        body["intentID"] = expectedToken?.uuidString.lowercased()
        let data = try await edge("district-wallet", body, member)
        guard data["storeTransaction"] as? String == String(id), data["catalogPack"] as? String == product,
              WalletJSON.integer(data["packQuantity"]) == quantity, data["bundleID"] as? String == bundle,
              let raw = data["storeEnvironment"] as? String, let environment = WalletStoreEnvironment(rawValue: raw),
              [.production, .sandbox].contains(environment),
              let date = WalletJSON.integer(data["purchaseDate"]), date > 0 else { throw WalletError.unverified }
        let purchased = Date(timeIntervalSince1970: Double(date) / 1000)
        if let queueOnly = data["sandboxQueueOnly"] {
            guard let flag = queueOnly as? NSNumber, CFGetTypeID(flag) == CFBooleanGetTypeID(), flag.boolValue,
                  !legacyTest, environment == .sandbox, data["appAccountToken"] == nil else { throw WalletError.unverified }
            return .sandboxQueueOnly(purchased)
        }
        guard let token = (data["appAccountToken"] as? String).flatMap(UUID.init(uuidString:)),
              (environment == .sandbox && !legacyTest) || expectedToken == nil || expectedToken == token else { throw WalletError.unverified }
        return .bound(ReceiptPurchase(id: id, productID: product, purchasedQuantity: quantity, environment: environment,
                                      appAccountToken: token, purchaseDate: purchased))
    }

    private func finishRecorded(_ transaction: SKPaymentTransaction, id: String, token: UUID?, state: WalletJournal) throws -> WalletStoreEnvironment? {
        guard let token else { return nil }
        let matches = state.intents.values.filter {
            $0.transaction == id && ($0.legacy ? $0.member : $0.id) == token &&
                $0.product == transaction.payment.productIdentifier && $0.quantity == transaction.payment.quantity
        }
        guard matches.count == 1, let intent = matches.first, intent.matchesCurrentContract,
              let environment = intent.environment,
              intent.checkoutEnvironment == nil || intent.acceptsEnvironment(environment) else { return nil }
        if let account, intent.member != account { throw WalletError.accountChanged }
        if environment != "Xcode", state.intents.values.contains(where: {
            $0.id != intent.id && $0.transaction == id && $0.environment == environment
        }) { throw WalletError.reconciliation }
        if (environment == "Production" && intent.localTest != true && [.completed, .finishing].contains(intent.stage)) ||
            intent.isDeliveredSandboxOrder {
            try finishPurchased(transaction, intent: intent)
            return WalletStoreEnvironment(rawValue: environment)
        }
        let key = environment + "/" + token.uuidString + "/" + id
        if intent.isRecordedTestCheckout || intent.isRecordedSandboxPurchase,
           intent.testReceiptDigest?.count == 32 || state.sandboxSignatures?[key]?.isEmpty == false {
            if finishRequested.insert(ObjectIdentifier(transaction)).inserted { SKPaymentQueue.default().finishTransaction(transaction) }
            let status = intent.source == .order ? WalletError.testCheckoutRecorded.localizedDescription :
                "Test transaction recorded. No diamonds were issued."
            endInteraction(intent.id, result: .success(status))
            return WalletStoreEnvironment(rawValue: environment)
        }
        return nil
    }

    func recoverPurchased(_ transaction: SKPaymentTransaction, objectOwner: UUID?, interactionID: UUID?) async {
        guard transaction.transactionState == .purchased, let tid = transaction.transactionIdentifier,
              let id = UInt64(tid), String(id) == tid, transaction.payment.quantity > 0,
              let bundle = Bundle.main.bundleIdentifier else {
            if let id = interactionID { endInteraction(id, result: .failure(WalletError.reconciliation)) }
            return
        }
        let attemptedMember = account
        verificationErrors.removeValue(forKey: tid)
        var sandboxNotice: SandboxCheckoutNotice?
        defer { releaseUnattributedWait(after: transaction, interactionID: interactionID, member: attemptedMember, notice: sandboxNotice) }
        var original: WalletIntent?
        do {
            var state = try journal.read()
            let queueToken = transaction.payment.applicationUsername.flatMap(UUID.init(uuidString:))
            let differentHints = objectOwner != nil && queueToken != nil && objectOwner != queueToken
            let token = queueToken ?? objectOwner
            let directHints = [queueToken, objectOwner].compactMap { $0 }.filter(WalletIntent.isSupplierDirectID)
            if !differentHints, let token, let saved = state.intents[token], saved.isDeliveredSupplierOrder,
               saved.transaction == tid, saved.product == transaction.payment.productIdentifier,
               saved.quantity == transaction.payment.quantity {
                guard account == nil || account == saved.member else { throw WalletError.accountChanged }
                try finishPurchased(transaction, intent: saved)
                return
            }
            if !directHints.isEmpty {
                guard !differentHints, let id = directHints.first, let member = account else { throw WalletError.reconciliation }
                if state.intents[id] == nil {
                    guard let saved = try CommunityOrderRecoveryKey.load(id, for: member), saved.id == id,
                          saved.member == member, saved.supportsSupplierDirect else { throw WalletError.previousPurchasePending }
                    try journal.update { if $0.intents[id] == nil { $0.intents[id] = saved } }
                    state = try journal.read()
                }
                guard let intent = state.intents[id], intent.supplierDirect == true,
                      intent.supportsSupplierDirect || (intent.localTest == true && intent.checkoutEnvironment == "Xcode") else {
                    throw WalletError.reconciliation
                }
            }
            let directMatches = state.intents.values.filter { $0.supportsSupplierDirect && $0.transaction == tid }
            guard directMatches.count <= 1, !differentHints || directMatches.isEmpty,
                  directMatches.first.map({ token == nil || token == $0.id }) ?? true else { throw WalletError.reconciliation }
            if !differentHints, let finished = try finishRecorded(transaction, id: tid, token: queueToken, state: state) {
                if finished == .sandbox { sandboxNotice = .earlierOrder }
                return
            }
            guard let member = account else { return }
            if let objectOwner, state.intents[objectOwner]?.member != member { throw WalletError.accountChanged }
            let candidate = token.flatMap { state.intents[$0] } ?? directMatches.first
            if token == nil, candidate == nil, state.sandboxQueueReceipts?[tid] == nil,
               !state.intents.values.contains(where: { $0.transaction == tid }), state.intents.values.contains(where: {
                   $0.supportsSupplierDirect && [.submitted, .deferred, .paid].contains($0.stage) && $0.transaction == nil &&
                       $0.product == transaction.payment.productIdentifier && $0.quantity == transaction.payment.quantity
               }) {
                // The SKU protects the unknown callback from being consumed. It cannot identify its owner.
                throw WalletError.previousPurchasePending
            }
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
            if let candidate, candidate.supportsSupplierDirect {
                guard !differentHints else { throw WalletError.reconciliation }
                try await recoverSupplierOrder(transaction, id: tid, bundle: bundle, intent: candidate)
                return
            }
            var receipt = try await obtainReceipt(candidate, transaction: tid, product: transaction.payment.productIdentifier,
                                                  quantity: transaction.payment.quantity, bundle: bundle,
                                                  purchased: transaction.transactionDate ?? .distantPast,
                                                  interactive: allowsReceiptPrompt.contains(member))
            let verification: ReceiptVerification
            do {
                verification = try await verifiedPurchase(transaction, id: id, bundle: bundle, receipt: receipt,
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
                verification = try await verifiedPurchase(transaction, id: id, bundle: bundle, receipt: receipt,
                                                    expectedToken: token, intent: candidate, member: member)
            }
            guard account == member else { throw WalletError.accountChanged }
            receiptRetries.cancelPending(for: tid)
            let signed: ReceiptPurchase
            switch verification {
            case .sandboxQueueOnly(let purchased):
                let current = try journal.read()
                // A callback can arrive without either local hint. Protect its independent receipt
                // while a submitted checkout could be waiting for it. Only Apple can establish ownership.
                let possibleCheckout = token == nil && current.sandboxQueueReceipts?[tid] == nil &&
                    current.intents.values.contains {
                        $0.member == member && $0.supportsSandboxFulfillment && [.submitted, .deferred, .paid].contains($0.stage) &&
                            $0.product == transaction.payment.productIdentifier && $0.quantity == transaction.payment.quantity &&
                            ($0.transaction == nil || $0.transaction == tid) && ($0.environment == nil || $0.environment == "Sandbox")
                    }
                var awaitingBinding = possibleCheckout || current.pendingSandboxReceipts?[tid] != nil ||
                    [candidate, objectOwner.flatMap { state.intents[$0] }].contains { $0?.supportsSandboxFulfillment == true }
                if !awaitingBinding, candidate == nil, let token, token != member {
                    // A reinstall may remove the checkout policy from the device. The queue hint can locate
                    // a reservation to protect, but cannot authorize attaching or delivering the purchase.
                    do {
                        let reservation = try await edge("district-wallet", ["action": "intent", "intentID": token.uuidString.lowercased()], member)
                        if WalletJSON.isTrue(reservation["sandboxFulfillment"]) {
                            guard (reservation["intentID"] as? String).flatMap(UUID.init(uuidString:)) == token,
                                  reservation["orderSource"] as? String == WalletSource.order.rawValue,
                                  (reservation["districtOrder"] as? String)?.isEmpty == false,
                                  reservation["catalogPack"] as? String == transaction.payment.productIdentifier,
                                  WalletJSON.integer(reservation["packQuantity"]) == transaction.payment.quantity else {
                                throw WalletError.reconciliation
                            }
                            awaitingBinding = true
                        }
                    } catch let error as EdgeCallError where error.reason == "intent_not_found" {
                        // Earlier test checkouts can predate server reservations.
                    }
                }
                guard account == member else { throw WalletError.accountChanged }
                if awaitingBinding {
                    try journal.update {
                        if let prior = $0.pendingSandboxReceipts?[tid],
                           !WalletReceipt.matches(tid, product: transaction.payment.productIdentifier, quantity: transaction.payment.quantity,
                                                  bundle: bundle, in: prior) { throw WalletError.reconciliation }
                        if $0.pendingSandboxReceipts == nil { $0.pendingSandboxReceipts = [:] }
                        $0.pendingSandboxReceipts?[tid] = receipt
                    }
                    throw WalletError.sandboxBindingPending
                }
                try finishSandboxQueue(transaction, id: tid, bundle: bundle, purchased: purchased, receipt: receipt,
                                       member: member, interactionID: interactionID)
                sandboxNotice = .receiptRecorded
                return
            case .bound(let purchase):
                guard !differentHints || purchase.environment == .sandbox else { throw WalletError.reconciliation }
                signed = purchase
            }
            let environment = signed.environment.rawValue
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
            let linked: WalletIntent?
            do {
                linked = try await associate(tid, signed: signed)
            } catch let error as EdgeCallError where signed.environment == .sandbox && error.reason == "intent_not_found" {
                linked = nil
            }
            guard account == member else { throw WalletError.accountChanged }
            if let linked, linked.member != member { throw WalletError.accountChanged }
            guard !WalletIntent.isSupplierDirectID(signed.appAccountToken), linked?.supplierDirect != true else { throw WalletError.reconciliation }
            if signed.environment == .sandbox, linked?.supportsSandboxFulfillment != true {
                try finishTestOrder(transaction, signed: signed, receipt: receipt, intentID: linked?.id, interactionID: interactionID)
                if finishRequested.contains(ObjectIdentifier(transaction)) { sandboxNotice = .earlierOrder }
                return
            }
            guard let intent = linked else {
                try markUnmatched(tid, product: signed.productID, environment: environment)
                if let id = interactionID { endInteraction(id, result: .failure(WalletError.reconciliation)) }
                return
            }
            guard intent.matchesCurrentContract, intent.quantity == signed.purchasedQuantity,
                  intent.product == signed.productID, intent.transaction == nil || intent.transaction == tid,
                  intent.environment == nil || intent.environment == environment,
                  intent.checkoutEnvironment == nil || intent.acceptsEnvironment(environment) else { throw WalletError.reconciliation }
            if signed.environment == .sandbox, signed.appAccountToken != intent.id { throw WalletError.reconciliation }
            if intent.transaction == tid, intent.environment == environment,
               ((signed.environment == .production && intent.localTest != true && [.completed, .finishing].contains(intent.stage)) ||
                intent.isDeliveredSandboxOrder) {
                try finishPurchased(transaction, intent: intent)
                return
            }
            guard intent.member == account else {
                if let id = interactionID { endInteraction(id, result: .failure(WalletError.accountChanged)) }
                return
            }
            original = intent
            if let interactionID, interactionID != intent.id {
                endInteraction(interactionID, result: .failure(WalletError.outcomeUnknown))
            }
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
            if intent.source == .order && (signed.environment == .production || signed.environment == .sandbox) && intent.localTest != true &&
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
            if let attemptedMember, attemptedMember == account { verificationErrors[tid] = error }
            if case WalletError.evidenceRequired = error, let member = attemptedMember, member == account,
               UIApplication.shared.applicationState == .active {
                // StoreKit can deliver the purchased callback before the app receipt reflects it.
                let product = transaction.payment.productIdentifier
                let quantity = transaction.payment.quantity
                receiptRetries.schedule(for: tid) { [weak self] in
                    guard let self, account == member, UIApplication.shared.applicationState == .active,
                          let queued = SKPaymentQueue.default().transactions.first(where: {
                              $0.transactionIdentifier == tid && $0.transactionState == .purchased &&
                                  $0.payment.productIdentifier == product && $0.payment.quantity == quantity
                          }) else { return }
                    handle(queued)
                }
            }
            if let interactionID { endInteraction(interactionID, result: .failure(error)) }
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
                case WalletError.orderConsentRequired: reason = "consent"
                case WalletError.testEnvironment: reason = "environment_mismatch"
                case WalletError.evidenceRequired: reason = "receipt"
                case WalletError.sandboxBindingPending: reason = "sandbox_binding_pending"
                case WalletError.unverified: reason = "verification"
                default: reason = transient ? "network" : "storage"
                }
                try? journal.update {
                    guard let current = $0.intents[original.id], !current.externalTestOrderNeedsReview,
                          current.lastIssue != "sandbox_order_unconfirmed", current.orderPacketFinalized != true,
                          ![.completed, .finishing].contains(current.stage) else { return }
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
            }
        }
    }

    private func releaseUnattributedWait(after transaction: SKPaymentTransaction, interactionID: UUID?, member: UUID?,
                                         notice: SandboxCheckoutNotice?) {
        guard let member, member == account, let waitingID = waiting?.id, waitingID != interactionID,
              transaction.payment.applicationUsername.flatMap(UUID.init(uuidString:)) != waitingID,
              let intent = try? record(waitingID), intent.member == member, intent.stage == .submitted,
              intent.transaction == nil, intent.product == transaction.payment.productIdentifier,
              intent.quantity == transaction.payment.quantity else { return }
        // A separately queued payment for this exact intent can still produce its own callback.
        let hasCurrentPayment = SKPaymentQueue.default().transactions.contains {
            $0 !== transaction && [.purchasing, .purchased, .deferred].contains($0.transactionState) &&
                ($0.payment === submittedPayments[waitingID] || $0.payment.applicationUsername.flatMap(UUID.init(uuidString:)) == waitingID)
        }
        guard !hasCurrentPayment else { return }
        if let notice { endInteraction(waitingID, result: .success(notice.message)) }
        else if let tid = transaction.transactionIdentifier, let error = verificationErrors[tid] as? WalletError {
            switch error {
            case .sandboxBindingPending, .previousPurchasePending: endInteraction(waitingID, result: .failure(error))
            default: endInteraction(waitingID, result: .failure(WalletError.outcomeUnknown))
            }
        }
        else { endInteraction(waitingID, result: .failure(WalletError.outcomeUnknown)) }
    }

    private func holdCheckout(_ id: UUID?, notice: SandboxCheckoutNotice, member: UUID, product: String, quantity: Int,
                              in state: inout WalletJournal) {
        guard let id, var intent = state.intents[id], intent.member == member, intent.matchesCurrentContract,
              intent.product == product, intent.quantity == quantity, intent.stage == .submitted,
              !intent.legacy, intent.receiptCheckout == true, intent.checkoutEnvironment == "Apple",
              intent.transaction == nil, intent.environment == nil, intent.confirmedAt == nil, intent.confirmedBalance == nil,
              intent.receipt == nil, intent.orderPacketFinalized != true else { return }
        // Keep the submitted order unfulfilled and preserve the repeat-payment guard used by older clients.
        intent.lastIssue = "sandbox_order_unconfirmed"
        intent.sandboxNotice = notice
        intent.retryAfter = nil
        state.intents[id] = intent
    }

    private func finishSandboxQueue(_ transaction: SKPaymentTransaction, id: String, bundle: String, purchased: Date,
                                    receipt: Data, member: UUID, interactionID: UUID?) throws {
        let product = transaction.payment.productIdentifier
        let quantity = transaction.payment.quantity
        guard member == account, transaction.transactionState == .purchased, transaction.transactionIdentifier == id,
              bundle == Bundle.main.bundleIdentifier,
              WalletReceipt.matches(id, product: product, quantity: quantity, bundle: bundle, in: receipt) else {
            throw WalletError.reconciliation
        }
        let token = transaction.payment.applicationUsername.flatMap(UUID.init(uuidString:))
        let evidence = SandboxQueueReceipt(bundle: bundle, product: product, quantity: quantity, purchaseDate: purchased,
                                           digest: Data(SHA256.hash(data: receipt)))
        try journal.update { state in
            for intent in state.intents.values where intent.id == interactionID || intent.id == token || intent.transaction == id {
                guard intent.member == member else { throw WalletError.accountChanged }
                if intent.externalTestOrderNeedsReview { throw WalletError.externalTestOrderReview }
                guard intent.transaction == nil, intent.environment == nil, intent.orderPacketFinalized != true,
                      intent.localTest != true, intent.matchesCurrentContract, intent.confirmedBalance == nil,
                      intent.product == product, intent.quantity == quantity,
                      intent.checkoutEnvironment == nil || intent.acceptsEnvironment("Sandbox") else { throw WalletError.reconciliation }
            }
            if let previous = state.sandboxQueueReceipts?[id] {
                guard previous.bundle == bundle, previous.product == product, previous.quantity == quantity,
                      previous.purchaseDate == purchased else { throw WalletError.reconciliation }
            }
            if state.sandboxQueueReceipts == nil { state.sandboxQueueReceipts = [:] }
            state.sandboxQueueReceipts?[id] = evidence
            state.unmatched.removeValue(forKey: "unknown/" + id)
            state.unmatched.removeValue(forKey: "Sandbox/" + id)
            holdCheckout(interactionID, notice: .receiptRecorded, member: member, product: product, quantity: quantity, in: &state)
        }
        if finishRequested.insert(ObjectIdentifier(transaction)).inserted { SKPaymentQueue.default().finishTransaction(transaction) }
        if let interactionID {
            submittedPayments.removeValue(forKey: interactionID)
            endInteraction(interactionID, result: .success(SandboxCheckoutNotice.receiptRecorded.message))
        }
        notify(member)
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
            guard !intent.externalTestOrderNeedsReview else { throw WalletError.externalTestOrderReview }
            guard intent.orderPacketFinalized != true else { throw WalletError.reconciliation }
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
            if signed.environment == .sandbox, intent.isRecordedTestCheckout || intent.isRecordedSandboxPurchase {
                state.pendingSandboxReceipts?.removeValue(forKey: tid)
            }
            if signed.environment == .sandbox, interactionID != intentID,
               intent.isRecordedTestCheckout || intent.isRecordedSandboxPurchase {
                holdCheckout(interactionID, notice: .earlierOrder, member: intent.member, product: signed.productID,
                             quantity: signed.purchasedQuantity, in: &state)
            }
        }
        if let interactionID, interactionID != linked?.id {
            if signed.environment == .sandbox, let linked, linked.isRecordedTestCheckout || linked.isRecordedSandboxPurchase {
                submittedPayments.removeValue(forKey: interactionID)
                endInteraction(interactionID, result: .success(SandboxCheckoutNotice.earlierOrder.message))
            } else {
                endInteraction(interactionID, result: .failure(WalletError.reconciliation))
            }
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

    private func recoverSupplierOrder(_ transaction: SKPaymentTransaction, id: String, bundle: String, intent: WalletIntent) async throws {
        guard intent.member == account, let purchased = transaction.transactionDate,
              purchased.timeIntervalSince1970.isFinite, purchased.timeIntervalSince(intent.created) >= -300,
              intent.environment == nil, !intent.externalTestOrderNeedsReview else { throw WalletError.reconciliation }
        if intent.isDeliveredSupplierOrder {
            try finishPurchased(transaction, intent: intent)
            return
        }
        guard [.submitted, .deferred, .paid].contains(intent.stage) else { throw WalletError.reconciliation }
        if intent.transaction == nil {
            // The originating StoreKit payment identifies this order even if the receipt file arrives later.
            try journal.update {
                guard $0.intents[intent.id]?.transaction == nil else { throw WalletError.reconciliation }
                $0.intents[intent.id]?.transaction = id
            }
        }
        guard ExternalOrderConsent.isAccepted(for: intent.member) else { throw WalletError.orderConsentRequired }
        if intent.orderReadyToFinish == true {
            guard intent.stage == .paid, settlementReceipt(for: intent) != nil,
                  ["network", "identity", "processing", "storage", "consent", nil].contains(intent.lastIssue) else { throw WalletError.reconciliation }
        } else {
            let receipt = try await obtainReceipt(intent, transaction: id, product: intent.product, quantity: intent.quantity,
                                                  bundle: bundle, purchased: purchased, interactive: allowsReceiptPrompt.contains(intent.member))
            guard account == intent.member else { throw WalletError.accountChanged }
            if WalletReceipt.isXcodeReceipt(for: bundle, in: receipt) {
                #if DEBUG && targetEnvironment(simulator)
                try journal.update {
                    $0.intents[intent.id]?.checkoutEnvironment = "Xcode"
                    $0.intents[intent.id]?.localTest = true
                    $0.intents[intent.id]?.testCheckoutOnly = true
                }
                guard let number = UInt64(id) else { throw WalletError.unverified }
                let local = ReceiptPurchase(id: number, productID: intent.product, purchasedQuantity: intent.quantity,
                                            environment: .xcode, appAccountToken: intent.id, purchaseDate: purchased)
                try finishTestOrder(transaction, signed: local, receipt: receipt, intentID: intent.id, interactionID: intent.id)
                return
                #else
                throw WalletError.testEnvironment
                #endif
            }
            try journal.update {
                guard var stored = $0.intents[intent.id], stored.transaction == id, stored.supportsSupplierDirect,
                      stored.orderPacketFinalized != true, stored.supplierDelivered != true else { throw WalletError.reconciliation }
                stored.receipt = receipt
                stored.receiptBundleID = bundle
                stored.stage = .paid
                stored.orderReadyToFinish = true
                stored.orderPacketFinalized = true
                stored.lastIssue = nil
                stored.retryAfter = nil
                $0.intents[intent.id] = stored
                $0.unmatched.removeValue(forKey: "unknown/" + id)
            }
        }
        receiptRetries.cancelPending(for: id)
        submittedPayments.removeValue(forKey: intent.id)
        finishingIntents[ObjectIdentifier(transaction)] = intent.id
        retryOrders(for: intent.member, immediately: true, limitTo: [intent.id])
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
        if intent.environment == "Sandbox" {
            // This queue object has already been matched to the Apple-confirmed reservation.
            finishingIntents[ObjectIdentifier(transaction)] = intent.id
        } else {
            endInteraction(intent.id, result: .success(nil))
        }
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

    func retryOrders(for member: UUID, immediately: Bool = false, limitTo: Set<UUID>? = nil) {
        guard member == account, let entries = try? journal.read().intents.values else { return }
        for intent in entries where (limitTo?.contains(intent.id) ?? true) && intent.member == member && intent.source == .order &&
            intent.matchesCurrentContract && (intent.supportsSupplierDirect || intent.environment == "Production" ||
                (intent.environment == "Sandbox" && intent.supportsSandboxFulfillment)) && intent.stage == .paid &&
            intent.orderReadyToFinish == true && intent.receipt != nil {
            if let issue = intent.lastIssue, !["network", "identity", "processing", "storage", "consent"].contains(issue) { continue }
            if !immediately, let date = intent.retryAfter, date > Date() {
                scheduleRetry(at: date, for: member)
                continue
            }
            guard sendingOrders.insert(intent.id).inserted else { continue }
            orderDeliveryTasks[intent.id] = Task { @MainActor in
                defer { sendingOrders.remove(intent.id); orderDeliveryTasks.removeValue(forKey: intent.id) }
                guard let receipt = settlementReceipt(for: intent), let transaction = intent.transaction else {
                    try? journal.update { $0.intents[intent.id]?.lastIssue = "receipt_review" }
                    if intent.supportsSupplierDirect { endInteraction(intent.id, result: .failure(WalletError.reconciliation)) }
                    notify(member)
                    return
                }
                let sandbox = intent.environment == "Sandbox"
                let direct = intent.supportsSupplierDirect
                var acknowledged = false
                do {
                    if intent.orderPacketFinalized != true {
                        try journal.update { $0.intents[intent.id]?.orderPacketFinalized = true }
                    }
                    if direct {
                        guard account == member else { throw WalletError.accountChanged }
                        guard ExternalOrderConsent.isAccepted(for: member) else { throw WalletError.orderConsentRequired }
                        guard intent.environment == nil, intent.orderPacketFinalized == true, intent.orderSignature == nil,
                              let bundle = intent.receiptBundleID, !WalletReceipt.isXcodeReceipt(for: bundle, in: receipt),
                              let reference = intent.reference else { throw WalletError.reconciliation }
                        try await CommunityOrderConfirmation.submit(cityEdition: intent.edition, installationID: intent.installation,
                                                                  storeTransaction: transaction, storeReceipt: receipt, districtOrder: reference)
                    } else {
                        var body = context(intent)
                        if sandbox { body["sandboxFulfillment"] = true }
                        body["storeTransaction"] = transaction
                        body["storeEnvironment"] = intent.environment
                        body["storeReceipt"] = receipt.base64EncodedString()
                        if let signature = intent.orderSignature, !signature.isEmpty {
                            body["signedTransaction"] = signature
                            body["signedAppTransaction"] = intent.orderAppSignature
                        } else {
                            body["bundleID"] = intent.receiptBundleID
                        }
                        let data = try await edge("diamond-settlement", body, member)
                        if sandbox {
                            guard WalletJSON.isTrue(data["sandboxDelivered"]) else { throw CommunityError.invalidResponse }
                        } else {
                            _ = try balance(data)
                        }
                    }
                    acknowledged = true
                    try journal.update {
                        guard let stored = $0.intents[intent.id], stored.member == member, stored.stage == .paid,
                              stored.transaction == transaction, !direct || stored.supportsSupplierDirect else { throw WalletError.reconciliation }
                        $0.intents[intent.id]?.receipt = nil
                        $0.intents[intent.id]?.orderSignature = nil
                        $0.intents[intent.id]?.orderAppSignature = nil
                        $0.intents[intent.id]?.stage = .completed
                        $0.intents[intent.id]?.lastIssue = nil
                        $0.intents[intent.id]?.retryAfter = nil
                        if direct { $0.intents[intent.id]?.supplierDelivered = true }
                        if sandbox {
                            $0.intents[intent.id]?.sandboxDelivered = true
                            $0.pendingSandboxReceipts?.removeValue(forKey: transaction)
                        }
                    }
                    if direct || sandbox {
                        endInteraction(intent.id, result: .success(nil))
                    }
                    var delivery: [String: Any] = ["member": member, "productID": intent.product]
                    if let reference = intent.reference { delivery["reference"] = reference }
                    NotificationCenter.default.post(name: Self.communityOrderDelivered, object: self, userInfo: delivery)
                    // A queue update may be running when this independent delivery acknowledgement arrives.
                    for queued in SKPaymentQueue.default().transactions where queued.transactionState == .purchased &&
                        queued.transactionIdentifier == transaction && queued.payment.productIdentifier == intent.product &&
                        queued.payment.quantity == intent.quantity {
                        if let active = transactionTasks[ObjectIdentifier(queued)] { await active.value }
                        guard SKPaymentQueue.default().transactions.contains(where: { $0 === queued }) else { continue }
                        if (direct || sandbox) && finishingIntents[ObjectIdentifier(queued)] == intent.id {
                            try finishPurchased(queued, intent: try record(intent.id))
                        } else {
                            handle(queued)
                        }
                    }
                } catch {
                    let supplierError = error as? CommunityOrderConfirmation.Failure
                    if sandbox || direct {
                        let issue: Error
                        switch supplierError {
                        case .uncertain: issue = WalletError.deliveryPending
                        case .declined, .invalidOrder: issue = error
                        case nil: issue = error
                        }
                        endInteraction(intent.id, result: .failure(issue))
                    }
                    let edgeError = error as? EdgeCallError
                    let retry = acknowledged || supplierError == .uncertain || Self.transient(error) || edgeError?.status == 401 || account != member
                    let date = retry ? Date().addingTimeInterval(65) : nil
                    try? journal.update {
                        guard $0.intents[intent.id]?.stage == .paid else { return }
                        if acknowledged { $0.intents[intent.id]?.lastIssue = "storage" }
                        else if case WalletError.orderConsentRequired = error { $0.intents[intent.id]?.lastIssue = "consent" }
                        else if supplierError == .declined { $0.intents[intent.id]?.lastIssue = "upstream_declined" }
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
            if source == .order, reference?.isEmpty == false, WalletJSON.isTrue(data["sandboxFulfillment"]) {
                recovered.sandboxFulfillment = true
                recovered.checkoutEnvironment = "Apple"
                recovered.receiptCheckout = true
            }
        }
        recovered.transaction = tid
        recovered.environment = environment
        recovered.stage = .paid
        guard account == member else { throw WalletError.accountChanged }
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
        else if let pending = try journal.read().pendingSandboxReceipts?[transaction], eligible(pending) { data = pending }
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
        if let failure = error as? CommunityOrderConfirmation.Failure {
            switch failure {
            case .declined: return "Apple completed the purchase, but the community declined this order. Contact community support with your order number."
            case .invalidOrder: return "This order needs review. Contact community support with your order number."
            case .uncertain: return "The community has not confirmed delivery yet."
            }
        }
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

    func checkPurchase(for member: UUID, productID: String, reference: String? = nil) async throws -> String? {
        guard account == member else { throw WalletError.accountChanged }
        func requestedOrders(in state: WalletJournal) -> [WalletIntent] {
            guard let reference else { return [] }
            return state.intents.values.filter {
                $0.source == .order && $0.member == member && $0.product == productID && $0.reference == reference
            }
        }
        let initial = try journal.read()
        if requestedOrders(in: initial).contains(where: \.isDeliveredCommunityOrder) { return nil }
        let observed = SKPaymentQueue.default().transactions.compactMap { transaction -> (String, Int, UUID?)? in
            guard transaction.transactionState == .purchased, transaction.payment.productIdentifier == productID,
                  let id = transaction.transactionIdentifier else { return nil }
            return (id, transaction.payment.quantity, transaction.payment.applicationUsername.flatMap(UUID.init(uuidString:)))
        }
        let directOrders = initial.intents.values.filter { intent in
            intent.member == member && intent.supportsSupplierDirect && intent.product == productID &&
                (intent.stage == .paid || observed.contains { id, quantity, token in
                    quantity == intent.quantity && (id == intent.transaction || token == intent.id ||
                        (token == nil && [.submitted, .deferred].contains(intent.stage)))
                })
        }
        if !directOrders.isEmpty || observed.contains(where: { $0.2.map(WalletIntent.isSupplierDirectID) == true }) {
            let inserted = allowsReceiptPrompt.insert(member).inserted
            defer { if inserted { allowsReceiptPrompt.remove(member) } }
            for queued in SKPaymentQueue.default().transactions where queued.payment.productIdentifier == productID && queued.transactionState == .purchased {
                let token = queued.payment.applicationUsername.flatMap(UUID.init(uuidString:))
                guard token.map(WalletIntent.isSupplierDirectID) == true || directOrders.contains(where: {
                    $0.transaction == queued.transactionIdentifier || (token == nil && $0.quantity == queued.payment.quantity)
                }) else { continue }
                handle(queued)
                if let task = transactionTasks[ObjectIdentifier(queued)] { await task.value }
            }
            guard account == member else { throw WalletError.accountChanged }
            var ids = Set(directOrders.map(\.id))
            ids.formUnion(observed.compactMap { $0.2 }.filter(WalletIntent.isSupplierDirectID))
            let offlinePackets = Set(directOrders.filter { intent in
                intent.stage == .paid && !observed.contains { $0.0 == intent.transaction }
            }.map(\.id))
            if !offlinePackets.isEmpty { retryOrders(for: member, immediately: true, limitTo: offlinePackets) }
            for id in ids { if let task = orderDeliveryTasks[id] { await task.value } }
            guard account == member else { throw WalletError.accountChanged }
            let state = try journal.read()
            let requested = requestedOrders(in: state)
            if requested.contains(where: \.isDeliveredCommunityOrder) { return nil }
            for (tid, _, token) in observed where requested.isEmpty || requested.contains(where: { $0.id == token || $0.transaction == tid }) {
                if let error = verificationErrors[tid] { throw error }
            }
            let orders = requested.isEmpty ? ids.compactMap { state.intents[$0] }.filter { $0.member == member } : requested
            if orders.contains(where: { $0.lastIssue == "upstream_declined" }) { throw CommunityOrderConfirmation.Failure.declined }
            if orders.contains(where: { $0.lastIssue == "reconciliation" || $0.lastIssue == "receipt_review" }) { throw WalletError.reconciliation }
            if orders.contains(where: { $0.stage == .paid }) { throw WalletError.deliveryPending }
            if orders.contains(where: { $0.isDeliveredSupplierOrder }) { return nil }
            throw WalletError.previousPurchasePending
        }
        var recoveryError: Error?
        do { try await recoverAndWait(for: member, userInitiated: true) }
        catch {
            recoveryError = error
            // A balance refresh can fail independently while StoreKit verification is still underway.
            for task in Array(transactionTasks.values) { await task.value }
        }
        guard account == member else { throw WalletError.accountChanged }
        let state = try journal.read()
        let requested = requestedOrders(in: state)
        if requested.contains(where: \.isDeliveredCommunityOrder) { return nil }
        var results: [String] = []
        var observedDelivery = false
        for (id, quantity, token) in observed where requested.isEmpty || requested.contains(where: { $0.id == token || $0.transaction == id }) {
            let bound = state.intents.values.filter {
                $0.member == member && $0.product == productID && $0.quantity == quantity &&
                    ($0.transaction == id || ($0.transaction == nil && $0.id == token))
            }
            if bound.contains(where: { $0.externalTestOrderNeedsReview }) { return WalletError.externalTestOrderReview.localizedDescription }
            if bound.contains(where: { $0.transaction == id && $0.isDeliveredCommunityOrder }) {
                observedDelivery = true
            } else if SKPaymentQueue.default().transactions.contains(where: {
                $0.transactionState == .purchased && $0.transactionIdentifier == id && $0.payment.productIdentifier == productID &&
                    $0.payment.quantity == quantity && !finishRequested.contains(ObjectIdentifier($0))
            }) {
                if let error = verificationErrors[id] ?? recoveryError { throw error }
                if let held = bound.first(where: { $0.supportsSandboxFulfillment && $0.environment == "Sandbox" &&
                    $0.transaction == id && $0.stage == .paid }) {
                    if ["upstream_declined", "reconciliation", "ownership_conflict", "receipt_review"].contains(held.lastIssue ?? "") {
                        throw WalletError.reconciliation
                    }
                    throw WalletError.deliveryPending
                }
                throw WalletError.previousPurchasePending
            } else if let saved = state.sandboxQueueReceipts?[id], saved.bundle == Bundle.main.bundleIdentifier,
               saved.product == productID, saved.quantity == quantity {
                results.append(SandboxQueueReceipt.status)
            } else if let intent = bound.first(where: { $0.transaction == id && ($0.isRecordedTestCheckout || $0.isRecordedSandboxPurchase) }) {
                results.append(intent.isRecordedTestCheckout ? WalletError.testCheckoutRecorded.localizedDescription : SandboxQueueReceipt.status)
            }
        }
        if results.isEmpty, !observedDelivery, let recoveryError { throw recoveryError }
        return results.first
    }

    func pendingStatus(for member: UUID, productID: String? = nil) throws -> String? {
        let state = try journal.read()
        let intents = state.intents.values.filter { $0.member == member && (productID == nil || $0.product == productID) }
        if intents.contains(where: { $0.externalTestOrderNeedsReview }) {
            return WalletError.externalTestOrderReview.localizedDescription
        }
        if intents.contains(where: { $0.lastIssue == "sandbox_binding_pending" }) {
            return WalletError.sandboxBindingPending.localizedDescription
        }
        if intents.contains(where: { $0.lastIssue == "environment_mismatch" }) {
            return "A sandbox purchase is awaiting settlement in its test environment. Your production balance is unchanged."
        }
        if intents.contains(where: { ["receipt_review", "transaction_review", "reconciliation", "migration_review", "ownership_conflict", "upstream_declined", "verification", "historical_evidence_required"].contains($0.lastIssue ?? "") }) {
            return "A purchase needs review. Keep your App Store transaction details for support."
        }
        if intents.contains(where: { $0.lastIssue == "receipt" && $0.stage != .completed && $0.stage != .finishing }) {
            return "Waiting for an updated App Store receipt."
        }
        if intents.contains(where: { $0.stage == .paid || $0.stage == .confirmed }) {
            return productID == nil ? WalletError.deliveryPending.localizedDescription : "Your purchase is awaiting delivery."
        }
        if intents.contains(where: { $0.stage == .deferred }) { return WalletError.pendingApproval.localizedDescription }
        if intents.contains(where: { $0.source == .local && $0.stage == .submitted && $0.sandboxNotice == nil }) {
            return "Apple has not returned a previous transaction. Check your purchase history before selecting that pack again."
        }
        if state.unmatched.values.contains(where: { productID == nil || $0.product == productID }) {
            return "An App Store transaction on this iPhone needs its original account or order details."
        }
        return nil
    }
}

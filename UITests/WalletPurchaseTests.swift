import StoreKit
import StoreKitTest
import XCTest

final class WalletPurchaseTests: XCTestCase {
    @MainActor
    func testLocalStoreKitPurchasesPersist() async throws {
        let session = try await localSession()
        defer { session.resetToDefaultState() }
        let app = try openLocalWallet()

        let balance = app.staticTexts["wallet.balance"]
        var expectedBalance = try XCTUnwrap(Int(balance.label.replacingOccurrences(of: ",", with: "")))
        let originalTransactionCount = session.allTransactions().filter { $0.state == .purchased }.count
        let tiers = [(400, "$0.99"), (800, "$1.99"), (2450, "$4.99"), (2450, "$4.99"), (5150, "$9.99"),
                     (10800, "$19.99"), (16900, "$29.99"), (29400, "$49.99"), (42900, "$69.99"), (63700, "$99.99")]

        for (diamonds, price) in tiers {
            let pack = app.buttons["wallet.package.\(diamonds)"]
            await expect(pack, matches: "enabled == true")
            XCTAssertEqual(pack.value as? String, price)
            for _ in 0..<4 where !pack.isHittable { app.scrollViews.firstMatch.swipeUp() }
            XCTAssertTrue(pack.isHittable)
            pack.tap()
            XCTAssertFalse(app.buttons["Continue"].exists)
            expectedBalance += diamonds
            await expect(balance, matches: "label == %@", value: formatted(expectedBalance))
        }
        XCTAssertEqual(session.allTransactions().filter { $0.state == .purchased }.count, originalTransactionCount + tiers.count)

        app.terminate()
        try openWallet(in: app)
        await expect(balance, matches: "label == %@", value: formatted(expectedBalance))
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Wallet balance after relaunch"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    @MainActor
    func testUnfinishedPurchasePreventsAnotherChargeForTheSamePack() async throws {
        let session = try await localSession()
        defer { session.resetToDefaultState() }
        let productID = "neiku_98"
        let existing = Set(session.allTransactions().map(\.identifier))
        // An outside purchase has no matching app intent and must remain pending for recovery.
        try session.buyProduct(productIdentifier: productID)
        let unfinished = try XCTUnwrap(session.allTransactions().first {
            !existing.contains($0.identifier) && $0.productIdentifier == productID && $0.state == .purchased
        })
        defer { try? session.deleteTransaction(identifier: unfinished.identifier) }

        let app = try openLocalWallet()
        let pack = app.buttons["wallet.package.5150"]
        await expect(pack, matches: "enabled == true")
        for _ in 0..<4 where !pack.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(pack.isHittable)
        let balance = app.staticTexts["wallet.balance"].label
        pack.tap()
        XCTAssertTrue(app.staticTexts["Your previous purchase of this pack is still being processed."].waitForExistence(timeout: 5))
        await expect(pack, matches: "enabled == true")
        XCTAssertEqual(Set(session.allTransactions().map(\.identifier)), existing.union([unfinished.identifier]))
        XCTAssertEqual(app.staticTexts["wallet.balance"].label, balance)
    }

    @MainActor
    func testLocalAskToBuyDecline() async throws {
        let session = try await localSession()
        defer { session.resetToDefaultState() }
        let app = try openLocalWallet()
        let balance = app.staticTexts["wallet.balance"]
        let expectedBalance = balance.label
        let originalTransactionCount = session.allTransactions().filter { $0.state == .purchased }.count
        let firstPack = app.buttons["wallet.package.400"]
        await expect(firstPack, matches: "enabled == true")
        let existingTransactions = Set(session.allTransactions().map(\.identifier))
        session.askToBuyEnabled = true
        guard session.askToBuyEnabled else {
            throw NSError(domain: "SeseStoreKitAcceptance", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "StoreKit Test did not enable Ask to Buy."])
        }
        firstPack.tap()
        let pending = app.staticTexts["Apple is waiting for approval."]
        XCTAssertTrue(pending.waitForExistence(timeout: 15))
        let request = try XCTUnwrap(session.allTransactions().first {
            $0.pendingAskToBuyConfirmation && !existingTransactions.contains($0.identifier)
        })
        try session.declineAskToBuyTransaction(identifier: request.identifier)
        session.askToBuyEnabled = false
        await expect(pending, matches: "exists == false")
        XCTAssertEqual(balance.label, expectedBalance)
        XCTAssertEqual(session.allTransactions().filter { $0.state == .purchased }.count, originalTransactionCount)
    }

    @MainActor
    private func localSession() async throws -> SKTestSession {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SESE_STOREKIT_ACCEPTANCE"] == "1",
                          "Enable the local StoreKit acceptance run on the designated simulator.")
        continueAfterFailure = false
        let configuration = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "SeseDiamonds", withExtension: "storekit"))
        let session = try SKTestSession(contentsOf: configuration)
        session.resetToDefaultState()
        if #available(iOS 17, *) {
            try await session.setSimulatedError(nil, forAPI: .purchase)
        }
        session.disableDialogs = true
        guard session.disableDialogs else {
            throw NSError(domain: "SeseStoreKitAcceptance", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Xcode must load SeseDiamonds and enable the local StoreKit Test session before checkout."])
        }
        return session
    }

    @MainActor
    private func openLocalWallet() throws -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["SESE_LOCAL_STOREKIT"] = "1"
        app.launchArguments = ["-ModerationAcceptance", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        try openWallet(in: app)
        return app
    }

    @MainActor
    private func openWallet(in app: XCUIApplication) throws {
        app.launch()
        try app.enterIsolatedAccount()
        let profile = app.tabBars.buttons["Me"]
        XCTAssertTrue(profile.waitForExistence(timeout: 30))
        profile.tap()
        let wallet = app.buttons["Wallet & top up"]
        XCTAssertTrue(wallet.waitForExistence(timeout: 20))
        wallet.tap()
        XCTAssertTrue(app.staticTexts["wallet.balance"].waitForExistence(timeout: 10))
    }

    @MainActor
    private func expect(_ element: XCUIElement, matches format: String, value: String? = nil,
                        file: StaticString = #filePath, line: UInt = #line) async {
        let predicate = NSPredicate(format: format, argumentArray: value.map { [$0] })
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        let result = await XCTWaiter.fulfillment(of: [expectation], timeout: 30)
        XCTAssertEqual(result, .completed, "\(element.debugDescription) did not match \(predicate).", file: file, line: line)
    }

    private func formatted(_ amount: Int) -> String {
        amount.formatted(.number.locale(Locale(identifier: "en_US")))
    }
}

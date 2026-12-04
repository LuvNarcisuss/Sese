import XCTest

final class LegacyAccountWalletTests: XCTestCase {
    private struct Fixture: Decodable {
        let email: String
        let password: String
        let memberID: UUID
        let balance: Int
    }

    @MainActor
    func testPreviouslyLinkedAccountCanSignInAndReadOriginalWallet() throws {
        continueAfterFailure = false
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["SESE_LIVE_LEGACY_ACCEPTANCE"] == "1" &&
                          environment["SESE_LIVE_ALREADY_LINKED"] == "1",
                          "Enable this test only for a previously linked, independently provisioned QA account.")
        let input = FileManager.default.temporaryDirectory.appendingPathComponent("SeseLiveLegacy.json")
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: input))
        let app = XCUIApplication()
        app.launchEnvironment["SESE_QA_AUTH_SCOPE"] = UUID().uuidString.lowercased()
        app.launchEnvironment["SESE_LOCAL_STOREKIT"] = "0"
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let welcome = app.buttons["entry.continue"]
        XCTAssertTrue(welcome.waitForExistence(timeout: 15))
        XCTAssertEqual(welcome.value as? String, "Live QA storage isolated")
        XCTAssertFalse(app.buttons["entry.switchAccount"].exists)
        attachScreen("Sese welcome", in: app)
        welcome.tap()
        let email = app.textFields["entry.email"]
        XCTAssertTrue(email.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["entry.signIn"].exists)
        attachScreen("Sese sign-in", in: app)
        let consent = app.buttons["entry.consent"]
        XCTAssertEqual(consent.value as? String, "Unchecked")
        consent.tap()
        app.fillAccountForm(email: fixture.email, password: fixture.password)
        app.buttons["entry.signIn"].tap()

        let proof = "yypzjpoclkaoxpnawuoj.supabase.co/" + fixture.memberID.uuidString.lowercased() + "/\(fixture.balance)"
        let expected = NSPredicate(format: "value == %@", proof)
        let web = app.webViews["community.web"]
        let me = app.tabBars.buttons["Me"]
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let deadline = Date().addingTimeInterval(90)
        while Date() < deadline {
            if web.exists && web.isHittable && !app.otherElements["entry.loading"].exists {
                let response = app.descendants(matching: .any)["qa.walletResponse"].firstMatch
                let acknowledged = XCTNSPredicateExpectation(predicate: expected, object: response)
                XCTAssertEqual(XCTWaiter.wait(for: [acknowledged], timeout: 60), .completed,
                               "The web route requires a company wallet response for the original member.")
                XCTContext.runActivity(named: "Verified the company wallet response on the external community route") { _ in }
                return
            }
            if me.exists && me.isHittable && !app.otherElements["entry.loading"].exists { break }
            if app.alerts["Could not continue"].exists ||
                app.alerts["Sign-in could not finish"].exists {
                XCTFail("The account flow stopped before the native wallet became available. " + app.entryAlertSummary)
                return
            }
            let permission = springboard.alerts.containing(NSPredicate(format: "label CONTAINS[c] %@", "notification"))
            let dismiss = permission.buttons["Don’t Allow"]
            if dismiss.exists { dismiss.tap() }
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        }
        XCTAssertTrue(me.exists && me.isHittable, "The native profile tab did not become available.")
        me.tap()
        let wallet = app.buttons["Wallet & top up"]
        XCTAssertTrue(wallet.waitForExistence(timeout: 15))
        wallet.tap()
        let balance = app.staticTexts["wallet.balance"]
        XCTAssertTrue(balance.waitForExistence(timeout: 10))
        app.scrollViews.firstMatch.swipeDown()
        let acknowledged = XCTNSPredicateExpectation(predicate: expected, object: balance)
        XCTAssertEqual(XCTWaiter.wait(for: [acknowledged], timeout: 60), .completed,
                       "A fresh company district-wallet response for the original member was required.")
        XCTAssertEqual(balance.label, fixture.balance.formatted(.number.locale(Locale(identifier: "en_US"))))
        attachScreen("Sese linked wallet", in: app)
    }

    @MainActor
    private func attachScreen(_ name: String, in app: XCUIApplication) {
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }
}

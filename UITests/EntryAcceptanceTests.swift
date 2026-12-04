import XCTest
import UIKit

final class EntryAcceptanceTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testWelcomeOpensThePasswordFormWithoutOpeningTheCommunity() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let welcome = app.buttons["entry.welcomeToSese"]
        XCTAssertTrue(welcome.waitForExistence(timeout: 10))
        XCTAssertEqual(welcome.label, "Welcome to Sese")
        XCTAssertTrue(welcome.isHittable)
        let email = app.textFields["entry.email"]
        XCTAssertFalse(email.exists)
        keepPreview(app, name: "Welcome Button")

        welcome.tap()
        XCTAssertTrue(email.waitForExistence(timeout: 5))
        let password = app.secureTextFields["entry.password"]
        XCTAssertTrue(password.exists)
        XCTAssertFalse(email.hasEnteredText)
        XCTAssertFalse(password.hasEnteredText)
        XCTAssertEqual(app.buttons["entry.consent"].value as? String, "Unchecked")
        XCTAssertFalse(app.tabBars.firstMatch.exists)
        XCTAssertFalse(app.webViews["community.web"].exists)
        XCTAssertFalse(app.buttons["entry.linkLegacy"].exists)
        let accountPrompt = app.buttons["entry.toggleMode"]
        XCTAssertEqual(accountPrompt.label, "Don’t have an account? Sign up")
        XCTAssertTrue(accountPrompt.isHittable)
        keepPreview(app, name: "Welcome Button Sign In")

        accountPrompt.tap()
        XCTAssertTrue(app.secureTextFields["entry.confirmPassword"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["entry.signUp"].exists)
        XCTAssertFalse(app.buttons["entry.linkLegacy"].exists)
        XCTAssertFalse(app.buttons["entry.confirmLink"].exists)
        XCTAssertFalse(app.buttons["Link previous account"].exists)
        XCTAssertFalse(app.buttons["Retry previous account"].exists)
        XCTAssertEqual(accountPrompt.label, "Have an account? Sign in")
        XCTAssertTrue(accountPrompt.isHittable)
        keepPreview(app, name: "Registration Form")
        accountPrompt.tap()
        XCTAssertTrue(app.buttons["entry.signIn"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.secureTextFields["entry.confirmPassword"].exists)
        XCTAssertFalse(app.buttons["entry.linkLegacy"].exists)

        app.buttons["entry.back"].tap()
        XCTAssertTrue(welcome.waitForExistence(timeout: 5))
        XCTAssertFalse(email.exists)
    }

    func testPasswordSignInRequiresConsentEvenAfterItIsRevoked() throws {
        let app = try launchAccountForm()
        let consent = app.buttons["entry.consent"]
        XCTAssertEqual(consent.value as? String, "Unchecked")
        consent.tap()
        XCTAssertEqual(consent.value as? String, "Checked")
        consent.tap()
        XCTAssertEqual(consent.value as? String, "Unchecked")

        app.fillAccountForm(email: "fixture-only@example.invalid", password: "EntryPass42")
        app.buttons["entry.signIn"].tap()
        XCTAssertTrue(app.alerts["Agreement required"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.tabBars.firstMatch.exists)
        XCTAssertFalse(app.webViews["community.web"].exists)
    }

    func testDirectRegistrationRejectsMismatchedPasswords() throws {
        let app = try launchAccountForm()
        app.buttons["entry.toggleMode"].tap()
        app.buttons["entry.consent"].tap()
        app.fillAccountForm(email: "unregistered@example.invalid", password: "EntryPass42",
                            confirmation: "Different42")
        app.buttons["entry.signUp"].tap()
        XCTAssertTrue(app.alerts["Passwords do not match"].waitForExistence(timeout: 5), app.entryAlertSummary)
        XCTAssertFalse(app.tabBars.firstMatch.exists)
        XCTAssertFalse(app.webViews["community.web"].exists)
    }

    func testUnregisteredEmailRequiresAnExplicitMatchingConfirmation() throws {
        let app = try launchAccountForm(isolated: true)
        let address = "unregistered@example.invalid"
        app.buttons["entry.consent"].tap()
        app.fillAccountForm(email: address, password: "EntryPass42")
        app.buttons["entry.moderationAcceptance"].tap()

        let offer = app.alerts["Sign up with this email?"]
        XCTAssertTrue(offer.waitForExistence(timeout: 5))
        XCTAssertTrue(offer.staticTexts[address].exists)
        offer.buttons["Sign up"].tap()

        let prompt = app.alerts["Confirm your password"]
        XCTAssertTrue(prompt.waitForExistence(timeout: 5))
        XCTAssertEqual(prompt.secureTextFields.count, 2)
        let password = prompt.secureTextFields.element(boundBy: 0)
        let confirmation = prompt.secureTextFields.element(boundBy: 1)
        let prefilled = password.value as? String ?? ""
        XCTAssertFalse(prefilled.isEmpty)
        XCTAssertNotEqual(prefilled, password.placeholderValue)
        let blank = confirmation.value as? String ?? ""
        XCTAssertTrue(blank.isEmpty || blank == confirmation.placeholderValue)
        prompt.buttons["Confirm"].tap()
        XCTAssertTrue(app.alerts["Passwords do not match"].waitForExistence(timeout: 5), app.entryAlertSummary)
        XCTAssertFalse(app.tabBars.firstMatch.exists)
        XCTAssertFalse(app.webViews["community.web"].exists)
    }

    @MainActor
    func testLivePasswordRegistrationAndAccountSwitching() throws {
        struct Credentials: Decodable {
            let email: String
            let password: String
        }
        let directory = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                     appropriateFor: nil, create: false)
        let file = directory.appendingPathComponent("SeseLiveAuth.json")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: file.path),
                          "Install the disposable account file in the test runner before live acceptance.")
        let credentials = try JSONDecoder().decode(Credentials.self, from: Data(contentsOf: file))
        let pattern = #"^sese-qa-[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}@example\.com$"#
        guard credentials.email.range(of: pattern, options: .regularExpression) != nil,
              credentials.password.count >= 12, credentials.password.utf8.count <= 72,
              credentials.password.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else {
            XCTFail("The runner needs a fresh disposable QA email and a valid one-time password.")
            return
        }

        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchEnvironment["SESE_QA_AUTH_SCOPE"] = UUID().uuidString
        app.launch()
        let welcome = app.buttons["entry.continue"]
        let switchAccount = app.buttons["entry.switchAccount"]
        XCTAssertTrue(welcome.waitForExistence(timeout: 12))
        XCTAssertEqual(welcome.value as? String, "Live QA storage isolated")
        XCTAssertFalse(switchAccount.exists)
        keepPreview(app, name: "Sese Welcome")
        welcome.tap()
        let submit = app.buttons["entry.signIn"]
        let consent = app.buttons["entry.consent"]
        XCTAssertTrue(submit.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["entry.moderationAcceptance"].exists)
        XCTAssertEqual(consent.value as? String, "Unchecked")
        keepPreview(app, name: "Sese Sign In")
        app.fillLiveAccount(email: credentials.email, password: credentials.password)
        submit.tap()
        let agreement = app.alerts["Agreement required"]
        XCTAssertTrue(agreement.waitForExistence(timeout: 5), app.entryAlertSummary)
        agreement.buttons["OK"].tap()
        consent.tap()
        submit.tap()

        let offer = app.alerts["Sign up with this email?"]
        XCTAssertTrue(offer.waitForExistence(timeout: 45), app.entryAlertSummary)
        XCTAssertTrue(offer.staticTexts.allElementsBoundByIndex.contains { $0.label == credentials.email })
        offer.buttons["Sign up"].tap()
        let prompt = app.alerts["Confirm your password"]
        XCTAssertTrue(prompt.waitForExistence(timeout: 5))
        XCTAssertEqual(prompt.secureTextFields.count, 2)
        let initial = prompt.secureTextFields.element(boundBy: 0)
        let repeated = prompt.secureTextFields.element(boundBy: 1)
        XCTAssertTrue(initial.hasEnteredText)
        XCTAssertFalse(repeated.hasEnteredText)
        prompt.buttons["Confirm"].tap()
        let mismatch = app.alerts["Passwords do not match"]
        XCTAssertTrue(mismatch.waitForExistence(timeout: 5))
        mismatch.buttons["OK"].tap()
        XCTAssertTrue(prompt.waitForExistence(timeout: 5))
        XCTAssertTrue(initial.hasEnteredText)
        XCTAssertFalse(repeated.hasEnteredText)
        app.enterLiveText(credentials.password, into: repeated)
        prompt.buttons["Confirm"].tap()
        assertLiveHome(app, afterRegistration: true)

        app.terminate()
        app.launch()
        XCTAssertTrue(welcome.waitForExistence(timeout: 12))
        XCTAssertEqual(welcome.value as? String, "Live QA storage isolated")
        XCTAssertTrue(switchAccount.exists, "The registered session did not survive relaunch.")
        switchAccount.tap()
        XCTAssertTrue(submit.waitForExistence(timeout: 8))
        XCTAssertEqual(consent.value as? String, "Unchecked")
        consent.tap()
        let wrongPassword = String(credentials.password.dropLast()) + (credentials.password.last == "x" ? "y" : "x")
        app.fillLiveAccount(email: credentials.email, password: wrongPassword)
        submit.tap()
        let denied = app.alerts["Could not continue"]
        XCTAssertTrue(denied.waitForExistence(timeout: 45), app.entryAlertSummary)
        XCTAssertTrue(denied.staticTexts["Check your email and password."].exists)
        XCTAssertFalse(offer.exists)
        XCTAssertFalse(app.webViews["community.web"].exists)
        XCTAssertFalse(app.tabBars.firstMatch.exists)
        denied.buttons["OK"].tap()
        let secret = app.secureTextFields["entry.password"]
        XCTAssertTrue(secret.wait(for: \.isHittable, toEqual: true, timeout: 8))
        XCTAssertEqual(consent.value as? String, "Checked")
        secret.tap()
        secret.typeKey("a", modifierFlags: .command)
        secret.typeText(XCUIKeyboardKey.delete.rawValue)
        XCTAssertFalse(secret.hasEnteredText, "The previous password was not cleared.")
        secret.typeText(credentials.password + "\n")
        submit.tap()
        assertLiveHome(app, afterRegistration: false)
    }

    @MainActor
    private func assertLiveHome(_ app: XCUIApplication, afterRegistration: Bool) {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let success = app.alerts["Registration successful"]
        let nativeHome = app.tabBars.buttons["Me"]
        let community = app.webViews["community.web"]
        let deadline = Date().addingTimeInterval(100)
        var confirmed = false
        while Date() < deadline {
            let allow = springboard.alerts.buttons["Allow"]
            if allow.exists && allow.isHittable { allow.tap() }
            if success.exists {
                XCTAssertTrue(afterRegistration, "Signing in showed a registration confirmation.")
                success.buttons["OK"].tap()
                confirmed = true
            }
            if app.alerts["Could not continue"].exists || app.alerts["Account created"].exists ||
                app.alerts["Account ready"].exists || app.alerts["Sign-in could not finish"].exists {
                XCTFail("The account flow stopped. " + app.entryAlertSummary)
                return
            }
            if (confirmed || !afterRegistration) && !app.otherElements["entry.loading"].exists &&
                ((nativeHome.exists && nativeHome.isHittable) || (community.exists && community.isHittable)) {
                return
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        }
        XCTFail("The account flow did not reach its expected confirmation and visible destination. " + app.entryAlertSummary)
    }

    func testTermsAndPrivacyOpenAndReturnToSignIn() throws {
        let app = try launchAccountForm()
        for title in ["Terms of Service", "Privacy Policy"] {
            let link = app.links[title].firstMatch
            XCTAssertTrue(link.isHittable, "Missing agreement link: \(title)")
            XCTAssertFalse(app.buttons[title].exists)
            link.tap()

            let back = app.buttons[title == "Privacy Policy" ? "Close" : "Back"]
            XCTAssertTrue(back.waitForExistence(timeout: 5))
            XCTAssertTrue(app.staticTexts[title].exists)
            XCTAssertFalse(app.staticTexts["This document is unavailable."].exists)
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = title
            screenshot.lifetime = .keepAlways
            add(screenshot)

            back.tap()
            XCTAssertTrue(app.buttons["entry.signIn"].waitForExistence(timeout: 5))
            XCTAssertEqual(app.buttons["entry.consent"].value as? String, "Unchecked")
        }
    }

    func testConfiguredEntryAndVisibleDestination() throws {
        try assertEntryDestination(allowRetry: false)
    }

    func testEntryRetryWithPreviousSession() throws {
        try assertEntryDestination(allowRetry: true)
    }

    private func assertEntryDestination(allowRetry: Bool) throws {
        var retried = false
        let app = XCUIApplication()
        app.launch()
        try app.enterConfiguredAccount()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let web = app.webViews["community.web"]
        let me = app.tabBars.buttons["Me"]
        let deadline = Date().addingTimeInterval(100)
        while Date() < deadline {
            if springboard.alerts.buttons["Allow"].exists { springboard.alerts.buttons["Allow"].tap() }
            if allowRetry && !retried {
                let retry = app.buttons["Try again"]
                if retry.exists && retry.isHittable {
                    retried = true
                    retry.tap()
                } else if app.alerts["Could not continue"].exists {
                    retried = true
                    app.alerts["Could not continue"].buttons["OK"].tap()
                    let signIn = app.buttons["entry.signIn"]
                    if signIn.exists { signIn.tap() }
                    else { app.buttons["entry.continue"].tap() }
                }
            }
            if web.exists && web.isHittable {
                XCTAssertEqual(web.frame.minX, app.frame.minX, accuracy: 1)
                XCTAssertEqual(web.frame.minY, app.frame.minY, accuracy: 1)
                XCTAssertEqual(web.frame.maxX, app.frame.maxX, accuracy: 1)
                XCTAssertEqual(web.frame.maxY, app.frame.maxY, accuracy: 1)
                XCTContext.runActivity(named: "Verified full-screen community page") { _ in }
                return
            }
            if me.exists && me.isHittable && !app.otherElements["entry.loading"].exists {
                me.tap()
                let settings = app.buttons["Settings"]
                if settings.waitForExistence(timeout: 5), settings.isHittable {
                    settings.tap()
                    let support = app.buttons["Support and feedback"]
                    XCTAssertTrue(support.waitForExistence(timeout: 10))
                    support.tap()
                    let form = app.webViews.firstMatch
                    XCTAssertTrue(form.buttons["Compose email"].waitForExistence(timeout: 10))
                    XCTAssertTrue(form.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "namofagarlie@icloud.com")).firstMatch.exists)
                    form.buttons["Back"].tap()
                    XCTAssertTrue(support.waitForExistence(timeout: 5))
                    XCTContext.runActivity(named: "Verified native home and separate support form") { _ in }
                    return
                }
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        XCTFail("Sign-in did not reach its configured destination.")
    }

    func testPromotionOffOpensNativeHome() throws {
        let app = XCUIApplication()
        app.launch()
        try app.enterConfiguredAccount()
        let me = app.tabBars.buttons["Me"]
        let visible = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND hittable == true"), object: me)
        XCTAssertEqual(XCTWaiter.wait(for: [visible], timeout: 45), .completed)
        XCTAssertFalse(app.webViews["community.web"].exists)
        me.tap()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Shorts"].tap()
    }

    func testCosplayPhotoPickerPreparesLocalPreview() throws {
        let app = try launchPhotoAcceptance()
        app.tabBars.buttons["Cosplay"].tap()
        app.buttons["Post cosplay"].tap()
        app.buttons["Choose photo"].tap()
        selectImportedPhoto(in: app)
        let preview = app.images["Selected photo"]
        XCTAssertTrue(preview.waitForExistence(timeout: 20))
        keepPreview(preview, name: "Cosplay photo preview")
        XCTAssertFalse(app.buttons["Submit for review"].isEnabled)
    }

    func testSupportAttachmentReceivesPhotoFromLibrary() throws {
        let app = try launchPhotoAcceptance()
        app.tabBars.buttons["Me"].tap()
        app.buttons["Settings"].tap()
        app.buttons["Support and feedback"].tap()
        let form = app.webViews.firstMatch
        let attachment = form.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Attachment' OR label CONTAINS[c] 'Choose File'")).firstMatch
        XCTAssertTrue(attachment.waitForExistence(timeout: 10))
        attachment.tap()
        let library = app.buttons["Photo Library"].firstMatch
        XCTAssertTrue(library.waitForExistence(timeout: 8))
        library.tap()
        selectImportedPhoto(in: app)
        let confirm = app.buttons["PUOneUpBarButtonItemIdentifierAssetExplorerReviewScreenDone"]
        if confirm.waitForExistence(timeout: 8) { confirm.tap() }
        let remove = form.buttons["Remove attachment"]
        XCTAssertTrue(remove.waitForExistence(timeout: 20))
        let preview = form.images.firstMatch
        XCTAssertTrue(preview.exists)
        keepPreview(preview, name: "Support attachment preview")
        remove.tap()
        XCTAssertFalse(remove.exists)
    }

    private func launchPhotoAcceptance() throws -> XCUIApplication {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SESE_PHOTO_ACCEPTANCE"] == "1",
                          "Import the QA image as the most recent photo before running this check.")
        let app = XCUIApplication()
        app.launchArguments = ["-ModerationAcceptance", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        try app.enterIsolatedAccount()
        XCTAssertTrue(app.tabBars.buttons["Cosplay"].waitForExistence(timeout: 20))
        return app
    }

    private func selectImportedPhoto(in app: XCUIApplication) {
        let grid = app.otherElements["PXGGridLayout-Group"].firstMatch
        guard grid.waitForExistence(timeout: 15) else { return XCTFail("The system photo grid did not appear.") }
        let deadline = Date().addingTimeInterval(10)
        var marker: CGVector?
        repeat {
            marker = qaImagePosition(in: app.screenshot().image)
            if marker == nil { RunLoop.current.run(until: Date().addingTimeInterval(0.4)) }
        } while marker == nil && Date() < deadline
        guard let marker else { return XCTFail("The blue-and-gold QA image was not visible in the system photo grid.") }
        app.coordinate(withNormalizedOffset: marker).tap()
        let add = app.buttons["Add"]
        if add.waitForExistence(timeout: 1), add.isHittable { add.tap() }
    }

    private func qaImagePosition(in image: UIImage) -> CGVector? {
        guard let source = image.cgImage else { return nil }
        let width = 200
        let height = width * source.height / source.width
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        return pixels.withUnsafeMutableBufferPointer { buffer in
            guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
                  let bitmap = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                      bytesPerRow: width * 4, space: colorSpace,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            bitmap.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
            func matches(_ x: Int, _ y: Int, _ color: (Int, Int, Int)) -> Bool {
                let index = (width * y + x) * 4
                return abs(Int(buffer[index]) - color.0) < 15 && abs(Int(buffer[index + 1]) - color.1) < 15 &&
                    abs(Int(buffer[index + 2]) - color.2) < 15
            }
            for y in stride(from: 12, to: height - 12, by: 2) {
                for x in stride(from: 14, to: width - 14, by: 2) {
                    if [-12, 0, 12].allSatisfy({ dx in
                        matches(x + dx, y - 8, (45, 110, 170)) && matches(x + dx, y + 8, (230, 165, 74))
                    }) {
                        return CGVector(dx: CGFloat(x) / CGFloat(width), dy: CGFloat(y) / CGFloat(height))
                    }
                }
            }
            return nil
        }
    }

    private func keepPreview(_ image: XCUIElement, name: String) {
        let attachment = XCTAttachment(screenshot: image.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testConfirmedCommunitySurvivesColdLaunch() throws {
        let app = XCUIApplication()
        app.launch()
        try app.enterConfiguredAccount()
        let rendered = NSPredicate(format: "exists == true AND hittable == true")
        func verifyPage() {
            let web = app.webViews["community.web"]
            let ready = XCTNSPredicateExpectation(predicate: rendered, object: web)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 60), .completed)
            XCTAssertEqual(web.frame.minX, app.frame.minX, accuracy: 1)
            XCTAssertEqual(web.frame.minY, app.frame.minY, accuracy: 1)
            XCTAssertEqual(web.frame.maxX, app.frame.maxX, accuracy: 1)
            XCTAssertEqual(web.frame.maxY, app.frame.maxY, accuracy: 1)
        }
        verifyPage()
        app.terminate()
        app.launch()
        let resume = app.buttons["entry.continue"]
        XCTAssertTrue(resume.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["entry.switchAccount"].exists)
        resume.tap()
        verifyPage()
    }

    func testSettingsSupportAndPrivacyInNativeSession() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-ModerationAcceptance"]
        app.launch()
        try app.enterIsolatedAccount()
        let me = app.tabBars.buttons["Me"]
        XCTAssertTrue(me.waitForExistence(timeout: 12))
        me.tap()
        app.buttons["Settings"].tap()
        let support = app.buttons["Support and feedback"]
        XCTAssertTrue(support.waitForExistence(timeout: 8))
        support.tap()
        let form = app.webViews.firstMatch
        XCTAssertTrue(form.buttons["Compose email"].waitForExistence(timeout: 8))
        XCTAssertTrue(form.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "namofagarlie@icloud.com")).firstMatch.exists)
        XCTAssertTrue(form.buttons["Record audio"].exists)
        XCTAssertTrue(form.buttons["Record video"].exists)
        form.buttons["Back"].tap()
        XCTAssertTrue(support.waitForExistence(timeout: 5))
        app.buttons["Privacy Policy"].tap()
        let close = app.buttons["Close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(close.frame.minY, app.frame.height * 0.3)
        close.tap()
        XCTAssertTrue(support.waitForExistence(timeout: 5))
    }

    private func launchAccountForm(isolated: Bool = false) throws -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        if isolated { app.launchArguments.append("-ModerationAcceptance") }
        app.launch()
        if isolated {
            try app.openIsolatedAccountForm()
        } else {
            let openForm = app.buttons["entry.welcomeToSese"]
            XCTAssertTrue(openForm.waitForExistence(timeout: 10))
            openForm.tap()
            XCTAssertTrue(app.buttons["entry.signIn"].waitForExistence(timeout: 5))
        }
        return app
    }
}

extension XCUIApplication {
    var entryAlertSummary: String {
        let alert = alerts.firstMatch
        guard alert.exists else { return "No alert is visible." }
        let knownTitles = ["Check your email", "Enter a password", "Passwords do not match",
                           "Agreement required", "Agreements unavailable",
                           "Sign up with this email?", "Confirm your password", "Use at least six characters",
                           "Could not continue", "Account created", "Account ready",
                           "Sign-in could not finish", "Registration successful"]
        guard let title = knownTitles.first(where: { alert.staticTexts[$0].exists }) else {
            return "An unrecognized alert is visible."
        }
        return "Visible alert: " + title
    }

    @MainActor
    func enterLiveText(_ value: String, into field: XCUIElement) {
        field.tap()
        field.typeText(value)
        XCTAssertTrue(field.hasEnteredText, "The selected input field remained empty.")
    }

    @MainActor
    fileprivate func fillLiveAccount(email: String, password: String) {
        enterLiveText(email, into: textFields["entry.email"])
        let secret = secureTextFields["entry.password"]
        enterLiveText(password, into: secret)
        secret.typeText("\n")
    }

    private func assertPasswordEntered(_ field: XCUIElement, expectedCount: Int, stage: String) {
        let displayed = field.value as? String ?? ""
        let count = displayed == field.placeholderValue ? 0 : displayed.count
        XCTAssertEqual(count, expectedCount, "Unexpected secure field length " + stage)
    }

    fileprivate func openSignedOutForm() throws {
        let welcome = buttons["entry.continue"]
        XCTAssertTrue(welcome.waitForExistence(timeout: 10))
        XCTAssertFalse(textFields["entry.email"].exists)
        try XCTSkipIf(buttons["entry.switchAccount"].exists, "This check requires a signed-out app.")
        welcome.tap()
    }

    fileprivate func openIsolatedAccountForm() throws {
        try openSignedOutForm()
        try XCTSkipUnless(buttons["entry.moderationAcceptance"].waitForExistence(timeout: 5),
                          "Build with SESE_SAFETY_ACCEPTANCE to use the isolated account.")
    }

    func enterIsolatedAccount() throws {
        try openIsolatedAccountForm()
        buttons["entry.consent"].tap()
        fillAccountForm(email: "fixture-only@example.invalid", password: "EntryPass42")
        buttons["entry.moderationAcceptance"].tap()
    }

    func enterConfiguredAccount() throws {
        let welcome = buttons["entry.continue"]
        guard welcome.waitForExistence(timeout: 8) else { return }
        let returning = buttons["entry.switchAccount"].exists
        welcome.tap()
        if returning {
            let renewal = buttons["entry.renewConsent"]
            if renewal.waitForExistence(timeout: 3) {
                buttons["entry.consent"].tap()
                renewal.tap()
            }
            return
        }
        let environment = ProcessInfo.processInfo.environment
        guard let email = environment["SESE_QA_EMAIL"], !email.isEmpty,
              let password = environment["SESE_QA_PASSWORD"], !password.isEmpty else {
            throw XCTSkip("Supply an existing Sese QA email and password for live sign-in.")
        }
        let submit = buttons["entry.signIn"]
        XCTAssertTrue(submit.waitForExistence(timeout: 5))
        buttons["entry.consent"].tap()
        fillAccountForm(email: email, password: password)
        submit.tap()
    }

    func fillAccountForm(email: String, password: String, confirmation: String? = nil) {
        let address = textFields["entry.email"]
        address.tap()
        address.typeText(email + "\n")
        let secret = secureTextFields["entry.password"]
        secret.typeText(password + "\n")
        assertPasswordEntered(secret, expectedCount: password.count, stage: "after leaving the password field")
        if let confirmation {
            let repeated = secureTextFields["entry.confirmPassword"]
            repeated.typeText(confirmation + "\n")
            assertPasswordEntered(secret, expectedCount: password.count, stage: "after completing confirmation")
            assertPasswordEntered(repeated, expectedCount: confirmation.count, stage: "after leaving confirmation")
        }
    }
}

private extension XCUIElement {
    var hasEnteredText: Bool {
        guard let content = value as? String else { return false }
        return !content.isEmpty && content != placeholderValue
    }
}

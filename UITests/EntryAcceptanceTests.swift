import XCTest
import UIKit

final class EntryAcceptanceTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testOneTapSignInRequiresConsent() {
        let app = launchWelcome()
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "guest")).firstMatch.exists)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Apple")).firstMatch.exists)

        app.buttons["entry.oneTapSignIn"].tap()

        XCTAssertTrue(app.staticTexts["Agree to the Terms of Service and Privacy Policy to continue."].exists)
        XCTAssertTrue(app.buttons["entry.consent"].isHittable)
    }

    func testConsentCanBeRevokedBeforeSignIn() {
        let app = launchWelcome()
        let consent = app.buttons["entry.consent"]
        XCTAssertEqual(consent.value as? String, "Unchecked")
        consent.tap()
        XCTAssertEqual(consent.value as? String, "Checked")
        consent.tap()
        XCTAssertEqual(consent.value as? String, "Unchecked")

        app.buttons["entry.oneTapSignIn"].tap()

        XCTAssertTrue(app.staticTexts["Agree to the Terms of Service and Privacy Policy to continue."].exists)
    }

    func testTermsAndPrivacyOpenAndReturnToSignIn() {
        let app = launchWelcome()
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
            XCTAssertTrue(app.buttons["entry.oneTapSignIn"].waitForExistence(timeout: 5))
            XCTAssertEqual(app.buttons["entry.consent"].value as? String, "Unchecked")
        }
    }

    func testConfiguredEntryAndVisibleDestination() {
        assertEntryDestination(allowRetry: false)
    }

    func testEntryRetryWithPreviousSession() {
        assertEntryDestination(allowRetry: true)
    }

    private func assertEntryDestination(allowRetry: Bool) {
        var retried = false
        let app = XCUIApplication()
        app.launch()
        let entry = app.buttons["entry.oneTapSignIn"]
        if entry.waitForExistence(timeout: 4), entry.isHittable {
            let consent = app.buttons["entry.consent"]
            if consent.value as? String != "Checked" { consent.tap() }
            entry.tap()
        }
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

    func testPromotionOffOpensNativeHome() {
        let app = XCUIApplication()
        app.launch()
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
        let entry = app.buttons["entry.moderationAcceptance"]
        XCTAssertTrue(entry.waitForExistence(timeout: 12), "Run with the isolated native acceptance build.")
        app.buttons["entry.consent"].tap()
        entry.tap()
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

    func testConfirmedCommunitySurvivesColdLaunch() {
        let app = XCUIApplication()
        app.launch()
        let entry = app.buttons["entry.oneTapSignIn"]
        if entry.waitForExistence(timeout: 3), entry.isHittable {
            let consent = app.buttons["entry.consent"]
            if consent.value as? String != "Checked" { consent.tap() }
            entry.tap()
        }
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
        verifyPage()
    }

    func testSettingsSupportAndPrivacyInNativeSession() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-ModerationAcceptance"]
        app.launch()
        let login = app.buttons["entry.moderationAcceptance"]
        guard login.waitForExistence(timeout: 8) else {
            throw XCTSkip("Requires the isolated native simulator fixture.")
        }
        app.buttons["entry.consent"].tap()
        login.tap()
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

    private func launchWelcome() -> XCUIApplication {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["The city is yours."].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["entry.oneTapSignIn"].isHittable)
        return app
    }
}

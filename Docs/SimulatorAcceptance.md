# Simulator acceptance

Use the `Sese` scheme and `Sese QA` (iPhone 17 Pro). Resolve its local UDID by name and use that device for the build, installation and launch. The earlier runs below record the names used at the time.

On November 25, 2026, Xcode 26.3 built the current Debug app for the newly created `Sese QA` simulator (iPhone 17 Pro, iOS 26.3.1, UDID `B7B910B4-06F4-4B84-A392-B3131E44E5D0`). Installation and launch of `com.sese.citycommunit` succeeded. The running process was verified on that device. This run covered build, installation and launch.

## Stage B after console import

On November 25, 2026, the owner confirmed saving both templates for app `32948410`. The current Debug app was built and installed on Sese QA. The cold launch showed native Shorts. A serial UI check observed the app for 100 seconds and found native tabs with no external web view. A second check signed out through Settings, selected the agreement checkbox and tapped One-tap sign in. The app returned to the native tabs. Both checks failed their external-page acceptance condition.

Between 11:20 and 11:27:30 China Standard Time, the project logged two HTTP 200 responses from `community-entry` and zero calls to `diamond-settlement`. The native completion marker agrees with the visible route. In the deployed function, a successful preflight response without `data.communityPage` selects native entry. The external provider's response body was not captured. That first observation did not exercise external authentication, WebSocket attachment or page rendering. No checkout control was used.

## External login and page rendering on Sese QA

Later on November 25 the external service selected its web route. The app reproduced the reported “This item is no longer available.” error after consent. The iPhone client authenticated directly with the external service, connected to its WebSocket and received a channel attachment acknowledgement. Its first page event supplied a message identifier and an HTTPS destination, with no publisher identifier. The initial receiver rejected it and the login wait expired. The destination was byte-for-byte identical to the address in the same authenticated HTTPS response.

The receiver now accepts this confirmation once per login, using the current ticket and attached channel. An isolated regression run on Sese QA exercised the actual receiver with altered addresses, a different channel and generation, an explicit unknown sender, conflicting event types, repeated page notices, purchase, sign-out and external-link events. Only the first matching confirmation and a subsequent page from the configured publisher passed. The two console exports were regenerated and compared byte for byte with the imported files.

WebKit also supplied a normalized URL from an opaque source document when opening the initial page. The app now permits the app-initiated main-frame GET chain on its authorized HTTPS origin until the first document commits. The original WebKit rendering mode loaded the main document with HTTP 200, then its content process exited on this Intel simulator. Three separate system crash reports implicated JavaScriptCore. Applying WebKit's restricted mode to the `center.hkguimao.com` directory allowed it to display its live directory. The device-wide setting and other origins retain their usual preferences.

The final serial Sese QA UI check closed the restored web page, signed out through native Settings, selected consent and tapped One-tap sign in. The external origin bar and web view appeared. After a further 20 seconds both remained visible and the page had no load error. One case passed with zero failures. The rendered directory showed its All, Live, New and Follow sections. No external purchase, call, profile or checkout control was used. Hosted function logs recorded zero settlement calls from 11:29 through 11:49:30 China Standard Time.

## StoreKit purchase acceptance

On November 12, 2026, Xcode 26.0.1 built the `Sese` Debug app and UI test runner for `Sese UI Acceptance` (iPhone 17 Pro, iOS 26.0.1). This run used the temporary Bundle ID `im.seex.sao2` and ad hoc simulator signing. The app was installed and launched before XCTest, and its executable, debug library, and Info.plist matched that build after the run.

`WalletPurchaseTests.testLocalStoreKitPurchasesPersist` passed on the designated simulator with parallel testing disabled. One test executed with zero failures or skips. All nine localized prices matched the configured USD prices. Canceling the app confirmation preserved the balance and transaction count. The nine completed purchases credited exactly 172,500 diamonds, and the balance remained 172,500 after relaunch. The test build was relaunched and left running on the welcome screen after XCTest.

StoreKit Test used `Configuration/SeseDiamonds.storekit` with native payment dialogs disabled. Native payment sheet behavior, physical iPhone signing, Apple sandbox, and production purchases remain unverified.

## Sese name change

On November 12, 2026, Xcode 26.0.1 built `Sese.app` and `SeseUITests` for iOS 26.0.1. The app was installed over the previous build on the same simulator with the existing Bundle ID. The built app declared the display name `Sese`, the scene delegate `Sese.SceneDelegate`, and the iPhone device family. The three serial entry tests passed, covering required consent, consent revocation, and both agreement links. The installed executable and Info.plist matched the build byte for byte, and the app remained open on the welcome screen showing `Sese`.

## Vertically paged Shorts

On November 11, 2026, the current app and a separate loopback acceptance build compiled for `CityCommunity UI Acceptance` (iPhone 17 Pro, iOS 26.0.1). Two serial UI cases passed. The first publisher player reported that it was playing without a tap. The cases exercised upward and downward paging, publisher avatars, the Publisher videos filter, likes, saves, posting a comment, and opening the system share sheet. The acceptance account and social writes used the isolated database. The player streamed the original video from YouTube.

## Published agreements and live device sign-in

On November 11, 2026, Xcode 26.0.1 built the current workspace with the `CityCommunity` Debug scheme, installed it, and launched it on `CityCommunity UI Acceptance` (iPhone 17 Pro, iOS 26.0.1, device `0E1EA5DB-DDE2-460C-A8C9-C5E400CF1B96`). XCTest used the same device with parallel testing disabled. The installed executable, debug library, agreement configuration, and both PDFs matched the build byte for byte.

- The live sign-in case passed. First sign-in entered Shorts, signing out in Settings returned to the welcome screen, and a second sign-in on the same device entered Shorts again. The live backend started with zero device accounts. After the test it contained one device account created during the test, one profile, and one consent for the active agreement revision. The simulator's test account was retained.
- Both inline links opened their corresponding PDFs, and returning to the welcome screen left the consent box unchecked. The first combined run lost the agreement screen before its Back assertion. The unchanged link case passed on a separate serial rerun with zero failures and zero skips. Screenshots confirmed the contents of both PDFs rendered in the app.
- After testing, the same installed build was relaunched and left running on the specified simulator. This run did not cover account deletion or physical iPhone behavior.

## Earlier device-based entry baseline

Xcode 26.0.1 built and installed the updated `CityCommunity` Debug app on `CityCommunity UI Acceptance` (iPhone 17 Pro, iOS 26.0.1). The serial XCTest run passed all three cases with zero failures. It verified that one-tap entry requires consent, consent can be revoked, and both inline agreement links open their respective bundled PDFs and return without selecting the checkbox. The links are exposed as links in the accessibility hierarchy.

This simulator run predated the [published agreement release](Backend/Deployment.md#published-agreements). It covered the signed-out UI and bundled PDFs.

## Initial Apple entry baseline (superseded)

On November 11, 2026, Xcode 26.0.1 built the earlier Apple entry with the shared `CityCommunity` scheme and local simulator signing. The destination was `CityCommunity UI Acceptance`, iPhone 17 Pro, iOS 26.0.1 (23A8464), device `0E1EA5DB-DDE2-460C-A8C9-C5E400CF1B96`. Xcode reported the same device in the test result. Parallel testing was disabled.

The app was installed and launched before the tests, and relaunched on the same device afterward. The installed executable and debug library matched the test build byte for byte. The built app declared device family `[1]` (iPhone only).

Three XCTest UI cases passed, with zero failures and zero skips:

- The Apple sign-in button requires consent, and the entry screen has no guest button.
- Consent can be selected and revoked before sign-in; revocation restores the consent requirement.
- Both bundled agreements open and return to sign-in. Simulator screenshots confirmed that the PDFs rendered.

The test build used cached upstream packages after GitHub transport failed. The Swift package lockfile records the resolved versions. Renaming the top-level bundle directory to `CommunityContent` resolved a code-signing failure without changing the resource files. The XcodeGen settings explicitly select iPhone at the app and test targets.

The baseline did not verify authentication, authenticated tabs, media playback, messaging, or purchases. The app now uses device-based sign-in. See the [current deployment record](Backend/Deployment.md).

## Community calls and sign-out, December 3, 2026

On Sese QA (iPhone 17 Pro, iOS 26.3.1), the provider profile displayed Log out near the bottom of the page. The UI test tapped Log out and Confirm, then found the native one-tap sign-in button. The community web view and native Shorts tab were absent. In the simulator recording, decoded frame 2143 showed the community confirmation and the next frame showed the sign-in controls. The sign-in background illustration appeared four frames later. No native tab bar appeared in the transition. An isolated test delivered a parsed sign-out event to the production handler. The main window held the native tab controller while the community window was in front. Both the key-window callback and the corresponding notification observed the welcome controller when the main window regained focus.

The local call check used two WebRTC peers in the community web view, an in-memory HTTPS test page, a generated color pattern and a 700 Hz tone. With standard WebKit settings, a loopback-only TURN relay connected the peers. The receiver rendered both red and blue, measured a 703 Hz peak, and reported 4,132 inbound video bytes and 3,568 inbound audio bytes. A full-duplex run sent different colors and tones simultaneously. The first peer decoded green and yellow at 1,148 Hz, and the other decoded red and blue at 703 Hz. Each reported connected ICE, active audio and video tracks, and nonzero inbound bytes for both. The previous Intel restricted setting had no RTCPeerConnection constructor. The direct attempt without a relay failed ICE negotiation and received zero bytes. The relay run did not access hardware, contact a provider account, or exercise speaker output. The offline navigation and capture checks passed all 29 cases, including ten interruption and restoration cases.

The live provider directory initially reported document completion with standard rendering, then its Intel WebContent process terminated. The restricted retry rendered the directory. A separate simulator build tried a compiled content rule limited to explicit HTTPS .wasm resources in that top-level directory. Its content process still required the restricted retry. The normal build contains no such filter. WebRTC calls inside a document running in restricted mode remain unavailable on this Intel simulator. In a separate three-document test using the same web view, the normal initial page exposed RTCPeerConnection, the restricted retry did not, and the next independently navigated same-origin page exposed it again.

After testing, the normal Debug app was reinstalled and left running on Sese QA. The installed executable, debug library, asset catalog and Info.plist matched the regular build. The live community document reported ready after one Intel compatibility retry. No provider call or purchase was initiated.

## External test orders and first-call permissions, December 3, 2026

The submitted screen recording showed Apple acknowledging the test purchase, followed by the app's test-transaction status and the supplier balance of 500. The owner confirmed the supplier has no sandbox settlement configuration. Twenty offline wallet checks replayed the current order entry, preparation and recovery methods with an instrumented queue. New Sandbox and Xcode community orders made zero product queries and submitted zero payments. A previously recorded test order with the same account and reference returned the review status before querying the store. A simulated production order reached the test queue once. This exercise used no Apple payment or supplier settlement. In a separate app-hosted test, the local StoreKit controller returned `SKInternalErrorDomain Code=3` while loading the store configuration. The command-line test stopped before invoking the 2,450-diamond order entry point. The IDE retry did not start the test because it could not select the isolated scheme and designated run destination. Apple sandbox and supplier delivery remain unverified.

On Sese QA (iPhone 17 Pro, iOS 26.3.1), an isolated app used the current community permission handler and a local HTTPS document. The first request to the handler began with neither device authorized. XCTest accepted one iOS camera prompt and one microphone prompt. The original request received a grant, and the next request received a grant without a website prompt. A subsequent JavaScript getUserMedia call returned live audio and video tracks. The same handler denied an expired session and a pending request whose document changed. All 41 offline navigation and capture checks passed.

A separate installation started with both device permissions undetermined. Its first action called `navigator.mediaDevices.getUserMedia` from the web page. The original JavaScript promise returned live audio and video tracks after exactly two iOS prompts. After those tracks stopped, the second call returned two new live tracks with zero further prompts.

In the full-duplex check, two local peers in the same document that received the first capture grant decoded each other's generated picture and tone. One received green and yellow at 1,148 Hz (5,419 inbound video bytes and 4,294 audio bytes). The other received blue and red at 703 Hz (5,583 video bytes and 4,842 audio bytes). These results cover local media acquisition and transport on the simulator. The supplier's call service, physical iPhone camera and speaker require a separate device call.

The isolated apps and runners were removed. The normal Debug build for `im.seex.sao2` was installed on Sese QA. The installed executable, debug library, assets and Info.plist matched the build. The normal process attached its subscription, verified the incoming page event, and reported the live community document ready again at 11:15:46 China Standard Time after the Intel rendering retry. The restricted provider document does not expose WebRTC on this simulator. No provider call or real purchase was initiated.

## Checkout handoff and cold-start recovery, December 3, 2026

In the 7.4-second owner recording, APPSTORE for the 2,450-diamond tier displayed the app's test-store rejection at approximately 1.25 seconds. StoreKit had received no payment submission at that point. UPI subsequently displayed the app's open-website confirmation for the supplier cashier at approximately 5.25 seconds. The recording contained no Apple payment sheet or unfinished-queue diagnostics.

The final offline replay passed 34 wallet cases and 22 queue recovery cases. The same new Sandbox order went from zero submissions on the previous version to one submission on the current one. A verified callback in the test environment wrote its signed evidence before finishing once, without production settlement. Separate cases covered historical orders under review, wrong or missing account tokens, a failed write, repeated callbacks, pending approval, an unrelated unsettled order, cold launch before login, an immediate new checkout and production acknowledgement followed by a local write failure.

The 16 local payment-routing checks and 47 navigation and capture checks passed. A separate UIKit test on Sese QA (iPhone 17 Pro, iOS 26.3.1) exercised the real event receiver, parser and portal using synthetic events. A verified cashier event produced one system handoff request. The unverified event produced none, and an ordinary web destination still presented its confirmation. The app displayed payment results, order errors and a failed cashier handoff without an OK button. The local test intercepted the final external open operation, so it did not contact the live cashier or a UPI app.

The first StoreKit fixture briefly installed its test host under the regular QA bundle identifier. Its identity check stopped the test before any wallet action. After the test host received its own identifier, the test reached the local StoreKit controller. The controller returned `SKInternalErrorDomain Code=3` when saving its configuration and stopped before checkout. These runs did not verify a live Apple purchase sheet, a supplier credit or an actual UPI payment. No real purchase was submitted.

The isolated bundles were removed and the normal Debug app was reinstalled. The executable, debug library, asset catalog and Info.plist on Sese QA matched the final build. The regular app restored its existing session and reported the community document ready at 12:44:24 China Standard Time.

## StoreKit 1 migration on December 3, 2026

The normal Debug app built for Sese QA, an iPhone 17 Pro running iOS 26.3.1 (23D8133). Source checks found the StoreKit 1 product request, payment, queue and receipt APIs. A linked-library check found the four expected StoreKit 1 classes and no StoreKit 2 checkout, transaction or environment imports. The nine product IDs in the local StoreKit configuration matched the shipping catalog. The previous 5,150-diamond ID remains eligible for settlement.

The offline receipt suite passed 46 assertions, including altered payloads, mismatched purchases and signatures made with independent test keys. The isolated queue and wallet replay passed 31 assertions against simulated StoreKit callbacks and server responses. Coverage included a repeated finish, cold start before sign-in, failure to verify ownership, supplier acknowledgement before finish, a replay after a write failure, and a retired 5,150-diamond order crediting once. An Apple Sandbox order recovered after reinstall stays under review when the reservation and available evidence cannot establish its original test-only handling.

A separate test host ran on the designated simulator. The local StoreKit controller returned `SKInternalErrorDomain Code=3` while saving the configuration and applying the Ask to Buy setting. The test stopped before product lookup or adding a payment. Apple sandbox checkout, authenticated payment and real delivery were not exercised. After this run the normal Sese product was installed and launched. The installed executable, debug library, asset catalog and Info.plist matched the build.

# Simulator acceptance

The local build configuration now targets the company Sese project `yypzjpoclkaoxpnawuoj`. The dated results below belong to their original builds. Company-project acceptance is tracked in the [backend deployment record](Backend/Deployment.md).

Use the `Sese` scheme and `Sese QA` (iPhone 17 Pro). Resolve its local UDID by name and use that device for the build, installation and launch. The earlier runs below record the names used at the time.

## Company password login and legacy wallet on December 4, 2026

Xcode 26.3 ran serial UI tests on Sese QA, an iPhone 17 Pro on iOS 26.3.1. The welcome screenshot shows the city, logo and name. Tapping the logo opens the account form. Agreement consent starts unchecked. The company service offered registration for a fresh email. The first password was editable and the confirmation started empty. The UI rejected a mismatch, completed registration, restored the session on cold launch, allowed account switching, rejected the wrong password and accepted the correct one. The comparison used the Tati login implementation as the reference.

The first runs exposed a password editing issue in the direct registration and legacy linking forms. The fix preserves the selected range when editing either secure field. The full live registration and sign-in case passed on rerun. After the secure-field fix, four serial cases passed with zero skips or failures, covering the welcome screen, consent, direct registration mismatch and legacy binding.

The binding case used an isolated device credential and the deployed company services. The provider opened its community webpage. During that session the app received a `district-wallet` balance response for the original member UUID. An independent database comparison showed the same UUID, zero diamonds and the same unpaid purchase intent with an identical full-row fingerprint. The old device alias was marked linked. Company gateway logs showed three successful wallet requests authenticated as the original test member. Between 14:51:00 and 15:02:10 China Standard Time, the original project recorded zero requests to `account-entry` or `district-wallet`. The check exercised neither checkout nor Apple settlement.

All three disposable accounts were removed through the authenticated account deletion service. A targeted readback confirmed that their Auth identities, sessions, profiles, consent records, device mappings, wallets and checkout records were gone. The standard Debug build was reinstalled and left running on the same simulator at the welcome screen. The installed executable, debug library and backend configuration matched the built files. The installed configuration identifies `yypzjpoclkaoxpnawuoj.supabase.co`.

## Sign-in form layout on December 4, 2026

Two serial UI cases passed on Sese QA (iPhone 17 Pro, iOS 26.3.1). The login form displayed “Don’t have an account? Sign up” and the registration form displayed “Have an account? Sign in”. Both prompts switched forms. The login form had no previous-account link. Each agreement link opened its document and returned to the form with consent still unchecked.

## Initial build on Sese QA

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

The submitted screen recording showed Apple acknowledging the test purchase, followed by the app's test-transaction status and the supplier balance of 500. At the time of this run, the owner reported that the supplier had no sandbox settlement configuration. Twenty offline wallet checks replayed the current order entry, preparation and recovery methods with an instrumented queue. New Sandbox and Xcode community orders made zero product queries and submitted zero payments. A previously recorded test order with the same account and reference returned the review status before querying the store. A simulated production order reached the test queue once. This exercise used no Apple payment or supplier settlement. In a separate app-hosted test, the local StoreKit controller returned `SKInternalErrorDomain Code=3` while loading the store configuration. The command-line test stopped before invoking the 2,450-diamond order entry point. The IDE retry did not start the test because it could not select the isolated scheme and designated run destination. Apple sandbox and supplier delivery remain unverified.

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

## Missing delivery and repeat checkout on December 3, 2026

The owner identified two 5,150-diamond community checkouts in version 1.1.0. Sese recorded two distinct reservations for the same account and SKU at 15:20:21 and 15:21:17 China Standard Time. Both preparation requests returned HTTP 200. The gateway recorded no receipt-sized verification request or settlement invocation in the incident window. Neither reservation had a settlement claim. The device receipt and StoreKit callback history were unavailable, so those records do not establish which Apple environment the customer used or whether Apple completed the first payment.

The earlier receipt matcher rejected any purchase containing ASN.1 field 1712. Three publicly available Apple-signed production and sandbox receipt fixtures contained 193 subscription entries where that field contained an empty IA5String. Every entry failed the earlier purchase match and passed after the fix. An actual cancellation date, duplicate date fields, malformed data and product mismatches still fail. These public receipts demonstrate an encoding the app must handle. They are separate from the customer's purchase. [Apple receipt field reference](https://developer.apple.com/library/archive/releasenotes/General/ValidateAppStoreReceipt/Chapters/ReceiptFields.html) and [receipt fixtures](https://github.com/tikhop/TPInAppReceipt/tree/3ec500058c3cb62d0e736bf83c22b93b60279bd0/Tests/Assets).

A client replay with simulated StoreKit callbacks reproduced both symptoms. With a missing or outdated receipt, the old client issued no verification request after the file became readable. With a purchased transaction still queued and a second reference for the same product, the old client reserved a second order, submitted another payment, and waited up to 90 seconds for the new intent. With the fix a late receipt starts verification, and a second reference produces a recovery message with no new payment submission. A regression also covers a pending entry appearing after reservation but before payment submission.

The receipt and retry checks passed 56 assertions. The existing wallet recovery replay passed 31 checks. Six first-purchase recovery scenarios covered missing and stale receipts, retry exhaustion, account changes, queue removal and a write failure. Nine repeat-purchase checks covered duplicate references, a changed reference, other products, deferred and failed payments, a queue change during preparation and a later valid repurchase. These were isolated checks with simulated callbacks.

The opt-in repeat-purchase UI test compiled and ran on Sese QA, an iPhone 17 Pro on iOS 26.3.1. At 15:33 the local StoreKit controller failed to save the configuration or apply the Ask to Buy and dialog settings with `SKInternalErrorDomain Code=3`. The test stopped before submitting a payment. This run did not verify Apple sandbox checkout or supplier fulfillment.

The normal Debug build was installed and launched on the same Sese QA device. Its executable, debug library, asset catalog and Info.plist matched the final build.

## Unfinished 5,150-diamond sandbox purchase on December 3, 2026

In a subsequent recording Apple identified the purchase as Sandbox and reported a previously purchased item. Sese then displayed a verification error and a pending-purchase message on the next attempt. The 16:18:03 reservation for `neiku_98` was followed by four HTTP 409 responses from `district-wallet` between 16:18:49 and 16:19:02 China Standard Time. The order had no settlement claim. Version 3 did not log the verification stage. The device was unavailable to replay the original receipt against version 4.

The earlier verifier rejected a valid sandbox consumable when Apple supplied no verifiable account token. A separate regression reproduced Apple returning a verified token for the original reservation while the current checkout referenced another order. Both cases can leave a purchased transaction in the queue. Neither identifies which check rejected the recorded device receipt.

The verification fixtures passed for sandbox recovery, production ownership, revoked transactions and rejected receipts. The current StoreKit 1 receipt checks passed all 56 assertions. A separate local replay passed 63 checks with injected queue and service responses. After the finished item left that queue, a fresh reference for the same product passed the real checkout checks up to payment submission. The earlier reference remained protected against repeat submission. The replay stopped before adding a payment.

Eight hosted XCTest cases passed on Sese QA (iPhone 17 Pro, iOS 26.3.1). The isolated host used synthetic transactions and service responses with the app's recovery methods and on-device journal. Cases covered saving a verified test record before finish, checking an existing purchase, rechecking after a cold-start redelivery, ending a spinner when an old transaction has no matching checkout, rejecting a production or refused verification result, preserving a manual-review order, and matching an older verified reservation. The host did not submit payments to Apple or contact the supplier.

After removing the isolated host, the final Debug build of `im.seex.sao2` version 1.1.0 was installed and launched on the same simulator. The installed executable, debug library, asset catalog and Info.plist matched the normal build. This run did not verify a second Apple payment on the original test phone or any supplier balance change.

## Sandbox checkout result on December 3, 2026

A later 45-second recording showed four Apple payment sheets for the same pack. Apple showed a successful sandbox purchase at approximately 10, 25 and 42 seconds. One sheet closed without a visible result. Sese reported an unconfirmed order after each visible success and the supplier balance stayed at 500. Between 17:15:44 and 17:16:23 China Standard Time, four `neiku_98` community orders were reserved, three receipt-sized `district-wallet` requests returned HTTP 200, and there were no calls to `diamond-settlement`. Version 4 did not log the successful binding outcome. The recording does not establish why the fourth sheet closed.

The earlier client returned a checkout failure after independently verifying, saving and finishing a sandbox transaction without a verifiable account token. It also used that failure when a verified transaction belonged to an earlier order. The corrected client reports the confirmed test result and retains the original order's protection against a second payment. The supplier test wallet had not been confirmed at the time of this run.

The isolated client replay reproduced the failure before the fix. The final checkout and queue recovery passed 71 checks, including matching and unbound purchases, earlier orders, same-reference retries, legacy unconfirmed records, server refusal and journal write failure. Retrying a fully bound and already recorded sandbox order through the public checkout method returned its original result without submitting a second payment. The StoreKit 1 receipt suite passed 56 checks. The backend fixtures verified the four diagnostic outcomes and the absence of a sandbox success event for rejected requests, production transactions and older clients.

An isolated iOS host on Sese QA (iPhone 17 Pro, iOS 26.3.1) reproduced the recording's exact error on the previous client after the receipt had been saved and the transaction finished. All 14 hosted XCTest cases passed on the final source using synthetic transactions and verification responses. The host was removed and the normal `im.seex.sao2` build was installed and launched on the same device. The installed executable, debug library, asset catalog and Info.plist matched the build. These checks did not initiate a real purchase or verify supplier delivery on the original phone.

## Direct community order confirmation on December 3, 2026

The owner confirmed that the supplier supports direct iPhone requests to the existing confirmation endpoint, verifies Apple receipts, deduplicates transactions and locks the web order before checkout. In the isolated StoreKit 1 recovery replay, 114 assertions passed for new and historical orders. A timeout retried the original packet, a declined order retained its receipt, and a second callback for the same transaction did not create another delivery. The request harness intercepted the production transport and verified its five fields, strict acknowledgement handling and refusal to follow redirects. The checks used synthetic transactions and receipts.

An isolated host on Sese QA, iPhone 17 Pro with iOS 26.3.1, exercised the actual Keychain API and the supplier-delivery path from a saved purchase through a visible WKWebView. It confirmed that the original order was recoverable only by its account, conflicting metadata could not overwrite it, and removal cleared it. In the web check, sending before disclosure acceptance produced zero confirmations. Concurrent retries after acceptance produced one confirmation. The supplier fixture then credited 5,150 test diamonds. The authenticated webpage fetched its own balance again and displayed 5,650, up from 500. The test used a local HTTPS service. A transaction on Apple's sandbox and a credit in the hosted supplier wallet still require an end-to-end run with a new web order.

Six focused StoreKit observer checks covered retaining the original order when StoreKit replaces the payment on the same transaction object, conflicting hints, and a different transaction for the same product. The final hosted XCTest run passed both the Keychain and web balance checks. The normal Swift 5 Debug target compiled. Xcode emitted concurrency diagnostics, including a Swift 6 sendability warning for the StoreKit observer snapshot. The isolated host was removed. The installed normal app matched the built executable, debug library, asset catalog and Info.plist and launched on the same Sese QA simulator.

## Recharge page continuity on December 4, 2026

In the supplied recording the first 5,150-diamond purchase took the wallet from 12,300 to 17,450 after network recovery. The web content disappeared behind a gray spinner for about 12.7 seconds (20.80–33.50). The second purchase took the balance to 22,600. The page flashed for about 0.27 seconds (53.67–53.93). Both flows returned to the community home. At 56.5 seconds the native success banner and the supplier's own recharge confirmation were visible together.

Before the change, an isolated run on Sese QA reproduced a second main-document request after ordinary checkout, network recovery, and a manual purchase check. In all three flows the web view was temporarily hidden. The native success banner was independently reproduced.

On the corrected Swift client, seven hosted XCTest cases passed on Sese QA (iPhone 17 Pro, iOS 26.3.1). The three checkout scenarios each made one initial main-document GET and recorded zero hidden web-view samples. The same JavaScript document kept its route, draft and scroll position while the test supplier's balance changed from 500 to 5,650 and its recharge notice appeared. A duplicate completed order did not mount the native processing cover. The matching pending notice cleared on delivery, including when deferred until foreground, and another order's pending notice remained available. A repeated invitation for the original address preserved the document, and a different authorized address opened. The network recovery fixture returned HTTP 503 on the first confirmation and accepted the retry. These checks used a local HTTPS supplier and did not initiate an Apple purchase or credit a live account. A separate Swift wallet replay passed 120 checks. The isolated host was removed, and the final normal Debug app was installed and launched on the same simulator. Its executable, debug library, assets and Info.plist matched the build.

# Supabase deployment

## Binding

- The original Stage A and Stage B deployments below describe the source project. The [integration and recovery notes](../BackendAPI/Integration.md) record deployed versions and outstanding external checks.
- The company destination is Sese in Thingtill Org, project `yypzjpoclkaoxpnawuoj`, Tokyo (`ap-northeast-1`). The owner approved the quoted USD 10 monthly project cost. See the [company migration record](CompanyMigration.md) before distributing a build.
- The migration source is the original Sese project `ujclifehtfrxtrijlaia` in the owner's gmail organization. Its original incremental cost quote was USD 0.
- Client integration uses Supabase Swift 2.55.6 with a publishable key. The current source supports email and password entry and preserves the original device account UUID when linking credentials.
- Local client bindings now use `https://yypzjpoclkaoxpnawuoj.supabase.co`. Earlier deployments described below refer to `https://ujclifehtfrxtrijlaia.supabase.co`.

## Database and media

The migrations set up RLS on the eleven public tables, participant-only message reads, mutual-follow sends, account preferences, reported targets and reviewable work submissions. The Realtime publication includes `public.messages`. The authenticated account deletion function derives its target from the caller. Consent records retain each accepted revision and its first acceptance timestamp. A read-only database check confirmed RLS on all eleven public tables, the original ten catalog items, zero profiles, zero messages, and zero work submissions. The additional editorial migration adds three official video links. No wallet fixtures were inserted.

The public `editorial` bucket serves the Anime Expo JPEG, the KodachiCon JPEG, and 21 ImageGen PNGs. All 23 object reads returned HTTP 200 and matched their expected SHA-256 digests on November 12, 2026. The same day, the catalog update recorded in migration `012_hosted_editorial_images.sql` returned the five Supabase image URLs for the district and cosplay records. See [media delivery](../Media.md) for provenance and the build-time icon workflow.

On November 12, 2026, four portrait MP4s and their four covers were uploaded to `editorial/shorts/v1/`. All eight public downloads returned HTTP 200 and matched the [Shorts media manifest](../ShortsMedia.json). Each MP4 also returned HTTP 206 for its first 1,024 bytes. The production SQL Editor returned four catalog rows with the verified MP4 and JPEG paths after applying `013_hosted_shorts.sql`. Existing publisher records retain their source URLs and IDs.

## Email and password entry

The bottom **Welcome to Sese** button opens sign-in. The logo opens sign-in or continues a saved session. Account switching opens the form with fresh consent. Sign-in and registration use this project's `account-entry` Edge Function. An unknown email offers registration after an invalid-password-grant response and a rate-limited server check. A member may also select Sign up directly. Registration creates the account and immediately requests a Supabase password session. Opening the community requires an authenticated session and a successful bootstrap.

The current app offers password sign-in and registration. The deployed linking service remains available to earlier clients and checks their original device credential before updating the same Auth user. Profile, wallet and interactions remain keyed by the original UUID. Independent registration creates a separate account. Each account on the same iPhone receives its own supplier installation identifier. Linked device accounts retain the original identifier there. The supplier's installation-based contract determines access to its page on another device.

### Rollout

1. Apply [migration 031](../../Backend/migrations/031_password_accounts.sql) to the dedicated Sese project after the existing wallet schema is present. It adds rate limits, service-role account checks, legacy link coordination and wallet authorization for password accounts.
2. Publish `account-entry` with gateway JWT verification disabled so the signed-out form can call it. Keep privileged Auth credentials in the Edge environment. Update `device-sign-in` for legacy clients and republish the shared account identity check with `district-wallet` and `diamond-settlement`. Coordinate these deployments with the wallet release. Keep anonymous sign-ins disabled.
3. Upload the bundled [Terms](../../App/CommunityContent/Terms.pdf) and [Privacy Policy](../../App/CommunityContent/Privacy.pdf) to the public `agreements/2026-12-04/` folder using their existing filenames. Run `Scripts/verify_agreements.py` with the URLs from [Backend.json](../../App/CommunityContent/Backend.json). Verify the published bytes and revision against the bundle.
4. Set only `private.release_settings.password_agreement_revision` on the singleton row to the verified revision. The original `agreement_revision` continues to serve released device clients. On this build the returning member explicitly accepts the current documents if their saved acceptance predates the revision.
5. Verify existing-account sign-in, new registration, account switching and wallet ownership for previously linked members on the named QA device before distributing the build.

The source agreements are [Terms of Service](Agreements/Terms.md) and [Privacy Policy](Agreements/Privacy.md). They describe email sign-in, provider data transfers and receipt verification. The login form and Settings both open the bundled PDFs and accept a hosted copy only when its bytes match. The company project published and activated the matching December 4 documents after the [member and wallet migration](CompanyMigration.md).

### Source project rollout on December 4, 2026

Migration `20261204033944` installed the password-account schema and registered the existing 22 device aliases. A readback confirmed all 22 resolved to their original accounts. The consent count remained 22 and no password account was created during the rollout. The private account lookup is executable by the service role, and both public client roles lack that privilege. The security advisor returned the same three findings as before the migration.

The deployed sources for `account-entry` v1, `device-sign-in` v2 and `district-wallet` v7 matched on readback. The wallet deployment changed only the account-method check in its existing production bundle. The original device agreement revision remains active. At this checkpoint the password revision is unset pending publication and byte verification of both December 4 PDFs. No iOS build or end-to-end account test was run.

### Earlier device release

The November 11, 2026 agreements had revision `sha256:44b8591e100bd746270f5f0f46b166e17e3d9505a01ce044e7609ec5e8f48e3b`. At publication, the [original Terms](https://ujclifehtfrxtrijlaia.supabase.co/storage/v1/object/public/agreements/2026-11-11/Terms.pdf) and [original Privacy Policy](https://ujclifehtfrxtrijlaia.supabase.co/storage/v1/object/public/agreements/2026-11-11/Privacy.pdf) were readable without credentials and matched the then-bundled files. The operator and contact fields were blank at the owner's direction.

Migration `011_device_sign_in.sql` and the original `device-sign-in` function provisioned non-anonymous accounts from a random Keychain credential. Provisioning required the active device revision and allowed 30 reservations per minute. Device sign-out kept the credential on that iPhone. The migration superseded the Apple sign-in flow from migration `009`. The evidence sections below describe those earlier releases.

## Private chat photos

Migration `008_private_chat_photos.sql` adds a nullable photo reference to the existing messages table and creates the private `chat-photos` bucket. Storage accepts JPEG objects up to 2 MiB. The app opens the system photo picker for a single selected image, resizes it to at most 1,600 pixels on the long edge, and encodes a fresh JPEG without carrying source metadata. The user previews the image before sending.

The object key identifies the authenticated sender, the recipient, and the message UUID. Upload and message creation both check mutual following and blocks. The message is created after Storage acknowledges the upload. A retry reuses the same ID and checks the existing bytes if the upload already succeeded. Other participants can fetch a committed attachment through their authenticated Storage request. Read authorization is evaluated on each fetch. There is no public or signed download URL.

Account deletion blocks new photo uploads for the account and removes related files through the Storage API before deleting the account. A failed cleanup can be resumed by retrying account deletion. An interrupted upload with no committed message stays sender-private until retry or account cleanup. There is no scheduled cleanup for interrupted uploads in this build.

A read-only deployment check confirmed the private JPEG-only bucket, all three Storage policies, signed-in RPC grants, no direct photo-reference insert grant, and the existing Realtime publication. The bucket contained zero files. The revised one-page Privacy PDF was checked against its source and visually reviewed. No accounts, messages, or files were created for this check.

## Cosplay media and public links

On November 12, 2026, production applied migration `014_cosplay_posts.sql` as `20261112063641` and migration `015_public_cosplay_media.sql` as `20261112064020`. The first migration added the post table, upload policies, report target, and media cleanup. The second verified the bucket was empty and enabled public downloads for `cosplay-media`. The bucket accepts JPEG and MP4 files up to 6 MiB. The app limits selected videos to 30 seconds. Existing YouTube link submissions continue to use the works table.

The uploader signs in with the existing account. The Storage upload and review submission share a stable post ID. Anyone with the file URL can open the media immediately after upload, including while the post is pending review. The app explains this before upload and provides the direct link on the post page. Pending post records are visible to their owners. The community gallery lists approved posts from discoverable members and respects blocks. Operators review pending entries in the project console. The report action can target approved posts.

Removal hides the post in the gallery, removes its file, and then deletes the row. Account deletion cleans up both chat photos and Cosplay files. Cleanup also covers files staged before a failed post submission. Chat photos continue to use their private bucket.

Production HTTP checks used generated JPEG and MP4 fixtures and two temporary, non-discoverable test accounts. An authenticated owner uploaded each file and repeated its submission under the same post ID. Each post remained a single pending row. The other account could not list the pending rows, and an owner could not approve a post directly. Unauthenticated upload attempts were rejected. Both media links returned HTTP 200 without an API key or session and matched the uploaded bytes and MIME types. The photo link stopped working after post removal. The account deletion guard blocked deletion while the video existed, then the cleanup flow removed the video and its account. The temporary accounts, profiles, posts, and files were removed.

The isolated PostgreSQL harness also verified approval visibility, blocking, and reporting. Native iPhone and simulator flows have not been run for this release.

## Outstanding

1. The current app uses Bundle ID `com.sese.citycommunit` with no development team selected in Xcode. Nine Sese purchase identifiers are configured locally and await confirmation against the Apple catalog.
2. A trusted operator reviews pending link submissions and Cosplay posts from the Supabase console. The project has no automated review service or assigned moderation staff.
3. The November 25 hosted chat check below covers two-account text and photo delivery, outsider access and photo cleanup. The current iPhone chat UI has separate acceptance coverage. Voice and video calling require an RTC service.
4. Production StoreKit catalog availability, device signing, and an actual purchase remain unverified. The Stage B migration makes the Supabase wallet authoritative for native purchases and district spending.

## Evidence

Migration `011` and version 1 of `device-sign-in` were deployed. Before agreement activation, live HTTP checks confirmed password authentication was enabled, Apple and anonymous providers were disabled, malformed provisioning returned `400`, and inactive agreements returned `409`. No account was created for those checks.

Before agreement activation, a read-only database check confirmed the composite consent key, both new avatar IDs, and ten catalog records. The public Auth settings again returned HTTP 200 with anonymous sign-ins disabled. The two avatar crop previews were checked visually.

See [simulator acceptance](../SimulatorAcceptance.md) for the published agreement links and successful first and repeat device sign-in against the live backend. Account deletion, other authenticated features, and StoreKit transactions require separate acceptance.

## Shorts engagement migration

After explicit owner approval, migration `016_shorts_engagement.sql` was deployed to production on November 12, 2026 as `20261112080620`. It passed verification in an isolated PostgreSQL database before deployment. Storage policies are unchanged. It adds authenticated aggregate counts, an idempotent event for completed shares, and reactions for approved member Shorts and Cosplay videos. Received likes and saves sum those approved videos and any catalog videos assigned to the member. The migration does not assign source credits to member accounts.

The four hosted editorial clips have fixed, labeled display estimates between 20 and 50 for likes, saves, and shares. Their recorded interactions are added to those estimates. Comments never use display estimates: their count is the number of comment rows visible to the caller. Migration 016 generates no members, comments, or relationship rows. Editorial sources keep their attribution pages. Follow, Message, and Block use existing member accounts and the current mutual-follow chat rule.

The generated inactive reaction PNGs are ready for an authorized Storage upload. In the existing public `editorial` bucket, place them under `shorts/ui/25cfb986-9b53-4dbe-b40d-f6f63f0171b5/` using the names and hashes in `Docs/Artwork.json`. Use an existing authenticated project operator. Verify both public reads against their hashes before release.

If the aggregate route is unavailable with HTTP 404, the app can display its labeled editorial estimates plus the current member’s acknowledged likes and saves, the exact count of comments visible to that member, and completed shares recorded on this device. Shorts and editorial creator pages read the same cached values. Each completed share keeps a stable event ID and is submitted when the aggregate API is available. This fallback does not claim global totals. Member profiles with no published videos display zero received likes and saves.


## Prepared editorial discussions

At the owner's explicit request, migration `017_editorial_comments.sql` was deployed on November 12, 2026 as `20261112081207`. It adds 93 English, clip-specific prepared discussion entries: 24 for `fox-costume-in-motion`, 22 for `narcon-conga-line`, 26 for `costume-meetup-hug`, and 21 for `ask-before-you-snap`. Entries display the byline **Sese Editorial**. They are authored product content, not member activity or comments attributed to the original video creators. No Auth users or profiles are created.

Editorial entries have a unique stable `editorial_key` and no member author. A check constraint keeps editorial and member authorship mutually exclusive. Existing member-only column grants and RLS prevent clients from writing editorial keys, editing editorial entries, or deleting them as their own comments. Reporting remains available through the existing comment report path. The seed insert is idempotent. Existing comments and their authors remain unchanged.

The feed count, list total, and rows all derive from the same comment table and visibility rules. The app reads all comment pages with a stable creation-time and ID order. Posting and deletion refresh the list and feed after acknowledged writes. The bundled fallback sets editorial comment estimates to zero and obtains the actual count from the server.

Production readback under the authenticated role confirmed 24/22/26/21 visible rows and matching aggregate counts, with no duplicate bodies within any clip. Isolated PostgreSQL tests covered idempotent seeding, 24 -> 25 -> 24 after adding/removing a member comment, forbidden editorial impersonation, and protection from member deletion.

The post-deployment security advisor reported existing notices for the consent table's intentionally absent client policy, authenticated definer RPCs, and disabled leaked-password protection. The new aggregate wrappers are invoker functions; their private implementations validate authentication. See the [definer function advisory](https://supabase.com/docs/guides/database/database-linter?lint=0029_authenticated_security_definer_function_executable) for the existing RPC review guidance. No unrelated Auth or Storage settings were changed.


### Simulator verification after deployment

On November 12, 2026, the current workspace was built and installed on **Sese UI Acceptance**, iPhone 17 Pro, UDID `0E1EA5DB-DDE2-460C-A8C9-C5E400CF1B96`. Serial XCTest verified the prepared discussion byline and content, the live comment total changing 24 -> 25 -> 24 after publishing and deleting a test comment, and agreement between the sheet total and the feed button. A discovered composer bug was corrected: long input can no longer compress the Post button to zero width. The final targeted test passed with zero failures. Evidence: `/private/tmp/SeseCommentComposerFinal.xcresult` and `/private/tmp/sese-comment-composer-test.log`.

The preceding run verified acknowledged likes 43 -> 44 -> 43, saves 36 -> 37 -> 36, matching creator totals, and returning from another tab to the original video instead of the creator page. It also verified the comments sheet starting at 48% of screen height and continuing video motion across all captured frames. Evidence: `/private/tmp/SeseEditorialCommentsRetry.xcresult`; its comment-post test exposed the composer issue and was superseded by the passing targeted result above. An initial run was interrupted by an old defunct app process; restarting only the named simulator preserved its data and resolved that environment issue.

## Video reports and member blocks

Migration `018_moderation_visibility.sql` was deployed to the dedicated Sese project (`ujclifehtfrxtrijlaia`) on November 18, 2026 as `20261118085958`. Production readback confirmed all four new public RPCs, three restrictive content policies, and two imported per-account video hides. Authenticated app users have no read grant on the private block inbox. The migration imports existing video reports into private per-account visibility records. Existing blocks retain their target IDs. The app only updates its visible content after the server acknowledges a write.

Video reports and author blocks apply independently to catalog videos, member works and Cosplay videos. A block also filters the member's comments, posts and conversations. Withdrawing a video report or unblocking a member restores only otherwise eligible content. Published editorial material has no member author unless explicitly assigned. Previously shared public media links retain their existing access semantics.

Settings lists active video reports and blocked members for the signed-in account. A row identifies the target and supports long-press or tap to confirm an undo. Blocking from a member comment uses its author ID and the comment ID even when the profile is private. Staff can review the moderation records in the database. Neither action sends a message, email or push to the targeted member.

On November 18, 2026, the isolated PostgreSQL regression applied migrations 001–018 and passed the checks for legacy data, wrong media types, account isolation, pagination, private commenters, and independent withdrawal and unblocking. On Sese UI Acceptance (iPhone 17 Pro, iOS 26), two serial XCUITests passed with zero failures using an isolated in-memory service adapter. They exercised report-to-next-video playback selection, private-author blocking, immediately updated comments and search, identifiable settings rows, long-press confirmation and both undo orders. The UI run used controlled media metadata and did not validate hosted media playback, production API delivery, or a physical device. The initial test tapped the reason during a UIKit sheet transition; the passing run waited for the actionable sheet to settle.

See [moderation inbox operations](../../Backend/operations/moderation.md) for staff access and the database checks. Run the UI tests with the opt-in `SESE_SAFETY_ACCEPTANCE` Swift condition in Debug on the named simulator. The fixture is excluded from ordinary builds.

### Live moderation acceptance

On November 18, 2026, a second account signed in through the production device sign-in flow with a private profile. It posted one temporary verification comment on each of two existing editorial Shorts. The viewer used the normal sign-in, Shorts, comment and Settings screens on Sese UI Acceptance. The database recorded the block with the source comment ID. An independent authenticated read confirmed the second account could still see the viewer's reported video and had no report or block in its own settings.

A separate transaction in the production database exercised overlapping restrictions on two videos attributed to that same member. The authenticated role saw only the second video after reporting the first, then neither after blocking. Unblocking first restored only the second video. Withdrawing first restored neither until unblocking. Removing both restrictions restored both videos. The transaction discarded the temporary videos and its moderation writes before returning.

The final serial online XCUITest run passed both undo orders with 2 passed, 0 failed and 0 skipped on Sese UI Acceptance (iPhone 17 Pro, iOS 26.0.1). Reporting removed “Ask before you snap” from playback and search. The viewer blocked the private author from a comment on “A costume meet-up hug”. After relaunch and sign-in, both restrictions persisted. A long press on the identified Settings row followed by confirmation undid only that action. Unblocking restored the author's comments while the reported video stayed hidden. Withdrawing first restored the editorial video while the blocked author's comments stayed hidden on both videos. Both comments became visible again once both actions were undone. Evidence: `/private/tmp/sese-live-018.QZOHbs/Final.xcresult`.

Earlier runs encountered a temporary sign-in failure and timing issues with search hit testing and feed loading. The final run used the normal feed pager, waited for live clips, and allowed sign-in retry. The disposable author account and its two comments were removed after verification. Production readback found zero active test hides or blocks. Four withdrawn report records and four operator block receipts remain from the acceptance attempts.

### Report history covers

Migration 019 was deployed to Sese on November 18, 2026 as `20261118094427`. The authenticated `reported_video_history` RPC returns active reports for the caller with eligible catalog posters, member video thumbnails or public Cosplay preview paths. Author blocks and publication checks suppress previews while preserving the history card and its undo action. The existing safety history API remains available for earlier clients and visibility reconciliation. The isolated database checks cover all three target types, blocked publishers and account isolation.

Sese UI Acceptance (iPhone 17 Pro) displayed the existing “Follow the conga line” report with its original poster in the same half-width cover tile used by profile galleries. The live UI test opened the long-press withdrawal menu and canceled the confirmation. The report remained present.

### Community publisher profiles

Migration 020 was deployed on November 20, 2026 as `20261120015053`. The four hosted Shorts retain their catalog IDs, media credits and editorial count baselines. Each has a distinct discoverable Sese publisher with sign-in disabled. The app uses the publisher ID for avatar navigation, the profile gallery, account reports and blocks.

Production readback confirmed all four assignments and portraits. A rolled-back transaction using the authenticated role opened each publisher's profile data, submitted a user report, blocked the publisher, verified that the profile and video disappeared and that Settings could identify the block, then unblocked and verified that the video returned. No verification account, reports or block receipts remained. This was database verification only.

### Comment moderation and member safety

Migration 021 was deployed on November 20, 2026 as `20261120021004`. All 22 existing report rows had matching private audit receipts after deployment. The authenticated database checks ran in a rolled-back transaction. They covered private comment-author reporting, repeated submissions, per-account comment visibility and counts, private chats, source ownership, self-report rejection, both withdrawal orders, and preserving evidence after deleting the comment. A second rolled-back transaction verified both video-report and block undo orders for all four hosted Shorts.

The client presents a dismissible success alert after acknowledgement. Reporting a comment refreshes the thread. Settings includes a Reported comments list with confirmed withdrawal. Blocking returns to the preceding eligible screen. Client changes received static checks only for this release.

### Profile video totals

Migration 022 was deployed to Sese on November 20, 2026 as `20261120025904`. Member profiles sum received likes and saves across the publisher's playable catalog Shorts, approved member works and approved Cosplay videos. Each Short contributes its existing editorial baseline once, plus its stored member reactions. Accounts without published videos receive zero for both totals.

The deployed profile and video APIs returned matching counts for all four community publishers. A rolled-back authenticated transaction compared a five-video profile to the sum of the individual video APIs. Adding and removing reactions changed the correct total. Pending works and photos contributed nothing, an empty publisher returned zero and blocking hid the profile. This verification covered the database. No app build or simulator run was performed.

### Editorial comment profiles

Migration 023 was deployed to Sese as `20261120032630` on November 20, 2026. The 93 prepared discussions introduced by migration 017 now link to four public editorial profiles. Hem & Thread covers costume craft (28 comments), Frame Finder covers photography (16), Parade Post covers gatherings and movement (20), and Con Compass covers etiquette (29). Each uses a distinct credited avatar from the existing portrait library. At deployment, display names included “Editor”. Migration 026 later removed the suffix and cleared the eight desk bios. Sign-in is disabled for all four accounts.

Comments use the existing author relationship for profile navigation, reporting and blocking. The app places the portrait to the left of the nickname and links both to the shared profile. If the comment author has a private profile, the app uses a fallback portrait and a restricted profile view. Its moderation actions reference the originating comment.

Production readback confirmed all 93 assignments. A before-and-after digest matched across comment IDs, keys, parent videos, text and timestamps. Isolated and production database checks verified four different portraits, visible editor profiles, and independent comment reporting and editor blocking. All production verification writes were rolled back. The client received a syntax check only.

### Expanded editorial bylines

Migration 024 was deployed to Sese on November 20, 2026 as `20261120034121`. Swatch Book, Scene Scout, Cue Card and Meetup Map join the four existing editorial desks. Each of the four Shorts has comments from all eight accounts. The 24-comment fox thread has three per account, the 26-comment meetup thread has three or four, and the 21- and 22-comment threads have two or three. Existing moderation evidence and active blocks were considered before moving any byline.

A rolled-back production transaction verified profile access, editorial attribution, reporting, blocking and independent undo. The digest of the original 93 comment IDs, keys, bodies, parent videos and timestamps matched after deployment. New display names take effect on refresh. The four additional portrait crops require the updated client. The Swift changes received a syntax check without an app build or simulator run.

### Independent portraits and additional hosted Shorts

Migration 025 was deployed to Sese as `20261120035824` on November 20, 2026. Eight editorial profiles received distinct photo references. The optional editorial portrait field leaves the existing member avatar choices available to older clients. The four new clips use four different original recordings and each belongs to one of the existing community publishers.

Public Storage readback matched SHA-256 for eight portraits, four posters and four MP4s. All four MP4s returned matching HTTP 206 byte ranges. A read using the authenticated database role found eight hosted Shorts, all four new clip counts, four existing publishers and eight distinct editorial portraits among the comment authors. The isolated database regression passed. The Swift client received a syntax check. No iOS build or simulator acceptance was performed for this release.

### Shorts on discussion profiles

Migration 027 was deployed to Sese on November 20, 2026. An authenticated production read returned 11 Shorts. The original eight retained their publishers. The three new videos each matched their publisher's profile totals for likes and saves. Their estimates are stored separately from member reactions, with no initial share estimate. All six public media files matched the release hashes, and each MP4 served the expected byte range. The isolated migration and moderation checks passed. Verification covered the backend and Storage; no app build or simulator run was performed.

## Hosted chat acceptance on November 25, 2026

Three disposable accounts used the shipping device-provisioning, password sign-in and consent bootstrap endpoints in project `ujclifehtfrxtrijlaia`. Two participants followed each other. The third had no relationship to either. Each joined the messages INSERT stream using its own access token and received a subscription acknowledgement.

- Each participant received the other participant's text over the live socket. Repeating a send with its original ID left one readable row. Reading the thread and saving the observed read timestamp cleared the persisted inbox unread flag.
- A receiver disconnected before a send, rejoined, read the missing message from history, then received a fresh photo message over the new subscription. Its private authenticated download matched the uploaded bytes.
- The third account saw none of the test message IDs on its subscription. It could neither read the photo message, download its file nor send to a participant. Removing one follow prevented further sends between the former mutual friends.
- All sockets were closed. Cleanup used the app's authenticated Storage and account deletion routes. An independent database query scoped to the three account IDs returned zero accounts, profiles, messages, follows, inbox preferences and private photo objects.

These checks used backend clients. They did not exercise the iPhone UI or external console. The owner supplied external origin `https://sese.huisgdd.top` and console AppID `32948410` for the Stage B integration.

## StoreKit 1 receipt verification on December 3, 2026

Both `district-wallet` and `diamond-settlement` version 3 were deployed to the existing Sese project. All four files in each retrieved deployment matched the submitted sources. The functions retain their existing identity checks and accept previously frozen signed orders. New client orders use the app receipt. The receipt goes to Apple for verification. Only verified production community orders can reach the supplier.

Both functions returned HTTP 401 to unauthenticated requests. An isolated QA account submitted a fabricated receipt to the read-only verification action. The function returned HTTP 409 with `transaction_review`. Account cleanup returned HTTP 204. This probe did not initiate payment, settlement or supplier delivery.

Migration `20261203054506` preserves the 5,150-diamond value of the retired `dcfaerebmpzalupy` product and adds the current `neiku_98` product. A production read matched all nine current amounts against the app catalog and confirmed the old product still resolves to 5,150.

### Sandbox queue recovery on December 3, 2026

`district-wallet` version 4 is active in the same project. All four files read back from the deployment matched the submitted sources. New clients can request a verification result for an Apple-confirmed sandbox consumable that has no verifiable account token. This result permits saving a local test record and finishing the queue entry. It does not credit a wallet or settle a supplier order. Settlement remains on version 3.

An unauthenticated verification request returned HTTP 401. Using a disposable account, a fabricated receipt returned HTTP 409 with `transaction_review` at `apple_status`. The function log contained the corresponding diagnostic stage. The account was removed (HTTP 204). This check exercised the deployed rejection path. The original device receipt was unavailable for a live recovery check.

### Sandbox verification diagnostics on December 3, 2026

Version 5 of `district-wallet` records the outcome of a successful opt-in sandbox receipt verification. The event has two fields, `event` and `outcome`. The four possible outcomes are `queue_only`, `matching_hint`, `different_hint` and `no_hint`. The latter three describe how an Apple-confirmed token relates to the hint in the request. The event contains no token, transaction ID, order reference, member ID or receipt. The four deployed source files matched the submitted files on readback and an unauthenticated request returned HTTP 401. `diamond-settlement` remains at version 3.

### Community sandbox relay deployed on December 3, 2026

Migration `20261203101110`, `district-wallet` v6 and `diamond-settlement` v4 were deployed before the switch to direct checkout. The deployed function files matched the submitted sources. The migration isolates sandbox settlement from the production wallet and restricts the new RPCs to the service role. The security advisor findings matched the pre-deployment snapshot. An authenticated disposable account prepared and read its reservation. Both payment functions rejected an invalid receipt at the Apple verification stage. The account was removed, and the sandbox settlement ledger had zero transactions after the check.

At 17:54:40 and 17:55:00 China Standard Time the earlier v5 verifier recorded two sandbox `queue_only` results. The project later reported incomplete optional Apple lookup credentials. The direct community checkout in the new iOS client delegates receipt verification and transaction deduplication to the supplier. It can run without configuring these credentials. Prior clients and outstanding relay orders retain the deployed compatibility functions.

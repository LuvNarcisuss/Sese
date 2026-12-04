# Sese company project migration

On December 4, 2026 the owner authorized the move from Sese `ujclifehtfrxtrijlaia` to Sese `yypzjpoclkaoxpnawuoj` in Thingtill Org, including the existing member identities and private records. Both projects are in Tokyo. The destination reported `ACTIVE_HEALTHY` after creation. The original project continues to serve installed builds. The owner requested a migration report before resuming the password-login release.

## Source inventory

| Area | Source snapshot |
| --- | --- |
| Database | 14 public tables, 21 private tables, two private views and 33 migration history records |
| Identity | 22 device members, 12 sign-in-disabled publishers and discussion editors, 22 device identities |
| Content | 34 profiles, 24 catalog entries and 93 comments |
| Wallet and moderation | Three wallets, 16 purchase intents and 34 moderation reports |
| Realtime | `public.messages` |
| Public objects | 55 editorial objects and two published November 11 agreement PDFs, totaling 49,780,886 bytes |
| Member uploads | Empty `chat-photos` and `cosplay-media` buckets at inventory time |
| Agreement settings | The original device release used revision `sha256:44b8591e100bd746270f5f0f46b166e17e3d9505a01ce044e7609ec5e8f48e3b`. The password revision was unset. |

## Verified destination state

The company Storage buckets match the source access flags, MIME allowlists and size limits. At the migration checkpoint all 57 source objects were present with matching MIME type, length and SHA-256. There were no extra objects or owner assignments on the target at that point. Chrome uploaded three editorial images with a one-hour cache lifetime instead of the source no-cache setting. The affected keys in `editorial` are `944f77db-dbc1-4293-976a-e6bc0dc71f39/expo-duo.jpg`, `exploration/34acd192-a548-49e8-a9ff-8fa39b51e916/diamond.png` and `exploration/6815e1a4-202e-48c4-9468-23c68d6151c5/city-map.jpg`. The other 54 cache settings match. The subsequent password release added two December 4 agreement PDFs.

At the member migration checkpoint the company deployments of `device-sign-in`, `district-wallet`, `diamond-settlement`, `community-entry` and `account-entry` each reported version 2. Their deployed file sets, bytes and gateway JWT settings matched the corresponding source bundles after changing the Supabase origin where needed. The source reported versions 3, 8, 6, 4 and 2 respectively. The owner approved sending the app version, installation identifier, available APNs token and subscription mode to the existing supplier after consent. No member sign-in or payment was performed during verification.

Two company schema migrations recreated the current database structure. Eleven aggregate comparisons matched the source across tables and views, columns, constraints, indexes, functions, policies, triggers, table grants, column grants, function grants and the Realtime publication. These comparisons cover 35 business tables, two views, 71 functions, 37 policies and seven custom triggers. The original project's 33 historical migration entries remain on that project.

The company project contains the 12 sign-in-disabled official accounts and profiles, 24 catalog records, 93 editorial comments and seven editorial engagement baselines. Full-row digests matched the source across these five sets. The catalog comparison normalized the project origin for its 16 hosted images and 11 videos. The 12 official accounts have no sign-in identities.

Both projects have the same five installed extensions. The empty Supabase Vault uses version 0.3.2 on the company project and 0.3.1 on the source. The app subscribes to inserts on `public.messages`; both projects publish that table via `supabase_realtime`. At inspection time the source also had a Supabase-admin-owned publication for seven internal Realtime tables. The destination did not list that internal publication.

## Bindings

The package and runtime contract reference the company origin and publishable key. The protocol for supplier app `32948410` and Apple's purchase identifiers remain stable. The Supabase Swift session storage key includes the project ref. The company database now holds the original device account IDs and credential verifiers. Active sessions and refresh tokens belong to the original project.

The agreement revision includes the full URLs and the PDF hashes. The original acceptance history was preserved. Direct public reads of the two original PDFs on the company host matched their source hashes. Their company device revision is `sha256:cb3244c9cdab1a5c5d8c8d8d65cedc2f6b12f4828b069b9e2dc1dd1d6aa6b765`.

The public Auth settings of both projects were read back. Email is enabled, anonymous and Apple sign-in are disabled, and the signup and confirmation flags match.

On December 4, 2026 the Edge Function Secrets dashboards for both Sese projects showed **No custom secrets created**. The five Apple settings below were absent on both projects. The check used the configuration names and the dashboard's empty-list status. No secret values were read or copied.

| Edge Function secret | Original Sese | Company Sese |
| --- | --- | --- |
| `SESE_STORE_ISSUER_ID` | Absent | Absent |
| `SESE_STORE_KEY_ID` | Absent | Absent |
| `SESE_STORE_SIGNING_KEY` | Absent | Absent |
| `SESE_SAO2_APP_APPLE_ID` | Absent | Absent |
| `SESE_APP_APPLE_ID` | Absent | Absent |

The first three settings supply credentials for an optional App Store Server API transaction lookup. The other two pin the numeric Apple app ID for the current and previous bundle identifiers, respectively. This check established configuration parity and did not exercise a payment.

## Cutover

On December 4, 2026 a read-only source snapshot was copied to the company project in a single committed transaction. Both connections used TLS hostname verification with the official Supabase Root 2021 CA. The preflight checked 33 table layouts. Before commit, the transfer verified every selected primary key and row value, including normalized catalog origins and cleared transient Auth fields.

| Post-commit verification | Both projects |
| --- | --- |
| Auth accounts and profiles | 34 each, including 22 members and 12 disabled official accounts |
| Device login identities, reserved device aliases and recorded agreement acceptances | 22 each |
| Wallets and combined balance | Three wallets, zero diamonds |
| Purchase intents | 16 |
| Recorded production orders, sandbox orders and wallet spends | Zero in each table |
| Moderation reports and report receipts | 34 each |

Independent reads compared the source before and after commit with the committed destination. All 12 sets of identity and wallet row counts and SHA-256 digests matched. Five checks for missing owners, conflicting ownership and shared production or sandbox intents returned zero. Separate full-set digests matched for account IDs with credential verifiers, login identities, aliases, profiles, consents and reports. This verification covered persisted data. An App login and a StoreKit purchase were outside the run.

After data verification, the company project recorded the device agreement revision for its two published November PDFs. The password agreement revision was still unset at that checkpoint.

After the owner received the member and wallet report, the December 4 Terms and Privacy PDFs were published to the company project. Both returned HTTP 200 with `application/pdf` and matched the bundled bytes. The company database accepted password revision `sha256:217c3dc9d5e26028be3b91872db1138b067c593ce4a08c4542005e77d6aca1dc` and retained the active device revision. A readback confirmed the service role has access to the revision check and the public client roles do not. App distribution and end-to-end sign-in were not part of this deployment.

The [transfer tool](../../Backend/operations/transfer_company_data.py) defaults to a read-only data preflight and verifies copied values before committing a write. The `--ca-file` option accepts the database CA from the project's Database Settings. The tool omits active sessions and one-time credentials. It does not change agreement activation.

Existing distributed builds still target the original host. Reconcile changes accepted there after the snapshot before switching live traffic. Three image cache headers differ from the source. The December 4 [simulator acceptance](../SimulatorAcceptance.md#company-password-login-and-legacy-wallet-on-december-4-2026) verified company password login and legacy wallet ownership on the new build.

## Final service inventory check

On December 4, 2026 at approximately 14:26 Shanghai time, Supabase reported the company Sese project healthy under Thingtill Org. The current workspace's project URL and publishable key matched the company project. All five Edge Functions were active, with matching deployed file contents after substituting the project origin, entry points, import-map settings and gateway JWT settings. The public Auth settings matched in full. Anonymous Data API requests for the protected catalog returned HTTP 401 on both projects. Both company agreement revisions were active.

All 33 tables within the data migration scope matched in row count and content digest. The 12 identity and wallet digests also matched the commit checkpoint. All 11 business schema comparison groups matched, including the application's Realtime subscription. The project code and database catalogs showed no additional application-owned cron jobs, database webhooks or queues to migrate.

The company project served all 57 original public objects with matching bytes, plus its two new agreements. Its catalog had zero media URLs pointing to the source. The approved external community and payment supplier continues to operate at `sese.huisgdd.top`. Apple continues to provide StoreKit and transaction verification. The previously committed client configuration still identifies the original project. This inspection did not distribute a new iPhone build, switch installed clients, or shut down the original project.

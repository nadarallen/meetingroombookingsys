# Requirements: meetingroombookingsys (polish pass)

_Owner: coordinator. IDs are stable. Never drop or renumber a requirement during compaction. Change one only with the user's approval, and log the change below._
Priority: **M** = must, **S** = should, **C** = could.

## Quality and tests

| ID | Requirement | Priority | Source |
|---|---|---|---|
| QT-1 | `flutter analyze --no-fatal-infos` exits 0 (no errors or warnings). The baseline on 2026-12-16 had 1 error, 7 warnings and 41 infos. | M | baseline |
| QT-2 | The whole repo passes `dart format --output=none --set-exit-if-changed .`. The baseline had 24 of 61 files unformatted. | M | brief |
| QT-3 | Unit tests for validators, data models (map round-trips), `UserProfile` role parsing, `LocalDatabase` CRUD and booking-conflict detection, `FirestoreService` and `DatabaseSyncManager` (with fake Firestore), the view models (auth, booking, room list, theme), the ML helper services, and the HTTP services (AI chat, directions) with `MockClient`. | M | brief, critique §6 |
| QT-4 | Widget tests for the login, register, booking list, new booking, profile and splash routing pages, using fakes and no Firebase. | M | brief |
| QT-5 | An integration test (`integration_test/`) that boots the app shell with fakes and walks login → register → back on an emulator. It runs locally, and in CI only through a manual dispatch job. | S | brief ("where feasible") |
| QT-6 | Coverage is reported in CI. Gates: ≥ 70 % lines over the **covered set** (`lib/core/utils`, `lib/core/database`, `lib/features/*/presentation/viewmodels`, `lib/features/ml`, `lib/shared/services/ai`, `lib/features/maps/services`) and ≥ 30 % overall. Both figures are revisited at the M1 exit gate. | M | architect |
| QT-7 | Tests never touch real Firebase, the network or the user's account. | M | architect |
| QT-8 | Test seams are **additive only**: optional constructor parameters or `@visibleForTesting` constructors, with no behaviour change to production paths. | M | brief ("keep code intact") |

## CI and release

| ID | Requirement | Priority | Source |
|---|---|---|---|
| CI-1 | GitHub Actions on push and PR: format check, analyze, tests with coverage gates, `flutter build apk --release`, and Cloud Functions `npm ci && npm run lint && npm run build`. | M | brief |
| CI-2 | Actions pinned by commit SHA. `permissions: contents: read` by default. Java 17, Flutter 3.47.9 pinned. | M | architect |
| CI-3 | A secret-scan step (`tool/secret_scan.sh`) fails on private keys, service-account JSON, `sk-` keys, keystores, and any `AIza…` key outside `android/app/google-services.json`. | M | brief (secrets check) |
| CI-4 | The release workflow runs on tag `v*`. It fails fast if the signing secrets are missing, builds a signed APK, and publishes the APK, a `.sha256` file and the `apksigner` certificate fingerprint to a GitHub Release. | M | brief |
| CI-5 | The keystore and its passwords exist only in GitHub Actions secrets and the user's offline backup. They are never in the repo, and are covered by the existing `android/.gitignore` rules (`key.properties`, `*.jks`, `*.keystore`). | M | brief |
| CI-6 | The release build passes **no** `OPENAI_API_KEY`/`GEMINI_API_KEY` `--dart-define`s. `String.fromEnvironment` values are compiled into the APK and can be extracted. A CI check enforces this. | M | architect (security review F4) |
| CI-7 | Dependabot for `github-actions` (weekly). | S | architect |

## Docs and presentation

| ID | Requirement | Priority | Source |
|---|---|---|---|
| DOC-1 | README **additions** at the top: badges (CI, release, licence), a one-paragraph pitch, a GIF, ≥ 4 screenshots, Download, Verify the APK (checksum, certificate, Play Protect note), Tech and architecture (Mermaid), Testing, and Limitations. The existing README text stays verbatim below an "Original project notes" heading. | M | brief |
| DOC-2 | An honest limitations section, covering: Cloud Functions are a template with no functions deployed; the admin broadcast is simulated (local only); the AI concierge and Maps need your own keys and are disabled in the release APK; the security findings and their status. | M | architect |
| DOC-3 | A LICENSE file (D1, default MIT). | M | brief |
| DOC-4 | `SECURITY.md`: how to report, the Firebase config note (the client config is public by design, and restrictions are applied), and the known issues. | M | brief |
| DOC-5 | `docs/LEARNING.md`: interview readiness (system tour, the offline-sync design, the Firebase security model, testing strategy, CI and signing, ≥ 20 Q&As). | M | brief |
| DOC-6 | A warning banner **prepended** to `setup_api_keys.md`: "Never hard-code keys (Method 2); keys passed by dart-define are extractable from APKs." | S | security review F4 |

## Security (from the 2026-12-16 review, `docs/ARCHITECTURE.md` §5)

| ID | Requirement | Priority | Source |
|---|---|---|---|
| SEC-1 | No secrets in the repo or in history. **Status:** the scan on 2026-12-16 found only the Firebase Android API key in `google-services.json`. That key is public by design, so no history rewrite is needed (and none is allowed). | M | brief |
| SEC-2 | The user restricts the Firebase Android API key in Google Cloud Console (an Android-app restriction with the package and the debug and release SHA-1s, plus an API restriction to the Firebase APIs the app uses). Done by the user: U-4. | M | brief |
| SEC-3 | Firestore rules: users cannot set their own `role` to `admin`; only the booking owner or an admin can write a booking; rooms, amenities and notifications are writable by admins only. Covered by rules unit tests on the emulator with a `demo-` project. **Gated on D2.** | M (if D2 = yes) | review F2 |
| SEC-4 | The registration UI no longer offers an "Admin Account" switch, and the `/admin` route redirects non-admins. **Gated on D2.** | M (if D2 = yes) | review F2 |
| SEC-5 | Firebase billing plan confirmed as Spark, or a budget alert set if it's Blaze (U-3, D3). | M | review F3 |

## Open questions
See `docs/plans/IMPLEMENTATION_PLAN.md` → "Open decisions" (D1–D8).

## Change log
- 2026-12-16: Project created.
- 2026-12-16: Requirements written by the architect (polish pass).

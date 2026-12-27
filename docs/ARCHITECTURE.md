# Architecture: meetingroombookingsys (polish pass)

_Owner: architect. Status: **Proposed** (ADR 0001), awaiting the user's approval._
The original feature-level description stays in the root `ARCHITECTURE.md` (do not edit it). This file covers the as-is shape that matters for testing, the additions (tests, CI, release), and the security review.

## 1. As-is (read 2026-12-16, commit `c36a859`)

```
main.dart ─ NotificationService (local notifications; booking reminders are not sent yet)
   │
   └─ MultiProvider: ThemeNotifier, AuthViewModel(AuthRepositoryImpl(AuthRemoteDataSource)),
                     DatabaseSyncManager(LocalDatabase.instance, ApiClient), StorageService, AiChatService
        └─ MaterialApp.router(AppRouter: splash → /auth/* → / (home, rooms, bookings, profile, chat, admin))

Data: LocalDatabase (sqflite; sqflite_common_ffi on Linux/Windows; schema v5)  ⇄  DatabaseSyncManager  ⇄  FirestoreService (cloud_firestore)
Firebase project: meetingroombookingsys-18d78 (Firestore asia-south1); functions/ and meetingroombookingsys/ = identical TS templates (no exports)
```

| Unit | Testability seam today | Plan |
|---|---|---|
| `Validators`, models (`core/database/models/*`), `UserProfile` | pure | unit tests |
| `LocalDatabase` | singleton with a private constructor. It picks the FFI factory automatically on Linux, which is what tests run on. | add `@visibleForTesting LocalDatabase.forTesting({required DatabaseFactory factory, String? path})` (additive), and use `inMemoryDatabasePath` |
| `FirestoreService({FirebaseFirestore? firestore})` | injectable | `fake_cloud_firestore` |
| `DatabaseSyncManager({localDatabase, remoteService})` | injectable | real `LocalDatabase.forTesting` + `FirestoreService(fake)` |
| `AuthRepositoryImpl(AuthRemoteDataSource)` | check whether `AuthRemoteDataSource` accepts `FirebaseAuth`/`FirebaseFirestore`. If not, add optional params (additive). | `firebase_auth_mocks` + `fake_cloud_firestore` |
| `AuthViewModel(repo, prefs)`, `BookingViewModel(...)`, `RoomListViewModel(...)`, `ThemeNotifier(prefs)` | injectable | fakes, `SharedPreferences.setMockInitialValues` |
| `AiChatService({http.Client? client})`, `DirectionsApiService({apiKey, client})` | injectable | `package:http/testing.dart` `MockClient` (part of `http`, so no new dependency) |
| `NotificationService.instance` (local) | singleton, platform-bound | not unit-tested; keep it out of the widget trees under test (booking reminders are not sent yet) |
| Pages | read providers | widget tests with fakes provided through `MultiProvider` (the existing `test/widget_test.dart` pattern) |

Baseline on Flutter 3.47.4 (scratch clone, 2026-12-16):
- `flutter pub get` OK. It auto-added excludes to `analysis_options.yaml` and bumped 6 locked packages.
- `flutter analyze`: 49 issues. The error is `analytics_service.dart:47` (`num` → `double`, in an unused file). The 7 warnings are dead code, an unused import and null-aware noise.
- `flutter test`: 1/1 passed.
- `dart format`: 24 files would change.
- `flutter build apk --release` **failed**. The local Android Studio JBR is Java 25, and Gradle 8.12 doesn't support it ("compatible Gradle versions for Java 25 are 9.1.0 or newer"). See D6.

## 2. Additions (this pass)

| Component | Responsibility | Tech | Path |
|---|---|---|---|
| Test helpers | Fakes and builders (`FakeAuthRepository`, `testLocalDatabase()`, `fakeFirestore()`, `pumpApp()`) | flutter_test, mocktail | `test/helpers/` |
| Unit and widget tests | QT-3, QT-4 | flutter_test, fake_cloud_firestore, firebase_auth_mocks, sqflite_common_ffi (already a dependency) | `test/**` |
| Integration test | QT-5 | integration_test | `integration_test/` |
| Coverage gate | Parses lcov and checks the covered set and the overall figure | pure Dart script | `tool/coverage_gate.dart` |
| Secret scan | CI-3 | bash + grep | `tool/secret_scan.sh` |
| CI | CI-1, CI-2, CI-6, CI-7 | GitHub Actions | `.github/workflows/ci.yml`, `.github/dependabot.yml` |
| Release | CI-4, CI-5 | GitHub Actions, `apksigner`, `gh` | `.github/workflows/release.yml`, `android/app/build.gradle.kts` (the `signingConfigs` block only), `docs/RELEASING.md` |
| Rules tests (D2) | SEC-3 | `@firebase/rules-unit-testing`, `firebase-tools` emulator, project `demo-mrbs` (no credentials needed) | `firestore-tests/` |
| Docs | DOC-1..6 | Markdown, Mermaid | `README.md` (prepend), `LICENSE`, `SECURITY.md`, `docs/LEARNING.md`, `docs/media/`, `setup_api_keys.md` (prepend a banner) |

### Release signing contract (`android/app/build.gradle.kts`)
- If the env var `MRBS_KEYSTORE_PATH` is set, `signingConfigs.release` is built from `MRBS_KEYSTORE_PATH`, `MRBS_KEYSTORE_PASSWORD`, `MRBS_KEY_ALIAS` and `MRBS_KEY_PASSWORD`. Otherwise the existing debug signing stays, so local `flutter run --release` works as it does today.
- The GitHub secrets are `MRBS_KEYSTORE_BASE64`, `MRBS_KEYSTORE_PASSWORD`, `MRBS_KEY_ALIAS` and `MRBS_KEY_PASSWORD`. The release job decodes the keystore to `$RUNNER_TEMP/release.jks` and deletes it with `if: always()`.
- The APK is named `meetingroombookingsys-<tag>.apk`, with a matching `…apk.sha256`. The release notes include `apksigner verify --print-certs` output (the certificate's SHA-256).
- The `applicationId` stays `com.example.meeting_room_booking` (D8). Changing it requires registering a new Android app in Firebase and replacing `google-services.json`, which only the user can do.

## 3. CI pipeline (`ci.yml`)

Runs on `ubuntu-latest`, with `permissions: contents: read`.

**Job `app`:**
1. checkout
2. setup-java (Temurin 17)
3. flutter-action (3.47.9)
4. `flutter pub get`
5. `tool/secret_scan.sh`
6. the format check
7. `flutter analyze --no-fatal-infos`
8. `flutter test --coverage` + `coverage_gate`
9. a CI-6 check: `grep -E "dart-define=(OPENAI|GEMINI)" .github/workflows/*.yml` must find nothing
10. `flutter build apk --release` (debug-signed artifact, 7-day retention)

**Job `functions`:** setup-node 22, then `npm ci && npm run lint && npm run build` in `functions/`.

**Job `rules`** (only if D2 = yes): Java 17 + node 22, then `npx firebase-tools@<pinned> emulators:exec --only firestore --project demo-mrbs "npm test"` in `firestore-tests/`.

**Job `integration`:** `workflow_dispatch` only, using `reactivecircus/android-emulator-runner`.

## 4. Dependencies added (dev only)

Versions were resolved against the current lockfile on 2026-12-16.

| Dependency | Version | Why |
|---|---|---|
| fake_cloud_firestore | ^4.4.0 | Firestore fakes |
| firebase_auth_mocks | ^0.15.2 | Auth fakes |
| mocktail | ^1.0.5 | mocks |
| integration_test | sdk | QT-5 |
| npm (in `firestore-tests/` only, D2): `@firebase/rules-unit-testing`, `firebase-tools` (pinned), `vitest` or `mocha` | latest at the task, pinned in the lockfile | SEC-3 |

No runtime dependency changes.

## 5. Security review (2026-12-16; read-only; no history rewrite and no remote change)

Method:
- `git log -p --all` was grepped for `AIza…`, `sk-…`, `"private_key"`, `PRIVATE KEY`, `client_secret`, `service_account`, `storePassword`, `keyPassword`, `.jks` and `.keystore`.
- The tracked files were listed.
- The rules, the manifest, `ai_config.dart`, the register page and the router were read.

| # | Finding | Severity | Evidence | Remediation (owner) |
|---|---|---|---|---|
| F1 | The Firebase Android API key is committed in `android/app/google-services.json` (and in history). | Low, **if restricted** | This is the only key-shaped secret in history. Firebase client config is public by design: the key identifies the project, and security comes from the rules. | **No history rewrite.** U-4: in Google Cloud Console → Credentials, restrict the key to Android apps (`com.example.meeting_room_booking`, with the debug and release SHA-1s) and to the Firebase APIs in use. Optionally enable Firebase App Check later. (Play Integrity needs Play distribution, so it doesn't fit sideloading. UNVERIFIED alternatives exist.) Rotate only if the key turns out to have been unrestricted and abused. |
| F2 | **Anyone can become an admin and change shared data.** Registration offers an "Admin Account" switch (`register_page.dart:93-160` writes `role: 'admin'`). The `users/{uid}` rule lets users write their own document, including `role`. The rules for `rooms`, `amenities` and `notifications` allow writes by any signed-in user. `bookings` allows any signed-in user to overwrite anyone's booking. `/admin` has no role check in the router. A public APK and open sign-up make this reachable by anyone. | **High** (data integrity of the user's Firebase project) | `firestore.rules`, `register_page.dart`, `app_router.dart` | D2: harden the rules (role is not self-writable; owner-or-admin writes; admin-only rooms, amenities and notifications), remove the switch from the UI, guard `/admin`, and add rules tests. The user deploys the rules (`firebase deploy --only firestore:rules`, U-6). Admins are set by the user in the Firebase console. |
| F3 | Billing exposure. Cloud Functions deploys require the Blaze plan, but `functions/src/index.ts` exports nothing. | Medium (cost), UNVERIFIED | `firebase.json` declares two functions codebases | U-3: check the plan in the console. If it's Blaze, set a budget alert, or downgrade to Spark (nothing needs Blaze). |
| F4 | AI keys are passed via `--dart-define` (`ai_config.dart`), which embeds them in the compiled app. `setup_api_keys.md` also suggests hard-coding them ("Method 2"). | Medium, if ever used for a release | `lib/core/config/ai_config.dart`, `setup_api_keys.md` | CI-6 (never pass them in CI), DOC-6 (warning banner), README limitation. The release APK ships with the chat in its "not configured" state. |
| F5 | The Maps key is a placeholder in `AndroidManifest.xml`. The Maps SDK needs a Cloud billing account, which conflicts with free-tier-only. | Info | `AndroidManifest.xml:35` | D5 (default: no Maps key in the release; the README says the map needs your own restricted key). |
| F6 | The FCM token was `debugPrint`-ed, and the broadcast logged user emails (`notification_service.dart`, `broadcast_notification_page.dart`). | Low (debug builds only print to logcat) | code | Solved in M7-08: FCM was removed and `BroadcastNotificationPage` no longer logs user emails. |
| F7 | `storage.rules` deny everything (good). Storage features will fail until the rules are designed. | Info | `storage.rules` | Note it in the limitations. |

Nothing that needs a history rewrite was found: no service-account JSON, private keys, keystores, `sk-` keys or `.env` files.

## 6. Ownership

| Path | Owner role |
|---|---|
| `docs/progress/`, `docs/REQUIREMENTS.md`, `docs/PROJECT_BRIEF.md`, `AGENTS.md`, `CLAUDE.md`, `t3.json` | coordinator |
| `docs/ARCHITECTURE.md`, `docs/API_CONTRACTS.md`, `docs/decisions/`, `docs/plans/` | architect |
| `docs/progress/reviews/` | qa-reviewer |
| `test/**`, `integration_test/**`, `tool/**`, `.github/**`, `firestore-tests/**`, `LICENSE`, `SECURITY.md`, `docs/LEARNING.md`, `docs/RELEASING.md`, `docs/media/**` | implementation (Antigravity), per task |
| `lib/**`, `android/**`, `pubspec.yaml`, `analysis_options.yaml`, `firestore.rules`, `README.md` (prepend only), `setup_api_keys.md` (prepend only) | implementation, **only** in the tasks that name them |
| Root `ARCHITECTURE.md`, `FIXES_SUMMARY.md`, `RECENT_UPDATES.md`, `docs/dual_database.md`, `functions/**`, `meetingroombookingsys/**`, `ios/**`, `android/app/google-services.json`, `.firebaserc`, `firebase.json` | **nobody** (read-only in this pass) |

## 7. Sync outbox, slot integrity, confirmation flow and rules (M6)

### Sync architecture
```
SyncCoordinator (sign-in, app resume, backoff timer, logout clear)
   └─ DatabaseSyncManager
        ├─ pushPendingChanges()  ──► one row at a time (deletes first) ──► FirestoreService
        └─ syncFromCloud()       ◄── merge preserving unsent edits, prune remote deletes
             └─ LocalDatabase (SQLite schema v6: pending_op, sync_attempts, last_sync_error)
```
- **Push before pull:** Every sync cycle flushes the outbox before pulling cloud state so newly freed or edited bookings are not clobbered.
- **Per-row isolation:** Each pending row updates independently; transient errors increment `sync_attempts` and store a non-PII `last_sync_error`, while conflicts/cancellations mark `sync_status = 'failed'`.
- **Logout hygiene:** Signing out stops remote listeners/timers and calls `LocalDatabase.clear()` so the next user on the device never sees stale or cross-user cached rows.
- **Booking IDs:** Generated client-side as UUID v4 (`uuid` package already in `pubspec.yaml`).

### Data model additions
- `BookingStatus`: `pending`, `confirmed`, `rejected`, `cancelled`, `completed`, `noShow`. Check-in state uses `checkedIn` (`bool`) on `Booking`.
- `AppSettings` (`settings/app`): holds `confirmationMode` (`auto_confirm_checkin` default, `approval`, `auto_confirm_only`), business hours, max length, booking horizon, check-in window, and reminder lead time.
- `rooms/{roomId}/days/{day}`: the 15-minute slots taken in one room on one local day (UTC+05:30), written in the same transaction as `bookings/{bookingId}` (`API_CONTRACTS.md` 4.2, ADR 0002).

### Rules enforcement (`firestore.rules`)
- **Double-booking prevention:** a booking is accepted only if its room's day document changes by exactly the booking's slots in the same commit and those slots were free. A day document can't change without its booking and can't be deleted. This holds for modified clients and for admins.
- **Confirmation modes & transitions:** `settings/app` is admin-writable; in `approval` mode, non-admins can only create `pending` bookings and cannot self-confirm or reject. Terminal statuses (`rejected`, `cancelled`, `completed`, `noShow`) cannot be reopened.
- **User roles & deactivation:** `users/{uid}.role` and `isActive` remain admin-writable only; deactivated users (`isActive == false` or `active == false`) are blocked from creating, updating or deleting bookings and writing day documents.


## Current Architecture (M7: HTTP API & PostgreSQL)

- **App (`lib/`):** Flutter + Provider view models + local SQLite cache and outbox (`LocalDatabase`, `DatabaseSyncManager`, `SyncCoordinator`).
- **Outbox & Sync:** Mutations are queued in SQLite and flushed to the HTTP API; `ApiClient` handles JWT access/refresh tokens.
- **API (`server/`):** Fastify 5, TypeBox schemas, `pg` with parameterized SQL (`$1`), no ORM.
- **Database:** PostgreSQL 17 with an exclusion constraint preventing overlapping room bookings.
- **Background Job:** Periodic no-show / expiry job in `server/`.
- **Photos & Notifications:** Room photos are compressed client-side to ≤ 2 MB and uploaded via `PUT /rooms/{id}/image`. Notifications are local-only (`flutter_local_notifications`); FCM has been removed.

# Implementation plan: meetingroombookingsys polish pass (3–5 days)

Status: **Proposed**, planned by Claude (architect) on 2026-12-16. Not yet handed to Antigravity. The user must approve ADR 0001 and answer, or accept the defaults for, D1–D8 first.
Read first: `AGENTS.md`, `docs/PROJECT_BRIEF.md`, `docs/REQUIREMENTS.md`, `docs/ARCHITECTURE.md` (especially §1 seams and §5 security review), `docs/API_CONTRACTS.md`, `docs/decisions/0001-*.md`.

Work **milestone by milestone, task by task, in the order below**. Do not start a milestone until the previous one's exit gate is ticked.
**STOP at the end of each milestone. Do not start the next one, and do not push.**
**Keep the existing README and code intact.** This plan adds. Existing production code changes only where a task names the file and says what to change.

---

## Conventions used by every task

**Toolchain**: Flutter 3.47.9 / Dart 3.13.7 (`~/Apps/flutter-3.47.9/bin`; raised from 3.47.4 before M4, GHSA-frr6-h895-5pxp). CI uses Java 17.

**Acceptance commands**

| Name | Command | What it does |
|---|---|---|
| `A-FMT` | `dart format --output=none --set-exit-if-changed .` | Format check |
| `A-AN` | `flutter analyze --no-fatal-infos` | Errors and warnings are fatal; the 41 pre-existing infos are tolerated (QT-1) |
| `A-TEST` | `flutter test` | Tests |
| `A-COV` | `flutter test --coverage && dart run tool/coverage_gate.dart coverage/lcov.info --min 70 --include lib/core/utils --include lib/core/database --include lib/features/auth/presentation/viewmodels --include lib/features/bookings/presentation/viewmodels --include lib/features/rooms/presentation/viewmodels --include lib/features/ml --include lib/shared/services/ai --include lib/features/maps/services && dart run tool/coverage_gate.dart coverage/lcov.info --min 30` | Coverage gates. **From M1-08.** |
| `A-APK` | `flutter build apk --release` | Release APK |
| `A-FN` | `cd functions && npm ci && npm run lint && npm run build` | Cloud Functions lint and build |
| `A-RULES` | `cd firestore-tests && npm ci && npm test` | Firestore rules tests. **Only if D2 = yes.** `npm test` wraps `firebase emulators:exec --only firestore --project demo-mrbs`. |
| `A-SEC` | `bash tool/secret_scan.sh` | Secret scan. **From M2-01.** |
| `A-ALL` | `A-FMT` + `A-AN` + `A-TEST` + `A-APK`, plus whichever of `A-COV`, `A-SEC`, `A-FN` and `A-RULES` exist by that task | Everything |

`A-FMT` becomes enforceable after M0-03. Before that, run it only on files you created.

**Definition of done (applies to every task, on top of the task's own DoD)**
1. Every unit test listed exists under the given name, asserts what is described, and passes. Tests use fakes: no Firebase, no network, no real accounts (QT-7).
2. The acceptance command passes.
3. Production code changes stay within the task's "Files (owned)" list. Test seams are additive only (QT-8): an optional parameter or a `@visibleForTesting` constructor, with no change to default behaviour.
4. No secrets and no real personal data. Fixtures use fictional people (for example "Asha Example", `asha@example.com`).
5. Only allowlisted dependencies (`AGENTS.md` §4).
6. One commit per task: `type(scope): <TASK-ID> <summary>` (for example `test(db): M1-03 cover LocalDatabase booking conflicts`), with the task's checkbox ticked in the same commit. Never push.

---

## Open decisions (the user's to answer; do not guess, implement the default)

| ID | Question | Affects | Default until answered |
|---|---|---|---|
| D1 | Licence? | M0-04 | **MIT**, copyright "Allen Salmo" (the name in the existing commits) unless the user says otherwise |
| D2 | Fix the admin self-registration and harden `firestore.rules` (security review F2)? This changes existing behaviour. | M3-02, the public release | **ANSWERED (user, 2026-12-16): YES, fix it.** M3-02 is unblocked. The user deploys the rules (U-6). M4-03 (first public release) needs D2 answered either way. If the answer is no, the README must state the issue in its limitations. |
| D3 | Is the Firebase project on Spark (free) or Blaze? | the risk register | Assume Spark. The user checks (U-3). If it's Blaze, set a budget alert or downgrade, since no functions are deployed. |
| D4 | Restrict the Firebase Android API key (F1)? | SECURITY.md | Yes, as a user action (U-4). **No history rewrite, no remote change.** |
| D5 | Ship a Maps API key in the release APK? | M4, README | **No.** The Maps SDK needs a Cloud billing account (free-tier rule). The map screen stays unconfigured in the release, and the README explains how to add your own restricted key. |
| D6 | Fixing the Java 25 / Gradle 8.12 mismatch | M0-01 | **Upgrade** the Gradle wrapper, AGP and Kotlin to the versions `flutter create` generates on 3.47.4 (Gradle 9.3.1, AGP 9.1.0, Kotlin 2.4.0). Fallback, which needs the user's OK because it's a global setting: install JDK 17 (for example `mise use -g java@temurin-17`) and run `flutter config --jdk-dir <path>`. |
| D7 | Remove the duplicate template codebase `meetingroombookingsys/` (functions) and the empty `functions/`? | — | **Leave both.** The README says they are scaffolds. |
| D8 | Change `applicationId` from `com.example.meeting_room_booking`? | release | **Keep.** Changing it needs a new Firebase Android app and a new `google-services.json` (user action). |

User-only tasks (never done by Antigravity):
- **U-1**: generate the release keystore outside the repo and back it up offline.
- **U-2**: set the four `MRBS_*` GitHub secrets.
- **U-3**: check the billing plan (D3).
- **U-4**: restrict the API key in Google Cloud Console. Add the debug and release SHA-1s; get the release SHA-1 from `keytool -list -v -keystore …`.
- **U-5**: push `main` and the `v1.0.0` tag, and enable GitHub secret scanning and push protection (both free on public repos).
- **U-6** (if D2 = yes): `firebase deploy --only firestore:rules`, and promote one admin in the console.
- **U-7**: create a demo account, and run `tool/capture_media.sh` if Antigravity can't log in.

---

## Milestone overview

| Milestone | Scope | Tasks | Day | Exit gate |
|---|---|---|---|---|
| M0 | Baseline: toolchain, analyzer, format, licence | 4 | 1 | `A-AN`, `A-FMT`, `A-TEST` and `A-APK` green locally (or `A-APK` UNVERIFIED with the reason) |
| M1 | Tests: unit, widget, integration, coverage gate | 8 | 1–3 | `A-COV` green, QA review |
| M2 | CI and secret scan | 2 | 3 | CI steps all pass locally, coordinator review |
| M3 | Security docs and (D2) hardening | 3 | 3–4 | `A-RULES` green (if D2), QA security review |
| M4 | Signed release workflow | 3 | 4 | Signed local build verified with a throwaway key |
| M5 | README, media, LEARNING | 3 | 5 | Final QA review, then the user pushes the tag |
| **Total** | | **23** | | |

---

# M0: Baseline

### [x] M0-01 Toolchain: make the release build work on this host (D6)
- Requirements: CI-1.
- Files (owned): `android/settings.gradle.kts`, `android/gradle/wrapper/gradle-wrapper.properties`, `android/build.gradle.kts`, `android/app/build.gradle.kts` (only the Kotlin/Java target lines needed for the upgrade), `android/gradle.properties`, `analysis_options.yaml` (accept the excludes that `flutter pub get` added on its own), `pubspec.lock`.
- Behaviour:
  - Apply D6's default. Generate a scratch `flutter create` on 3.47.4 in `$TMPDIR`, and copy its plugin and wrapper versions.
  - Fix the duplicate `android { compileOptions }` block in `app/build.gradle.kts`, which sets Java 11 and then 1.8. Keep a single block with Java 17 and `isCoreLibraryDesugaringEnabled = true`. Keep `desugar_jdk_libs`, bumping it only if AGP requires that.
  - Keep `com.google.gms.google-services` working, at the version the template or FlutterFire recommends for AGP 9.
  - If the upgrade breaks a plugin build (firebase, google_maps, flutter_local_notifications), revert it and write the error into TASKS.md Blockers, asking for D6's fallback. **Do not change the global JDK yourself.**
- Tests: none new. The existing test must still pass.
- Acceptance: `A-TEST` + `A-APK`. If the Gradle daemon is killed for lack of memory (the host has about 7 GB), set `org.gradle.jvmargs=-Xmx2G` and retry with `--no-daemon`. If it still fails, write UNVERIFIED with the log tail.
- DoD: `build/app/outputs/flutter-apk/app-release.apk` exists, and its size is recorded in the commit message.

### [x] M0-02 Analyzer errors and warnings (behaviour-preserving)
- Requirements: QT-1.
- Files (owned): only `lib/features/ml/services/analytics_service.dart`, `lib/features/ml/services/noshow_predictor.dart`, `lib/features/ml/services/recommendation_service.dart`, `lib/features/rooms/presentation/pages/room_list_page.dart` and `lib/features/admin/presentation/pages/admin_dashboard_page.dart`.
- Behaviour:
  - Fix exactly the 1 error and 7 warnings from the baseline:
    - `analytics_service.dart:47`: add `.toDouble()` after `clamp`
    - remove the unused import
    - remove the unnecessary `?.`, `!` and null comparison
    - fix the dead-code warnings at `room_list_page.dart:709-710` in the way that keeps the currently reachable behaviour
  - Do not touch the infos.
- Unit tests: `test/features/ml/analytics_service_test.dart::utilization is a double clamped to 0..100` (pins the fix).
- Acceptance: `A-AN` + `A-TEST`.

### [x] M0-03 Format the repo (one mechanical commit)
- Requirements: QT-2.
- Files (owned): whatever `dart format .` changes (24 files at the baseline). **Nothing else.**
- Behaviour: run `dart format .`. The commit is `style: M0-03 dart format (no code changes)`, and its body lists the file count.
- Acceptance: `A-FMT` + `A-AN` + `A-TEST`. Running `git diff --stat -w --ignore-blank-lines` on the commit should show only whitespace-like changes, so spot-check 3 files.

### [x] M0-04 Licence
- Requirements: DOC-3.
- Files (owned): `LICENSE`.
- Behaviour: the MIT text, "Copyright (c) 2025-2026 Allen Salmo" (D1).
- Acceptance: the file exists. `A-TEST` still passes.
- **Exit gate M0:** coordinator checks the four commits. **STOP.**

---

# M1: Tests

Test layout mirrors `lib/`: `test/core/...`, `test/features/...`, `test/shared/...`, helpers in `test/helpers/`, and `integration_test/app_flow_test.dart`. The existing `test/widget_test.dart` stays and keeps passing.

### [x] M1-01 Test dependencies, helpers and additive seams
- Requirements: QT-7, QT-8.
- Files (owned):
  - `pubspec.yaml` (dev_dependencies only)
  - `pubspec.lock`
  - `test/helpers/**`
  - `lib/core/database/local_database.dart` (add the `@visibleForTesting` constructor only)
  - `lib/features/auth/data/datasources/auth_remote_datasource.dart` (optional `FirebaseAuth? auth`, `FirebaseFirestore? firestore` params, only if they aren't already injectable)
- Behaviour:
  - Add `fake_cloud_firestore ^4.4.0`, `firebase_auth_mocks ^0.15.2`, `mocktail ^1.0.5` and `integration_test` (sdk) under dev_dependencies.
  - `LocalDatabase.forTesting({required DatabaseFactory factory, String path = inMemoryDatabasePath})` creates a non-singleton instance. `instance` is unchanged.
  - Helpers:
    - `testLocalDatabase()`: uses `sqfliteFfiInit()` and `databaseFactoryFfi`
    - `fakeFirestore()`
    - `FakeAuthRepository`: move the one from `widget_test.dart` into helpers and re-export it, without changing `widget_test.dart`'s behaviour
    - `pumpWithProviders(tester, child, {...})`
    - fixture builders `aRoom()`, `aBooking()`, `aUser()` with fictional data
- Unit tests: `test/helpers/helpers_smoke_test.dart::in-memory db opens at schema v5`, `fake firestore round-trips a doc`.
- Acceptance: `A-AN` + `A-TEST`.

### [x] M1-02 Pure units: validators, models, profile
- Requirements: QT-3.
- Files (owned): `test/core/utils/validators_test.dart`, `test/core/database/models/*_test.dart`, `test/features/auth/domain/user_profile_test.dart`.
- Unit tests:
  - Validators: `requiredField rejects whitespace`, `email accepts a@b.co`, `email rejects missing dot/at/space`, `minLength trims`.
  - For each model (`Booking`, `Room`, `AppUser`, `Amenity`): `toMap/fromMap round-trip`, `firestore map round-trip` (if the model has Firestore converters), `missing optional fields default`, and `status enum parsing` (Booking).
  - `UserProfile`: `role defaults to member`, `role parsing is case-insensitive`, `isAdmin only for admin`, `copyWith keeps role`.
- Acceptance: `A-AN` + `A-TEST`.

### [x] M1-03 LocalDatabase
- Requirements: QT-3.
- Files (owned): `test/core/database/local_database_test.dart`.
- Unit tests:
  - `upsert and get rooms`
  - `delete room cascades bookings via deleteBookingsForRoom`
  - `hasBookingConflict: overlapping same room → true`
  - `adjacent end==start → false`
  - `different room → false`
  - `ignores the booking being edited` (if the signature supports it)
  - `cancelled bookings do not conflict` (if implemented; otherwise assert and document the current behaviour)
  - `getPendingBookings / markBookingSynced`
  - `clear empties all tables`
  - `getBookings filters` (by room, user and date, per the signature)
- Edge cases: zero-length booking, a booking spanning midnight, UTC vs local timestamps (assert the current behaviour and document it).
- Acceptance: `A-AN` + `A-TEST`.

### [x] M1-04 FirestoreService and DatabaseSyncManager
- Requirements: QT-3.
- Files (owned): `test/core/database/firestore_service_test.dart`, `test/core/database/database_sync_manager_test.dart`.
- Unit tests:
  - `createBooking writes to bookings collection`
  - `createBooking conflict throws BookingConflictException`
  - `sync: syncFromCloud populates local db`
  - `createBooking offline (remote throws) keeps pending locally`, using a `FirestoreService` subclass or a mocktail mock that throws
  - `pushPendingChanges uploads and marks synced`
  - `updateBookingStatus updates both stores`
  - `deleteRoom removes local and remote`
  - `initialize(enableListeners:false) is idempotent`
- Acceptance: `A-AN` + `A-TEST`.

### [x] M1-05 View models and theme
- Requirements: QT-3.
- Files (owned): `test/features/auth/presentation/auth_view_model_test.dart`, `test/features/bookings/presentation/booking_view_model_test.dart`, `test/features/rooms/presentation/room_list_view_model_test.dart`, `test/core/theme/theme_notifier_test.dart`.
- Unit tests:
  - `AuthViewModel`: `init listens to user stream`, `login success sets user and clears error`, `login failure maps AuthFailure to message`, `remember me persists email`, `logout clears user`, `sendPasswordReset error path`.
  - `BookingViewModel`: `load sorts/filters by room`, `createBooking success returns true and refreshes`, `createBooking conflict returns false with error`, `createBooking without user returns false`, `cancelBooking updates status`.
  - `RoomListViewModel`: `search filters by name/location`, `createRoom validation errors`, `deleteRoom`.
  - `ThemeNotifier`: `load reads prefs`, `toggle persists`.
- Acceptance: `A-AN` + `A-TEST`.

### [x] M1-06 Services: ML helpers, AI chat, directions
- Requirements: QT-3, CI-6.
- Files (owned): `test/features/ml/*_test.dart`, `test/shared/services/ai/ai_chat_service_test.dart`, `test/features/maps/directions_api_service_test.dart`.
- Unit tests:
  - `RecommendationService` and `NoShowPredictor`: deterministic outputs for fixture histories, plus the empty-history edge case.
  - `AiChatService`:
    - `no key configured returns guidance without HTTP call` (the `MockClient` counts calls, and the count must be 0)
    - `request body shape for OpenAI/Gemini` (inject keys only through test-time constructor parameters, if they exist; otherwise test only the no-key path)
  - `DirectionsApiService`: `null apiKey returns fallback without HTTP`, `parses polyline response fixture`, `non-200 maps to error`.
- Acceptance: `A-AN` + `A-TEST`.

### [x] M1-07 Widget tests
- Requirements: QT-4.
- Files (owned): `test/features/**/pages/*_test.dart`, `test/core/routing/app_router_test.dart`.
- Unit tests:
  - Login: `empty submit shows both validation errors`, `invalid email error`, `successful login navigates home` (fake repo), `forgot password dialog`.
  - Register: `validation errors`, `submit calls repository with entered fields`. If D2 is still unanswered, also `admin switch is present (documents current behaviour)`. M3-02 will change that test.
  - Booking list: `empty state`, `renders bookings sorted`.
  - New booking: `end before start shows error`.
  - Profile: `shows member/admin badge`.
  - Router: `unauthenticated user redirected to /auth/login`, `authenticated user at /auth/login redirected home`.
  - Keep `NotificationService`, Maps and the real Firebase out of the pumped trees. If a page can't be pumped without them, skip that page and list it in the commit message. Do not refactor the page.
- Acceptance: `A-AN` + `A-TEST`.

### [x] M1-08 Integration test and coverage gate
- Requirements: QT-5, QT-6.
- Files (owned): `integration_test/app_flow_test.dart`, `tool/coverage_gate.dart`, `test/tool/coverage_gate_test.dart`.
- Behaviour:
  - Integration: the `MeetingRoomApp` shell with fake providers (the `widget_test.dart` pattern). Splash → login → tap "Register" → the register page shows → back.
  - Run it with `flutter test integration_test -d <emulator>` if an emulator or device is available; otherwise write UNVERIFIED. (There's no AVD on the host yet. Creating one with `avdmanager` is allowed and free.)
  - `coverage_gate.dart` follows `docs/API_CONTRACTS.md` §3.
- Unit tests: `coverage_gate_test.dart::include prefixes filter files`, `min below exits 1`, `zero lines yields 0`.
- Acceptance: `A-AN` + `A-TEST` + `A-COV`. If a gate fails, record the measured numbers and stop. **Never lower a threshold yourself.** The coordinator decides at the exit gate.
- **Exit gate M1:** `qa-reviewer` review in `docs/progress/reviews/m1-tests.md`. **STOP.**

---

# M2: CI

### [x] M2-01 Secret scan script
- Requirements: CI-3, SEC-1.
- Files (owned): `tool/secret_scan.sh`, `test/tool/secret_scan_test.sh` (a bash test using temporary dirs).
- Behaviour:
  - Scans the tracked files (`git ls-files -z | xargs -0 grep -nE ...`) for:
    - `-----BEGIN [A-Z ]*PRIVATE KEY-----`
    - `"type": *"service_account"`
    - `sk-[A-Za-z0-9_-]{20,}`
    - `AIza[0-9A-Za-z_-]{35}` outside `android/app/google-services.json`
    - tracked `*.jks`, `*.keystore` or `key.properties` files
  - The output **redacts** matches (it shows the first 6 characters only).
  - Exit codes: 0 clean, 1 found.
- Tests (`bash test/tool/secret_scan_test.sh`):
  - `clean tree passes`
  - `planted fake PEM header fails`
  - `AIza key in google-services.json allowed, elsewhere fails`
  - Use obviously fake strings, built at runtime by concatenation so the repo itself never contains a match.
- Acceptance: `A-SEC` + `bash test/tool/secret_scan_test.sh`.

### [x] M2-02 CI workflow and Dependabot
- Requirements: CI-1, CI-2, CI-6, CI-7.
- Files (owned): `.github/workflows/ci.yml`, `.github/dependabot.yml`.
- Behaviour:
  - Build it as `docs/ARCHITECTURE.md` §3 describes: the jobs `app`, `functions`, and `integration` (`workflow_dispatch` only). The `rules` job is added in M3-02 if D2 = yes.
  - Pin every action by SHA, with the version in a comment. Look up each SHA with `gh api repos/<o>/<r>/git/ref/tags/<tag>`.
  - Set `concurrency` to cancel superseded runs, and `timeout-minutes` on every job.
  - Upload `coverage/lcov.info` and the APK as artifacts.
  - Dependabot: `github-actions` weekly, `pub` monthly.
- Tests: run every step locally in order. Also run `actionlint` if it's installed; otherwise write "UNVERIFIED".
- Acceptance: `A-ALL` + `A-FN`. Real CI runs are UNVERIFIED until U-5.
- **Exit gate M2:** coordinator review of the workflow. **STOP.**

---

# M3: Security

### [x] M3-01 SECURITY.md and the API-key banner
- Requirements: DOC-4, DOC-6, SEC-2, SEC-5.
- Files (owned): `SECURITY.md`, `setup_api_keys.md` (**prepend** a banner; the rest stays verbatim).
- Behaviour:
  - `SECURITY.md` covers:
    - reporting (GitHub private vulnerability reporting)
    - "Firebase client config is public by design; access is controlled by Security Rules and API-key restrictions"
    - the F1–F7 table with each finding's status (copied from ARCHITECTURE §5, with the owner shown as "maintainer")
    - "keys passed with --dart-define are extractable"
  - The banner is text and Markdown only.
- Acceptance: the docs are written, and `A-TEST` still passes.

### [x] M3-02 (BLOCKED until D2 = yes) Firestore rules hardening and admin self-registration fix
- Requirements: SEC-3, SEC-4.
- Files (owned):
  - `firestore.rules`
  - `firestore-tests/**` (`package.json` with pinned `firebase-tools`, `@firebase/rules-unit-testing` and a test runner; a lockfile; tests)
  - `lib/features/auth/presentation/pages/register_page.dart` (remove the admin switch; `role` is always `'member'`)
  - `lib/core/routing/app_router.dart` (redirect `/admin*` to `/` when `!isAdmin`)
  - `.github/workflows/ci.yml` (add the `rules` job)
  - the matching widget tests
- Behaviour:
  - Implement the rule table in `docs/API_CONTRACTS.md` §4.
  - The tests run against project `demo-mrbs`. They need no login and touch no real project.
  - **Do not run `firebase deploy`.** The user does that (U-6).
- Tests (rules), each as allowed or denied:
  - `member cannot create own user doc with role admin`
  - `member cannot update own role`
  - `member cannot write rooms`
  - `admin can write rooms`
  - `member cannot overwrite another user's booking`
  - `owner can cancel own booking`
  - `booking with start>=end denied`
  - `unauthenticated read denied`
  - `notifications: target can mark read only`
- Tests (Dart):
  - `register page has no admin switch`
  - `register always sends role member`
  - `non-admin redirected from /admin`
  - `admin can open /admin`
- Acceptance: `A-ALL` + `A-RULES`.

### [x] M3-03 Release-build key hygiene check
- Requirements: CI-6.
- Files (owned): `tool/check_no_ai_defines.sh`, plus `.github/workflows/ci.yml` (one step).
- Behaviour:
  - Fail if any workflow or script passes `--dart-define=OPENAI_API_KEY`, `GEMINI_API_KEY` or a Maps key.
  - After `A-APK`, fail if `unzip -p app-release.apk | strings` contains `sk-` followed by 20 or more alphanumerics.
- Acceptance: `A-ALL`.
- **Exit gate M3:** QA **security** review in `docs/progress/reviews/m3-security.md`. If D2 is still unanswered, M3-02 stays BLOCKED, and the gate can pass without it, as long as the README limitation (M5-02) is written. **STOP.**

---

# M4: Signed release

### [x] M4-01 Gradle signing config
- Requirements: CI-4, CI-5.
- Files (owned): `android/app/build.gradle.kts` (only the `signingConfigs` and `buildTypes.release.signingConfig` lines).
- Behaviour: implement the contract in `docs/ARCHITECTURE.md` §2 (the `MRBS_*` env vars, with the debug fallback when they're absent). Never read a `key.properties` file that's committed.
- Tests: a local build with a **throwaway** keystore generated in `$TMPDIR` (never committed), checked with `apksigner verify --print-certs` (from `~/Android/Sdk/build-tools/<ver>/`). Then confirm that a build without the env vars still succeeds (debug-signed).
- Acceptance: `A-APK`, both ways, with the results in the commit message.

### [x] M4-02 Release workflow and RELEASING.md
- Requirements: CI-4, CI-5.
- Files (owned): `.github/workflows/release.yml`, `docs/RELEASING.md`, `tool/verify_release.sh`.
- Behaviour:
  - Trigger on `push: tags: ['v*']`, with `permissions: contents: write`.
  - **The first step fails if any `MRBS_*` secret is empty.**
  - Check that the `pubspec.yaml` version equals the tag.
  - Repeat the CI gates.
  - Decode the keystore, build, rename the APK, run `sha256sum` and `apksigner verify --print-certs`, then `gh release create "$GITHUB_REF_NAME" --verify-tag --notes-file …` with the APK and the `.sha256`.
  - Delete the keystore with `if: always()`.
  - `RELEASING.md` documents U-1, U-2, U-4 (add the release SHA-1 to the key restriction) and U-5, with exact commands:
    - `keytool -genkeypair -v -keystore ~/mrbs-release.jks -alias mrbs -keyalg RSA -keysize 4096 -validity 10000`
    - `base64 -w0 ~/mrbs-release.jks | gh secret set MRBS_KEYSTORE_BASE64`
    - and so on
  - It warns that losing the keystore breaks upgrades.
- Tests: `bash -n` on the scripts, and `actionlint` if available.
- Acceptance: `A-ALL`.

### [x] M4-03 Version and changelog for v1.0.0
- Requirements: CI-4.
- Files (owned): `pubspec.yaml` (`version: 1.0.0+2` only), `CHANGELOG.md`.
- Precondition: D2 is answered (yes or no). If it isn't, stop and write it into the Blockers.
- Acceptance: `A-ALL` + `A-COV`.
- **Exit gate M4:** coordinator review. **STOP.**

---

# M5: README, media, interview readiness

### [ ] M5-01 Media capture script and assets
- Requirements: DOC-1.
- Files (owned): `tool/capture_media.sh`, `docs/media/**`.
- Behaviour:
  - The script takes PNGs with `adb exec-out screencap -p > docs/media/<name>.png`, and runs `adb shell screenrecord --time-limit 20 /sdcard/demo.mp4`, then `adb pull`, then `ffmpeg` with fps=12 and scale=360 and a palette to make `docs/media/demo.gif` (≤ 5 MB).
  - Screens: login, home, room list, room details or the booking form, my bookings, admin dashboard and profile. Use the light theme, plus one dark-theme shot.
  - Signing in needs a demo account on the user's Firebase project. If Antigravity has no credentials, **stop and hand off to the user (U-7)** with the exact script usage. Never commit credentials, and never put real names or emails in the screenshots. Use "Asha Example".
- Acceptance: the files exist with their sizes recorded, or "user-assisted: pending U-7" is noted in TASKS.md.

### [x] M5-02 README additions
- Requirements: DOC-1, DOC-2.
- Files (owned): `README.md` (**prepend only**).
- Behaviour:
  - A new top section:
    - the title and badges (CI status, latest release, licence)
    - a 2-line pitch
    - the GIF, and a screenshot grid
    - **Download** (the Releases link) and **Verify the APK** (`sha256sum -c`, the certificate fingerprint, and the Play Protect "unknown app" note)
    - **Features**
    - **Architecture**: a Mermaid diagram of providers, sync and Firebase, linking the root `ARCHITECTURE.md`
    - **Testing and CI** (with coverage numbers)
    - **Security** (links to SECURITY.md)
    - **Limitations**, per DOC-2: Cloud Functions are a template; the broadcast is simulated; AI and Maps need your own keys and are off in the release; F2's status depends on D2
    - **License**
  - Then a heading, `## Original project notes`, followed by the **existing README verbatim**. Check this with `git diff` that shows only additions above the old first line.
- Acceptance: GitHub-flavoured Markdown renders (verify with `gh markdown-preview` if it's available, or a careful read), and every link and image path exists.

### [x] M5-03 docs/LEARNING.md
- Requirements: DOC-5.
- Files (owned): `docs/LEARNING.md`.
- Behaviour:
  - A system tour.
  - A walk-through of the offline-first sync, covering the pending queue, conflict detection and their limits.
  - The Firebase security model (why a public API key is fine; rules vs client checks; the F2 story as "what I found and fixed").
  - The test strategy: fakes vs the emulator, and why.
  - CI and signing: why the keystore is in secrets, and what a checksum proves.
  - A 30-minute code reading path.
  - ≥ 20 Q&As.
  - "What I'd do next": custom claims through Cloud Functions, App Check, Riverpod migration trade-offs, pagination.
- Acceptance: the file is written, and the coordinator reads it.
- **Exit gate M5:** final `qa-reviewer` review in `docs/progress/reviews/m5-final.md`. Then the user does U-5. **STOP.**

---

# M6: Three gaps and UI P1 (added 2026-12-23)

Source: Notion "Fix and UI/UX plan, Dec 23" (Allen's decisions of 2026-12-23 14:29 IST) and `docs/research/ui-ux-update.md`. Scope for Dec 24: the three gaps and UI P1. P2, P3 and the extra ideas start Dec 25 and are **not** part of M6.
Decisions: confirmation mode set by admins in Settings (auto-confirm plus check-in **default**, admin approval, auto-confirm only); slot-lock documents stop double bookings; 15-minute slots; admin rights stay on `users/{uid}.role` and apply live; Deactivate is enforced in the rules; My bookings shows only the user's own; local data is cleared on logout; Broadcast is shown, labelled as simulated. Allen deploys the rules himself (U-6).

### [x] M6-00 Contracts first
- Files (owned): `docs/API_CONTRACTS.md`, `docs/ARCHITECTURE.md` (sync, data model and rules sections only).
- Behaviour: document booking statuses (`pending`, `confirmed`, `rejected`, `cancelled`, `completed`, `noShow`) and the allowed transitions for owner and admin; the `slotLocks/{roomId}_{yyyyMMddHHmm}` documents (15-minute slots, created and deleted in the same batch or transaction as the booking); the `settings/app` document (business hours, maximum length, booking horizon, slot size, confirmation mode, check-in window, reminder time); the local outbox (schema v6). Own commit, before any code.
- Acceptance: the coordinator reads it.

### [x] M6-01 Firestore rules and emulator tests
- Files (owned): `firestore.rules`, `firestore-tests/**`.
- Behaviour: slot locks (create only with a matching booking, no overwrite, delete only by the booking owner or an admin); status transitions per M6-00 (an owner may cancel and check in, only an admin may confirm or reject in approval mode); `settings/app` writable by admins only; `role` writable by admins only, never by the user themselves; a deactivated user (`active == false`) can't create or update bookings.
- Tests (emulator): double booking of one slot fails; overlapping multi-slot booking fails; owner can't self-confirm in approval mode; admin can; non-admin can't change `role` or settings; deactivated user can't book.
- Acceptance: `A-RULES` + `A-TEST`.

### [x] M6-02 Sync outbox
- Files (owned): `lib/core/database/local_database.dart`, `database_sync_manager.dart`, `firestore_service.dart`, models, new `lib/core/database/sync_coordinator.dart`, related tests.
- Behaviour: schema v6 adds the pending operation (create, update, status, delete), attempt count and last error, with a tested v5→v6 migration; push runs before pull, one row at a time, and one failing row doesn't block the rest; `pending_delete` rows are sent as deletes and then purged; deleted rows are hidden from lists and conflict checks; pull merges without overwriting unsent edits and removes rows deleted in the cloud; re-sync on sign-in, on app resume and on a backoff timer; logout clears local data; booking ids are UUIDs (generated without a new package if possible; otherwise stop and ask); an offline save reports "Saved offline, will sync".
- Tests: everything in the behaviour list, each with its own test.
- Acceptance: `A-TEST` + `A-COV`.

### [x] M6-03 Slot locks and the confirmation flow
- Files (owned): `firestore_service.dart`, `booking_view_model.dart`, `lib/features/bookings/**`, new `lib/core/database/models/app_settings.dart`, related tests.
- Behaviour: creating, moving and cancelling a booking takes and releases its 15-minute slot locks in one batch or transaction; confirmation mode is read from `settings/app` (default auto-confirm plus check-in): auto-confirm sets `confirmed` when the server accepts; approval mode leaves `pending` until an admin approves or rejects; check-in inside the window marks `checkedIn`, and a missed check-in becomes `noShow` and frees the room; past confirmed bookings become `completed`. Recommendations, analytics and the no-show predictor then get data.
- Tests: each mode's transitions; lock release on cancel and move; recommendations appear after a confirmed past booking.
- Acceptance: `A-TEST` + `A-COV` + `A-RULES`.

### [x] M6-04 Admin routes, roles and settings
- Files (owned): `lib/core/routing/app_router.dart`, `lib/features/admin/**`, `lib/features/home/**` (admin entry only), related tests.
- Behaviour: `/admin/users`, `/admin/analytics` and `/admin/settings` open the matching dashboard tab, and every `/admin/*` route is guarded. The role toggle writes `role` with a confirm dialog; no self-demotion and no removing the last admin; role changes apply live (listen to the user document). Users tab: names from `fullName`, search, refresh, role and active toggles, booking and no-show counts; Deactivate is enforced (M6-01). Settings tab edits `settings/app`, with debug tools moved here. Bookings tab: all bookings with filters, admin cancel and approve/reject (approval mode), and failed-sync rows. Analytics: utilisation (booked minutes over open hours), peak hours, no-show rate, CSV export. Broadcast is reachable and labelled "Simulated: no notification is sent". Remove "Pending Approvals: 0" unless approval mode is on. Remove "Make Admin" (`isAdmin`).
- Tests: deep link per tab; non-admin redirect; role toggle writes `role`; last-admin guard; settings round trip; Broadcast label.
- Acceptance: `A-TEST` + `A-COV`.

### [x] M6-05 UI P1
- Files (owned): `lib/core/theme/**`, `lib/shared/widgets/**`, `lib/core/utils/formatters.dart`, `lib/features/home/**`, `lib/features/bookings/presentation/**`, `lib/features/rooms/presentation/**`, `lib/features/maps/**`, `lib/features/auth/presentation/pages/login_page.dart`, related tests.
- Behaviour (from `docs/research/ui-ux-update.md` T1 to T5, adjusted to the Notion P1 list): bottom navigation (Home, Rooms, My bookings, Admin for admins) instead of the swipe carousel; shared empty, error and status widgets with an app bar and back button on every loading and error state; My bookings shows only the user's own, with Upcoming and History tabs, start and end time and room name; one booking form for new and edit, with date, start time and duration presets (30, 60, 90 minutes), 15-minute steps, no past times, inline availability, a submit spinner and no overflow with long names at 360 dp and 200% text; room details "Book room" and "Directions" work; the map shows free rooms in green and ignores cancelled bookings. Keep the existing test finders listed in the research doc.
- Tests: the tests named for T1 to T5 in the research doc, plus bottom navigation and map colour tests.
- Acceptance: `A-FMT` + `A-AN` + `A-TEST` + `A-COV`.

### [x] M6-06 Docs
- Files (owned): `README.md` (the new top section only), `docs/LEARNING.md`, `CHANGELOG.md`, `docs/RELEASING.md` (rules deploy note), `docs/progress/TASKS.md`.
- Behaviour: Limitations updated to match (the three gaps are gone; what still remains is stated); rules deploy (U-6) is required before the new client is used.
- Acceptance: `A-ALL` + `A-RULES`.
- **Exit gate M6:** `qa-reviewer` review in `docs/progress/reviews/m6.md`, plus a `ui-ux-designer` screenshot check of M6-05. **STOP.**

### [x] M6-07 Slot integrity rules (ADR 0002)
- Files (owned): `firestore.rules`, `firestore-tests/**`.
- Behaviour: ADR 0002 "Final contract", rules part. Existing conditions stay.
- Tests: old suite moved to the new data shape with the same intent; new `slot-days.test.mjs` with attack, allowed, concurrency and expression-headroom tests.
- Acceptance: `A-RULES`.

### [x] M6-08 Slot integrity client (ADR 0002)
- Files (owned): `lib/core/database/**`, `test/core/database/**`.
- Behaviour: ADR 0002 "Final contract", client part: site day, day-document transactions, retry on `permission-denied`, whole-slot maximum length, no booking across midnight.
- Acceptance: `A-TEST` + `A-COV`.

### [x] M6-09 Fixed slot size and docs
- Files (owned): `lib/features/admin/presentation/pages/admin_dashboard_page.dart`, `AppSettings`, related tests; `docs/**`, `README.md`, `CHANGELOG.md` (coordinator).
- Behaviour: remove the slot-size setting; docs describe day documents instead of `slotLocks`.
- Acceptance: `A-ALL` + `A-RULES`, then second reviews in `docs/progress/reviews/m6-slot-integrity*.md`.

### [x] M6-10 Second-review fixes
- Files (owned): `firestore.rules`, `firestore-tests/test/**`, `lib/core/database/**`, `test/core/database/**`.
- Behaviour: rules check the number types of `day`, `slots` and `taken` and require `status`; a booking sent twice no longer conflicts with itself; one badly typed document no longer stops a sync. Tests that no longer proved their point are restored, and the untested slot checks get a refusal test.
- Acceptance: `A-ALL` + `A-RULES`, each restored or new refusal test fails when its rule is removed, then a re-review.
- Later (not in M6): own message and retry for `aborted`; business hours in site time; cancelling while the create is in flight; clearer message when the maximum length was lowered; drop the unused `roomId, startTime, endTime` index.

### [x] M6-11 Screen-check fixes
- Files (owned): `admin_dashboard_page.dart`, `booking_form.dart`, `booking_view_model.dart`, `booking_validator.dart`, message text in `lib/core/database/`, their tests, `tool/readme_screenshots_test.dart`, `docs/media/booking-form.png`.
- Behaviour: findings 1 to 8 and 10 of `docs/progress/reviews/m6-ui.md`: settings fields fit at 200% text, a new booking starts inside business hours, one message at a time, and errors say what to do next.
- Acceptance: `A-ALL`, in India time and UTC.

### [x] M6-12 Re-review fixes
- Files (owned): `models/booking.dart`, `models/app_user.dart`, their tests, `firestore-tests/test/slot-days.test.mjs`.
- Behaviour: optional booking fields the app cannot read are ignored, so one bad booking neither stops the sync nor disappears; the move-sent-twice test now covers the fix.
- Acceptance: `A-ALL` + `A-RULES`.

# M7: Own backend and app move (added 2026-12-26)

Source: Allen, 2026-12-26: build a scalable backend, revise the UI, no realtime connection. Contract: `docs/API_CONTRACTS.md` section 6. Decision: ADR 0003. Local only: no deploy, no push, nothing on the live Firebase project. In M7 and M8, `server/` and the `lib/` files named by a task may change, and the Firebase packages are removed.
`A-SERVER` = in `server/`: `npm ci`, `npm run lint`, `npm run typecheck`, `npm test` (needs PostgreSQL 17 in `TEST_DATABASE_URL`), `npm run build`.

### [x] M7-01 Server base
- Files (owned): `server/**`.
- Behaviour: Fastify app factory, validated configuration, connection pool, SQL migration runner, the whole schema with the exclusion constraint, error format, request IDs, health checks, graceful stop, test harness on a real PostgreSQL.
- Acceptance: `A-SERVER`.

### [x] M7-02 Accounts
- Behaviour: contract 6.1, plus the token check used by every other route.
- Acceptance: `A-SERVER`.

### [x] M7-03 Users, rooms, amenities, settings, images
- Behaviour: contract 6.2 and 6.3, and the `make-admin` command.
- Acceptance: `A-SERVER`.

### [x] M7-04 Bookings
- Behaviour: contract 6.4 without the job. Many simultaneous requests for one slot give exactly one booking.
- Acceptance: `A-SERVER`.

### [x] M7-05 Booking job, container and CI
- Behaviour: the once-a-minute job, Dockerfile, Compose file with several API copies behind a proxy, CI job, `server/README.md`.
- Acceptance: `A-SERVER`, and the coordinator starts the Compose file.

### [x] M7-06 App: API client and sign-in
- Behaviour: HTTP client with token refresh, account repository on the API, reset with an admin's code. Firebase Auth is no longer used.
- Acceptance: `A-FMT` + `A-AN` + `A-TEST` + `A-COV`.

### [x] M7-07 App: data and sync
- Behaviour: the sync manager uses the API instead of Firestore and keeps the outbox. Pull by request only: sign-in, resume, screen open, pull to refresh, after a change.
- Acceptance: `A-FMT` + `A-AN` + `A-TEST` + `A-COV`.

### [x] M7-08 App: remove Firebase
- Behaviour: photos through the API, notifications without FCM, no Firebase packages, Gradle plugin or rules job in CI; documents updated.
- Acceptance: `A-ALL`.
- **Exit gate M7:** independent review in `docs/progress/reviews/m7.md`, and the coordinator runs the app's API client against the real server. **STOP.**

# M8: UI revision (added 2026-12-26)

Source: Allen, 2026-12-26 ("revise ui"), a look at the rendered screens, and P2/P3 of `docs/research/ui-ux-update.md`.
Findings: Home is a menu that repeats the bottom bar; no screen shows when a room is free, only the form says so after everything is filled in; room cards use a third of the screen for three facts; the sign-in page has no name on it; the dashboard gives five numbers the same weight and leaves a hole.
Direction: keep the app's identity (indigo seed, Material 3, light and dark, Roboto). One new element carries the design: the **day bar**, a thin strip of the business day with the booked parts filled in and a mark for now. It appears on Home, Rooms and the room page, so availability is seen before anything is typed. Everything around it stays quiet: fewer boxes, one filled button on each screen, no new colours outside the scheme and the status pairs, no decorative motion.
Rules for all tasks: works at 360 dp and 200% text, in dark mode, with TalkBack labels, touch targets of 48 dp, and from 600 dp width; colour is never the only signal; plain sentences in sentence case; times in site time; loading, empty, offline and error states for every list.

### [x] M8-01 Day bar, Home and sync line
- Files (owned): `lib/core/theme/**`, `lib/shared/widgets/**`, `lib/core/utils/**`, `lib/features/home/**`, related tests.
- Acceptance: `A-FMT` + `A-AN` + `A-TEST` + `A-COV`.

### [x] M8-02 Rooms and the room page
- Files (owned): `lib/features/rooms/**`, `lib/features/maps/**`, `lib/core/routing/app_router.dart`, related tests.
- Acceptance: as M8-01.

### [x] M8-03 Booking form and My bookings
- Files (owned): `lib/features/bookings/**`, related tests.
- Acceptance: as M8-01.

### [x] M8-04 Sign-in, profile, chat and admin
- Files (owned): `lib/features/{auth,chat,admin,splash}/**`, related tests.
- Acceptance: as M8-01.

### [ ] M8-05 Screenshots and documents
- Files (owned): `tool/readme_screenshots_test.dart`, `docs/media/**`, `README.md` (new top section), `CHANGELOG.md`, `docs/progress/TASKS.md`.
- Acceptance: `A-ALL`; the coordinator looks at every image.
- **Exit gate M8:** independent review in `docs/progress/reviews/m8-ui.md`. **STOP.**

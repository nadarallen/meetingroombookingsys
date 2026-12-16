# QA Review: Milestone M1 (Tests)

- **Branch:** `t3/milestone-m1-tests` (`a9ad0f7..bf18cdd`, 9 commits)
- **Reviewer:** `qa-reviewer`
- **Date:** 2026-12-16
- **Verdict:** **PASS WITH NOTES**

---

## 1. Acceptance Commands & Results

All commands were executed directly in `~/.t3/worktrees/meetingroombookingsys/t3-5c6a9c0c-648c86ea757def4d`:

| Check | Command | Result | Details |
|---|---|---|---|
| Format (`A-FMT`) | `dart format --output=none --set-exit-if-changed .` | **PASS** (exit 0) | Formatted 95 files (0 changed) |
| Analyzer (`A-AN`) | `flutter analyze --no-fatal-infos` | **PASS** (exit 0) | 0 errors, 0 warnings, 41 pre-existing infos |
| Unit & Widget Tests (`A-TEST`) | `flutter test --coverage` | **PASS** (exit 0) | 109/109 tests passed (including `test/widget_test.dart` and `test/features/ml/analytics_service_test.dart`) |
| Coverage Gate: Covered Set (`A-COV`) | `dart run tool/coverage_gate.dart coverage/lcov.info --min 70 --include lib/core/utils --include lib/core/database --include lib/features/auth/presentation/viewmodels --include lib/features/bookings/presentation/viewmodels --include lib/features/rooms/presentation/viewmodels --include lib/features/ml --include lib/shared/services/ai --include lib/features/maps/services` | **PASS** (exit 0) | `80.9% (min 70)` |
| Coverage Gate: Overall (`A-COV`) | `dart run tool/coverage_gate.dart coverage/lcov.info --min 30` | **PASS** (exit 0) | `42.6% (min 30)` |
| Integration Test | `flutter test integration_test/app_flow_test.dart` | **UNVERIFIED** | `flutter devices` shows only Linux desktop; no Android emulator/supported mobile device on host |

---

## 2. Owned Paths, Dependencies, & Rules Compliance

Checked via `git diff --name-status a9ad0f7..bf18cdd`, `git log --stat a9ad0f7..bf18cdd`, and `git diff` inspection:

1. **Dependencies (`pubspec.yaml`, `pubspec.lock`):**
   - Only allowlisted `dev_dependencies` were added in `pubspec.yaml:43-48`: `integration_test` (sdk), `fake_cloud_firestore: ^4.4.0`, `firebase_auth_mocks: ^0.15.2`, `mocktail: ^1.0.5`.
   - Zero runtime (`dependencies`) additions; `pubspec.lock` has no `"direct main"` changes.
2. **Production code changes (`lib/`):**
   - Only `lib/core/database/local_database.dart` was modified, adding the `@visibleForTesting LocalDatabase.forTesting({required DatabaseFactory factory, String path = inMemoryDatabasePath})` constructor and in-memory path guards (`singleInstance: _customPath != inMemoryDatabasePath` and skipping `Directory.create` for `inMemoryDatabasePath`). `LocalDatabase.instance` behaviour is unchanged.
   - `lib/features/auth/data/datasources/auth_remote_datasource.dart` was left untouched because `AuthRemoteDataSource({FirebaseAuth? auth, FirebaseFirestore? firestore})` (`auth_remote_datasource.dart:7-9`) already accepts optional injectable dependencies.
3. **Read-only paths & existing tests:**
   - No read-only files (`ARCHITECTURE.md`, `FIXES_SUMMARY.md`, `RECENT_UPDATES.md`, `docs/dual_database.md`, `functions/**`, `meetingroombookingsys/**`, `ios/**`, `android/app/google-services.json`, `.firebaserc`, `firebase.json`, `README.md`, `setup_api_keys.md`) were modified.
   - `test/widget_test.dart` is intact and passing (`Splash screen renders while auth initializes`).
   - `test/features/ml/analytics_service_test.dart` retains the M0 test (`utilization is a double clamped to 0..100`) and expands coverage with `predictNextWeekAvailability`, `getPeakHoursHeatmap`, and `predictPeakHours`.
4. **No secrets, network, real Firebase, or real PII:**
   - Grep scan across `test/`, `integration_test/`, and `tool/` found no `Firebase.initializeApp`, no live network calls, no API keys/secrets (`AIza`, `sk-`, PEM headers), and no real user data. Fixtures use fictional people (`Asha Example`, `asha@example.com`, `bharat@example.com`, `carmen@example.com`, `EMP-1001`).

---

## 3. Task-by-Task Quality Assessment (M1-01..M1-08)

- **M1-01 (`test/helpers/*`, `b38c485`):** Clean helper surface (`testLocalDatabase()`, `fakeFirestore()`, `FakeAuthRepository`, `pumpWithProviders()`, `aUser()`, `anAppUser()`, `aRoom()`, `aBooking()`, `anAmenity()`). `helpers_smoke_test.dart` verifies SQLite schema v5 + tables and FakeFirebaseFirestore document round-trip.
- **M1-02 (`validators_test.dart`, `models/*_test.dart`, `user_profile_test.dart`, `bd3684d`):** Thorough pure unit tests covering whitespace/email/minLength validation, local + cloud map round-trips, default values for missing optional fields, `BookingStatus` parsing, and `UserProfile` role normalization and `copyWith`.
- **M1-03 (`local_database_test.dart`, `15f0265`):** Covers room CRUD/upsert, booking deletion cascade via `deleteBookingsForRoom`, `hasBookingConflict` (overlapping, adjacent `end==start`, different room, `excludeBookingId`/self-edit, cancelled non-conflict), `getPendingBookings`/`markBookingSynced`, `clear`, `getBookings` filters (room, user, date window), and all three required edge cases (zero-length inside vs boundary, midnight-spanning booking, UTC-to-local instant preservation).
- **M1-04 (`firestore_service_test.dart`, `database_sync_manager_test.dart`, `ee1700b`, `bf18cdd`):** Verifies `createBookingWithConflictCheck` + `BookingConflictException`, cancelled-booking non-conflict, `syncFromCloud`, offline `createBooking` keeping `pending_up`, `pushPendingChanges` (success + conflict marking `failed`), `updateBookingStatus`, `deleteRoom`, `initialize(enableListeners: false)` idempotency, live listener sync, and offline `deleteBooking` tombstone (`pending_delete`).
- **M1-05 (`auth_view_model_test.dart`, `booking_view_model_test.dart`, `room_list_view_model_test.dart`, `room_map_view_model_test.dart`, `theme_notifier_test.dart`, `69c7924`, `bf18cdd`):** Covers all requested ViewModel and `ThemeNotifier` behaviours, plus `RoomMapViewModel` and `BookingViewModel.updateBooking` paths.
- **M1-06 (`noshow_predictor_test.dart`, `recommendation_service_test.dart`, `analytics_service_test.dart`, `ai_chat_service_test.dart`, `directions_api_service_test.dart`, `4274007`, `bf18cdd`):** Deterministic ML fixtures and empty-history fallbacks; `MockClient` asserts 0 HTTP calls when OpenAI or Google Maps keys are unconfigured; Gemini payload filtering and Maps polyline/HTML-stripping fixtures + error status mapping are tested offline.
- **M1-07 (`login_page_test.dart`, `register_page_test.dart`, `profile_page_test.dart`, `booking_list_page_test.dart`, `new_booking_page_test.dart`, `app_router_test.dart`, `8b9be1b`):** All specified widget tests and router redirects pass without `NotificationService`, Maps, or real Firebase. `RegisterPage` documents the current `Admin Account` switch behaviour prior to M3-02, and skipped pages are explicitly listed in commit `8b9be1b`.
- **M1-08 (`integration_test/app_flow_test.dart`, `tool/coverage_gate.dart`, `test/tool/coverage_gate_test.dart`, `7ad14b6`, `bf18cdd`):** `tool/coverage_gate.dart` implements `docs/API_CONTRACTS.md` §3 (`coverage(<scope>): <pct>% (min <min>)`, exit codes 0/1/2, `--include`/`--exclude`), with unit tests covering all required edge cases. `integration_test/app_flow_test.dart` implements the Splash -> Login -> Register -> Login shell flow with fake providers (**UNVERIFIED** on emulator/device).

---

## 4. Findings (Non-Blocking Notes)

1. **[Low] `test/widget_test.dart` keeps inline `_FakeAuthRepository`:**
   - **Location:** `test/widget_test.dart:42-78` vs `test/helpers/fake_auth_repository.dart:7-135`
   - **Evidence:** M1-01 specified moving the fake out of `widget_test.dart` into helpers and re-exporting it without changing `widget_test.dart`'s behaviour. Instead, `test/helpers/fake_auth_repository.dart` was created independently and `widget_test.dart` was left untouched. All tests pass and `widget_test.dart` behaviour is preserved; no action required unless deduplication is desired later.
2. **[Info] Pre-existing `AiConfig.geminiApiKey` placeholder passes `AiChatService._hasValidKey`:**
   - **Location:** `lib/core/config/ai_config.dart:13-14`, `lib/shared/services/ai/ai_chat_service.dart:175-176`, `test/shared/services/ai/ai_chat_service_test.dart:64-76`
   - **Evidence:** `AiChatService._hasValidKey` checks `key.isNotEmpty && !key.toLowerCase().contains('replace')`, which rejects `REPLACE_WITH_OPENAI_API_KEY` (`ai_chat_service_test.dart:18-37`) but accepts the Gemini default `'YOUR_GEMINI_API_KEY_HERE'`. As a result, `AiChatService(client: client, provider: AiProvider.gemini)` exercises the HTTP payload path via `MockClient` without a real key or network call. Production code was rightly left untouched per QT-8, and this quirk is worth noting in M3/M5 documentation (`SECURITY.md` / limitations).
3. **[Info] Pre-existing `Amenity.fromCloudMap` `updatedAt` cast:**
   - **Location:** `test/core/database/database_sync_manager_test.dart:44-49`
   - **Evidence:** Test comment accurately documents that `Amenity.fromCloudMap` casts `updatedAt` as `DateTime?` (throwing on Firestore `Timestamp`), and works around it in the fake Firestore fixture by omitting `updatedAt`. Production code was rightly left untouched per QT-8.
4. **[Info] `integration_test/app_flow_test.dart` execution is UNVERIFIED:**
   - **Evidence:** `flutter devices` detected only `Linux (desktop)`. No Android emulator/AVD or supported mobile device is present on the host; execution remains `UNVERIFIED` until run on an emulator (e.g., via CI `integration` job in M2-02).

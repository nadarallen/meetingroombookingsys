# Learning guide: Meeting Room Booking System

Notes for explaining this code base in an interview. They describe what the code does, including where it falls short.

## 1. System tour

A Flutter app (Dart 3.13, Flutter 3.47.9) using Provider for dependency wiring, `go_router` for navigation, a Fastify/PostgreSQL HTTP API for the cloud, and `sqflite` for the local cache.

| Area | Where | What it does |
|---|---|---|
| Start-up | `lib/main.dart` | Initialises local notifications (booking reminders are not sent yet), builds services, tries one sync, provides everything |
| Routing | `lib/core/routing/app_router.dart` | Redirects by auth state; keeps non-admins out of `/admin` |
| Data | `lib/core/database/` | `LocalDatabase`, `FirestoreService`, `DatabaseSyncManager`, models |
| Auth | `lib/features/auth/` | Data source, repository, view model, pages |
| Rooms, bookings | `lib/features/rooms/`, `lib/features/bookings/` | View models and pages |
| Admin | `lib/features/admin/` | Dashboard tabs, user management, analytics, a simulated broadcast page |
| Chat, maps | `lib/features/chat/`, `lib/features/maps/` | OpenAI or Gemini chat; directions service |
| Heuristics | `lib/features/ml/services/` | Hand-written scoring rules, not trained models |

The layering is not uniform: auth has a repository interface, while booking view models and some admin pages talk to the sync manager and local database directly. `RecommendationService` is used by the home page; `NoShowPredictor`, `AnalyticsService` and `DirectionsApiService` are tested but not used by any screen.

## 2. Offline-first sync

**Reading.** Screens read from SQLite. Cloud data gets there through `syncFromCloud()` (rooms, amenities, users if you are an admin, bookings) and through snapshot listeners on bookings and rooms.

**Writing a booking** (`DatabaseSyncManager.createBooking`):

1. Check for an overlap in the local database. If there is one, throw `BookingConflictException`.
2. Save locally with `syncStatus = pending_up`.
3. Run `createBookingWithConflictCheck` against Firestore.
4. The server copy is written with status `confirmed`, and on success the local row becomes `confirmed` and `synced`. On a conflict mark it `failed`. On a `FirebaseException` leave it `pending` and rethrow.

**The pending queue** is not a separate table. It is every booking whose `sync_status` is not `synced`. `pushPendingChanges()` walks it at app start: queued deletes first (sent as deletes, then purged), then the rest. A download never overwrites a queued delete or edit, except that a cloud cancellation beats a queued edit, so a cancelled booking is not revived.

**Conflict detection.** Two intervals overlap when `existing.start < new.end` and `existing.end > new.start`, for the same room, ignoring cancelled bookings and the booking itself. Back-to-back meetings do not conflict.

**Limits (be ready to say these):**

- Fixed: `Booking.fromCloudMap` and `AppUser.fromCloudMap` once ignored Firestore `Timestamp` values, so a booking read from the cloud got the current time as its start and end. They now convert with `toDate()`, and a test writes a booking to Firestore, reads it back and checks both times.
- Schema v6 adds an explicit outbox (`pendingOp`, attempt count, last error) and pushes before pulling, one row at a time, with retries on sign-in, app resume, and a backoff timer. Logout clears local data.
- Double booking is blocked by the rules: each room has one document per day listing its taken slots, and a booking is accepted only if that document changes with it (`docs/decisions/0002-slot-lock-integrity.md`). Tested on the emulator, not on a live project.
- Room writes swallow cloud errors and are not queued.

## 2a. Check-in, confirmation modes, and queued changes

- **Confirmation modes** are stored in `settings/app` and chosen in admin settings: `auto_confirm_checkin` (default), `admin_approval`, and `auto_confirm`.
- **Check-in** is available inside the check-in window for confirmed bookings; missed check-ins are reconciled to `noShow` and release their slots, while past confirmed bookings become `completed`.
- **Queued changes** are stored in the SQLite v6 outbox (`create`, `update`, `status`, `delete`) and pushed before pulling so offline edits and cancellations sync when connectivity returns.

## 3. Firebase security model

**Why a public API key is fine.** The key in `google-services.json` identifies the project; it does not authorise data access. Anyone can extract it from an APK. Authentication says who the caller is, and Security Rules decide what that caller may do. The key should still be restricted in Google Cloud (package name, SHA-1, only the APIs in use) to limit abuse.

**Rules versus client checks.** The router redirect and hidden buttons are only user experience. A modified client, or a plain REST call, skips them. `firestore.rules` is the real boundary.

**F2: what I found and fixed.** Registration had an "Admin Account" switch that wrote `role: 'admin'`. The `users/{uid}` rule let people write their own document, rooms and notifications accepted writes from any signed-in user, any booking could be overwritten, and `/admin` had no guard. So anyone could sign up and become an administrator. The fix:

- New user documents must have `role == 'member'` and only listed fields.
- Users cannot change their own role; admins are set in the Firebase console.
- Rooms, amenities and notification creation are admin only (a recipient may still mark a notification read).
- Booking update and delete need the owner or an admin, `userId` cannot be reassigned, and start must be before end.
- The switch was removed and `/admin` guarded.
- Emulator tests cover allowed and denied cases.

Two caveats: the fix is live only after `firebase deploy --only firestore:rules`, and admin accounts created under the old rules keep their role, so they must be audited.

**What the rules do not do.** They cannot run a query, so they cannot reject overlapping bookings. Any signed-in user can read all bookings.

## 4. Test strategy

| Layer | Tooling | Why |
|---|---|---|
| Models, validators, heuristics | plain `flutter test` | Pure logic |
| Local database | in-memory SQLite through `sqflite_common_ffi` (`LocalDatabase.forTesting`) | Real SQL, no device |
| Firestore service and sync | `fake_cloud_firestore` | Fast, no network |
| Auth | `FakeAuthRepository`, `firebase_auth_mocks` where needed | Deterministic states |
| HTTP services | `MockClient` from `package:http/testing.dart` | No real AI or maps calls |
| Pages | widget tests with fakes through `MultiProvider` | Behaviour without Firebase |
| Rules | `@firebase/rules-unit-testing` on the emulator, project `demo-mrbs` | Only the emulator evaluates the real rules |
| App flow | `integration_test/app_flow_test.dart` | Manual CI job |

**Fakes versus the emulator.** Fakes are fast and need no Java or Node, but they imitate Firestore: they do not enforce these rules, indexes or real transaction contention. So anything about permissions goes to the emulator. Coverage shows which lines ran, not whether the assertions were meaningful; the timestamp defect above (now fixed) survived an 81% core-logic figure because no test checked the times after a cloud read.

## 5. CI and signing

- CI (`.github/workflows/ci.yml`) scans for secrets, checks format, analyses, tests with two coverage gates, checks that no AI or Maps key is passed to the build, builds the APK and runs rules tests. Actions are pinned by commit SHA, because a tag can be moved.
- The release workflow runs on `v*` tags. A verify job repeats the checks; the release job uses the `release` environment (which can require approval), decodes the keystore into the runner's temporary directory, builds, deletes the keystore, checks the signing certificate and publishes the APK with its `.sha256`.
- **Why the keystore is in secrets.** Whoever holds it can sign an update that Android accepts as genuine. It must never be in git, where history keeps it. Losing it means users have to uninstall before upgrading.
- **What a checksum proves.** That the file you have matches the one the checksum was made from: no corruption or swap of one file only. It does not prove authorship, because someone who can replace the APK on the release page can replace the checksum too. The signing certificate fingerprint, compared with a value you already trust, is the authorship check.

## 6. A 30-minute code reading path

| Minutes | Read | Look for |
|---|---|---|
| 0-4 | `lib/main.dart`, `app_router.dart` | Wiring and redirects |
| 4-9 | `models/booking.dart` | Local and cloud mappings; see how cloud `Timestamp` values are converted |
| 9-15 | `database_sync_manager.dart` | Write order and failure paths |
| 15-19 | `local_database.dart`, `firestore_service.dart` | Migrations, overlap queries |
| 19-23 | `booking_view_model.dart`, `auth_view_model.dart` | Loading and error state |
| 23-27 | `firestore.rules`, `firestore-tests/test/` | The security boundary |
| 27-30 | `.github/workflows/`, `tool/` | Gates and release checks |

## 7. Questions and answers

1. **Why Provider?** It was enough for a few view models and services, with `ChangeNotifier` and constructor injection that tests can replace.
2. **What does the view model add?** It holds loading and error state and keeps widgets away from storage details, so it can be tested without a UI.
3. **Why keep SQLite when Firestore has its own cache?** It gives SQL queries, explicit sync status and control over the schema. The cost is that I own the sync bugs; Firestore's built-in persistence would have avoided several.
4. **What makes it "offline-first"?** Screens read locally and a booking is saved locally before the cloud write. The retry side is weak: only at app start.
5. **How is a double booking prevented?** A local check, then a cloud check. Neither is a guarantee, because the cloud query is not part of the transaction.
6. **How would you guarantee it?** Deterministic slot documents per room and time created in one transaction, or a Cloud Function that owns booking writes.
7. **What happens to a rejected booking?** It is kept locally as `failed` and the view model shows the conflict message.
8. **How are schema changes handled?** A version number (5) and ordered migrations in `_onUpgrade`; version 5 adds indexes.
9. **Why UTC in the cloud?** So devices in different time zones agree on the instant; display converts to local time.
10. **What was the Timestamp bug?** Firestore returns `Timestamp`, but the parser expected `DateTime`, `int` or a date string and fell back to `DateTime.now()`. The silent fallback hid a type error. The fix converts `Timestamp` with `toDate()`, and a read-back test checks the times.
11. **How does routing react to sign-out?** `GoRouter` takes the auth view model as `refreshListenable` and re-runs the redirect.
12. **Is the admin route guard security?** No. It is user experience; the rules enforce access.
13. **Why is a committed Firebase key acceptable?** It is a client identifier. Rules and key restrictions control access.
14. **Then what must never be committed?** Keystores, service-account JSON and AI provider keys.
15. **Why not ship the AI key with `--dart-define`?** The value is compiled into the APK and can be extracted. A real product would call the AI through a server that holds the key.
16. **How do admins get created?** By setting `role: 'admin'` in the Firebase console or via the admin Users tab (which updates `users/{uid}.role` with a last-admin guard).
17. **Why both fakes and an emulator?** Speed for logic, fidelity for rules.
18. **What do the coverage gates mean?** At least 70% on core logic and 30% overall (81.0% and 44.9% on 2026-12-23). Large UI pages are lightly tested.
19. **Why pin actions by SHA?** A compromised or moved tag cannot change what runs.
20. **How does the release avoid a debug-signed APK?** The build falls back to debug signing without the `MRBS_*` variables, so the workflow fails on missing secrets and compares the APK certificate with the expected SHA-256.
21. **Why must users uninstall an older debug build?** Android only upgrades an app signed with the same certificate.
22. **Is the ML really machine learning?** No. They are weighted rules over booking history.
23. **Does the admin broadcast work?** No. It waits, logs and reports success without sending to other devices. Real delivery needs a trusted server with FCM.
24. **What would you fix first?** Atomic conflict detection, then retrying the queue when connectivity returns.

## 8. What I'd do next

- **Fix the known defects** listed in the README, each with a failing test first.
- **Custom claims through Cloud Functions** for roles: rules could read the token instead of fetching the user document. It needs the Blaze plan and a token refresh after a role change.
- **App Check** to make calls from other clients harder. Play Integrity assumes Play distribution, so sideloaded builds need thought. It complements rules and does not replace them.
- **Riverpod migration.** It gives compile-time safety and easier overrides, but means rewriting working wiring and tests. I would do it only if state sharing became a real problem.
- **Pagination** and date filters: the app currently reads whole collections, which costs reads as data grows.


## M7 Notes (Own Backend)

- Replaced Firebase Auth, Cloud Firestore, Firebase Storage, and FCM with a Fastify 5 + PostgreSQL 17 backend (`server/`) and local SQLite outbox.
- Limitations: no email delivery, no push notifications, no realtime updates, not deployed, refresh token in app-private storage, existing Firebase accounts/bookings are not migrated, not tested on a physical phone.

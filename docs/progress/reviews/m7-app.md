# Independent Review: App Move (M7-06 to M7-08 + Sync Fix)

**Verdict:** PASS WITH FIXES

## Findings

### 1. [blocker] `RemoteApi.upsertAmenity` sends unknown field `metadata`
- **Where:** `lib/core/network/remote_api.dart:80-83`, `lib/core/database/models/amenity.dart:64-72`, `server/src/amenities/schemas.ts:12-23`
- **How it goes wrong:** `Amenity.toCloudMap()` includes `'metadata': metadata`. `RemoteApi.upsertAmenity` only strips `'updatedAt'` and `'id'`, leaving `'metadata'` in the JSON body. `PutAmenityBodySchema` sets `additionalProperties: false` and only allows `name`, `description`, and `icon`, so every `PUT /v1/amenities/{id}` request is rejected by the server with `400 invalid_request`.
- **Smallest fix:** Add `..remove('metadata')` in `RemoteApi.upsertAmenity` (or remove `'metadata'` from `Amenity.toCloudMap()`).

### 2. [minor] `dart analyze` reports 22 `info` diagnostics
- **Where:** `lib/core/database/local_database.dart:6`, `lib/core/routing/app_router.dart:15,17`, `lib/features/admin/presentation/pages/admin_dashboard_page.dart:953`, `lib/features/bookings/presentation/viewmodels/booking_view_model.dart:5`, `lib/features/chat/presentation/pages/chat_page.dart:172`, `lib/features/maps/services/directions_api_service.dart:3,4`, `lib/features/rooms/presentation/pages/room_list_page.dart:1,8,20,262,902,906,907`, `lib/features/rooms/presentation/viewmodels/room_list_view_model.dart:2`, `lib/main.dart:10,20`, `test/features/admin/pages/admin_dashboard_page_test.dart:7`, `test/features/sync_screens_test.dart:8,18`, `test/helpers/pump_app.dart:5`
- **How it goes wrong:** No errors or warnings, but `unnecessary_import`, `directives_ordering`, `deprecated_member_use`, and `use_build_context_synchronously` infos remain.
- **Smallest fix:** Clean up the `unnecessary_import` and `directives_ordering` infos when touching those files.

## Verified Areas
- **HTTP contract & auth (`lib/core/network/api_client.dart`, `session_store.dart`, `auth_repository_impl.dart`):**
  - Concurrent token refreshes are coalesced via `_refreshFuture` (`api_client.dart:212-216`).
  - Logout or account switch during an in-flight refresh is guarded by `_sessionStore.refreshToken != refreshToken` (`api_client.dart:301,320`).
  - Temporary errors (`statusCode == 0`, `429`, `>= 500`) during refresh or `refreshUser()` do not clear the session (`api_client.dart:326-331`, `auth_repository_impl.dart:74-77`).
  - `ApiConfig.isValidConfig` enforces `https` and a non-empty host in release mode (`lib/core/config/api_config.dart:33-48`), and `AndroidManifest.xml` sets `android:allowBackup="false"` with `INTERNET` and `POST_NOTIFICATIONS` permissions only.
  - No Firebase/Firestore leftovers in `lib/`, `test/`, or `pubspec.yaml`, and no tokens/passwords in `debugPrint` calls.
- **Offline outbox & sync (`lib/core/database/sync_coordinator.dart`, `database_sync_manager.dart`):**
  - `SyncCoordinator.triggerSync` coalesces concurrent syncs (`_inFlight`) and supports `rerunIfInFlight` on sign-in.
  - `DatabaseSyncManager` serializes `_applyRemoteBookings` via `_applyQueue`, checks `_sessionId` and `updatedAt` before every local write, and clears all local tables on logout (`clearLocalData()`).
- **Checks run:**
  - `dart analyze --no-fatal-warnings lib test tool`: 0 errors, 0 warnings, 22 infos.
  - `dart .../apptest.dart`: all 278 tests passed.

## Unverified
- `git log` / `git diff` since `d6b953e`: blocked in sandbox because `.git` points outside the worktree.
- Live end-to-end requests against the running Node/PostgreSQL server and Android release APK build (`flutter build apk --release`).

## Fixed after the review
- **A (Amenities / explicit request bodies):** `RemoteApi` now builds request bodies for rooms, amenities, settings, and users from explicit schema-allowed fields; `FakeApi` rejects unknown fields with `400 invalid_request`.
- **B (Queued deletes on pull):** `DatabaseSyncManager` reads all local bookings including `pending_delete` via `LocalDatabase.getAllBookingsForSync()` during `syncFromCloud` and `_mergeRemoteBookings` so a pull cannot resurrect a queued delete.
- **C (Room editing):** `RoomListViewModel.updateRoom` starts from the stored room, preserving `amenityIds` and `isActive` while allowing `description`, `imageUrl`, `latitude`, and `longitude` to be cleared.
- **D (Photo URLs):** `RemoteApi.upsertRoom` converts API-hosted `/v1/images/...` URLs back to `/v1/images/...` while keeping external `https://` URLs, and `createRoom`/`updateRoom` only update the local row after `PUT /rooms/{id}/image`.
- **E (Photo upload retry & sniffing):** `createRoom` reuses the created room ID on retry after a failed photo upload, `StorageService` detects JPEG/PNG/WebP by magic bytes (converting other formats to JPEG), and whole-room `debugPrint` calls were removed.

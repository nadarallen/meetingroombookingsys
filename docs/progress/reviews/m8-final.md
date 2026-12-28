# Final Independent Review (M8)

**Verdict:** PASS WITH FIXES

## Findings

### Minor

1. **Recommendation service uses phone local hour instead of site time**
   - **Location:** `lib/features/ml/services/recommendation_service.dart:62,91`
   - **What goes wrong:** `DateTime.now().hour` and `booking.startTime.hour` read the phone's local time zone rather than the site's configured time zone, so time-of-day matching skews when a user's phone is in a different zone from the site.
   - **Smallest fix:** Pass `AppSettings` (and an optional `DateTime now`) into `scoreRoom` / `_extractPreferredHours` and use `toSiteWallTime(..., settings).hour`.
   - **Status:** Fixed in `recommendation_service.dart`, `noshow_predictor.dart`, and `analytics_service.dart` with site-time unit tests.

2. **Broadcast notification scheduler uses phone local time**
   - **Location:** `lib/features/admin/presentation/pages/broadcast_notification_page.dart:378-396`
   - **What goes wrong:** `_selectScheduledTime` and `_formatDateTime` use `DateTime.now()`, `TimeOfDay.fromDateTime`, and `DateTime(date.year, date.month, date.day, time.hour, time.minute)` in the phone's local zone instead of site time.
   - **Smallest fix:** Convert with `toSiteWallTime` / `fromSiteWallTime` using `DatabaseSyncManager.appSettings`.
   - **Status:** Fixed in `broadcast_notification_page.dart` with site-time formatting test (note: `_scheduledTime` is not yet persisted/sent by `_sendBroadcast`).

3. **Unmounted `setState` risk in room edit dialog**
   - **Location:** `lib/features/rooms/presentation/pages/room_list_page.dart:765-777`
   - **What goes wrong:** After `await vm.updateRoom(...)`, the handler checks `if (!context.mounted) return;` rather than `if (!mounted) return;` before calling `setState`.
   - **Smallest fix:** Guard with `if (!mounted) return;` before `setState` and `Navigator.of(context)` / `ScaffoldMessenger.of(context)`.
   - **Status:** Fixed in `room_list_page.dart` (`_EditRoomDialogState`).

4. **Compact FAB still overlaps `Book` button at 200% text scale**
   - **Location:** `docs/media/home-large-text.png`, `lib/features/home/presentation/pages/home_page.dart`
   - **What goes wrong:** The icon-only `+` FAB at 200% text scale still sits over the `Book` button of the second room (`Focus Room`) at the initial scroll position.
   - **Smallest fix:** Add extra bottom padding to the Home scroll view so items can scroll clear of the FAB.
   - **Status:** Fixed in `home_page.dart` (`96 + MediaQuery.paddingOf(context).bottom`) with a 200% text scale scroll-clearance widget test.

## Verified Areas

- **Fixes from `m7-app.md` & `m8-ui.md`:** `confirmAndSignOut` is shared between `HomePage` and `ProfilePage`; `AdminRoomsTab._getRoomStats` uses `toSiteWallTime`; `docs/media/rooms.png`, `docs/media/room.png`, and `docs/media/room-tablet.png` render real sample data with no error states.
- **README & `docs/progress/TASKS.md`:** Accurately describe the Fastify 5 / PostgreSQL 17 backend, SQLite outbox, and M7/M8 status.
- **Checks run:**
  - `dart analyze --no-fatal-warnings lib test tool`: 0 errors, 0 warnings (32 infos).
  - `dart apptest.dart`: 331 tests passed.
  - `server/node_modules/@typescript/typescript-linux-x64/lib/tsc -p server --noEmit`: 0 errors.

## Unverified

- `git log --oneline 41fa605..HEAD` and `git diff 41fa605..HEAD`: blocked in sandbox because `.git` points outside the worktree.
- `server/node_modules/@biomejs/cli-linux-x64/biome check server`: exited 1 due to nested root `biome.json` configuration in `server/`.
- Live end-to-end requests against Node/PostgreSQL and Android release APK build (`flutter build apk --release`).

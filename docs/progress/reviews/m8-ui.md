**Verdict:** PASS WITH FIXES

## Findings

### Major

1. **Unsent bookings silently lost on sign-out from Home**
   - **Location:** `lib/features/home/presentation/pages/home_page.dart:454-456`
   - **What goes wrong:** Selecting Sign out from the Home menu calls `await auth.logout();` directly without checking `LocalDatabase.getPendingBookings()`. Unlike `lib/features/auth/presentation/pages/profile_page.dart:305-327`, which warns the user with an `AlertDialog` when unsent bookings exist, signing out from Home immediately wipes local pending bookings.
   - **Smallest fix:** Extract the pending-bookings check and confirmation dialog into a shared helper (or call the same guard in `_HomeMenu.logout`) before calling `auth.logout()`.

2. **Documented screenshots for Rooms and Room detail show error states**
   - **Location:** `docs/media/rooms.png`, `docs/media/room.png`, `docs/media/room-tablet.png`
   - **What goes wrong:** `rooms.png` renders `"Failed to fetch rooms"` with a Retry button, and `room.png` / `room-tablet.png` render `"Could not load room details."` with a Retry button instead of the actual rooms list, day bars, and room detail layout.
   - **Smallest fix:** Fix the fixture/mock setup in `tool/readme_screenshots_test.dart` so rooms and room details load successfully, then regenerate `docs/media/rooms.png`, `docs/media/room.png`, and `docs/media/room-tablet.png`.

### Minor

3. **FAB overlaps room `Book` button at 200% text scale**
   - **Location:** `docs/media/home-large-text.png`, `lib/features/home/presentation/pages/home_page.dart`
   - **What goes wrong:** At 200% text scale, the extended `+ New booking` floating action button sits directly over the `Book` button of the second room (`Huddle`) at the initial scroll position.
   - **Smallest fix:** Add extra bottom padding to the scrollable list on Home so the user can scroll items clear of the FAB, or use a compact icon-only FAB when `MediaQuery.textScalerOf(context).scale(1.0) > 1.3`.

## Checks & Unverified

- `dart analyze --no-fatal-warnings lib test tool`: 0 errors, 0 warnings (27 info).
- `dart apptest.dart`: 314 tests passed.
- **UNVERIFIED:** `git log` / `git diff` for M8-01..M8-05 commits could not be run in the sandbox (`.git` points outside the sandbox).
- **UNVERIFIED:** Manual TalkBack / screen-reader traversal and live-device contrast inspection.

## Fixed after the review

- **A (coordinator):** Rooms pages and Home now use `DatabaseSyncManager.appSettings` and listen to `appSettingsListenable`, pass `bookingHorizonDays` to `DaySchedule.horizonDays`, and persist `AppSettings` in `SharedPreferences` across offline restarts.
- **B (coordinator):** Added `lib/core/utils/site_time.dart` and used it in availability, schedule slots, `DayBar`, `HomePage`, `RoomDetailPage`, `AdminOverviewTab`, `AdminBookingsTab`, `AdminAnalyticsPage`, `BookingForm`, and `BookingListPage`.
- **C (coordinator):** The sync holds all bookings up to the horizon; until a first sync has ended, `RoomDetailPage` shows `Connect to see this day` with `Retry` instead of empty free slots; removed unused `isOffline` parameter.
- **D (coordinator):** `HomePage`, `RoomDetailPage`, and `AdminOverviewTab` now use `SyncRefreshMixin` for sync-on-open, reload-on-sync, and pull-to-refresh; Home's timer only updates `now` and shows loading before the first sync finishes.
- **E (review):** Extracted `confirmAndSignOut` in `lib/features/auth/presentation/widgets/sign_out_helper.dart` and used it in both `HomePage` and `ProfilePage`.
- **F (coordinator):** `RoomDetailPage` and `RoomFilterChips` now resolve amenity names from the local `amenities` table and omit unknown ids.
- **G (coordinator):** `HomePage` now shows room location in the second line and only shows `"You book this room often"` when the user has booked the room at least 3 times.
- **Finding 2 (M8-05):** `tool/readme_screenshots_test.dart` now uses `testWidgetLocalDatabase()` seeded with sample data and `_fixedNow` for Home, Rooms, Room detail, two-pane tablet Rooms, and Admin dashboard, asserting no error text or spinner before capture.
- **Finding 3 (M8-05):** `HomePage` now uses a compact icon-only `FloatingActionButton` with tooltip and semantic label `"New booking"` when `MediaQuery.textScalerOf(context).scale(1.0) > 1.3`.
- **Site time (rooms list):** `RoomListTile` now builds `dayStart` and `dayEnd` with `startOfSiteDay`.
- **Site time (admin rooms):** `AdminRoomsTab._getRoomStats` now uses `toSiteWallTime(booking.startTime, settings).hour` and `wallNow.day`.
- **Site time (check-in):** `CheckInControl` now formats "Check-in opens at" with `formatTime(..., settings: settings)`.
- **Rooms list layout:** `RoomListTile` now right-aligns its status text and `RoomListPage` left-aligns `RoomFilterChips`.

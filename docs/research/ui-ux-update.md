# UI/UX update: audit and build plan (Android)

_2026-12-23 · branch t3/mrbs-m4-m5 · plan only; nothing in `lib/` or `test/` changed._

## Evidence

- Throwaway widget test `build/ux_shots/shots_test.dart` (gitignored) rendered 9 screens at 360x800 dp in light, dark and 200% text with long names (27 runs). Images: `build/ux_shots/out/<screen>_{light,dark,x2}.png`.
- It also ran Flutter's tap-target, label and contrast guidelines (light and dark).
- Thick black borders on cards and buttons in the images are the test renderer's shadow placeholder, not app styling.
- Not rendered: register, chat, map, splash, analytics, user management, dialogs, keyboard open, landscape, tablet. Those findings come from code. No device or TalkBack run.
- The contrast guideline reported no failures, but the ratios below (computed from the hex values against approximate M3 surfaces) fail. Treat the computed values as the evidence.

impeccable native audit score (judgement): accessibility 1, performance 3, theming 1, platform conformance 2, adaptivity 1 = **8/20 (poor)**. It reads as native Material, but with a swipe carousel as navigation and several dead controls.

## 1. Findings

### P0: blocks a task, loses trust or breaks layout

| # | Screen | Finding | Evidence |
|---|---|---|---|
| F1 | My bookings | Shows **every user's** bookings, with Edit and Cancel on them. Rules reject those writes, but the local copy has already changed. | `booking_view_model.load`, `updateBookingStatus`, `firestore.rules` (code) |
| F2 | New/edit booking | Room dropdown overflows with a long name (283 to 864 px). Selection is unreadable. | `new_booking_*.png`, `edit_booking_*.png` |
| F3 | New/edit booking | Network failure saves the booking locally as pending but says "Unable to create booking". A retry then conflicts with the user's own pending copy. No saving state, so double taps are possible. | `createBooking` in view model and sync manager (code, unverified at runtime) |
| F4 | Home | Primary actions sit behind an unlabelled 3-page swipe carousel. "New booking" is on page 2. Page dots are 8 to 24 x 8 dp with no label (guideline fail). | `home_*` runs |
| F5 | Home (admin) | User Management, System Settings and Analytics go to missing routes. | `app_router.dart` |
| F6 | Rooms | Card tap, Filter, Get directions and Book room do nothing. "Available" is hard-coded on every room. No path from a room to a booking. | `room_list_page.dart` TODOs |
| F7 | Login | Column does not scroll: keyboard or large text will overflow (inferred; 0.3 px overflow already at 200%). | `login_page.dart` |

### P1: major accessibility, state or hierarchy problems

| # | Screen | Finding |
|---|---|---|
| F8 | Bookings | 200% text: row overflows 38 to 43 px; a long title becomes a tall one-word column and the FAB covers content (`bookings_x2.png`). |
| F9 | Rooms | 200% text: name breaks mid-word, location collapses to "F..." (`rooms_admin_x2.png`). "1 people". Overflow menu is 40x40 dp (guideline fail). |
| F10 | Admin overview | Metric **values are clipped even at 100% text**, unreadable at 200% (`admin_light.png`, `admin_x2.png`). |
| F11 | Admin | "View Analytics" and "Send Broadcast" only show "Navigate to tab N". `BroadcastNotificationPage` is unreachable. Bookings and Settings tabs are "coming soon". "Pending Approvals" is always 0. |
| F12 | All | Contrast: `grey[600]` text 4.39:1 light, 4.02:1 dark; orange status text 2.05:1; green 2.65:1; white on orange 2.16:1, on green 2.78:1; inactive dot 1.26:1. |
| F13 | All | Hard-coded `Colors.*` in place of scheme roles (action cards, `blue[50]` recommendation card under dark theme, status chips, errors in `Colors.red`). |
| F14 | Bookings | Status shows internal text ("PENDING UP"; edit screen "Sync: PENDING_UP"). Failed sync has no explanation or action. |
| F15 | Bookings | Dates read `2026-12-24 09:00`; end has no date even across days; "1h 0m". Past, upcoming and cancelled are mixed. `?filter=upcoming` and `history` are ignored. |
| F16 | Booking form | Two dialogs per time field (four to set a range), past start allowed, errors only as snackbars. Time fields are a `ListTile` inside `InputDecorator`; TalkBack will probably not read label and value together (unverified). |
| F17 | Edit booking | "Delete" only cancels, then says "cancelled". Cancelled bookings stay editable and saving makes them pending again. "Cancel" button (leave form) is ambiguous next to cancel-booking. |
| F18 | Rooms | "Clear Database" and "Add Sample Rooms" are admin menu items in the release UI. Load error page has no app bar (no way back except system Back). |
| F19 | Login/register | Errors show twice (snackbar and red text, unverified); no show-password toggle, `textInputAction` or live-region announcement. |

### P2 and P3: polish

- Empty states are bare sentences with no action (bookings, new booking with no rooms). Errors expose `$e` in admin pages and rooms.
- Splash uses `FlutterLogo` (an existing test expects it) and shows "Loading completed".
- Chat: send button has no label; `surfaceVariant` is deprecated. Map: icon FABs have no tooltip; booked and free markers differ by colour alone.
- Theme toggle cannot return to "system". No NavigationBar, rail or tablet layout; lists stretch full width.
- Analytics lists raw `roomId` and `userId` (code).
- Loading is a lone spinner everywhere. Home recommendation badge shows an unexplained number in red/orange/green.

### Worst case (break-ui): what held up
Profile (long name, 200%), admin tab bar (scrolls), home action cards (wrap), app bar titles (ellipsis). The break-ui dev toggle was not built; the worst-case fixture lives in the throwaway test (read-only brief). Not tried: RTL, emoji names, 1,000 rows (lists already use builders).

## 2. Functional gaps that touch the UI

| Gap | Recommended handling | Needs decision? |
|---|---|---|
| `/admin/users`, `/admin/settings`, `/admin/analytics` have no routes | Home gets one "Admin dashboard" entry; users and analytics are already tabs there. Do not add routes. Remove the Settings and Bookings placeholder tabs; point the Broadcast button at the existing page. | Yes, light: broadcast is simulated (DOC-2). Default: show it, labelled "Simulated, stays on this device". |
| "Make Admin" writes `isAdmin`, which grants nothing (rules and router read `role`) | Remove the menu item and the "Admin" chip/filters based on `isAdmin`; show `role` and the note "Change roles in the Firebase console". Broadcast "Admins only" should count `role == 'admin'`. | Yes if in-app role editing is wanted (rules allow an admin to do it, but it is a privilege feature: security review). Default: remove. |
| Nothing sets a booking to `confirmed` | Do not invent approval. Display `pending` synced bookings as "Booked" (they do block the slot). Remove "Pending Approvals". Analytics/recommendations stay empty; say so in their empty states. | **Yes**: (a) no approval, label "Booked" (default), (b) auto-confirm on create (data change), (c) admin approval flow (out of budget). |
| Sync overwrite, non-atomic double booking, retry only at start | Not UI-fixable. Show "Waiting to sync" honestly; do not promise a retry time (say "will be sent next time the app starts"). | No |

**Also decide:** should admins see all bookings in "My bookings"? Default: own only for everyone (a later admin Bookings tab can show all).

**Process conflict:** `AGENTS.md` scopes the current pass to tests, CI and docs, with `lib/` changes only where a task names them. These tasks need to be added to the implementation plan first. README "Known defects" must be revisited after P0/P1 (README is prepend-only).

## 3. Design direction

Subject: finding a free room quickly on a phone at work. Keep the existing identity (indigo seed `0xFF4F46E5`, system light/dark, centred app bar). One distinctive element: the **time block**. Each booking row leads with a large start time and a small day, so the list scans like a day's agenda. Everything else stays quiet Material 3.

- **Colour:** `ColorScheme.fromSeed` for both themes, roles only. No dynamic colour (needs a new package). Add `ThemeExtension AppStatusColors`:

| Status | Light bg / text | Dark bg / text | Icon + label |
|---|---|---|---|
| Booked / confirmed | `#D7F0DC` / `#0B4A1E` (8.6:1) | `#14532D` / `#BDEBC8` (6.9:1) | check, "Booked" or "Confirmed" |
| Waiting to sync | `#FFE2B3` / `#5C3A00` (8.2:1) | `#5A3D00` / `#FFDDAA` (7.7:1) | cloud_upload |
| Failed | `errorContainer` / `onErrorContainer` | same roles | error_outline, "Not booked" |
| Cancelled | `surfaceContainerHighest` / `onSurfaceVariant` | same roles | block |

- **Type:** Roboto, M3 roles only. Screen section `titleMedium`; row title `titleMedium`; time block `headlineSmall` with tabular figures; meta `bodyMedium` in `onSurfaceVariant`. No inline `fontSize`.
- **Spacing:** 4, 8, 12, 16, 24, 32 as `AppSpacing` constants. Screen padding 16; content max width 600, centred.
- **Shape:** inputs and buttons 12; cards 12, outlined or `surfaceContainerLow`, elevation 0; chips 8.
- **Components (theme them once):** filled-style `elevatedButtonTheme` (keeps `ElevatedButton` finders in tests), `inputDecorationTheme` outlined, `cardTheme`, floating `snackBarTheme`, `minimumSize: Size(48, 48)` on buttons and icon buttons.
- **Motion (animate / emil gate):** these are daily-use screens, so keep default Material transitions, ink and sheet motion. No entrance, stagger or press-scale animation. Nothing is added; removing the carousel removes the 300 ms dot animation.
- **Copy:** sentence case, one name per action: "Create booking" button text stays `Create Booking` to keep the existing test; "Cancel booking" and "Booking cancelled".

## 4. Build plan

Sized to the 4 to 6 hour budget (estimate, unverified): P0 first, P1 next, P2 only if time remains. No new packages (`intl` is already a dependency). Order: T1 first; T2 to T5 are then independent except that T5 needs T2's `roomId` parameter.

**Do not break existing tests.** Keep: `Welcome, <name>` title; `ElevatedButton` for Sign In, Create Account, Create Booking; field labels (Email, Password, Full name, Employee ID, Department, Title); two `Icons.calendar_today` fields (start, end) with picker flow; snackbar `End time must be after start time.`; text `No bookings yet.`; `FlutterLogo`; `Member`/`Admin` on profile; `Admin Dashboard` title.

### P0

**T1. Theme and shared states**
- Files: `lib/core/theme/app_theme.dart`, new `app_tokens.dart`; `lib/shared/widgets/app_error.dart`; new `empty_state.dart`, `status_badge.dart`, `lib/core/utils/formatters.dart`.
- Accept: light and dark share one builder; `AppStatusColors` present in both; `AppError` is scrollable with icon, message, Retry; `EmptyState(icon, title, body, action)`; formatters give "Thu, 24 Dec", local time format, "1 h", "1 h 30 min", "1 person".
- Tests: `test/core/utils/formatters_test.dart`; `test/shared/widgets/states_test.dart` (both themes pass `textContrastGuideline`, `androidTapTargetGuideline`; 200% no exception).

**T2. Booking form (new and edit share one widget)**
- Files: `bookings/presentation/pages/new_booking_page.dart`, `edit_booking_page.dart`, new `bookings/presentation/widgets/booking_form.dart`, `booking_view_model.dart`, `app_router.dart` (`?roomId=`).
- Accept: dropdown `isExpanded` with ellipsis, capacity on a second line or helper text; duration chips (30 min, 1 h, 2 h) set End from Start; time fields are one tappable, labelled control; past start and end-before-start show inline as well as the existing snackbar; button disabled with spinner while saving; a network failure after the local save says "Saved on this phone. It will be sent next time the app starts." and closes (catch `FirebaseException` separately; `permission-denied` is a real failure, not "saved"); conflict message names the room and stays on the form; edit shows the shared badge, no "Sync:" line; one "Cancel booking" action with "Keep booking" / "Cancel booking" dialog; no leave-form "Cancel" button; cancelled bookings are read-only.
- Tests: long room name at 360 dp and 200% throws nothing; double tap calls sync once; `FirebaseException(unavailable)` shows the saved message; `?roomId` preselects; cancelled booking has no Save.

**T3. My bookings**
- Files: `booking_list_page.dart`, `booking_view_model.dart`.
- Accept: when a user id exists, only that user's bookings (keep unfiltered when null so the existing sort test holds; the router never shows this page signed out); sections "Upcoming" (ascending) and "Past" (ascending, includes cancelled), `?filter=upcoming|history` shows one section (`app_router.dart`); rows use the time block and `StatusBadge`; layout stacks at large text; no overflow menu on past or cancelled rows; list bottom padding 88 for the FAB; empty state keeps `No bookings yet.` and adds a New booking button; pull to refresh.
- Tests: other users' bookings hidden; filter; 200% with a 90-character title; existing sort test still passes; its 2026-06-15 fixtures fall in Past, so sort ascending in both sections.

**T4. Home**
- Files: `home_page.dart`.
- Accept: one scrolling list, no `PageView`; primary "New booking" button, then Rooms, My bookings, Map, AI concierge, Profile; admins get one "Admin dashboard" row; recommendations below, no score circle, scheme colours, tap opens `/bookings/new?roomId=`; subtitles use `onSurfaceVariant`.
- Tests: member sees New booking and no admin row; admin row opens `/admin`; no `PageView`; tap-target and labelled guidelines pass; 200% no exception.

**T5. Rooms list and login scroll**
- Files: `room_list_page.dart`, `login_page.dart`.
- Accept: remove Filter icon and "Available" chip; card "Book" text button opens `/bookings/new?roomId=`; directions button launches the maps URL as `room_map_page` does, or is removed; name and facts wrap (no `Expanded` row for capacity and location; use `Wrap`); thumbnail hidden or 56 dp at large text; "1 person"; overflow menu 48 dp with tooltip; "Clear Database" and "Add Sample Rooms" only when `kDebugMode`; empty-search state says no match and offers Clear; admin-only copy "Add some rooms" hidden for members; error state has an app bar. Login is wrapped in `SingleChildScrollView`.
- Tests: new `room_list_page_test.dart` (Book navigates with id, no "Available", 200% long name, member empty state); login at 360x480 throws nothing.

### P1

**T6. Admin truthfulness**
- Files: `admin_dashboard_page.dart`, `user_management_page.dart`, `broadcast_notification_page.dart`.
- Accept: metric cards size to content (`Wrap`/no fixed aspect ratio), value fully visible at 200%; Pending Approvals removed; quick actions use `TabController.animateTo` (Analytics) and push the broadcast page labelled "Simulated"; Bookings and Settings tabs removed; "Make Admin" removed and role note added; errors show plain text with Retry.
- Tests: `admin_dashboard_page_test.dart` (4 tabs, values visible, buttons navigate); no "Make Admin".

**T7. Auth forms**
- Files: `login_page.dart`, `register_page.dart`.
- Accept: show/hide password with tooltip; next/done keyboard actions; `newPassword`/`name` autofill hints; one error presentation, `colorScheme.error`, `Semantics(liveRegion: true)`.
- Tests: toggle reveals text; error appears once.

### P2

- **T8.** Tooltips on chat send and map FABs; `surfaceContainerHighest` in chat; "system/light/dark" choice in Profile; splash text "Loading..." (keep `FlutterLogo`). Tests: tooltip finders; theme choice persists.
- **T9.** Width cap of 600 dp on forms and lists for tablets. Test: 1280 dp width.

### Exit checks
`dart format --output=none --set-exit-if-changed .`, `flutter analyze --no-fatal-infos`, `flutter test` (coverage gate unchanged), release APK build, then re-run `build/ux_shots/shots_test.dart` and view the images. A TalkBack pass on a device remains open.

## Skills applied
- eng-ui-ux-design: procedure, states, WCAG checks, screenshots.
- impeccable: native audit dimensions, P0 to P3 severity, Android reference; `context` run (no PRODUCT.md, so refinement keeps the incumbent identity).
- ui-ux-pro-max: Flutter stack and UX searches (locale dates, submit feedback, labels, text scaling).
- frontend-design: design direction (one signature element, plain copy).
- break-ui: worst-case fixtures and failure signatures.
- emil-design-eng, animate: frequency gate; concluded no new motion.

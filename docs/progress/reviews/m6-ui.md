# M6 UI exit check (M6-05 screens, M6-09 Settings change)

Commit checked: `e7586a4`. Date: 2026-12-25. Reviewer: ui-ux-designer.

**Verdict: PASS WITH FIXES.** No blocker for the main booking flow. Fix 1 to 3 before M6 is called done.

## Method

Widget-test renders with fakes in a `git archive HEAD` copy: 390 x 844, light, dark and 200% text; home, rooms, booking form, My bookings, login, admin Overview and Settings (top and scrolled to the end); errors for conflict, midnight, maximum length and offline save. The PNGs were viewed as contact sheets and then removed with the temp directory. `tool/readme_screenshots_test.dart`: 7/7 passed. The temporary capture test: 33/33 passed (offline re-run with a previous route: 3/3).

## Findings, ranked

1. **Major. Settings overflows at 200% text.** `lib/features/admin/presentation/pages/admin_dashboard_page.dart:1485`. "Auto-confirm + check-in" overflows the Confirmation mode field by 46 px. Fix: add `isExpanded: true` and `itemHeight: null`, as the Room dropdown in `booking_form.dart` does.
2. **Major. Settings fields truncate and misalign.** Same file, about lines 1510 to 1595. At 100% the helper reads "Counted in 15-minute s…", so "Applies to admins too" is never shown. The helper also makes Max booking and Booking horizon sit at different heights. At 200% five of six labels are cut ("Open hour …", "Max booki…"). Fix: stack the fields in one column when the width is under 420 or the text scale is over 1.3; otherwise add `helperMaxLines: 3` (line 1548) and `crossAxisAlignment: CrossAxisAlignment.start` on each `Row`.
3. **Major. Error and "Available" contradict each other.** `lib/features/bookings/presentation/widgets/booking_form.dart:320-333`. With a midnight or maximum-length error, the form also shows "Available at this time" directly below it. Fix: show `_Availability` only when `validationError == null`.
4. **Medium. The form can open already in error.** `booking_form.dart:83`. The start defaults to the next quarter hour whatever the business hours are, so late in the day a new form shows "cannot cross midnight" or "within business hours" before the user does anything. Fix: move the default to the next opening time when now plus one hour is outside business hours.
5. **Medium. Two wordings for one conflict.** Inline: "Boardroom is already booked at this time". Snackbar: "Room already booked for the selected slot." (`lib/core/database/database_sync_manager.dart:415,479`, `firestore_service.dart:326,385`). Fix: "That room is already booked at this time. Pick another time or room." Check existing test expectations first.
6. **Medium. Limit errors give no way out, and are not announced.** "Bookings cannot cross midnight." (`booking_validator.dart:37`) and "Bookings cannot exceed 60 minutes." Fix: "A booking must end by midnight. Start earlier or make it shorter." and "Bookings can be up to 60 minutes. Choose a shorter time." Wrap the inline error at `booking_form.dart:320` in `Semantics(liveRegion: true)`. Disable duration presets above the maximum (line 301); "90 min" is offered when the limit is 60.
7. **Minor. Offline message.** `booking_view_model.dart:297`. "Saved offline, will sync" reads better as "Saved on this device. It will sync when you're back online."
8. **Minor. Settings heading and grouping.** Line 1478, "Booking Policy (settings/app)" shows a database path to the user; use "Booking policy". Removing the slot-size dropdown left no gap or orphan: spacing is still even. Optional: subheadings "Hours and limits" and "Confirmation and reminders", with check-in window next to Confirmation mode.
9. **Minor.** At 200% the home app bar cuts the name ("Welcome, Asha Ex…"), and the duration chips wrap with no gap between rows (add `runSpacing`).
10. **Tooling.** `tool/readme_screenshots_test.dart:319` passes no clock to `NewBookingPage`, so `booking-form.png` depends on the time of day. A run late at night produced an image with the midnight error. Fix: `clock: () => _fixedNow`.

## Screens that are fine

Home, rooms, My bookings, login and admin Overview: clear hierarchy, one primary action, no clipping apart from item 9, and light and dark are consistent. Errors in dark theme and at 200% are readable and wrap. The offline snackbar survives the page closing.

## Accessibility checks

`androidTapTargetGuideline`, `textContrastGuideline` and `labeledTapTargetGuideline` ran on the captured states. The reports were judged false positives by eye: the undersized targets are controls partly scrolled off the screen, and the 1.86:1 report is on the room helper text, which renders dark grey on near-white. No labelled-target failures were reported.

## README images

None shows out-of-date UI. `admin-dashboard`, `home`, `login`, `my-bookings`, `my-bookings-dark` and `rooms` are pixel-identical to `docs/media`. `booking-form.png` differs only because of the wall clock (item 10): **do not regenerate it** until the clock is fixed or the run is in daytime. Regenerate it if items 3 or 4 change what it shows.

## Unverified

Real device or emulator, TalkBack, keyboard traversal, the system date and time pickers, loading and empty states, the edit-booking page, admin Rooms, Bookings, Users and Analytics tabs, the map, widths other than 390, and measured contrast of borders and icons.

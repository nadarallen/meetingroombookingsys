# Review: m6-slot-integrity (M6-07 to M6-09)

Range `0a783fe..0e6f01d`, branch `t3/mrbs-m4-m5`. Reviewed 2026-12-25 (qa-reviewer).

**Verdict: reject (fix, then re-review).** I could not produce a double booking, with the app's algorithm or with hand-built writes. Four High findings block: a false "already booked" error in the core flow, two ways for a modified client to leave slots or whole days stuck, and four existing rules tests that no longer test anything.

No Critical findings.

## High

### H1. A booking sent twice at once reports a conflict with itself
`lib/core/database/firestore_service.dart:342-394` (stale values used at 355-371).

- Scenario: `createBooking` is in flight and `pushPendingChanges` (app resume, sign-in or backoff timer) pushes the same `pending_up` row. Moves do the same. One commit wins. The other is refused, re-reads the day document, and subtracts the booking's old slots as read inside the failed transaction (none for a create), so its own slots count as someone else's.
- Effect: "Room already booked for the selected slot." although the booking is confirmed; the local row is `failed/conflict` until the next pull. The user is likely to book again. The contract says conflict only when someone else holds the slots. The old lock code was idempotent here.
- Evidence: real Dart code with a scripted refusal: threw `BookingConflictException`, cloud `confirmed`, local `pending/failed/conflict`. Emulator with a line-by-line JS port: 10 of 20 sends falsely conflicted, for creates and for moves.
- Fix (verified): after the `permission-denied` check, take the old slots from the server copy of the booking.

```dart
final serverHeld = _extractHeldSlots(
  (await bookingRef.get(const GetOptions(source: Source.server))).data(),
);
attemptOldRoomId = serverHeld.roomId;
attemptOldDay = serverHeld.day;
attemptOldSlots = serverHeld.slots;
```

- Failing test (the helper already exists in `test/core/database/firestore_service_test.dart`):

```dart
late DatabaseSyncManager sync;
final firestore = _ScriptedTransactionFirestore(
  failCount: 1,
  onPermissionDenied: (_, __) => sync.pushPendingChanges(),
);
sync = DatabaseSyncManager(localDatabase: localDb,
    remoteService: FirestoreService(firestore: firestore, delay: noDelay),
    clock: () => testNow);
await sync.createBooking(aBooking(id: 'b-1', startTime: start, endTime: end,
    status: BookingStatus.pending)); // throws BookingConflictException today
expect((await localDb.getBookingById('b-1'))?.syncStatus, SyncStatus.synced);
```

### H2. Rules accept `day` as a double on update: a booking nobody can cancel
`firestore.rules:128, 136, 151` (an int equals a float in rules); `firestore_service.dart:407`.

- Scenario: an update that changes only the number type of `day` was accepted. From then on admin cancel, reject and delete are refused (no-show release takes the same rule path), because the day path becomes `days/20635.0`. The app treats the booking as holding nothing. The slots stay taken until the data is fixed in the console.
- Evidence: REST probes on the emulator (cancel, reject, cancel plus either day write, delete: all 403; another member cannot book the slot; cancel works only after `day` is set back to an int). Dart probe: cancel leaves `taken` unchanged.
- Fix (verified): add `b.day is int &&` in `validSlots()` and `a.day is int &&` in `slotFieldsUnchanged()`. Both are needed, because the update rule accepts either.
- Failing test: REST commit with `day: {doubleValue: 20635}` must return 403. The JS SDK cannot send a whole-number double, so use `documents:commit` with the emulator's unsigned test token.

### H3. Rules accept doubles in `taken`: the app can no longer use that room and day
`firestore.rules:213-215` (no element type check); `firestore_service.dart:307, 352, 410` (`cast<int>()`).

- Scenario: a member with one 15-minute booking rewrites the other slots in the day document as doubles (set equality treats 36 and 36.0 as equal), then cancels. The doubles stay. Later creates, moves and cancels on that room and day throw `TypeError`, for admins too, and the push retries forever. Nothing stops repeating this for every room and day.
- Evidence: REST write accepted. Dart probes: create returns "Unable to create booking. Please try again." with the row `pending_up/sync_error`; cancelling a healthy booking on such a day throws `type 'double' is not a subtype of type 'int' in type cast`. It does not allow double booking (four overlapping variants all refused).
- Fix (rules part verified): in the days rule add `&& request.resource.data.taken.join(',').matches('[0-9,]*')`. Also parse tolerantly in the client with `(e as num).toInt()` (not run). With the H2 and H3 rules changes, the 55 existing tests and 5 proposed tests pass, including headroom.
- Failing test: REST day write with `doubleValue` slots must return 403. Dart: seed `taken: [0.0, 1.0]`, then `createBookingWithConflictCheck` must not throw.

### H4. Four existing rules tests became vacuous
`firestore-tests/test/firestore.rules.test.mjs`:

| Lines | Test or assertion | Why it now passes whatever the protected rule does |
|---|---|---|
| 594-612 | `booking with start>=end denied` | a plain `set` without a day write is always refused |
| 569-571 | member cannot create under another userId | the slot is already held by the seeded booking |
| 866-872 | cancelled booking cannot be reopened | `update` without a day write is always refused |
| 904-906 | deactivated user can't create | same slot as the seeded booking |

- Evidence: with the protected rule removed, each new test still passes and its `0a783fe` version fails. All 55 tests stay green with `startTime < endTime`, the userId check or terminal-state protection removed (deactivated create is still covered by `slot-days`). The rules are correct today; the protection against losing them is gone. Breaks AGENTS.md ("never weaken an existing test") and the plan's "same intent" (`IMPLEMENTATION_PLAN.md:455`).
- Fix (verified: passes now, fails under its mutation):

```js
const at = (s, e) => ({ startTime: new Date(`2026-07-01T${s}:00Z`), endTime: new Date(`2026-07-01T${e}:00Z`) });
await assertFails(writeBooking(m1, 'b-rev', bookingData('m1', at('09:10', '09:05'))));
await assertFails(writeBooking(m1, 'b-eq', bookingData('m1', at('09:05', '09:05'))));
await assertFails(writeBooking(m1, 'b-imp', bookingData('m2', at('12:00', '13:00'))));
// with users/m1 set to isActive: false
await assertFails(writeBooking(m1, 'b-deact', bookingData('m1', at('12:00', '13:00'))));
// reopen, including its day write
const win = inDayWindowContainingNow();
await seedBooking(testEnv, 'b-done', bookingData('m1', { status: 'cancelled', ...win }));
await assertFails(writeBooking(m1, 'b-done', bookingData('m1', { status: 'confirmed', ...win })));
```

## Medium

### M1. The check that stops double booking through a wrong `day` is untested
`firestore-tests/test/slot-days.test.mjs:143-147`. The test writes the day document for the correct day, not the booking's wrong one, so the batch is refused for that reason. All 55 tests pass with `b.day == first / 96` removed.
Fix (verified to fail without the check):

```js
const a = bookingData('m1');
await assertSucceeds(writeBooking(m1, 'b-1', a));
await assertFails(writeBooking(m2, 'b-2', bookingData('m2', { day: a.day + 1 })));
```

### M2. The concurrency test does not run the Dart client's algorithm
`slot-days.test.mjs:604-640`. It reads the day before the transaction, never reads the booking, treats any taken slot as a conflict, retries every error up to 20 times with 10-40 ms jitter, has no server re-read classification, unchanged-refusal limit or `aborted`, and only creates. It shows the rules allow retrying writers, not that the client works. It cannot catch H1.
Fix: port the client's classification into the helper (and keep them in step) and add the same booking sent twice, for create and move. With such a port: 2, 5, 10 and 20 clients on different slots all succeed (at most 5 attempts); the same slot gives exactly one winner; the same booking twice fails until H1 is fixed.

## Low

- **L1** `booking_view_model.dart:285-301`: after 8 lost races (`aborted`) an online user sees "Saved offline, will sync" and the call returns true. Nothing retries until resume or sign-in (`onOfflineSave` is never passed: `app_router.dart:117`, `booking_list_page.dart:34`; pre-existing). Not reached with 20 concurrent clients. The row is kept, as the contract says. Give `aborted` its own message and schedule a retry.
- **L2** `firestore_service.dart:199-222`: re-sending a cancel that already succeeded returns `permission-denied` (probe; pre-existing since `3887935`). Return early when the server already has that status.
- **L3** `booking_validator.dart:36-57`: midnight uses site time, business hours use device time. A UTC device gets "Bookings cannot cross midnight." for 18:00-19:00, a New York device for 13:00-14:00. The new test `booking_validator_test.dart:57-81` fails under `TZ=America/New_York`. Fix: check business hours in site time too, and say in the UI that times are limited by the office's day.
- **L4** `firestore_service.dart:328`: if a day document has lost a booking's slots (console edit), a title edit writes it with no slot change, which the rules refuse for ever (verified on the port; admin approval takes the same path, by reading). Fix (verified on the port and the Dart tests): write only when `!_setEquals(oldForDay, newForDay)`.
- **L5** `database_sync_manager.dart:401-451`: if an admin lowers the maximum length while a client holds the old value, the rules refuse, the local row is deleted and the user sees "You do not have permission to perform this action." (by reading). Re-fetch settings and re-validate on `permission-denied`.

## Nits
- `firestore.indexes.json`: the `roomId, startTime, endTime` index is no longer used.
- `new_booking_page.dart` gained a `clock` seam in `8371b4a`, outside M6-08's owned paths.
- `docs/RELEASING.md` does not say that old app builds stop working; the contract (ADR line 302) does.

## Pre-existing (not from this range, needs its own task)
- **P1 (High).** Rules do not type-check `title`, so a booking with a badly typed optional field is accepted (emulator). `Booking.fromCloudMap` then throws and `fetchBookings()` fails for everyone (verified: `type 'int' is not a subtype of type 'String?'`). `booking.dart` and the field checks are unchanged since `0a783fe`. Add rule type checks and skip bad documents when parsing.
- **P2 (Medium).** Cancelling while the create is still in flight leaves the booking confirmed (JS port; `0a783fe` also returned silently for a missing document).

## What held
- No double booking: races for one slot gave one winner; type tricks did not get an overlap through.
- Dart and rules arithmetic agree on 400 generated cases (microsecond edges, near midnight, maximum length): 0 disagreements.
- Old slots come from the booking read inside the transaction; moves across day and room, cancel, delete and repeated sends in sequence keep the right slots.
- A handler run twice by the SDK re-reads and merges correctly (fake); an error from the re-read surfaces as itself and stays retryable.
- I found no new path that loses a booking held by the server. A real refusal on create deletes the local row, after two tries.
- Legacy bookings without `day`/`slots`: client writes are refused, as the migration note warns.

## Critique's five required changes

| Change | Status |
|---|---|
| C1 keep current delete and transition rules | met |
| C2 app-level retry, conflict only if really taken, concurrency test | partly: H1, M2 |
| C3 expression headroom | met (no midnight crossing; headroom test passes) |
| C4 day document tied to a real change, no duplicates | met; element type unchecked (H3) |
| C5 migration | documented; not executed |

## Tests and docs against `0a783fe`
- Dart: 218 to 236 tests. Removed names were renamed or replaced by tests of the same behaviour. No Dart test found weakened.
- Rules: 37 to 55 tests; the removed slot-lock test is replaced. H4 and M1 are the gaps.
- Docs match the code apart from the nit above. The contract's `int` and `list<int>` types are not enforced (H2, H3).

## What I ran
On a `git archive` copy of `0e6f01d` and a private emulator (port 8281, project `demo-mrbs` only).

| Check | Result |
|---|---|
| `flutter analyze` | 24 issues (17 infos, 7 known warnings), 0 errors |
| `dart format --set-exit-if-changed` | clean |
| `flutter test`, IST and `TZ=UTC` | 236 pass, 0 fail each |
| `flutter test`, `TZ=America/New_York` | 215 pass, 21 fail (20 fail on `0a783fe` too; the new one is L3) |
| `flutter test` on `0a783fe` | IST 216 pass / 2 fail (time-of-day tests, fixed now); UTC 218 / 0; New York 198 / 20 |
| Coverage gate | core 85.6% (min 70), all 68.9% (min 30) |
| `firestore-tests` `npm test` | 55 passing |
| `quality.sh` format, lint, test, secrets | format, test pass; lint: the known analyze issues; secrets: the existing `google-services.json` key and build output only |
| `gitleaks` over the three commits | clean |

Also: rule mutation checks, emulator probes of a JS port of the client, REST type probes, Dart probes on `fake_cloud_firestore`, and trials of the fixes for H1, H2, H3, H4, M1 and L4. No repository code was changed.

## Unverified
- The live Firebase project and any deploy.
- A real Android device, including the SDK's own transaction retries and error order. The JS port and the fake stand in for it.
- `flutter build apk --release` and static-analysis or dependency scans (no dependency changes in range).
- L5, and the admin-approval half of L4, are from reading the code.

---

# Re-review: M6-10 (2026-12-25)

Range `0e6f01d..HEAD`. M6-10 (`38a8509`, `6db8a8d`, `e7586a4`) reviewed in full. `1012015` (M6-11, screen fixes) landed during this re-review: I read its `lib/core` and view-model changes and re-ran the Dart checks on it; its layout changes belong to `m6-ui.md`.

**Verdict: approve with fixes.** All four High findings are fixed and I saw no regression in booking behaviour. Two Medium items remain (R1, R2). Both are small, and their fixes were tried on temporary copies.

## First-review findings

| Finding | Result |
|---|---|
| H1 false conflict | Fixed. Create, move (same day, other day, other room), cancel, approve, reject, no-show, completed, delete and check-in, each sent twice at once: 20 of 20 calls succeed (emulator, updated port). Booking moved or cancelled by someone else during a retry (real Dart code, 6 cases): correct final state or a correct error. 150 random concurrent rounds: day documents exact, no unexplained refusal |
| H2 `day` as double | Fixed. Double `day` or `slots` and a missing `status` are refused |
| H3 doubles in `taken` | Fixed. Doubles, strings and comma strings are refused; the client reads a day with doubles and writes ints |
| H4 vacuous tests | Fixed. Each of the four protections now fails a test when removed (deactivated create: when both active checks are removed) |
| M1 wrong `day` untested | Fixed. Removing `b.day == first / 96` fails 2 tests |
| M2 concurrency test | Mostly fixed, see R3 |
| L2 re-sent status change | Fixed, sequential and concurrent |
| L4 drifted day document | Fixed for title edit and approval |
| P1 one bad document stops sync | Main case fixed, see R1 |
| L1, L3, L5, P2 | Deferred, listed in the plan |

## Remaining findings

### R1 (Medium). A skipped booking is deleted from every cache while it still holds its slots
`lib/core/database/models/booking.dart:206-208, 227-228`; `firestore_service.dart:449-463`; `database_sync_manager.dart:154`.

- Answer to "can skipping delete a local row?": yes. A pull prunes synced rows that are missing from the parsed list, and a skipped document is missing.
- Scenario: an optional number or date holds a value the app cannot read. The rules accept it (emulator). Parsing throws, the document is skipped, and the cached row is removed. Nobody, admin included, can see or cancel it in the app, but its slots stay taken. Unsent local edits are kept.
- Before M6-10 the same value stopped every sync, so this is much better than before.
- Defaulting does not delete rows. An unknown `status` becomes `pending` locally; clients cannot write one.
- Fix (tried: rows kept in all these cases, `test/core` 139 pass):

```dart
noShowRiskScore: map['noShowRiskScore'] is num &&
        (map['noShowRiskScore'] as num).isFinite
    ? (map['noShowRiskScore'] as num).toInt()
    : null,
// in _fromTimestamp
if (value is int) {
  return value.abs() <= 8640000000000000
      ? DateTime.fromMillisecondsSinceEpoch(value)
      : DateTime.now();
}
```

- Failing test: seed such a booking; `fetchBookings()` must contain its id.

### R2 (Medium, test). The move-sent-twice Dart test passes without the fix
`test/core/database/firestore_service_test.dart:591-635`.

- The one scripted refusal (`failCount: 1`) is used up by the setup create (line 617), so the move is never refused. With the H1 fix removed the test still passes. The create cases and the emulator port do cover the fix.
- Fix (tried: fails without the H1 fix, passes with it), around the setup:

```dart
scripted.attempts = 1; // let the setup create through
await scriptedService.createBookingWithConflictCheck(initial);
scripted.attempts = 0; // refuse the move once
```

### R3 (Low, test). The JS port is close to the client, not the same
`firestore-tests/test/slot-days.test.mjs:815` onwards.

- It now re-reads the booking, and both sent-twice tests fail without that (3 of 3 runs).
- Line 880 still uses the old day-write condition `!setsEqual(takenSet, nextSet)`; the client uses `!_setEquals(oldForDay, newForDay)` (by reading).
- Status changes and delete are not ported, and it refuses a terminal booking whatever the new status is.
- Fix: compare `oldForDay` with `newForDay`, and add one status change sent twice.

### Nits
- `_ReadOnlyTransaction` and `_ScriptedTransactionFirestore` are now copied in two test files; move them to `test/helpers/`.
- The rules table in `docs/API_CONTRACTS.md` does not say that `status` is required or that number types are checked.
- M6-11's "It will sync when you're back online." also appears for `aborted`, when the user is online (L1, deferred).
- Spare rule budget on the heaviest move fell from 23 to 18 extra conditions. All operations on 16-slot and 96-slot bookings pass.

## What I ran

| Check | `e7586a4` (M6-10) | `1012015` (M6-11) |
|---|---|---|
| `flutter analyze` | 24 known issues, 0 errors | same count |
| `dart format` | clean | clean |
| `flutter test`, IST and UTC | 245 pass, 0 fail each | 255 pass, 0 fail each |
| `flutter test`, New York | 224 pass, 21 fail (the known 21) | 234 pass, 21 fail (same tests) |
| Coverage, core / all | 87.6% / 69.0% | 87.6% / 69.3% |
| Rules `npm test` | 61 pass | rules and rules tests unchanged |
| `gitleaks` on the new commits | clean | clean |

Also: 28 rule-removal runs (the 4 that survive are each covered by a second rule check), each Dart fix reverted in turn, emulator probes with an updated port, and real-Dart probes on `fake_cloud_firestore`. No repository code was changed.

## Unverified
- The live Firebase project and any deploy.
- A real Android device and the SDK's own retries (port and fake stand in).
- Release APK build, and the M6-11 screens on a device.

## Follow-up (coordinator)
R1, R2 and R3's day-write condition are fixed in M6-12, with the remaining `metadata` case from the security re-review.

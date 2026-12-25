# 0002 — Slot lock integrity: one slot set per room per local day

- **Status:** Accepted (Allen, 2026-12-25): option B with the critique's five changes. The "Final contract" section overrides everything else in this file.
- **Date:** 2026-12-25
- **Deciders:** user (approval), coordinator, architect
- **Requirements:** double-booking prevention (`docs/progress/reviews/m6.md` B2, B3); Dec 23 decisions (slot locks, free tier, 15-minute slots, three confirmation modes, role field, admin settings)
- **Evidence:** emulator proof described under Verification (project `demo-mrbs`, temp copy, live project not contacted). No separate research or critique file; an independent critique is still needed.

## Context
`firestore.rules` checks each `slotLocks` document against its booking, but never requires a booking to have locks. A modified client can write an overlapping booking with no locks (B2a), delete its own lock (B2b), move a booking without touching locks (B2c), or create a lock under any ID (B3). Rules cannot loop, and allow 10 document access calls per single write and 20 per batch or transaction. A 4 h booking has 16 slots. Cloud Functions are not available (Spark plan).

## Options considered
| Option | Summary |
|---|---|
| A | Keep one doc per slot; booking rule unrolls one `existsAfter` per slot |
| B | `rooms/{roomId}/days/{epochDay}` holds the set of taken slot indexes; rules compare the set before and after (**recommended**) |
| C1 | Cloud Function validates and writes bookings |
| C2 | No prevention: detect overlaps and let an admin resolve them |

Scores: 5 is best (cheapest, simplest, least effort).

| | A | B | C1 | C2 |
|---|---|---|---|---|
| Security | 2: closes the hole only if length is cut to a few slots and every unroll is right | 4: proven in the emulator; rules are subtle | 5: server code is the only writer | 1: double booking still happens |
| Cost | 3: up to 16 lock writes per booking | 5: 1-2 day writes per booking, free tier | 1: needs Blaze, which is excluded | 5: nothing extra |
| Complexity | 3: repetitive rules, lock ID and delete rules | 2: set arithmetic and midnight cases, worked around the 1000-expression limit | 4: ordinary code, but a new deployable | 4: a report screen |
| Scalability | 1: hard cap on booking length from access limits | 4: writes to one room-day are serialised | 5: transactions server side | 3: manual work grows with use |
| Maintainability | 2: changing slot or length means editing rules | 3: one data shape, but rule edits need the full suite | 4: testable code | 2: ongoing manual cleanup |
| Effort | 3: rules and tests, plus product changes | 3: rules, sync code, tests | 2: functions project and billing | 4: small |

Why A fails: the emulator allows 10 `existsAfter` calls on one write and rejects 11; a batch of 16 passes and 24 is rejected. With settings and user reads, a create has about 8 slot checks left and a move (old slots plus new) about 4. That means roughly 2 h maximum with 30-minute slots and worse for moves, contradicting the 15-minute decision.

Variants of B rejected: a `bookingId -> [from,to]` map per day (rules cannot loop over it to find overlaps); slot indexes as map keys (same guarantee as a list, but needs string keys); a bitmask (no bitwise test in rules, unverified).

## Decision
Adopt B. It removes `slotLocks`. Pick C1 instead if the project moves to Blaze, or if rules need another condition that no longer fits the expression limit. Pick A only if bookings are limited to about 2 h and 30-minute slots are acceptable.

### Data contract (owner: database-dev; schema version is implicit, no migration field)
`rooms/{roomId}/days/{day}`
| Field | Type | Meaning |
|---|---|---|
| `day` (doc ID) | decimal string, no leading zeros | UTC days since 1970-01-01: `startUtcMs ~/ 86400000` |
| `taken` | list<int> 0..95 | 15-minute slot indexes held on that UTC day; order is not significant |
| `lastBooking` | string | ID of the booking whose change justified this write |

New fields on `bookings/{id}` (derived, required on every create and on any time change):
| Field | Type | Meaning |
|---|---|---|
| `day` | int | `firstSlot ~/ 96` |
| `slots` | list<int>, ascending | indexes held on `day` |
| `slotsNext` | list<int>, ascending | indexes held on `day + 1`; `[]` unless the booking crosses UTC midnight |

`firstSlot = floor(startMs / 900000)`, `endSlot = ceil(endMs / 900000)`. Unaligned times take whole slots.

Invariant: `taken` of a room-day equals the disjoint union of the slots of its live (`pending`, `confirmed`) bookings. Any commit that changes a booking's live slots must update each affected day doc by exactly that difference and set `lastBooking` to that booking. Day docs are never deleted by clients.

Consequences of the rule shape:
- One booking per room-day may change slots per commit.
- Length is at most `min(settings.maxBookingMinutes, 24 h)`, default 240, rounded up to whole slots. It applies to admins too, on create and on time change.
- Bookings crossing UTC midnight are supported (needed: local business hours can cross it).
- `slotSizeMinutes` is fixed at 15; the setting must be ignored or removed.

Errors: every violation returns `permission-denied`. The client must detect conflicts itself (read the day doc inside the transaction) and raise `BookingConflictException`, because the sync manager treats `permission-denied` as permanent.

## Proven rules snippet
Replace `isValidSlotLockCreate()` with these helpers:

```
    // ---- Room-day slot sets (ADR 0002). Slot = 15 min; day = UTC epoch day. ----
    function firstSlot(b) { return b.startTime.toMillis() / 900000; }
    function endSlot(b) { return (b.endTime.toMillis() + 899999) / 900000; }

    function isLive(b) {
      return b != null && b.get('status', 'pending') in ['pending', 'confirmed'];
    }

    // b.day, b.slots, b.slotsNext: first UTC epoch day and the slot indexes held
    // on it and on the next day. validSlots() checks them on write.
    function held(b, roomId, day) {
      return b == null || b.roomId != roomId || !(b.status in ['pending', 'confirmed']) ? [].toSet()
        : day == b.day ? b.slots.toSet()
        : day == b.day + 1 ? b.slotsNext.toSet()
        : [].toSet();
    }

    function validSlots() {
      let b = request.resource.data;
      let first = firstSlot(b);
      let lo = first % 96;
      let hi = lo + (endSlot(b) - first);
      let all = [0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31,32,33,34,35,36,37,38,39,40,41,42,43,44,45,46,47,48,49,50,51,52,53,54,55,56,57,58,59,60,61,62,63,64,65,66,67,68,69,70,71,72,73,74,75,76,77,78,79,80,81,82,83,84,85,86,87,88,89,90,91,92,93,94,95];
      return hi > lo && hi - lo <= 96
        && b.status is string
        && b.day == first / 96
        && b.slots == all[lo:(hi < 96 ? hi : 96)]
        && b.slotsNext == (hi > 96 ? all[0:hi - 96] : []);
    }

    function slotFieldsUnchanged() {
      return timesUnchanged()
        && request.resource.data.day == resource.data.day
        && request.resource.data.slots == resource.data.slots
        && request.resource.data.slotsNext == resource.data.slotsNext;
    }

    function dayPath(roomId, day) {
      return /databases/$(database)/documents/rooms/$(roomId)/days/$(string(day));
    }

    // The day doc must go from prev to prev - old + new, with new free.
    function swapped(path, old, new) {
      let rest = (exists(path) ? get(path).data.taken : []).toSet().difference(old);
      return !rest.hasAny(new)
        && getAfter(path).data.taken.toSet() == rest.union(new);
    }

    // One (room, day) doc whose slots for this booking go from old to new.
    function change(bookingId, roomId, day, old, new) {
      let path = dayPath(roomId, day);
      return old == new
        || (getAfter(path).data.lastBooking == bookingId
            && swapped(path, old.toSet(), new.toSet()));
    }

    function first(b) { return b.status in ['pending', 'confirmed'] ? b.slots : []; }
    function next(b) { return b.status in ['pending', 'confirmed'] ? b.slotsNext : []; }

    // Create (old = []) and delete (new = []).
    function addedOrRemoved(bookingId, b, added) {
      return change(bookingId, b.roomId, b.day,
                    added ? [] : first(b), added ? first(b) : [])
        && change(bookingId, b.roomId, b.day + 1,
                  added ? [] : next(b), added ? next(b) : []);
    }

    // Update: every affected day doc is checked exactly once.
    function movedDaysMatch(bookingId) {
      let b = resource.data;
      let a = request.resource.data;
      let shift = a.day - b.day;
      return a.roomId == b.roomId && shift >= -1 && shift <= 1
        ? (shift == 0
            ? change(bookingId, b.roomId, b.day, first(b), first(a))
              && change(bookingId, b.roomId, b.day + 1, next(b), next(a))
            : shift == 1
              ? change(bookingId, b.roomId, b.day, first(b), [])
                && change(bookingId, b.roomId, a.day, next(b), first(a))
                && change(bookingId, b.roomId, a.day + 1, [], next(a))
              : change(bookingId, b.roomId, a.day, [], first(a))
                && change(bookingId, b.roomId, b.day, first(b), next(a))
                && change(bookingId, b.roomId, b.day + 1, next(b), []))
        : change(bookingId, b.roomId, b.day, first(b), [])
          && change(bookingId, b.roomId, b.day + 1, next(b), [])
          && change(bookingId, a.roomId, a.day, [], first(a))
          && change(bookingId, a.roomId, a.day + 1, [], next(a));
    }

    function dayJustified(roomId, day) {
      let id = request.resource.data.lastBooking;
      let path = /databases/$(database)/documents/bookings/$(id);
      let before = exists(path) ? get(path).data : null;
      let after = existsAfter(path) ? getAfter(path).data : null;
      return swapped(dayPath(roomId, day),
                     held(before, roomId, day), held(after, roomId, day));
    }

    function maxBookingSlots() {
      let settingsPath = /databases/$(database)/documents/settings/app;
      let minutes = exists(settingsPath)
        ? get(settingsPath).data.get('maxBookingMinutes', 240)
        : 240;
      return minutes < 1440 ? (minutes + 14) / 15 : 96;
    }

    function fitsMaxLength() {
      let b = request.resource.data;
      return endSlot(b) - firstSlot(b) <= maxBookingSlots();
    }

    function timesUnchanged() {
      return request.resource.data.startTime == resource.data.startTime
        && request.resource.data.endTime == resource.data.endTime;
    }
```

Replace the `bookings` match, delete the `slotLocks` match, and add the `days` match:

```
    match /bookings/{bookingId} {
      allow read: if isSignedIn();
      allow create: if isSignedIn()
        && isUserActive()
        && (request.resource.data.userId == request.auth.uid || isAdmin())
        && hasValidBookingFields()
        && isValidInitialBookingStatus()
        && validSlots()
        && fitsMaxLength()
        && addedOrRemoved(bookingId, request.resource.data, true);
      allow update: if isUserActive()
        && (isBookingOwner() || isAdmin())
        && request.resource.data.userId == resource.data.userId
        && hasValidBookingFields()
        && isValidBookingTransition()
        && (slotFieldsUnchanged() || (validSlots() && fitsMaxLength()))
        && movedDaysMatch(bookingId);
      allow delete: if (isBookingOwner() || isAdmin())
        && addedOrRemoved(bookingId, resource.data, false);
    }

    match /rooms/{roomId}/days/{day} {
      allow read: if isSignedIn();
      // A day doc changes only as far as the booking named in lastBooking
      // changes in the same commit. Never deleted.
      allow create, update: if isSignedIn()
        && isUserActive()
        && day == string(int(day))
        && request.resource.data.keys().hasOnly(['taken', 'lastBooking'])
        && request.resource.data.taken is list
        && request.resource.data.lastBooking is string
        && dayJustified(roomId, int(day));
      allow delete: if false;
    }
```

The existing `match /rooms/{roomId}` (admin write) does not cascade to `days`.

Why the code looks odd: the first two designs (a 96-item literal sliced on every check, then generic per-day helpers) exceeded Firestore's limit of 1000 evaluated expressions. So the literal is evaluated only when slots are written (`validSlots`), stored lists are trusted afterwards, and updates visit each day doc once. Do not refactor without rerunning the whole suite.

## Verification
80 of 80 emulator tests passed on the rules above.

- Refused: overlapping create (5 shapes); create with no day write, on an empty or filled day; partial day write; forged or missing `day`/`slots`/`slotsNext`; two identical or two disjoint bookings in one batch; move, extend, shrink or room change without day write; move keeping the old slots; move onto another booking (also next day in another room); cancel or delete without release; delete, empty or edit of a live day doc by owner, other member and admin; squatting slots, rooms, days or a zero-padded day ID; another member cancelling or deleting; releasing after cancel to free a newer booking; over maximum length (default, custom, 24 h cap, on extend); deactivated user create; for five move shapes, each single day write omitted; nine batches writing the same document twice never double book or desynchronise the day doc.
- Allowed: create, adjacent create, move, cancel, delete (owner); title edit and check-in with no day write; no-show and completed (owner); room change; admin create for a member, move, reject, no-show, cancel, delete; all three confirmation modes; 4 h across midnight create, move to another room and days, cancel, delete (member and admin, on filled days); moves of -2, -1, +1, +2 days in four positions followed by a room change (member and admin); 24 h when the limit allows; unaligned times; 2 concurrent overlapping creates give exactly one winner; 20 concurrent disjoint creates on one room-day all succeed.
- Limits: all of the above ran without access-call or expression-limit denials; the emulator demonstrably enforces both.
- Existing suite against these rules: 23 pass, 8 fail. The fixtures have no `day`/`slots` and several test `slotLocks`. They must be rewritten to the new contract with the same intent, not dropped. That the 8 fail only for this reason was not checked one by one.

Unverified: behaviour on a real Firestore project; real multi-device contention; Flutter client code; web timestamp precision. The test harness lives in the session scratchpad and will not survive cleanup, so task T1 must recreate it from the list above.

## Client changes (not made here)
- `Booking.toCloudMap` (or `FirestoreService`) writes `day`, `slots`, `slotsNext`.
- `createBookingWithConflictCheck`, `updateBookingWithConflictCheck`, `updateBookingStatus` (releasing statuses) and `deleteBooking` each run one transaction: read the server booking and the affected day docs, then write the booking and `{taken, lastBooking}`. Compute what to release from the server's stored fields, and release nothing if it is already terminal.
- Remove `slotLockId`, `slotLocksForRange`, `_slotLocksCollection`.
- `checkInBooking` is unchanged.
- Validate maximum length in the form and sync layer so users get a clear message.

## Cost and contention
- Create: rules read the user, settings and 1-2 day docs; the client writes 1 booking and 1-2 day docs. Today a 4 h booking writes 16 locks. Exact billed reads were not measured.
- All bookings for one room on one day share a document, so their transactions serialise and retry. At meeting-room volume (at most 96 slots a day) this is expected to be fine; Firestore's guidance is about one sustained write per second per document. The document stays tiny.

## Offline behaviour
Unchanged in principle. Transactions fail offline, the row stays `pending_up`, and the push recomputes day docs from server state. A lost race surfaces as a conflict on push. Do not use plain batched writes: the SDK would queue them and they would be rejected later.

## Migration
No rules have been released, so no staged rollout is needed. Ship rules and client together. Any `bookings` already in the Firebase project without `day`/`slots` could not be updated or deleted under these rules, even by an admin; delete them in the console (with `slotLocks`) or backfill first. Whether any exist is unverified. If day docs are ever edited by hand, the admin must keep the invariant; rules give admins no bypass.

## Consequences
- Positive: closes B2 (a, b, c); B3 disappears with lock documents; fewer writes; maximum length is enforced on the server.
- Negative / accepted risks: subtle rules near the expression limit; a member can still fill a room with many legitimate bookings (needs a quota, out of scope); a deactivated user can no longer delete or cancel a live booking; deleting a room leaves its day docs behind; business hours and horizon are still not enforced (M5), and M1, M3, M6 are not addressed.

## Implementation tasks (dependency order)
| ID | Task | Owner | Owned paths | Depends on |
|---|---|---|---|---|
| T1 | Apply rules; rewrite rules tests to cover the Verification list | database-dev | `firestore.rules`, `firestore-tests/**` | approval |
| T2 | Derived fields and day-doc transactions; Dart tests | backend-dev | `lib/core/database/**`, `test/core/database/**` | T1 |
| T3 | Form validation for maximum length; remove slot-size control | frontend-dev | `lib/features/**`, `test/features/**` | T2 |
| T4 | Update contract, architecture and ADR index | architect | `docs/API_CONTRACTS.md`, `docs/ARCHITECTURE.md`, `docs/decisions/README.md` | approval |
| T5 | Independent review, including emulator probes | qa-reviewer | `docs/progress/reviews/` | T1-T3 |

## Rejected alternatives
- A: access-call limits make it incompatible with 4 h bookings and 15-minute slots.
- C1: needs the Blaze plan.
- C2: does not prevent double booking.

## Independent critique (2026-12-25)

Details: [`docs/research/slot-lock-integrity-critique.md`](../research/slot-lock-integrity-critique.md). Verdict: accept option B with changes. No attempt to double book, block a room without a booking or free another member's slot succeeded. If option B is approved, these changes are part of it and override the text above:

1. Keep the current booking delete and transition conditions in `firestore.rules`, and add the day-document check to them.
2. Retry the client transaction on `permission-denied`, then re-read the day document to tell a lost race from a real conflict. Without this, most simultaneous bookings of the same room and day failed in the emulator, even for different times.
3. Use one fixed-offset local day per booking, with no booking across local midnight, to stay clear of the rules expression limit. This assumes a single site. Add a worst-case headroom test.
4. Allow a day document to change only together with its booking.
5. Delete existing bookings and locks, or backfill the day documents too.

## Final contract (approved 2026-12-25)

Approved with: one time zone, no booking across local midnight, 15-minute slots, and the maximum length applying to admins too.

**Site day.** `siteMs = epochMs + 330 * 60000` (UTC+05:30, fixed). `firstSlot = floor(siteMs(start) / 900000)`, `endSlot = ceil(siteMs(end) / 900000)`, `day = firstSlot / 96`, `lo = firstSlot % 96`, `hi = lo + endSlot - firstSlot`. A booking needs `hi <= 96` (it may end exactly at midnight). Unaligned times take whole slots. The offset lives in `firestore.rules` and `lib/core/database/slot_day.dart`; both must change together, and only with no live bookings.

**`bookings/{id}`** gains `day` (int) and `slots` (ascending list of ints, `[lo..hi-1]`), required on create and on any time change. There is no `slotsNext`.

**`rooms/{roomId}/days/{day}`** is `{taken: list<int>, lastBooking: string}` with exactly those keys. `taken` holds the slots of the live (`pending`, `confirmed`) bookings, without duplicates.

**Rules.**
1. Every booking create, update or delete that changes the live slots must change each affected day document by exactly that difference in the same commit. At most two day documents are affected.
2. A day document may be written only if the booking in `lastBooking` changes its live slots in that room and day in the same commit. Day documents are never deleted.
3. All earlier conditions on booking create, update and delete stay.
4. Length is at most `ceil(settings.maxBookingMinutes / 15)` slots (default 240 minutes), for members and admins, on create and on time change.

**Client.** One transaction reads the booking and the affected day documents, then writes them. On `permission-denied` it re-reads the day document from the server: slots taken by someone else mean `BookingConflictException`; a changed document means a lost race, so retry with jitter; an unchanged document means a real refusal, surfaced after one more try. If races use up all attempts, the error is retryable (`aborted`), so the local booking is kept.

**Existing data.** Before the rules are deployed, delete every `bookings` and `slotLocks` document, or backfill `day` and `slots` on bookings **and** the day documents. Old app builds stop working. Neither the deploy nor any live data change is part of this approval.

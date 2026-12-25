# Security review: M6 slot integrity rules

- Date: 2026-12-25. Commit `6c34762` as it stands at HEAD `0e6f01d` (branch `t3/mrbs-m4-m5`).
- Scope: `firestore.rules` and `firestore-tests/**`, against the "Final contract" in `docs/decisions/0002-slot-lock-integrity.md`.
- Method: own probes on a private Firestore emulator (v1.19.8, `demo-mrbs`, temp copy, port 8381). Client behaviour was run on the Dart VM with `fake_cloud_firestore`. No live project was contacted.

## Verdict: approve with fixes

| Can a modified client... | Answer |
|---|---|
| double book | No |
| block a room without a booking | No |
| free another member's slots | No |
| damage another member's slots | Yes, the number type of day document entries (H2) |
| make honest users' writes fail | Yes (H1, H2, M1) |

"No" means no probe or fuzz run managed it on the emulator. H1, H2 and M1 need only an active signed-in account, and sign-up is open. Deactivated and signed-out clients changed nothing. Admins could not get around the day document rules.

Each rule fix is one line. Apply the fixes for H1, H2 and M1 before the rules are deployed. The tests also need work (M2, M3): the suite would stay green if a core double-booking check were removed.

Open weaknesses are described in general terms on purpose (public repository).

## Findings

### High

**H1. A derived number field is not type-checked, so a booking can be made impossible to cancel, delete or move from the app.**
- `firestore.rules:128, 136, 151` compare by value, never by type. `lib/core/database/firestore_service.dart:407` expects an integer. The contract says `day` is an int.
- A booking's owner can, with an ordinary update that does not change its times, leave the booking in a state where later releases are refused, for admins too. The slots stay held. In the honest app cancel, delete, reject, move and edit all fail.
- There is no booking horizon or quota (M5), so one member can do this for any room and future date.
- Recovery needs the Firebase console, or a purpose-built client that first restores the field's type.
- The earlier critique's "numeric type tricks refused" holds for create only.
- Fix: require `request.resource.data.day is int` on every booking create and update, not only when times change.

**H2. Day document entries are not type-checked, so any member can make a room-day unwritable for Android and iOS users.**
- `firestore.rules:141-142, 209-217`: set comparison treats numbers of different types as equal. `firestore_service.dart:307, 352` use `cast<int>()`. The contract says `list<int>`.
- A member with one booking of their own on that room-day can leave entries that the rules accept and the honest client cannot parse. This includes other members' entries, and they stay after the member cancels.
- Effect, reproduced with the real `FirestoreService` on a fake Firestore: create, cancel and delete on that room-day each throw a type error before writing, for every user including admins. Web should be unaffected (not run).
- It does not allow a double booking: overlaps are still refused.
- Fix: reject non-integer entries in the day rule. In the client, read entries as `num` and convert with `toInt()`, which also repairs a bad document on the next write.

### Medium

**M1. Rules and client disagree about a booking without `status`.**
- `firestore.rules:57, 113` treat a missing status as `pending` (holds slots). `firestore_service.dart:61-63, 401` treat it as holding nothing.
- A modified client can create or leave such a booking. The honest app's cancel, reject and delete then send no day document change and are refused, for owner and admin.
- Workaround, approval mode only: an admin approves it first, then cancels.
- Fix: require `request.resource.data.status is string` on every create and update (the allowed values are already limited), and treat a missing status as `pending` in the client.

**M2. Core slot checks have no failing test.** Removing any one of these keeps the suite green and lets the stated harm through (each shown on the emulator):

| Condition (`firestore.rules`) | Harm if removed |
|---|---|
| day derived from the start time (`:128`) | double booking |
| claim on the destination day when a booking changes room or day (`:154`) | double booking |
| release of the source day on the same move (`:153`) | room blocked without a booking |
| each of the four comparisons in `slotFieldsUnchanged` (`:134-137`) | double booking |

- Fix: one refusal test each. Vary only the thing under test: the day write must match the wrong value, and a move must omit only one of its two day writes. The "wrong day" case at `slot-days.test.mjs:143-147` writes the day document for the right day, so it passes with or without the day check.

**M3. The fixture rewrite weakened existing refusal tests** (against the `AGENTS.md` rule). Six assertions that catch the removal of their condition at `0a783fe` no longer do:

| `firestore.rules.test.mjs` | Meant to check | Passes without it, because of | Restore with |
|---|---|---|---|
| `:570` create for another user | ownership | overlapping time | a free time |
| `:600, :606` start at or after end | time order | missing day write | write the day; reverse times inside one slot |
| `:904, :915` deactivated create (`:915` alone covers a member's `active: false`) | deactivation | overlapping time | a free time |
| `:867` reopen a cancelled booking | terminal states | missing day write | write the day |

- Checked in a temp copy: with these changes the removals are caught again and the suite still passes.

**M4. Pre-existing, not introduced by this commit: optional client-written fields are not type-checked.**
- `firestore.rules:48-54, 170-198`; `models/booking.dart:186-205`; `models/app_user.dart:100-115`. The rules at `0a783fe` accept the same writes.
- One badly typed booking makes `fetchBookings` throw, so booking sync and the live listener fail for every user. A badly typed profile does the same to the admin's user fetch. Both reproduced.
- Fix: type-check these fields in the rules, and skip and log an unreadable document in the client instead of failing the whole fetch.

### Low

- **L1.** The headroom test (`slot-days.test.mjs:686-760`) does not reach the worst case. It pads 25 conditions on a booking that is not checked in; with a checked-in one only 23 fit. Add that case and pad the day rule too.
- **L2.** No test covers value types, a missing status, signed-out reads of day documents, or concurrent commits without a prior read. Add one refusal test per fix for H1, H2 and M1.
- **L3.** Older conditions that no test notices, before and after this commit: parts of check-in (`:72-78`), a change of only the start or only the end in approval mode (`:85-86`), keeping `checkedIn` (`:90`), the status lists for admins and confirmed bookings (`:89, :96, :103, :105`), `checkedIn` or a terminal status on create (`:58-59`), booking field types (`:49-52`), the `active` flag on admins (`:19`), and the admin-only rule for deleting a user (`:200`).

## Rule fixes, checked on the emulator

```
// hasValidBookingFields()
&& request.resource.data.status is string
&& request.resource.data.day is int

// rooms/{roomId}/days/{day}, allow create, update
&& request.resource.data.taken.join(',').matches('[0-9,]*')
```

- With these in a temp copy the H1, H2 and M1 writes are refused, the existing suite passes 55 of 55, and a 4,000-step fuzz run shows no violation.
- The worst-case margin drops from 23 to 21 conditions.
- A backfill of old data must write `status` and an integer `day`.

## Does each refusal test fail for its intended reason?

Mostly. The exceptions are the six in M3, the "wrong day" case (M2), and the zero-padded day ID case (`slot-days.test.mjs:292`, harmless: the booking write is refused anyway).

- Method: 110 variants of the rules, each with one condition removed or loosened, run against the suite (headroom test excluded) with `assertFails` instrumented. On the real rules: 54 tests, 120 refusal assertions, all denied.
- 94 assertions succeed under at least one variant. Those variants were compared with each test's intent.
- 26 succeed under none and were read by hand: signed-out access or default deny, a missing document, two conditions covering one case, or an earlier assertion in the same test absorbing the change (an artefact of the method). Four of these are in M3.
- 46 of the 110 variants go unnoticed by the whole suite. Several are harmless because another condition covers them (`isUserActive()` on both bookings and day documents, or the terminal-state check that the status branches repeat). The ones that matter are in M2, M3 and L3.

## Accepted or documented behaviour (not new findings)
- Live bookings written before this change (no `day`/`slots`) cannot be updated or deleted, and do not block new bookings (confirmed). The contract's delete or backfill step is a **deploy precondition**.
- A signed-in account with no `users/{uid}` document counts as active (noted in `m6.md`).
- Rooms are not checked for existence, and day documents are never deleted.
- No horizon, past-date or quota limit (M5).

## Expression and document-access headroom

Limits confirmed on this emulator: 1,000 expressions per write (about 7 per padding condition), 10 document calls per write, 20 per commit. Numbers are the extra conditions `request.auth.uid != "zz"` that still pass.

| Scenario (approval mode) | Booking rule | Day rule |
|---|---|---|
| Admin moves a confirmed booking to another room and day | 30 | 109 |
| Same, both day documents at 96 slots | 30 | 109 |
| Admin moves a **checked-in** booking, 96-slot documents | **23** | 109 |
| Same, confirmed to pending | **23** | 109 |
| Admin, pending to confirmed with move, 96 | 31 | 109 |
| Admin moves a 96-slot (24 h) booking | 30 | 109 |
| Owner moves, confirmed to pending, 96 | 39 | 109 |
| Owner moves a checked-in booking, 96 | 34 | 109 |
| Member create into a nearly full day | 76 | 110 |
| Admin delete, day document at 96 | 116 | 110 |

- Worst measured margin: 23 conditions, about 160 of 1,000 expressions. Day document size does not change it.
- Document calls, worst case: 4 more fit in the booking rule, 5 in the day rule, 3 in each at once.

## Probes

| Area | What was tried | Result |
|---|---|---|
| Several bookings or day documents per commit | shared day write naming either booking; same day document twice; two rooms; six bookings | No invariant break |
| Same document written twice | day document and booking, both orders | No break. The emulator judges one net write per document |
| Swap and multi-change | swap two bookings; cancel or delete one and take its slots; two day writes | All refused |
| Create plus delete | same id, both orders; delete then recreate | No phantom slot; judged as the net write |
| Status | null, number, list, map, wrong case, terminal values on create; revive by owner and admin; move while changing status | Refused or consistent. **Missing status: M1** |
| `roomId` | slashes, `..`, `.`, empty, 2,000 bytes, non-string, lookalike, unknown room | No crossover between rooms |
| Numbers | wrong types and extreme values for `day`, `slots` and day entries; odd day document ids; 97 entries; duplicates | Create refused. **Update of `day`, and day entries: H1, H2** |
| Time | before 1970, year 9999, nanosecond and microsecond boundaries, midnight | Only an overlap under 1 ms is possible (rounding) |
| Settings | maximum missing, zero, negative, string, null, float, huge; member writes | As contract |
| Legacy bookings | update, cancel, delete, backfill | Refused as documented |
| Actors | admin bypass, deactivated member and admin, no user document, other member, signed out | No bypass |
| Races | 150 rounds of 6 overlapping creates with no prior read; 80 rounds of cancel against two creates | Exactly one winner; no break |
| Fuzz | 26,500 steps (about 17,900 corrupted or merged), 2,896 accepted, checked against slot and ownership invariants | 0 violations |

## Earlier conditions versus `0a783fe`
No earlier rule condition was weakened. All earlier functions are unchanged except the removed slot-lock check. The booking create, update and delete conditions are exact prefixes of the new ones, with `&&` terms appended and no top-level `||`. The `slotLocks` match is gone (default deny). Other matches are unchanged. The app's booking ids are UUID v4, so they cannot practically be claimed in advance.

## Unverified
- A real Firebase project: int and float comparison (H1 and H2 rest on emulator behaviour), rule limits, concurrent commits, and how two writes to one document in a commit are judged.
- A physical Android or iOS device for H2.
- The app's screens: admin and owner actions were traced through the service code, not clicked.
- Denial of service by repeatedly rewriting one room-day (contention and free-tier quota). Not measured.

## Re-review

- Scope: `firestore.rules` and `firestore-tests/**` from `0e6f01d` to `e7586a4`. The client fix for M4 was run on `1012015`, which changes no rule or rules test. Another writer's uncommitted edits appeared during the run and are not reviewed, except as noted under M4.
- Method: own temp copy (`demo-mrbs`, port 8381). The suite (61 of 61 pass); 122 rule variants, single conditions and pairs; own attack probes on the old and new rules; headroom by binary search; the real `DatabaseSyncManager` with SQLite on a fake Firestore.

### Verdict: approve the rules and rules tests; M4 is not finished

| Finding | Result |
|---|---|
| H1 | Fixed. Writes that change a number's type are refused; honest cancel, delete and move to another room and day still work. |
| H2 | Fixed. |
| M1 | Fixed. |
| M2 | Fixed. Each listed check now has a test that fails when it is removed. |
| M3 | Fixed. All six assertions catch their condition again (the reversed-time case was also checked on its own). |
| M4 | **Partly fixed. What remains is High** (below). |
| L1 | Mostly done. A heavy case pads 15 and 18 fit. The older case pads 25, which only lighter writes allow. The day rule is not padded (108 spare). |
| L2 | Tests added for value types and a missing status. |
| L3 | Open. |

### Checks that can be removed one at a time without a failing test

All three are covered by a second condition, and removing both makes a test fail. None is a test gap.

| Single condition | Covered by | Both removed |
|---|---|---|
| terminal-status line in `isValidBookingTransition` | only `pending` and `confirmed` have a transition branch | the reopen test fails |
| `isUserActive()` on booking create | `isUserActive()` on the day document write that every create needs | 3 assertions fail |
| `join`/`matches` on `slots` | type-strict list comparison in `validSlots` and `slotFieldsUnchanged` (loosened, not deleted, for this check) | the value-type test fails |

The third rests on list comparison being type-strict, which is measured on the emulator only, so keep the check. `slots is list` is redundant in the same way.

### M4: one badly formed booking can still stop or distort the sync (High)

Raised from Medium: the effect reaches every user, and the CHANGELOG now says it is fixed.

- Some `metadata` values that the rules accept cannot be written to the local cache (`models/booking.dart:128, 200-202`; `local_database.dart:447-458`). The whole batch fails, so later booking changes stop reaching every user of the cache. Any member can cause this.
- A bad `noShowRiskScore`, `createdAt` or `updatedAt` makes the booking be skipped (`booking.dart:198-208, 224-234`): it is hidden from everyone while it keeps its slots.
- Uncommitted edits seen at 23:47 fix the second point, not the first.
- The client is the right place for this; no rule change is needed. Fix: on read, keep `metadata` only if it survives a JSON round trip; ignore non-finite numbers and out-of-range dates. Tried in a temp copy: all 13 sync cases cache every booking and the 122 database tests pass.

### Headroom (approval mode, spare padding conditions)

| Write | Booking rule, before and now | Day rule now |
|---|---|---|
| Admin moves a checked-in booking to another room and day (also to pending, or 96 slots) | 23 to **18** | 108 |
| Admin moves a booking that is not checked in | 30 to 25 | 108 |
| Owner moves | 34-39 to 29-34 | 108 |
| Member create into a nearly full day | 76 to 71 | 109 |
| Admin delete | 116, unchanged | 109 |

Worst margin: 18 conditions, about 125 of 1,000 expressions. The two `slots` type lines account for 2 to 3 of the 5 lost.

### Still unverified
- Everything listed under "Unverified" above, plus whether a real project compares lists type-strictly.
- M4 on a device or on web.

### Follow-up (coordinator)
M4 is fixed in M6-12: metadata, numbers and dates the app cannot read are ignored, and a sync test covers it.

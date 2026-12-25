# Critique of ADR 0002 (slot lock integrity)

- Date: 2026-12-25. Code at `94c0eb9` (clean tree when checked).
- Method: ADR rules run in a temp copy on the Firestore emulator (`demo-mrbs`, non-default ports). Live project not contacted.
- "Merged" means the ADR helpers and matches applied to the current `firestore.rules`, keeping the current delete conditions.

## Verdict
**Accept option B with changes.** The core invariant held in every probe: no double booking, no blocking without a booking, no freeing another member's slot. The ADR is not safe to implement as written: it is based on older rules, its client transaction design fails under ordinary concurrency, and the merged rules are almost out of expression budget.

## Claims checked
| Claim | Result |
|---|---|
| 80 of 80 tests pass on the ADR rules | Confirmed (80 passing). |
| Rules snippet matches what was tested | Confirmed (both blocks are identical to the probe file). |
| Access limits 10 per write, 20 per batch | Matches the Firebase rules documentation. |
| Snippet can replace the current matches | **False.** See C1. |
| Client runs one read-then-write transaction and a lost race shows as a conflict | **False on the emulator.** See C2. |
| 20 concurrent disjoint creates all succeed | True only for the test's blind `arrayUnion` batches, which is not the client design the ADR prescribes. |
| Worked within the expression limit | True for the ADR rules; marginal once merged. See C3. |

## Required changes

### C1. Rebase on the current rules
The ADR's `allow delete` for bookings predates commit `3887935`. Replacing the match as written would remove the signed-in, active-user and owner-may-only-delete-live conditions, reopening M6 (and part of M3). Keep those conditions and add `addedOrRemoved` to them. Merged result: 76 of 80 ADR tests pass. The 4 failures are fixtures that the newer rules now rightly refuse (owner deleting a terminal booking; check-in and completed or no-show on a future booking). Update those tests.

### C2. Do not rely on SDK retries for the day document
Read-then-write transactions, as the ADR describes, on one room-day, disjoint slots:

| Concurrent clients | Succeeded | `permission-denied` |
|---|---|---|
| 2 (30 rounds) | 30 of 60 | 30 of 60 |
| 5 | 1 | 4 |
| 10 | 1 | 9 |
| 20 | 1 | 19 |

The SDK did not retry these. Sequentially, 20 of 20 succeed. The likely cause (inferred) is that the rules refuse the stale write before the transaction's own conflict check can trigger a retry. This matters because the sync manager treats `permission-denied` as permanent and, on create, deletes the local booking.

Fix, in T2 and as part of the contract: retry the whole transaction on `permission-denied` with jitter; after each refusal re-read the day document and raise `BookingConflictException` only if the slots are really taken. With app-level retry, 10 of 10 succeeded (32 to 34 attempts). Alternative for create and delete: `arrayUnion`/`arrayRemove` without reading (contention-free in the ADR's test), but plain batches queue offline, so it needs care. Add a Dart or emulator test with concurrent transactions. Behaviour on a real project and on the Android SDK is unverified; test it before release.

### C3. Recover expression headroom
Extra trivial conditions (`&& request.auth.uid != "zz"`) that still fit on the booking create and update rules, running create, move in place across UTC midnight, move to another room, delete:

| Scenario | ADR rules | Merged |
|---|---|---|
| Member, auto-confirm | 29 | 15 |
| Member, approval | 25 | 11 |
| Admin, auto-confirm | 24 | 8 |
| Admin, approval (pending booking) | 20 | 2 |
| Admin, approval (confirmed booking) | not run | 1 |

The day-document rule has ample room (about 90, the compile cap). With a margin of 1 to 2, the next booking rule (business hours and horizon from M5, a title check, a quota) will deny valid admin writes at run time. Do not ship without simplifying. The best lever is A2 or A3 below. The ADR's suite does not measure this; add one worst-case headroom test.

### C4. Tighten the day-document rule
Confirmed on the emulator: any active signed-in member can write to another room-day without changing any booking, provided the set of slots is unchanged. They can reorder or duplicate entries (20,000 duplicates accepted), change `lastBooking` to an unrelated value, and create empty day documents for rooms and days that do not exist. It cannot double book, but it can bloat a document and make honest writes slow or fail, and it costs quota. Require that the named booking actually changes the held slots, and that `taken` has no duplicates (`size()` equals `toSet().size()`, at most 96).

### C5. Specify migration properly
A live booking without the new fields cannot be cancelled or deleted, even by an admin, and a new overlapping booking over it is **allowed** because no day document records it (confirmed). "Backfill" must therefore write the day documents too, not only the booking fields. Simplest for this project: delete all `bookings` and `slotLocks` before deploying, and state that old app builds stop working.

## Other checks
- Numeric type tricks (floating-point `day` or `slots` sent over REST): refused.
- Deactivated member: cannot cancel or delete; an active admin can. Live bookings of a deactivated user therefore stay until an admin acts. No screen or job does this.
- Owner no-show release after start: works.
- Stale slots: B makes release atomic with the status change, but no-show reconciliation runs only for the signed-in user's own bookings (`sync_coordinator.dart`), so an absent owner keeps the room marked until their app runs. Unchanged by B.
- Midnight and multi-day moves: covered by the ADR suite, which passed.
- Cold-start flake: right after loading a fresh ruleset, the cross-room midnight move was sometimes refused with "Service call error" on an `exists()` call (ADR and merged rules alike, up to 4 of 12). It did not recur in 30 warm repetitions of the same flow. Probably an emulator artefact; cause not established. Retry as in C2 covers it.

## Alternatives the ADR did not consider
- **A1. Server writer outside Cloud Functions.** C1 was rejected for needing Blaze, but server code does not have to be a Cloud Function: a small endpoint on a free serverless host using admin credentials could be the only writer of bookings, with client writes denied. Ordinary testable code, no expression limit. Costs: a second deployable, a service-account secret to protect, token verification. Free-tier terms not verified here. Worth one paragraph in the ADR; not recommended for now.
- **A2. No bookings across local midnight.** Define the day with a fixed offset for the building instead of UTC. The ADR says crossing support is needed because local business hours can cross UTC midnight; a local-day key removes that need. This drops `slotsNext`, most of `movedDaysMatch`, and about half the day paths. Multi-time-zone buildings would be excluded. **Recommended if the app serves one site.**
- **A3. No in-place moves.** Time and room are immutable; "edit time" creates the new booking and cancels the old one. This removes `movedDaysMatch`. Costs: two commits, and a move that overlaps itself needs cancel first.
- **A4. Narrow fix, keep locks.** Tie the lock ID to room and slot (closes B3), and allow lock delete only when the booking is gone, terminal or moved (closes B2b; all locks point to one booking, so the access call should be cached, unverified). B2a and B2c stay open: only a modified client can use them. Cheapest "accept the risk and document it" option, honest for a portfolio demo, but it does not meet the double-booking requirement against a hostile client.

## Missing requirements
- Security: per-user booking quota; App Check; rules do not check that the room exists or is active (pre-existing).
- Reliability: retry contract (C2); a repair tool that rebuilds day documents from bookings; rollback plan.
- Operability: admin view of deactivated or no-show bookings; how to detect day-document drift after console edits.
- Performance: a stated worst-case headroom margin, tested.
- Data and privacy: day documents hold no personal data beyond a booking ID. Cleanup of old and orphaned day documents is not defined (small, acceptable).

## Complexity
B's difficulty comes mostly from moves and midnight crossing, not from the slot set itself. Removing either (A2, A3) is worth more than further micro-optimising the rules. No new dependency is introduced.

## Unverified
Real Firebase project behaviour, Android and web Flutter SDK transaction retries, billed read counts, real multi-device contention, the client changes (not written).

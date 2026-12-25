# Interface contracts: meetingroombookingsys (polish pass)

_Owner: architect. Contracts change first, in their own task. Status: **Proposed** with ADR 0001._
This pass adds no app API. The contracts below are the CI, release and security surfaces that tasks must agree on.

## 1. CI secrets (GitHub Actions, set by the user in U-2)

| Secret | Content | Used by |
|---|---|---|
| `MRBS_KEYSTORE_BASE64` | `base64 -w0` of the release `.jks` | release.yml |
| `MRBS_KEYSTORE_PASSWORD` | the store password | release.yml → the Gradle env |
| `MRBS_KEY_ALIAS` | the key alias (default `mrbs`) | release.yml → the Gradle env |
| `MRBS_KEY_PASSWORD` | the key password | release.yml → the Gradle env |

Gradle reads the env vars `MRBS_KEYSTORE_PATH` (set by the workflow to `$RUNNER_TEMP/release.jks`) plus the three passwords and alias. There are no other secrets. In particular, there are **no AI or Maps keys** in CI (CI-6).

## 2. Release artefacts (tag `vMAJOR.MINOR.PATCH`)

| File | Content |
|---|---|
| `meetingroombookingsys-<tag>.apk` | the signed universal release APK |
| `meetingroombookingsys-<tag>.apk.sha256` | `sha256sum` output, in the format `<hex>  <filename>` |
| Release notes | the changelog section, the SHA-256, the certificate SHA-256 from `apksigner verify --print-certs`, the Play Protect note, and the limitations |

`pubspec.yaml` `version:` must equal the tag without the `v` (the release job checks this), and the build number increases with every release.

## 3. Coverage gate (`tool/coverage_gate.dart`)
`dart run tool/coverage_gate.dart <lcov> --min <pct> [--include <prefix>]... [--exclude <substr>]...`
- Prints `coverage(<scope>): <pct>% (min <min>)`.
- Exits `0` if the gate is met, `1` if it's below the minimum, and `2` on a usage or file error.

## 4. Firestore data and rules (M3 + M6)

Collections: `users`, `rooms`, `bookings`, `amenities`, `notifications`, `settings`, and the subcollection `rooms/{roomId}/days`. Rule intent:

| Collection | Read | Create | Update | Delete |
|---|---|---|---|---|
| `users/{uid}` | self, or admin | self, with `role == 'member'` (no `isActive`/`active`/`isAdmin`) | self, with `role` unchanged and admin-managed keys untouched; or admin | admin |
| `rooms/*`, `amenities/*` | signed-in | admin | admin | admin |
| `settings/app` | signed-in | admin | admin | admin |
| `bookings/*` | signed-in | signed-in active user (`userId == auth.uid` or admin), `startTime < endTime`, `status` required and a valid initial status, valid `day`/`slots` (whole-number types checked), matching day document | owner (active) or admin, `userId` unchanged, `startTime < endTime`, valid transition, matching day documents | active owner (live bookings only) or admin, slots released |
| `rooms/{roomId}/days/{day}` | signed-in | active user, only together with the booking named in `lastBooking`, and only by the slots that booking takes or frees | same as create | **denied** |
| `notifications/*` | target user, or admin | admin | target user (only `read`/`readAt` fields), or admin | admin |

- `isAdmin()` = `get(/databases/$(database)/documents/users/$(request.auth.uid)).data.role == 'admin'`.
- `isUserActive()` = user doc does not exist, or `isActive != false && active != false`. Deactivated users cannot create, update or delete `bookings`, or write day documents.

### 4.1 Booking statuses and allowed transitions

Booking statuses (`BookingStatus`): `pending`, `confirmed`, `rejected`, `cancelled`, `completed`, `noShow`. Check-in state is stored on `checkedIn` (`bool`, default `false`).

| Current status | Owner (active) allowed next | Admin allowed next | Notes |
|---|---|---|---|
| *(create)* | `pending`; or `confirmed` when `confirmationMode != 'approval'` | `pending`, `confirmed` | `checkedIn` must be `false`/`null` on create |
| `pending` | `pending`, `confirmed` (only when `confirmationMode != 'approval'`), `cancelled` | `pending`, `confirmed`, `rejected`, `cancelled` | Only admins approve/reject in `approval` mode |
| `confirmed` | `confirmed` (reschedule or set `checkedIn: true`), `cancelled`, `completed`, `noShow` | `confirmed`, `cancelled`, `completed`, `noShow` | Non-admin cannot revert `checkedIn` from `true` to `false` |
| `rejected`, `cancelled`, `completed`, `noShow` | *(none — terminal)* | *(none — terminal)* | Terminal bookings cannot be revived |

### 4.2 `rooms/{roomId}/days/{day}` and booking slots (ADR 0002)

- **Site day:** `day` is the number of days since 1970-01-01 at the fixed offset UTC+05:30; a slot is a 15-minute index from 0 to 95 in that day. The offset is set in `firestore.rules` and `lib/core/database/slot_day.dart`, and both must match.
- **Booking fields:** `day` (`int`) and `slots` (ascending `list<int>`), derived from the start and end times. Unaligned times take whole slots. A booking can't cross midnight.
- **Day document:** exactly `taken` (`list<int>` without duplicates: slots of `pending` and `confirmed` bookings) and `lastBooking` (`string`, the booking that caused the change).
- **Atomicity:** a booking and its one or two day documents are written in one transaction. The rules refuse a booking whose day documents don't change by exactly its slots, and a day document that changes without its booking.
- **Retries:** on `permission-denied` the client re-reads the day documents. Taken slots mean a conflict, a changed document means retry, an unchanged one means a real refusal. Exhausted retries surface as `aborted`, which keeps the local booking queued.
- **Existing data:** bookings without `day` and `slots` must be deleted, or backfilled together with their day documents, before these rules are deployed.

### 4.3 `settings/app`

Singleton configuration document (`AppSettings`), readable by signed-in users and writable only by admins. Defaults when missing:

| Field | Type | Default | Description |
|---|---|---|---|
| `businessStartHour` | `int` | `8` | Opening hour (0–23) |
| `businessEndHour` | `int` | `20` | Closing hour (1–24) |
| `maxBookingMinutes` | `int` | `240` | Maximum booking duration, counted in whole 15-minute slots; applies to admins too and is enforced by the rules |
| `bookingHorizonDays` | `int` | `30` | How many days ahead users may book |
| `confirmationMode` | `string` | `'auto_confirm_checkin'` | `'auto_confirm_checkin'`, `'approval'`, or `'auto_confirm_only'` |
| `checkInWindowMinutes` | `int` | `15` | Grace window after `startTime` before missed check-in becomes `noShow` |
| `reminderMinutesBefore` | `int` | `15` | Lead time for booking reminders |
| `updatedAt` | `timestamp` | — | Last update timestamp (UTC) |

## 5. Local outbox (SQLite schema v6)

- **Schema v6 migration (v5 -> v6)** adds to `bookings`:
  - `pending_op TEXT` (`'create'`, `'update'`, `'status'`, `'delete'`, or `NULL` when synced)
  - `sync_attempts INTEGER NOT NULL DEFAULT 0`
  - `last_sync_error TEXT` (error code/summary only; never store user PII or booking details)
- **Ordering and fault isolation:** Push runs before pull. Pending rows are processed one row at a time (`pending_delete` first, then `create`/`update`/`status`). One failing row records `sync_attempts + 1` and `last_sync_error` (or `sync_status = 'failed'` on conflict/cancellation) and never blocks subsequent rows.
- **Deletes and visibility:** `pending_delete` rows are hidden from `getBookings` and `hasBookingConflict`, sent to Firestore as deletes, and purged locally once deleted (or already absent) remotely.
- **Pull merge:** Remote snapshots never overwrite rows with unsent local edits (`pending_up` / `pending_delete`), except a cloud `cancelled` or `rejected` status supersedes a pending local edit. Local `synced` rows absent from a full remote snapshot are pruned locally.
- **Lifecycle and identity:** `SyncCoordinator` triggers push-then-pull on sign-in, on app resume, and on a bounded backoff timer when retries remain. Logout clears all local SQLite tables (`LocalDatabase.clear()`). Booking IDs are UUID v4 strings. Offline saves remain queued locally and surface `"Saved on this device. It will sync when you're back online."`.

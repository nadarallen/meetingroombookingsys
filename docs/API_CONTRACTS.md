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

## 6. HTTP API (ADR 0003, M7)

Replaces section 4 when the app has moved. Base path `/v1`, JSON in camelCase, times as ISO 8601 in UTC with milliseconds. Unknown body fields are refused. Every response has an `x-request-id` header.

**Errors:** `{"error": {"code": "room_taken", "message": "…", "requestId": "…"}}`. `message` is plain English that the app may show. A 5xx never contains internal detail.

| Status | Codes |
|---|---|
| 400 | `invalid_request` |
| 401 | `unauthenticated`, `token_expired`, `invalid_credentials`, `invalid_refresh_token`, `invalid_reset_code` |
| 403 | `forbidden`, `account_disabled` |
| 404 | `not_found` |
| 409 | `room_taken`, `email_taken`, `id_taken`, `invalid_transition`, `last_admin` |
| 413 / 415 | `too_large` / `unsupported_type` |
| 422 | `outside_hours`, `too_long`, `too_far_ahead`, `start_in_past`, `crosses_midnight`, `room_inactive`, `check_in_closed`, `weak_password` |
| 429 | `rate_limited` (with `retry-after`) |
| 503 | `unavailable` |

**Paging:** `?limit=` (1 to 200, default 100) and `?cursor=`; the answer is `{"items": […], "nextCursor": "…" | null}`. A cursor is opaque.

### 6.1 Accounts

| Call | Who | Body → answer |
|---|---|---|
| `POST /auth/register` | anyone | `email, password, fullName, employeeId, department` → 201 session. Always role `member`. |
| `POST /auth/login` | anyone | `email, password` → 200 session |
| `POST /auth/refresh` | anyone | `refreshToken` → 200 session. The old token stops working. |
| `POST /auth/logout` | anyone | `refreshToken` → 204, also when the token is unknown |
| `POST /auth/password` | signed in | `currentPassword, newPassword` → 200 session; every other sign-in ends |
| `POST /auth/password-reset` | anyone | `email, code, newPassword` → 204; every sign-in ends |
| `GET /me`, `PATCH /me` | signed in | user; `fullName`, `employeeId`, `department` can change |

- **Session:** `{"user": User, "accessToken", "accessTokenExpiresAt", "refreshToken"}`.
- **User:** `id, email, fullName, employeeId, department, role ('member' | 'admin'), isActive, createdAt, updatedAt`.
- Access token: JWT, HS256, 15 minutes, claims `sub`, `iss`, `aud`, `iat`, `exp` only. Role and active state are read from the database on every request, so a change applies at once.
- Refresh token: 32 random bytes, base64url, 30 days. Only its SHA-256 is stored. Using a replaced token revokes its whole family, except within 10 seconds of the replacement, when the answer is `invalid_refresh_token` without revoking (a repeated request after a lost answer must not sign the person out everywhere).
- Password: 10 to 128 characters. Email is trimmed and lower-cased.
- Login gives the same answer and does the same hashing work for an unknown email. After 10 failures for one email in 15 minutes, further tries get 429 until the window passes.
- `account_disabled` is only told to someone who gave the right password or a valid token.

### 6.2 Users (admin)

| Call | Body → answer |
|---|---|
| `GET /users?query=&cursor=&limit=` | page of User, by name |
| `PATCH /users/{id}` | `role?`, `isActive?` → User. 403 on yourself; 409 `last_admin`. Deactivating ends the person's sign-ins. |
| `POST /users/{id}/password-reset` | → 201 `{"code", "expiresAt"}`. The code is shown once, works once, for 30 minutes, with at most 5 wrong tries. |

The first admin is set on the server: `npm run make-admin -- <email>`.

### 6.3 Rooms, amenities, settings

| Call | Who | Notes |
|---|---|---|
| `GET /rooms`, `GET /amenities` | signed in | pages; deleted ones are left out, inactive rooms are included |
| `PUT /rooms/{id}`, `PUT /amenities/{id}` | admin | create or replace; the client chooses the ID (1 to 64 characters of `A-Za-z0-9_-`) |
| `DELETE /rooms/{id}` | admin | 204. Upcoming live bookings of the room are cancelled in the same transaction; history stays. |
| `DELETE /amenities/{id}` | admin | 204 |
| `PUT /rooms/{id}/image` | admin | raw PNG, JPEG or WebP body, 2 MB at most, type checked from the bytes → 200 `{"imageUrl"}` |
| `GET /images/{uuid}` | anyone with the link | long cache, `nosniff`, no user data |
| `GET /settings` | signed in | Settings |
| `PUT /settings` | admin | whole object |

- **Room:** `id, name, capacity (1 to 1000), location, description, imageUrl, amenityIds, latitude, longitude, isActive, updatedAt`. `imageUrl` is an `https` URL or a path that starts with `/v1/images/`.
- **Amenity:** `id, name, description, icon, updatedAt`.
- **Settings:** the fields and defaults of section 4.3 plus `siteUtcOffsetMinutes` (default `330`, multiples of 15). Business hours, days and midnight are counted in site time.

### 6.4 Bookings

| Call | Who | Notes |
|---|---|---|
| `GET /bookings?from=&to=&roomId=&status=&mine=true&cursor=&limit=` | signed in | page by start time. `from` and `to` select bookings that overlap the range. Without `mine=true`, both are required and at most 100 days apart. |
| `GET /bookings/{id}` | signed in | Booking |
| `PUT /bookings/{id}` | active user | create. ID is a UUID from the client. Body `roomId, startTime, endTime, title, notes`. 201, or 200 when the same person sends the same booking again; otherwise 409 `id_taken`. |
| `PATCH /bookings/{id}` | owner, admin | any of the same fields. In `approval` mode a move of a confirmed booking by a member returns it to `pending`. |
| `POST /bookings/{id}/cancel` | owner, admin | |
| `POST /bookings/{id}/check-in` | owner | from 15 minutes before the start until `checkInWindowMinutes` after it, and never after the end |
| `POST /bookings/{id}/approve`, `…/reject` | admin | from `pending` only |
| `DELETE /bookings/{id}` | owner, admin | 204, also when it is already gone. Owners can delete live bookings only. |

- **Booking:** `id, roomId, userId, startTime, endTime, status, title, notes, checkedIn, createdAt, updatedAt`. For a member, `title` and `notes` of other people's bookings are `null`.
- Status names and transitions are those of section 4.1. **The server decides the status**: `confirmed` on creation, or `pending` in `approval` mode. A repeated action whose result already holds returns 200 with the booking; any other action on a finished booking is 409 `invalid_transition`.
- Held time is rounded outwards to whole 15-minute slots. Two live bookings of one room can never hold the same slot: 409 `room_taken`.
- Rules checked on creation and on any move, for admins too: end after start, not in the past (5 minutes of grace; an unchanged past start is allowed), inside business hours, within the maximum length in whole slots, within the horizon, not across site midnight, room active.
- A job runs once a minute in one server copy: `confirmed` becomes `noShow` when the check-in window passed without check-in (only in `auto_confirm_checkin`), and otherwise `completed` at the end time. A `pending` booking whose start has passed becomes `rejected`.

### 6.5 Health
`GET /healthz` is 200 while the process runs. `GET /readyz` is 200 when the database answers and the migrations are current, otherwise 503. Neither needs a token or shows versions.

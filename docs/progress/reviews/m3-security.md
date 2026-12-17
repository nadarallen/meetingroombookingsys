# M3 security review (independent)

- Range: `013457c..HEAD` on `main` (HEAD `b26c314`), reviewed 2026-12-17
- Scope: `firestore.rules`, `firestore-tests/test/firestore.rules.test.mjs`, `register_page.dart`, `app_router.dart`, `SECURITY.md`, app write paths (`firestore_service.dart`, `features/auth/data/**`, `notification_service.dart`, `user_management_page.dart`)
- Spec: `docs/API_CONTRACTS.md` §4, `docs/ARCHITECTURE.md` §5 (F1-F7)

**Verdict: PASS WITH NOTES.** No path found for a signed-in member to become admin or change another user's data. Every real member write shape still passes. The notes below are about operations and accuracy, not bypasses of the new rules.

## Verification run in this session
| Command | Result |
|---|---|
| `cd firestore-tests && npm test` (emulator, `demo-mrbs`) | 18 passing, exit 0. The logged PERMISSION_DENIED lines match the expected `assertFails` calls. |
| `flutter test -j 2` | 112/112 passed. This includes the `database_sync_manager_test` case added in `b26c314`. |
| Privacy grep of `git log -p 013457c..HEAD` (lockfile excluded) for home paths, emails, `AIza`, `sk-`, private keys | Clean. The one hit was a false positive: `features/home/` in an import. Test emails are only `@example.com`. |

## (1) Escalation analysis: all denied
| Attack | Rule | Result |
|---|---|---|
| Create own doc with `role: 'admin'`, `'Admin'`, `''`, `null`, `1`, or no role | `firestore.rules:34`: `get('role', null) == 'member'` (strict string equality, so no type confusion) | Denied and tested (`test:255-305`) |
| Create with an extra `isAdmin: true` or other keys | `firestore.rules:35-43`: `keys().hasOnly([...])` | Denied and tested |
| Update own role through `update`, `set` with merge, or a full overwrite that drops role | `firestore.rules:47-49` | Denied and tested (`test:307-354`) |
| Legacy doc with no `role` set to admin | `:47-48`: the new role must be `'member'` | Denied and tested |
| Delete and re-create own doc | `:61`: delete is admin-only | Denied and tested |
| Read, write or list another user's doc | `:31`, `:33`, `:46` (`isSelf`) | Denied and tested (`test:356-370`) |
| `isAdmin()` when the caller has no user doc | `:14`: `exists()` is checked before `get()`, and `.get('role','')` is used | Falls to false. Tested (`test:420-440`) |
| Overwrite or delete another user's booking, or reassign `userId` | `:76-82` | Denied and tested |
| Create notifications, tamper with them, or read someone else's | `:86-94` | Denied and tested |

## (2) The app's real write shapes compared with the rules
- **Registration** (`auth_repository_impl.dart:60`, through `UserProfile.toMap` in `user_profile.dart:54-60`): keys `fullName, email, employeeId, department, role` with role `'member'` (`register_page.dart` now hardcodes it). All of these are inside the `hasOnly` list at `rules:35-43`. **Pass.**
- **Profile update** (`auth_repository_impl.dart:76`, set with merge): same keys, with the role taken from the stored profile. `affectedKeys` is a subset of the list and the role is unchanged. **Pass.**
- **FCM token** (`notification_service.dart:65-71`, `update({fcmToken, fcmTokenUpdatedAt})`): **Pass** on docs that have `role`. On legacy docs without `role` it is **denied**, because `rules:47-48` needs `'member'` in the request (see N3).
- **AppUser.toCloudMap** (`app_user.dart:87-99`): keys `email, displayName, department, photoUrl, role, createdAt, updatedAt, isActive, isAdmin`. Six of these (`displayName, photoUrl, createdAt, updatedAt, isActive, isAdmin`) are **not** in the rules' allow-list. The only caller is `user_management_page.dart:227,252`, which is admin-only, and the admin branch at `rules:45` skips the allow-list. So this passes **for updates of existing docs only**. `create` has no admin branch, so if an admin upserts a user whose doc does not exist yet, the write is denied (N4).
- **Booking create, edit and sync push** (`firestore_service.dart:92,114,139`, `Booking.toCloudMap` at `booking.dart:133-149`): `roomId:String, userId:String, startTime/endTime:DateTime->Timestamp`. This satisfies `hasValidBookingFields`, and the bookings rules have no key allow-list. **Pass** (tested with the real shape).
- **Booking cancel** (`firestore_service.dart:149`, `update({status, updatedAt})`): the merged document keeps its existing valid fields and `userId`. **Pass** (tested at `test:481`).
- **Notifications**: `sendNotification` (`firestore_service.dart:159-163`) has no callers in `lib/`. `broadcast_notification_page.dart:436-460` only simulates sending (`debugPrint`). No member code writes notifications, so admin-only create breaks nothing.
- **Users list on sync**: members now get `permission-denied`. `b26c314` handles that at `database_sync_manager.dart:64-70` and has a test.

## Notes (ranked)
- **N1 Medium (operational): admins created before the fix keep admin.** Under the old rules, anyone could self-register with `role: 'admin'`. The new update rule keeps a stored `role` (`rules:49`), so those accounts stay admin after deploy. `SECURITY.md:31` lists F2 as "Fixed", with only a pending deploy and promotion. It should add: before or right after `firebase deploy --only firestore:rules`, audit `users` in the console for `role == 'admin'` and demote any unexpected ones (part of U-6).
- **N2 Low (SECURITY.md overclaim): F6 says "debug builds only".** Flutter's `debugPrint` is **not** stripped in release mode. It still writes to logcat unless `debugPrint` is overridden. `notification_service.dart:36` logs the FCM token, and the broadcast page logs emails, in release APKs too. Change the wording to "also printed in release builds (logcat), low impact" or fix the code later. (The same claim comes from `docs/ARCHITECTURE.md` §5 F6.)
- **N3 Low (functional): legacy user docs without `role`** cannot save FCM tokens until a profile save writes `role: 'member'`. The error is swallowed at `notification_service.dart:72`. A legacy self-update without `role` is also denied (tested at `test:350`). This fails closed. A one-time backfill or a profile save fixes it.
- **N4 Low (functional): admins cannot create `users` docs.** `rules:33` has no `isAdmin()` branch, so `upsertUser` on a missing doc fails. This matches API_CONTRACTS §4, which allows only self-create, so it is not a bug against the spec.
- **N5 Low (spec gap, not a regression): bookings have no key allow-list and no status control.** A member can create or update their own booking with any `status` (for example `'confirmed'`), `checkedIn`, `noShowRiskScore`, a nonexistent `roomId`, or extra large fields. The conflict check lives only in a client transaction (`firestore_service.dart:96-116`), so a direct API client can double-book. API_CONTRACTS §4 only asks for "existing field checks", so this is acceptable for M3. Consider it for a later hardening pass.
- **N6 Info: role case mismatch.** The UI treats `role.toLowerCase() == 'admin'` as admin (`user_profile.dart:18`), while the rules need exactly `'admin'`. A doc with `'Admin'` would show the admin UI, but its writes would be denied. This fails closed.
- **N7 Info: the admin toggle in `user_management_page.dart:226` flips `isAdmin`, not `role`**, so it has no effect on `isAdmin()` in the rules. This was already reported. It is not a security hole because it only reduces privilege effectiveness.
- **N8 Info: the router guard** (`app_router.dart:51-57`) is UX only. `SECURITY.md:13` says so correctly.

## Test quality
The denials are meaningful. Each attack is checked with `assertFails` against a **seeded** realistic doc, and is paired with an `assertSucceeds` for the legitimate shape. This includes a case-variant and type-confusion loop, a merge versus overwrite check, and a check on a legacy doc missing its role. Missing coverage, all low priority: a member trying to create a booking with `userId` of another user and an **existing** id (an update path, covered indirectly); a self-update that changes only `email` or `employeeId` (allowed by design); and the N1 scenario of a stored admin role keeping admin.

## SECURITY.md accuracy
No secrets, no home paths, and the package name is public. Accurate except for N1 (F2 "Fixed" without the stale-admin audit step) and N2 (F6 "debug builds only").

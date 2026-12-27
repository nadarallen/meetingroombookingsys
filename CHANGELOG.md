# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Added
- Bottom navigation (Home, Rooms, My bookings, and Admin for admins), My bookings with Upcoming and History tabs, and a unified booking form with 15-minute steps and duration presets.
- One document per room and day listing its taken 15-minute slots, and three confirmation modes (`auto_confirm_checkin` default, `approval`, `auto_confirm_only`) configured in `settings/app`.
- Check-in flow with automatic `noShow` and `completed` lifecycle reconciliation.
- Admin deep links (`/admin/users`, `/admin/analytics`, `/admin/settings`), role and active toggles, and booking limits (business hours, maximum length, booking horizon).
- Local SQLite schema v6 outbox for queued creates, updates, status changes, and deletes, with retry on sign-in, app resume, and backoff.

### Changed
- New bookings start at the next time inside business hours, booking errors say what to do next, and the admin settings fit small screens and large text.
- Slots are always 15 minutes; the slot-size setting is gone. A booking can't cross midnight.
- Removed the broken "Make Admin" (`isAdmin`) control; admin role changes now update `users/{uid}.role` directly with a last-admin guard.
- Labelled the admin broadcast screen as simulated.
- Cleared local SQLite data on logout.

### Fixed
- Queued deletes are sent as deletes rather than status updates, and offline saves report that they will sync later.
- A booking sent twice at the same moment no longer reports a conflict with itself, and one badly formed booking or profile no longer stops the list from loading.
- Enforced booking limits, check-in UI, and lifecycle rules in the client and sync layer.
- Seeded screenshot fixtures with an in-memory SQLite database and fixed clock, added 3:1 outline contrast on free `DayBar` segments, switched Home's FAB to icon-only above 1.3x text scale, and added a sync icon to pending-upload booking rows.

### Security
- `firestore.rules` now block double booking themselves (ADR 0002): a booking and its room's day document must change together, for members and admins. They also cover `settings/app`, status transitions, deactivated users, active-admin checks and the maximum booking length. Bookings made before these rules must be deleted or backfilled before deployment.

## [1.0.0] - 2026-12-23

> **Upgrade notice:** Any existing debug-signed install must be uninstalled before installing `v1.0.0`, because the release APK uses a new release signing certificate.

### Added
- Signed Android release configuration (`MRBS_KEYSTORE_*` environment variables with local debug fallback) and tag-triggered release workflow (`.github/workflows/release.yml`) with certificate SHA-256 and version verification (`tool/verify_release.sh`).
- Release signing and deployment runbook (`docs/RELEASING.md`) and security policy (`SECURITY.md`).
- Automated unit, widget, and integration tests (`test/`, `integration_test/`), coverage gate (`tool/coverage_gate.dart`), secret scan (`tool/secret_scan.sh`), and APK key hygiene check (`tool/check_no_ai_defines.sh`).
- Firestore security rules test suite (`firestore-tests/`).
- MIT `LICENSE`.

### Changed
- Pinned Flutter `3.47.9` / Dart `3.13.7` (addresses `GHSA-frr6-h895-5pxp`) and upgraded the Android build toolchain to Gradle 9.3.1, AGP 9.1.0, Kotlin 2.4.0, and Java 17.
- Bumped app version to `1.0.0+2`.

### Security
- Hardened `firestore.rules` so users cannot self-assign `role: 'admin'`, rooms/amenities/notifications require admin writes, and bookings enforce owner/admin permissions and valid time ranges (applies to the live Firebase project only once deployed via `firebase deploy --only firestore:rules`).
- Removed the admin self-registration switch from the registration page and guarded `/admin` routes for non-admin users.

### Known Limitations
- AI chat and Google Maps ship unconfigured (no API keys are embedded in release builds).
- `NotificationService` logs the FCM token and `BroadcastNotificationPage` logs user email addresses via `debugPrint`, which remains active in release builds (`SECURITY.md` F6).
- Hardened `firestore.rules` in this repository take effect in production only once deployed to Firebase.
- `functions/` and `meetingroombookingsys/` remain unmodified template scaffolds.


## [M8] - 2026-12-27

### Changed
- UI revision (M8-01 to M8-05): added the business-day availability bar across Home, Rooms, and Room detail; updated Home, Rooms, Booking form, My bookings, Sign-in, Profile, Chat, and Admin screens; extended screenshot tests and README.
- Status: M8 built, review open (`docs/progress/reviews/m8-ui.md`), nothing pushed or deployed, not tested on a phone.

## [M7] - 2026-12-27

### Changed
- Removed Firebase (`firebase_core`, `firebase_messaging`, `firebase_storage`, `cloud_firestore`), Google services Gradle plugin, `google-services.json`, and Firestore rules/tests.
- `NotificationService` now uses local notifications only and reads upcoming bookings from `LocalDatabase`.
- `StorageService` now compresses room photos to ≤ 2 MB and uploads them to `PUT /rooms/{id}/image` via `ApiClient` after saving the room.
- Updated Android manifests (`INTERNET`, `POST_NOTIFICATIONS`, `allowBackup="false"`, cleartext HTTP in debug only) and CI/release workflows (`API_BASE_URL` / `MRBS_API_BASE_URL`).

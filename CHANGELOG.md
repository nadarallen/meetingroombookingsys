# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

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

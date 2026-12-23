# Meeting Room Booking System

[![CI](https://github.com/nadarallen/meetingroombookingsys/actions/workflows/ci.yml/badge.svg)](https://github.com/nadarallen/meetingroombookingsys/actions/workflows/ci.yml)
[![Latest release](https://img.shields.io/github/v/release/nadarallen/meetingroombookingsys)](https://github.com/nadarallen/meetingroombookingsys/releases)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

A Flutter app for finding and booking meeting rooms, backed by Firebase Authentication and Firestore with a local SQLite cache.
It is a portfolio and learning project: read [Limitations](#limitations) before relying on it.

> **Screenshots and demo GIF: not captured yet.** They need a real device and a demo account. They will be added under `docs/media/`.
>
> | Login | Home | Rooms |
> |---|---|---|
> | pending | pending | pending |
>
> | Booking form | My bookings | Admin dashboard |
> |---|---|---|
> | pending | pending | pending |

## Download

No release has been published yet. Signed APKs will appear on the [Releases page](https://github.com/nadarallen/meetingroombookingsys/releases).
If you installed a debug-signed build earlier, uninstall it first: Android will not upgrade across signing keys.

## Verify the APK

Download the APK and its `.sha256` file into the same folder, then run (replace `<tag>` with the release tag):

```bash
sha256sum -c meetingroombookingsys-<tag>.apk.sha256
apksigner verify --print-certs meetingroombookingsys-<tag>.apk
```

- The first command must report `OK`. It shows the file matches the published checksum, not who built it.
- The `certificate SHA-256 digest` from the second command must match the one in the release notes. A later release with a different digest was signed with a different key.
- Android and Play Protect may warn about an "unknown app" because this APK is sideloaded and not distributed through Google Play.

## Features

- Email and password sign-up and sign-in, password reset, "remember me" and profile editing.
- Room list with search, plus admin create, edit and delete.
- Booking create, edit and cancel, with overlap checks.
- Local SQLite cache of rooms and bookings.
- Admin dashboard (overview, rooms, bookings, users, analytics) for accounts whose `role` is `admin`.
- Light and dark theme that follows the device setting or a saved choice.
- Map view and AI concierge chat, both of which need your own API keys.

## Architecture

```mermaid
flowchart LR
    UI["Pages"] --> VM["View models (Provider)"]
    VM --> Auth["AuthRepository"]
    VM --> Sync["DatabaseSyncManager"]
    VM -->|reads| Local["LocalDatabase (SQLite)"]
    Sync --> Local
    Sync --> Remote["FirestoreService"]
    Remote --> FS[("Cloud Firestore")]
    FS -->|snapshot listeners| Remote
    Auth --> FA["Firebase Authentication"]
    Auth --> FS
```

Some admin pages also call the local database and sync manager directly. The original feature-level description is in [ARCHITECTURE.md](ARCHITECTURE.md), and the testing, release and security notes are in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md). For a guided tour see [docs/LEARNING.md](docs/LEARNING.md).

## Testing and CI

```bash
flutter test --coverage
(cd firestore-tests && npm ci && npm test)   # Firestore rules, on the local emulator
```

Measured locally on 2026-12-23 with Flutter 3.47.9:

| Measure | Result | CI gate |
|---|---|---|
| Flutter tests | 112 passed | all pass |
| Line coverage, core logic (utils, database, view models, ML, AI, maps services) | 81.0% | at least 70% |
| Line coverage, all files in the report | 44.9% | at least 30% |

[CI](.github/workflows/ci.yml) runs a secret scan, format check, analysis, tests with coverage gates, a release APK build and the Firestore rules tests. The integration test runs only on manual dispatch. The `functions` job is allowed to fail. Tagged releases are built by [the release workflow](.github/workflows/release.yml); see [docs/RELEASING.md](docs/RELEASING.md).

## Security

See [SECURITY.md](SECURITY.md) for reporting, the Firebase security model and known findings. Access control lives in [firestore.rules](firestore.rules). The hardened rules protect a live project only after they are deployed.

## Limitations

Known defects:

- **Bookings read from Firestore lose their start and end times.** `Booking.fromCloudMap` does not convert Firestore `Timestamp` values and falls back to the current time, so synced bookings show wrong times.
- Sync can overwrite unsent local edits with the cloud copy, and a queued delete is re-sent as a create.
- The double-booking check is not atomic: two devices booking at the same moment can both succeed.
- Queued changes are retried only when the app starts, and the first cloud sync is not retried after you sign in.
- "Make Admin" in user management writes an `isAdmin` field that grants nothing. Set `role` in the Firebase console instead.
- The home screen's user management, settings and analytics shortcuts point to routes that do not exist. Use the dashboard tabs.
- There is no approval flow: new bookings stay `pending`, so recommendations and analytics that count only `confirmed` bookings stay empty.

Scope:

- Cloud Functions are an unmodified template. No functions are deployed by this project.
- The admin broadcast is simulated: it sends nothing to other devices.
- The AI concierge and Google Maps need your own keys and are not configured in release builds. Keys passed with `--dart-define` can be extracted from an APK.
- The security findings are fixed in this repository as described in [SECURITY.md](SECURITY.md), but the rules fix is not live until deployed.
- `storage.rules` denies everything, so room image uploads fail.
- Android is the only platform built and released by CI.

## License

[MIT](LICENSE)

## Original project notes

Meeting Room Booking System (Flutter)

Overview
- Clean architecture with feature modules (rooms, bookings, auth) and MVVM via Provider.
- Firebase Authentication for login/registration with Firestore-backed user profiles.
- Remember-me login via `shared_preferences`, password reset email flow, and profile editing.
- go_router navigation with guarded routes (splash -> auth -> app) and Material 3 theming (light/dark).
- Offline-first data layer (Sqflite + Firestore) with sync management.
- Google Maps view for visualising rooms with navigation hand-off to native maps.
- AI concierge chatbot powered by OpenAI or Gemini for booking assistance.

Structure
- `lib/core`: routing, theme, constants, shared utilities (e.g., validators).
- `lib/shared`: reusable widgets/services (notifications, local db, Firestore helpers, storage).
- `lib/features`: feature verticals (auth, rooms, bookings, home, splash) with domain + data + presentation layers.

Getting Started
1. Scaffold platform folders (if absent):
   ```bash
   flutter create .
   ```
2. Install dependencies:
   ```bash
   flutter pub get
   ```
3. Firebase setup:
   - Run `flutterfire configure` (Android/iOS/Web as needed).
   - Add generated config files to the platform folders.
   - Ensure a `users` collection exists in Firestore for profile data.
4. Android specifics:
   - Confirm `coreLibraryDesugaringEnabled true` with `desugar_jdk_libs:2.1.4` in `android/app/build.gradle(.kts)`.
   - Add `POST_NOTIFICATIONS` permission for Android 13+ if using local notifications.
5. AI API keys:
   - Provide an OpenAI key via `--dart-define=OPENAI_API_KEY=sk-...` (or replace the placeholder in `ai_config.dart`).
   - Optional: supply a Gemini key with `--dart-define=GEMINI_API_KEY=...` to use Google’s models instead.
6. Google Maps API keys:
   - Enable the Maps SDK for Android and iOS in Google Cloud.
   - Android: add the key to `android/app/src/main/AndroidManifest.xml` (`com.google.android.geo.API_KEY` meta-data).
   - iOS: call `GMSServices.provideAPIKey("<YOUR_KEY>")` in `ios/Runner/AppDelegate.swift`.
   - Web (optional): include the Maps JavaScript API script tag with your key in `web/index.html`.
7. Run the app:
   ```bash
   flutter run
   ```

Maps & Navigation
- Rooms accept latitude/longitude alongside textual locations.
- A dedicated map view (`/rooms/map`) renders markers for geo-tagged rooms.
- Tapping a marker reveals room details with a one-tap launch into Google Maps directions.
- Home and rooms list screens link straight to the map experience.

AI Concierge
- Accessible via the “AI Concierge” card on the home screen (`/chat` route).
- Summarises known rooms from the offline cache to ground responses.
- Supports either OpenAI Chat Completions or Gemini Generate Content depending on which key is supplied.
- Gracefully falls back with guidance if no API key is configured.

Auth Features
- Splash screen checks Firebase auth state and routes automatically.
- Login with email/password, remember-me toggle, and password reset link.
- Registration captures full name, employee ID, department, and persists to Firestore.
- Profile screen lets users review/edit details, with validation and loading/error feedback.
- Logout clears session and returns to the login flow.

Testing
- Widget tests: `flutter test`
- Add integration tests once Firebase emulators or a staging environment are configured (not included yet).

Next Ideas
- Hook bookings feature to Firestore and calendar/availability logic.
- Add role-based access control and approval flows for booking requests.
- Expand map filters (capacity, amenities) and explore indoor guidance.
- Add chat-specific analytics and fine-tune prompts per department.

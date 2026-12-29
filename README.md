# Meeting Room Booking System

> **Where the code is:** this page describes the newest version, on the [`t3/mrbs-m7-api`](https://github.com/nadarallen/meetingroombookingsys/tree/t3/mrbs-m7-api) branch. The `main` branch still has an earlier version, so check out that branch to run what you see here.

[![CI](https://github.com/nadarallen/meetingroombookingsys/actions/workflows/ci.yml/badge.svg)](https://github.com/nadarallen/meetingroombookingsys/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

Find a free meeting room, book it, and check in. A Flutter app with its own HTTP API (`server/`, Fastify and PostgreSQL).
The app keeps a local copy, so it opens and takes bookings without a connection and sends them later.

It is a portfolio and learning project that runs on your own computer: nothing is deployed, and no release is published yet.

## The app

| Home | Rooms | Room schedule |
|---|---|---|
| <img src="docs/media/home.png" width="220" alt="Home with the next booking, check-in and the rooms that are free now"> | <img src="docs/media/rooms.png" width="220" alt="Room list with search, filters and a bar for each room's day"> | <img src="docs/media/room.png" width="220" alt="Schedule of one room with free and booked times"> |

| Booking form | My bookings | No bookings yet |
|---|---|---|
| <img src="docs/media/booking-form.png" width="220" alt="Booking form with date, start time and length"> | <img src="docs/media/my-bookings.png" width="220" alt="My bookings with upcoming bookings and check-in"> | <img src="docs/media/empty-bookings.png" width="220" alt="Empty bookings page with the next step"> |

| Sign in | Admin dashboard | Large text |
|---|---|---|
| <img src="docs/media/login.png" width="220" alt="Sign-in page"> | <img src="docs/media/admin-dashboard.png" width="220" alt="Admin dashboard"> | <img src="docs/media/home-large-text.png" width="220" alt="Home with a large system font"> |

| Home, dark | My bookings, dark |
|---|---|
| <img src="docs/media/home-dark.png" width="220" alt="Home in the dark theme"> | <img src="docs/media/my-bookings-dark.png" width="220" alt="My bookings in the dark theme"> |

On tablets, home uses two columns, and the rooms page shows the list and the schedule side by side:

<img src="docs/media/home-tablet.png" width="420" alt="Home on a tablet in two columns"> <img src="docs/media/room-tablet.png" width="420" alt="Room list and schedule side by side on a tablet">

*These are the app's own screens drawn with made-up data, not photos of a device. Make them again with
`flutter test tool/readme_screenshots_test.dart`.*

## What it does

**For everyone**

- Sign up, sign in, change the profile, and set a new password with a one-time code from an admin.
- See which rooms are free now and until when. Search rooms and filter by size.
- Book, change and cancel. Two bookings can never overlap in a room: the database itself refuses it.
- Check in from 15 minutes before the booking starts. A booking nobody checks in to is released.
- Use it offline: changes wait in a queue on the phone and are sent when the server can be reached.
- Light and dark theme, large text, screen reader labels, phone and tablet layouts.

**For admins**

- Add, change and remove rooms and their equipment.
- See all bookings, approve them, and look at usage numbers.
- Give or take the admin role, deactivate accounts, and create password reset codes.
- Set business hours, longest booking, how far ahead people can book, and how bookings are confirmed.

## How it works

```mermaid
flowchart LR
    UI["Flutter pages"] --> VM["View models (Provider)"]
    VM -->|reads| Local[("SQLite on the phone")]
    VM --> Sync["Sync and outbox"]
    Sync --> Local
    Sync -->|"HTTPS + JWT"| API["Fastify API (server/)"]
    API --> PG[("PostgreSQL 17")]
    Job["Job, once a minute"] --> PG
```

What happens when someone books a room:

1. **Pick a time.** The room page draws the day from the copy on the phone, so it opens at once, also without a connection.
2. **Save on the phone.** The booking is stored in SQLite and added to a queue of changes that still have to be sent (the outbox).
3. **Send.** When the server can be reached, the queue is sent first and new data is fetched after it. Without a connection it waits, and the app tries again later.
4. **Check on the server.** The API checks who is asking and applies the rules: business hours, longest booking, how far ahead.
5. **Refuse overlaps.** PostgreSQL itself rejects a second booking for the same room at an overlapping time. If two people book at the same moment, one gets the room and the other sees a conflict.
6. **Check in.** Unless the admin chose another way to confirm bookings, the user checks in from 15 minutes before the start until 15 minutes after it. A job runs every minute and releases bookings nobody checked in to.

| Part | Built with | Code |
|---|---|---|
| App | Flutter 3.47.9, Provider, SQLite | `lib/` |
| API | Node.js 22, Fastify 5, TypeBox | `server/src/` |
| Data | PostgreSQL 17 with an exclusion constraint on bookings | `server/migrations/` |

More: [architecture](docs/ARCHITECTURE.md), [API contracts](docs/API_CONTRACTS.md), [guided tour](https://github.com/nadarallen/meetingroombookingsys/blob/t3/mrbs-m7-api/docs/LEARNING.md), [server](https://github.com/nadarallen/meetingroombookingsys/blob/t3/mrbs-m7-api/server/README.md), [releasing](https://github.com/nadarallen/meetingroombookingsys/blob/t3/mrbs-m7-api/docs/RELEASING.md).

## Run it

You need Docker, Flutter 3.47.9 and an Android emulator.

1. Start the server. It listens on `http://127.0.0.1:8080`:

   ```sh
   cd server
   # Only once: make the two secrets. Git ignores this file.
   printf 'JWT_SECRET=%s\nPOSTGRES_PASSWORD=%s\n' "$(openssl rand -hex 32)" "$(openssl rand -hex 16)" > .env
   docker compose up -d --build --wait
   cd ..
   ```

   Keep `server/.env`: the database remembers the password from the first start.

2. Start the app in the emulator (`10.0.2.2` is your computer as the emulator sees it):

   ```sh
   flutter pub get
   flutter run --dart-define=API_BASE_URL=http://10.0.2.2:8080
   ```

3. Sign up in the app. Then open a second terminal in the project folder and make that account an admin:

   ```sh
   cd server && docker compose exec api npm run make-admin -- you@example.com
   ```

Release builds accept only an `https://` address. The map and the assistant need your own keys and stay off without them; see [setup_api_keys.md](setup_api_keys.md).

## Tests

| What | Command |
|---|---|
| App: 346 tests | `flutter test` |
| App against a running server | `MRBS_LIVE_URL=http://127.0.0.1:8080 flutter test test_live/api_contract_test.dart` |
| Server, with a test database (see below) | `cd server && npm ci && npm run lint && npm run typecheck && npm test` |

[CI](.github/workflows/ci.yml) checks format, analysis, tests, line coverage and a release build of the app, and lint, types, tests and build of the server.

The server's API tests need an empty PostgreSQL 17 database whose address is in `TEST_DATABASE_URL`:

```sh
docker run -d --rm --name mrbs-test-db -p 127.0.0.1:55432:5432 -e POSTGRES_USER=mrbs -e POSTGRES_PASSWORD=mrbs -e POSTGRES_DB=mrbs_test postgres:17-alpine
cd server && TEST_DATABASE_URL=postgres://mrbs:mrbs@127.0.0.1:55432/mrbs_test npm test
docker stop mrbs-test-db
```

## Security

- Sign-in uses access tokens that last 15 minutes and refresh tokens that change with every use. The refresh token is stored in the app's private storage.
- The server checks every rule again: roles, business hours, length, how far ahead, and overlaps.
- Other people see that a room is taken, not the title or the notes of the booking.
- Values passed with `--dart-define` can be read from an APK, so never put a key in a build you share.

Report problems as described in [SECURITY.md](SECURITY.md).

## Limits

- No email, no push messages and no live updates. Booking reminders are not sent. The admin's broadcast page is a simulation and says so.
- One site with one time offset for all rooms. A booking can't cross midnight.
- Not tried on a physical phone. Android is the only platform that is built.
- Accounts and bookings of the old Firebase version are not moved over.
- `functions/` and `meetingroombookingsys/` are unused templates from that version.

## License

[MIT](LICENSE)

---

<details>
<summary><b>Older notes, from before the app had its own server</b> (kept for history; Firebase is no longer used)</summary>

# Meeting Room Booking System

[![CI](https://github.com/nadarallen/meetingroombookingsys/actions/workflows/ci.yml/badge.svg)](https://github.com/nadarallen/meetingroombookingsys/actions/workflows/ci.yml)
[![Latest release](https://img.shields.io/github/v/release/nadarallen/meetingroombookingsys)](https://github.com/nadarallen/meetingroombookingsys/releases)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

A Flutter app for finding and booking meeting rooms, backed by a Fastify/PostgreSQL HTTP API (`server/`) with a local SQLite cache and outbox.
It is a portfolio and learning project: read [Limitations](#limitations) before relying on it.
Run live API contract tests with `MRBS_LIVE_URL=http://127.0.0.1:3000 flutter test test_live/api_contract_test.dart`.

## Architecture (current)

```
Flutter App (Provider + SQLite cache/outbox)
   │  HTTPS + JWT (refresh token in app-private storage)
   ▼
Fastify 5 API (server/, TypeBox, pg) ──▶ PostgreSQL 17 (exclusion constraint on bookings)
                                    └──▶ Background no-show / expiry job
```

## Running app and server together

1. Start PostgreSQL 17 and run the server in `server/` (`npm run dev` with `DATABASE_URL` and `JWT_SECRET` set).
2. Run the Flutter app pointing at the server: `flutter run --dart-define=API_BASE_URL=http://10.0.2.2:3000` (Android emulator) or `https://...` for release builds.

## Limitations (current)

- No email delivery, no push notifications (FCM removed; booking reminders are not sent yet), and no realtime updates.
- Not deployed to production; refresh token is stored in app-private `SharedPreferences`.
- Existing Firebase accounts and bookings are not migrated.
- Not tested on a physical phone.

## Screenshots

| Login | Home | Rooms |
|---|---|---|
| <img src="docs/media/login.png" width="220" alt="Login screen with app title, email, and password fields"> | <img src="docs/media/home.png" width="220" alt="Home screen showing today's availability day bars, next booking, and sync status"> | <img src="docs/media/rooms.png" width="220" alt="Rooms list with search, filter chips, and day bars"> |

| Room schedule | Booking form | My bookings |
|---|---|---|
| <img src="docs/media/room.png" width="220" alt="Room detail screen with day schedule and booking action"> | <img src="docs/media/booking-form.png" width="220" alt="Booking form with date, start time, and duration presets"> | <img src="docs/media/my-bookings.png" width="220" alt="My bookings screen showing upcoming bookings, pending sync, and check-in"> |

| Admin dashboard | Home (dark theme) |
|---|---|
| <img src="docs/media/admin-dashboard.png" width="220" alt="Admin dashboard with overview, users, bookings, analytics, and settings"> | <img src="docs/media/home-dark.png" width="220" alt="Home screen in dark theme"> |

Rendered from the app's own screens with sample data, not photographed on a device. Regenerate with `flutter test tool/readme_screenshots_test.dart`.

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
- Bottom navigation (Home, Rooms, My bookings, and Admin for admins).
- Room list with search, plus admin create, edit and delete.
- Booking create, edit and cancel, with overlap checks, check-in, and My bookings with upcoming and history tabs.
- Three confirmation modes (auto-confirm with check-in as the default, admin approval, auto-confirm only) chosen in admin settings.
- Booking limits (business hours, maximum length, how far ahead).
- Local SQLite cache of rooms and bookings; offline changes are queued and sent later.
- Admin dashboard (overview, rooms, bookings, users, analytics, settings) for accounts whose `role` is `admin`, with role and deactivate controls.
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

Some admin pages also call the local database and sync manager directly. The original feature-level description is in [ARCHITECTURE.md](ARCHITECTURE.md), and the testing, release and security notes are in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md). For a guided tour see [docs/LEARNING.md](https://github.com/nadarallen/meetingroombookingsys/blob/t3/mrbs-m7-api/docs/LEARNING.md).

## Testing and CI

```bash
flutter test --coverage
(cd firestore-tests && npm ci && npm test)   # Firestore rules, on the local emulator
```

Measured locally on 2026-12-25 with Flutter 3.47.9:

| Measure | Result | CI gate |
|---|---|---|
| Flutter tests | 218 passed | all pass |
| Firestore rules tests | 37 passed | all pass |
| Line coverage, core logic (utils, database, view models, ML, AI, maps services) | 85.5% | at least 70% |
| Line coverage, all files in the report | 68.9% | at least 30% |

[CI](.github/workflows/ci.yml) runs a secret scan, format check, analysis, tests with coverage gates, a release APK build and the Firestore rules tests. The integration test runs only on manual dispatch. The `functions` job is allowed to fail. Tagged releases are built by [the release workflow](https://github.com/nadarallen/meetingroombookingsys/blob/t3/mrbs-m7-api/.github/workflows/release.yml); see [docs/RELEASING.md](https://github.com/nadarallen/meetingroombookingsys/blob/t3/mrbs-m7-api/docs/RELEASING.md).

## Security

See [SECURITY.md](SECURITY.md) for reporting, the Firebase security model and known findings. Access control lives in [firestore.rules](firestore.rules). The hardened rules protect a live project only after they are deployed.

## Limitations

Known limitations:

- Double booking is blocked by the security rules as well as the app ([ADR 0002](https://github.com/nadarallen/meetingroombookingsys/blob/t3/mrbs-m7-api/docs/decisions/0002-slot-lock-integrity.md)). The rules are tested on the Firestore emulator only and are not deployed yet; bookings made before them must be deleted or backfilled first.
- One site only: the day is fixed to UTC+05:30, and a booking can't cross midnight.
- The rules enforce the maximum length; business hours and the booking horizon are checked by the app only.
- Every signed-in user can read all bookings, including titles and notes.
- A signed-in account without a user document counts as active.
- Not tested on a physical device.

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
- `lib/shared`: reusable widgets/services (notifications, local db, storage).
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

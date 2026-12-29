# Security Policy

## Reporting a Vulnerability

Please report security vulnerabilities privately through **GitHub private vulnerability reporting** (the repository's **Security -> Advisories -> Report a vulnerability** flow). Do not open public issues for suspected security flaws.

Include a clear description of the issue, reproduction steps, and affected files or rules so the maintainer can reproduce and triage it.

## Security model

- Firebase, Firestore rules, and FCM have been removed.
- Authentication uses JWT access tokens and refresh tokens stored in app-private `SharedPreferences`.
- Release builds require `https://` `API_BASE_URL` (`MRBS_API_BASE_URL`); cleartext HTTP is enabled only in the Android debug manifest.
- `android:allowBackup="false"` is set in `AndroidManifest.xml`.
- The server checks roles and booking rules on every request. A PostgreSQL exclusion constraint makes overlapping bookings impossible.
- Other members never receive the title or notes of a booking; only its owner and admins do.
- Password reset codes are created by an admin, work once and expire after 30 minutes.

## Build-Time Keys (`--dart-define`)

Keys passed with `--dart-define` (read via `String.fromEnvironment` in `lib/core/config/ai_config.dart`) are compiled into the app binary and **keys passed with `--dart-define` are extractable** from APKs using standard inspection tools (such as `strings`).

- Never pass `OPENAI_API_KEY`, `GEMINI_API_KEY`, or a Google Maps API key when building release or shared APKs.
- Never hard-code secret keys in source code.
- Distributed release APKs ship without AI or Maps keys configured.

## Findings of the first review (Firebase version)

The app no longer uses Firebase, so F2, F3 and F7 concern files that are gone from this version. They still matter for a Firebase project that was set up with the old version. The old client key (F1) stays in the git history.

Findings from the security review (`docs/ARCHITECTURE.md` §5):

| ID | Finding | Severity | Status | Owner |
|---|---|---|---|---|
| F1 | Firebase Android API key is committed in `android/app/google-services.json` and git history (no history rewrite needed; public by design) | Low (if restricted) | Pending key restriction in Google Cloud Console (package + SHA-1s + Firebase APIs); optional App Check later | maintainer |
| F2 | Self-registration allowed `role: 'admin'`, `firestore.rules` permitted arbitrary role/collection writes, and `/admin` lacked a router guard | High | Fixed in code and rules (admin switch removed, `/admin` guarded, `firestore.rules` hardened with emulator tests); fixed in the repo only; **not live until the rules are deployed**. Before or right after the deploy, check the `users` collection for `role == 'admin'` and demote any account you do not expect, because the old rules let anyone register as admin and the new rules keep an existing role | maintainer |
| F3 | `firebase.json` declares two Cloud Functions codebases (`functions/` and `meetingroombookingsys/`), though neither exports deployed functions | Medium (cost) | Verify Firebase project billing plan (stay on Spark free tier or configure a Blaze budget alert) | maintainer |
| F4 | AI keys via `--dart-define` or hard-coding (`setup_api_keys.md` Method 2) are embedded in compiled binaries | Medium (if used in release) | Mitigated: warning banner added to `setup_api_keys.md`; release builds ship without AI keys; CI hygiene check planned | maintainer |
| F5 | Google Maps API key is a placeholder in `AndroidManifest.xml` | Info | Accepted: release builds ship without a Maps key to avoid billing-account requirements | maintainer |
| F6 | `NotificationService` logged the FCM token via `debugPrint`, and `BroadcastNotificationPage` logged user emails via `debugPrint` | Low | Solved in M7-08: FCM was removed and `BroadcastNotificationPage` no longer logs user emails | maintainer |
| F7 | `storage.rules` denies all reads and writes | Info | Safe by default: storage uploads fail closed until storage rules are designed | maintainer |

## The old Firebase version

Versions before M7 included `android/app/google-services.json`. **Firebase client config is public by design; access is controlled by Security Rules and API-key restrictions**, not by keeping the client config file secret.

- **Firestore & Storage:** Data access and privilege boundaries are enforced server-side in `firestore.rules` and `storage.rules`. Client-side UI checks (such as route guards) are convenience UX only and do not replace Security Rules.
- **API-key restrictions:** The Firebase Android API key should be restricted in Google Cloud Console to this application's package name (`com.example.meeting_room_booking`), its debug and release SHA-1 fingerprints, and the specific Firebase APIs used by the app.

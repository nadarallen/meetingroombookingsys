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

## 4. Firestore data and rules (proposed, only if D2 = yes)

Collections stay as they are today (`users`, `rooms`, `bookings`, `amenities`, `notifications`), and so do the field names. Rule intent:

| Collection | Read | Create | Update | Delete |
|---|---|---|---|---|
| `users/{uid}` | self, or admin | self, with `role == 'member'` | self, with `role` unchanged; or admin | admin |
| `rooms/*`, `amenities/*` | signed-in | admin | admin | admin |
| `bookings/*` | signed-in | signed-in, with `userId == auth.uid` and the existing field checks | owner or admin, with `userId` unchanged | owner or admin |
| `notifications/*` | target user, or admin | admin | target user (only `read`/`readAt` fields), or admin | admin |

`isAdmin()` = `get(/databases/$(database)/documents/users/$(request.auth.uid)).data.role == 'admin'`. Custom claims would be better, but they need the Admin SDK and a server (out of scope). Admins are promoted by hand in the Firebase console (U-6).

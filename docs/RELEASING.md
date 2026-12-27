# Releasing meetingroombookingsys

This guide covers setting up Android release signing, configuring GitHub secrets, hardening Firebase before shipping, and cutting a signed release via `.github/workflows/release.yml`.

## 1. Generate and back up the release keystore (U-1)

Create a PKCS12 keystore **outside** the repository:

```bash
keytool -genkeypair -v -keystore ~/mrbs-release.jks -alias mrbs -keyalg RSA -keysize 4096 -validity 10000
```

> [!IMPORTANT]
> **Store and key passwords must be identical.** Modern `keytool` creates PKCS12 keystores where separate `-keypass` values are ignored or cause signing failures. Use the same value for `MRBS_KEYSTORE_PASSWORD` and `MRBS_KEY_PASSWORD`.

> [!CAUTION]
> **Never lose this keystore, and never commit it.** Losing `~/mrbs-release.jks` permanently breaks upgrades for existing installs (Android rejects updates signed by a different key). Store an encrypted backup offline outside this repository.

## 2. Configure GitHub secrets and certificate variable (U-2)

Encode the keystore and set the four required repository secrets plus the non-secret expected certificate SHA-256 variable:

```bash
base64 -w0 ~/mrbs-release.jks | gh secret set MRBS_KEYSTORE_BASE64
gh secret set MRBS_KEYSTORE_PASSWORD
gh secret set MRBS_KEY_ALIAS    # enter: mrbs
gh secret set MRBS_KEY_PASSWORD # must match MRBS_KEYSTORE_PASSWORD
```

Inspect the keystore fingerprints:

```bash
keytool -list -v -keystore ~/mrbs-release.jks -alias mrbs
```

Copy the `SHA256:` fingerprint from that output and set the non-secret repository variable `MRBS_CERT_SHA256`:

```bash
gh variable set MRBS_CERT_SHA256 --body "<SHA256_FROM_KEYTOOL>"
```

The release workflow fails immediately if any `MRBS_*` secret or `MRBS_CERT_SHA256` is empty, and `tool/verify_release.sh` fails the release if the built APK's `apksigner` SHA-256 digest does not match `MRBS_CERT_SHA256` (preventing an accidental debug-signed release).

## 3. Restrict the Firebase Android API key (U-4)

Copy the `SHA1:` fingerprint from `keytool -list -v -keystore ~/mrbs-release.jks -alias mrbs`, then in Google Cloud Console -> **APIs & Services -> Credentials**:

1. Restrict the Android API key to Android apps with package `com.example.meeting_room_booking` and add **both** the debug SHA-1 and the release SHA-1.
2. Restrict API targets to only the Firebase APIs in use (do **not** enable the Generative Language API).

## 4. Release order (U-6, U-5)

Run these steps in order for the first public release:

1. **Back up the live Firestore rules** from the Firebase Console before changing anything (rollback snapshot).
2. **Deploy the hardened rules** (never run bare `firebase deploy`):
   > On hold until Allen approves the deploy. First delete existing `bookings` and `slotLocks` (or backfill `status`, an integer `day`, integer `slots` and the day documents); the rules can't protect bookings they don't know about. Deploy the rules before anyone uses the new build. Older app builds can no longer book, move, cancel or delete after the deploy, so everyone must update.
   ```bash
   firebase deploy --only firestore:rules
   ```
3. **Audit admins** in the Firestore `users` collection for any unexpected `role == 'admin'` documents created before the deploy, **demote any unexpected accounts**, and promote only the intended admin account(s).
4. **Harden the GitHub repository** under **Settings**:
   - Create the **`release` environment** (**Environments -> New environment -> `release`**) and enable **Required reviewers** so tag builds require manual approval before accessing signing secrets.
   - Enable **Secret scanning** and **Push protection** (Code security).
   - Enable **Immutable releases** (Releases).
5. **Merge, wait for green CI, then tag and push**:
   - Merge the release branch into `main` and wait for the `CI` workflow on `main` to pass completely.
   - Ensure `pubspec.yaml` `version:` (ignoring `+build`, e.g., `1.0.0+2`) matches the tag without `v` (`v1.0.0`). Tags containing `-` (e.g., `v1.0.0-rc1`) are published as GitHub pre-releases and are not marked latest.
   - Push `main`, then create and push the tag:
     ```bash
     git tag v1.0.0
     git push origin v1.0.0
     ```

### Recovering from a failed tag run

- If the workflow fails **before** publishing a release (or leaves only a draft release), delete the draft release (if any) and delete the tag manually on GitHub or via `git push origin :refs/tags/<tag>` (maintainer action only), fix the issue on `main`, and re-tag after CI is green.
- If a release was already published with **Immutable releases** enabled, it cannot be overwritten or re-tagged; bump the version in `pubspec.yaml` and cut the next tag (e.g., `v1.0.1`).

## 5. User upgrade note

Because earlier local/CI builds were debug-signed, **existing debug-signed installs must be uninstalled** before installing `v1.0.0` (Android rejects in-place upgrades when the signing certificate changes).

## 6. Local verification commands

```bash
bash tool/verify_release.sh version v1.0.0 pubspec.yaml
bash tool/test_verify_release.sh
$ANDROID_HOME/build-tools/36.0.0/apksigner verify --print-certs build/app/outputs/flutter-apk/app-release.apk
```


## M7 Release Notes

- Release builds require repository variable `MRBS_API_BASE_URL` starting with `https://`, passed via `--dart-define=API_BASE_URL="$MRBS_API_BASE_URL"`.
- Firestore rules tests and `google-services.json` are removed.

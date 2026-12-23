# M4-M5 preflight: signed release, rules deploy, README

- **Slug:** m4-m5-preflight · **Date:** 2026-12-23 · **Author role:** researcher · **Repo state read:** `c099b42`
- **Decision it feeds:** the M4 and M5 briefs, U-1..U-7, ADR 0001

## Summary
- **Recommendation:** go ahead with M4, but move Flutter 3.47.4 → **3.47.9** first. 3.47.4 ships a published high-severity TLS flaw into Android APKs.
- Stay on the 3.47 line, AGP 9.1.0 and Kotlin 2.4.0 for v1.0.0. Do not take Flutter 3.50 or the FlutterFire majors now.
- The planned release workflow is sound. It needs five guards: signer check, version compare without `+build`, one password, exact `apksigner` path, pinned runner.
- U-6 is safe with `--only firestore:rules`. The admin audit matters as much as the deploy.
- **Confidence:** high on versions and advisories (read from registries and vendor advisories). Medium on build compatibility, because the 3.47.9 upgrade was not built here.
- **Could change the answer:** a failed rebuild on Flutter 3.47.9, or the 2027 Android developer verification rollout.

All web sources were accessed 2026-12-22/23 (UTC). The date in brackets is the publication, release or "last updated" date of the source. "Undated" means the page shows none.

## 1. Repo state that differs from TASKS.md

| Finding | Evidence |
|---|---|
| `main` is **already pushed**: remote `main` = `c099b42`. TASKS.md still says the push awaits the user. | `git ls-remote origin` (2026-12-22) |
| CI has run on that commit. In `app`, everything up to and including tests, coverage gates and the define check passed. `rules` passed. `functions` failed, as expected (D7). | [run 51172033639](https://github.com/nadarallen/meetingroombookingsys/actions/runs/51172033639) (2026-12-22) |
| The `Build release APK` step of that run: **passed** in 7 min 22 s on Ubuntu 26.04, and so did the embedded-key check. This is the first CI proof of the APK build; TASKS.md still lists it as unverified. | same run |
| Dependabot opened PRs #2-#7: fl_chart 1.3.2, intl 0.20.3, go_router 18.2.1, google_maps_flutter 2.20.1, cupertino_icons 2.0.0, flutter_polyline_points 3.1.0. #7 fails static analysis, #3 and #5 passed their PR runs, and the rest were still running at 21:27 UTC. | [pull requests](https://github.com/nadarallen/meetingroombookingsys/pulls) (2026-12-22) |
| The repo is public. Secret scanning, push protection and Dependabot security updates are all **disabled**. Immutable releases are off. There are no tags and no releases. | GitHub REST API for the repo (2026-12-22) |

AGENTS.md §4 says runtime dependencies stay unchanged, so none of the Dependabot PRs belong in v1.0.0.

## 2. Flutter and Dart

| Item | In use | Current | Source |
|---|---|---|---|
| Flutter stable | 3.47.4 (2026-09-11) | 3.50.4 (2026-12-21); last 3.47 patch is 3.47.9 (2026-10-29) | [release feed](https://storage.googleapis.com/flutter_infra_release/releases/releases_linux.json) |
| Dart | 3.13.3 | 3.14.4; 3.47.9 ships 3.13.7 | same feed |

**Must fix: [GHSA-frr6-h895-5pxp](https://github.com/dart-lang/sdk/security/advisories/GHSA-frr6-h895-5pxp) (high, 2026-10-23).**
- Compromised eMudhra intermediate CAs let a network attacker forge TLS certificates that `dart:io` accepts on Android.
- Affected: Flutter stable below 3.47.8, Dart below 3.13.7. The fix is compiled in, so the APK must be **rebuilt** with a patched SDK.
- This app is exposed: `room_list_page.dart` loads remote images, and the AI and directions services use `package:http`. Both use `dart:io` on Android (inference from the code). Native Firebase SDK traffic does not use `dart:io` (inference).
- The Dart 3.13.7 notes confirm the BoringSSL change: [Dart changelog](https://github.com/dart-lang/sdk/blob/stable/CHANGELOG.md#3137) (2026-10-22).

**Why 3.47.9 and not 3.50.4:**
- 3.50 raises the minimums to AGP 9.1.1, Gradle 9.3.1 and KGP 2.4.10. This project has AGP 9.1.0 and KGP 2.4.0, so it would fail validation or warn: [minimum build tools](https://docs.flutter.dev/release/breaking-changes/android-build-tool-minimum-versions) (3.50, 2026-11-11).
- 3.50 moves the Flutter Gradle plugin to AGP's Variant API: [guide](https://docs.flutter.dev/release/breaking-changes/flutter-gradle-plugin-variant-api) (3.50). Migration bugs are still tracked in [flutter#196689](https://github.com/flutter/flutter/issues/196689) (opened 2026-11-16, open).
- 3.47.9 has the same Gradle, AGP and Kotlin template versions as 3.47.4: [gradle_utils.dart at 3.47.9](https://github.com/flutter/flutter/blob/3.47.9/packages/flutter_tools/lib/src/android/gradle_utils.dart) (2026-10-29). The change should be a version bump only (inference).
- Cost: Flutter hotfixes only the latest stable, so 3.47 will get no more fixes: [Flutter changelog](https://github.com/flutter/flutter/blob/stable/CHANGELOG.md) (2026-12-21). Plan 3.50 after v1.0.0.

The version is pinned in `ci.yml` (twice), AGENTS.md §5 and the plan's conventions. The local SDK at `~/Apps/flutter` is also 3.47.4.

## 3. Packages

**Advisories:** all 145 packages in `pubspec.lock` were checked with the [OSV API](https://google.github.io/osv.dev/post-v1-querybatch/) (2026-12-22). **No known advisories.** A control query (`http` 0.13.0) did return one, so the check works.

| Package | Locked | Latest (published) | Note |
|---|---|---|---|
| firebase_core | 4.15.2 | [5.3.0](https://pub.dev/packages/firebase_core) (2026-12-14) | major |
| firebase_auth | 6.7.1 | [7.2.0](https://pub.dev/packages/firebase_auth) (2026-12-14) | major |
| cloud_firestore | 6.10.2 | [7.3.0](https://pub.dev/packages/cloud_firestore) (2026-12-14) | major |
| firebase_messaging | 16.7.1 | [17.2.0](https://pub.dev/packages/firebase_messaging) (2026-12-14) | major |
| firebase_storage | 13.6.1 | [14.2.0](https://pub.dev/packages/firebase_storage) (2026-12-14) | major |
| flutter_local_notifications | 19.5.0 | [23.2.0](https://pub.dev/packages/flutter_local_notifications) (2026-12-15) | four majors behind |
| file_picker | 8.3.7 | [13.6.3](https://pub.dev/packages/file_picker) (2026-12-13) | five majors behind |
| go_router | 16.2.5 | [18.2.1](https://pub.dev/packages/go_router) (2026-12-14) | two majors behind |

- FlutterFire's new majors move to Firebase Android SDK 35 and iOS SDK 13, with minSdk 24: [firebase_core changelog](https://github.com/firebase/flutterfire/blob/main/packages/firebase_core/firebase_core/CHANGELOG.md) (5.0.0). The app's minSdk is already 24 (Flutter 3.47.4 default).
- Nothing in M4 or M5 needs them. Upgrade after v1.0.0, all Firebase packages together.

## 4. Android build and signing

### Toolchain

| Item | In use | Current | Source |
|---|---|---|---|
| AGP | 9.1.0 | 9.5.3 | [Google Maven metadata](https://dl.google.com/dl/android/maven2/com/android/tools/build/gradle/maven-metadata.xml) (read 2026-12-22) |
| Gradle | 9.3.1 (2026-01-29) | 9.9.4 (2026-12-10) | [Gradle versions](https://services.gradle.org/versions/all) |
| Kotlin | 2.4.0 | 2.5.0 stable | [Maven Central metadata](https://repo1.maven.org/maven2/org/jetbrains/kotlin/kotlin-gradle-plugin/maven-metadata.xml) (2026-12-22) |
| google-services plugin | 4.4.2 | 4.6.0 | [Google Maven metadata](https://dl.google.com/dl/android/maven2/com/google/gms/google-services/maven-metadata.xml) (2026-11-11) |

AGP 9.1 needs Gradle 9.3.1, build-tools 36.0.0 and JDK 17: [AGP 9.1 notes](https://developer.android.com/build/releases/agp-9-1-0-release-notes) (April 2026). The project matches. Commits `327b863` and `9750308` record a successful local release build (64.4 MB) on this toolchain, and CI has now built it too.

**Gradle advisories.** Gradle 9.3.1 is in the affected range of 12 advisories published October to December 2026. The open-source fix for all of them is 9.9.4.

| Advisory | Severity (date) | Applies here? |
|---|---|---|
| [GHSA-586q-8676-p43g](https://github.com/gradle/gradle/security/advisories/GHSA-586q-8676-p43g) plugin accessor code injection | critical (2026-12-10) | Only through precompiled script plugins. The app has none. Flutter's included build does apply `kotlin-dsl`; whether it meets the condition was not established. A malicious jar on that classpath would be needed. |
| [GHSA-3cfg-jpcr-gfp3](https://github.com/gradle/gradle/security/advisories/GHSA-3cfg-jpcr-gfp3) version catalog code injection | critical (2026-11-10) | No version catalogs found in the app or Flutter's Gradle folder. |
| [GHSA-882j-w269-vr32](https://github.com/gradle/gradle/security/advisories/GHSA-882j-w269-vr32) `includeModule` filter | high (2026-12-10) | `includeModule` is not used. |
| [GHSA-j5m7-59rp-24f5](https://github.com/gradle/gradle/security/advisories/GHSA-j5m7-59rp-24f5) falls through to the next repository on TLS failure | high (2026-10-07) | Possible, but the repositories are only Google and Maven Central. |
| Daemon advisories, e.g. [GHSA-xwqc-3h47-hg64](https://github.com/gradle/gradle/security/advisories/GHSA-xwqc-3h47-hg64) | high (2026-10-07) | Need another local user. Low risk on a single-user PC or a fresh runner. |

Trade-off: Gradle 9.9.4 is tested with AGP 9.0 to 9.5 ([compatibility](https://docs.gradle.org/current/userguide/compatibility.html), current docs, undated), but Flutter 3.47.9 lists 9.3.1 as its highest known version (same `gradle_utils.dart` as above). Low practical exposure, so try it in its own commit and drop it if the build fails. The wrapper file is outside M4-01's owned paths.

### Signing details the plan should state

1. **Fallback hides failures.** The contract falls back to debug signing when the env var is missing. A broken secret would then publish a debug-signed APK. `apksigner verify` succeeds on a debug-signed APK too, so the job must compare the certificate SHA-256 with an expected value. `--print-certs` prints it: [apksigner](https://developer.android.com/tools/apksigner) (undated).
2. **Version compare.** `pubspec.yaml` will say `1.0.0+2` and the tag `v1.0.0`. Strip `v` and `+build` before comparing. The part after `+` is the Android build number: [Flutter Android deployment](https://docs.flutter.dev/deployment/android) (2026-11-25).
3. **One password.** The plan's `keytool` command creates a PKCS12 store. A test here with the local `keytool` printed "Different store and key passwords not supported for PKCS12 KeyStores. Ignoring user-specified -keypass value." So `MRBS_KEY_PASSWORD` must equal `MRBS_KEYSTORE_PASSWORD`, or signing will fail in a confusing way (last part is inference).
4. **`apksigner` path.** Call it as `$ANDROID_HOME/build-tools/36.0.0/apksigner`. Build-tools 36.0.0 is on the runner image: [Ubuntu 26.04 image](https://github.com/actions/runner-images/blob/main/images/ubuntu/Ubuntu2604-Readme.md) (image 20261214). It is also installed locally.
5. **Empty-secret check.** Secrets can't be used directly in `if:`, and an unset secret becomes an empty string. Map them to env vars and test them in a shell step: [Using secrets](https://docs.github.com/en/actions/how-tos/write-workflows/choose-what-workflows-do/use-secrets) (undated).
6. **Key loss is permanent.** Without Play App Signing, losing the key means no more updates: [App signing](https://developer.android.com/studio/publish/app-signing) (undated). Android recommends 25+ years of validity; the plan's 10,000 days is about 27.
7. **Existing installs.** A phone with a debug-signed copy must uninstall it before installing v1.0.0, because the signer changes. Say so in the release notes.

Android 17 adds a post-quantum hybrid signing scheme (v3.2) for self-managed keys: [Flutter Android deployment](https://docs.flutter.dev/deployment/android) (2026-11-25). Not needed for a first release.

### Play and developer verification

- **Play target level:** since 2026-08-31, new apps and updates must target API 36: [target SDK](https://developer.android.com/google/play/requirements/target-sdk) (2026-12-22). Flutter 3.47.4 defaults to target and compile SDK 36, so the app already complies. Play is out of scope anyway.
- **Developer verification affects sideloaded APKs.** Checks began 2026-09-30 for participating stores in Brazil, Indonesia, Singapore and Thailand, and expand globally in 2027: [overview](https://developer.android.com/developer-verification) (undated, lists the milestones). No date for India was found.
- Direct sideloading was not affected by the September step: [FAQ](https://developer.android.com/developer-verification/guides/faq) (entry of 2026-06-18). ADB installs stay exempt (entry of 2025-09-11).
- Options once it applies:

| Option | Cost and ID | Limit | Fit |
|---|---|---|---|
| Do nothing | free | Users need ADB or the one-time "advanced flow" | Fine for v1.0.0 today |
| [Limited distribution account](https://developer.android.com/developer-verification/guides/limited-distribution) (2026-12-01) | free, no government ID | 50 authorised devices | Good for demos, not a public download |
| Full distribution account ([FAQ](https://developer.android.com/developer-verification/guides/faq), entry of 2026-03-25) | $25, ID check | none stated | Conflicts with the free-only rule |

- **D8 risk:** registration is per package name and signing key, and a name already in use by others may be refused ([FAQ](https://developer.android.com/developer-verification/guides/faq), entry of 2026-03-19). `com.example.meeting_room_booking` is a template-style name, so refusal is plausible, but no source confirms a `com.example` rule. Changing the ID after v1.0.0 makes it a different app, so the cheapest time to change it is before the first release.

### iOS
Out of scope. `ios/**` is read-only in this pass and no M4 or M5 task builds it.

## 5. CI actions and runners

Every pinned action is at its latest release, each pinned SHA matches its tag, and none has a published repository advisory (GitHub API, 2026-12-22).

| Action | Pinned = latest | Released |
|---|---|---|
| [actions/checkout](https://github.com/actions/checkout/releases) | v7.0.1 | 2026-07-20 |
| [actions/setup-java](https://github.com/actions/setup-java/releases) | v6.3.0 | 2026-11-14 |
| [actions/setup-node](https://github.com/actions/setup-node/releases) | v7.2.0 | 2026-12-02 |
| [subosito/flutter-action](https://github.com/subosito/flutter-action/releases) | v2.24.0 | 2026-12-13 |
| [actions/upload-artifact](https://github.com/actions/upload-artifact/releases) | v7.0.2 | 2026-10-07 |
| [android-emulator-runner](https://github.com/ReactiveCircus/android-emulator-runner/releases) | v2.38.0 | 2026-07-05 |

- **Runner:** `ubuntu-latest` moved to Ubuntu 26.04 between 2026-10-19 and 2026-11-19: [GitHub changelog](https://blog.github.com/changelog/2026-09-17-ubuntu-26-generally-available-and-latest-migration/) (2026-09-17). Our run already used it. The image's default Java is 25, so keep the explicit `setup-java` 17 step. Pin `ubuntu-26.04` in the release job so a later move can't break a tag build.
- **Immutable releases:** generally available since [2025-10-28](https://github.blog/changelog/2025-10-28-immutable-releases-are-now-generally-available/). They lock the tag and assets and create a signed attestation, with no extra action. A user turns them on under Settings → Releases: [how-to](https://docs.github.com/en/code-security/how-tos/secure-your-supply-chain/establish-provenance-and-integrity/prevent-release-changes) (undated).
- `gh release create` with files attached already makes a draft, uploads, then publishes: [manual](https://cli.github.com/manual/gh_release_create) (undated). That suits immutability. A bad release can't be patched in place, and its tag name can't be reused: [concepts](https://docs.github.com/en/code-security/concepts/supply-chain-security/immutable-releases) (undated). The fix is `v1.0.1`.
- **`actions/attest`** ([v4.2.2](https://github.com/actions/attest/releases), 2026-08-04) would add build provenance. It is not on the allowlist, and immutable releases cover most of the need. Skip it.

Three ways to handle the keystore in CI:

| Option | Security | Effort |
|---|---|---|
| **Base64 GitHub secret, decoded to `$RUNNER_TEMP`, deleted with `if: always()`** (the plan) | Good, if only the tag workflow reads it | Low |
| Same, inside a protected GitHub environment with approval | Better: a pushed tag alone can't sign | Low, plus one user setting |
| Sign locally and upload by hand | The key never leaves the PC, but the build is not reproducible from CI | Medium, every release |

Keep the plan's option. Scope the secrets to the single step that needs them, not the whole job.

## 6. Firestore rules and the Firebase CLI

**Versions.** `firestore-tests` pins firebase-tools 14.27.0 (2025-12-04). The latest is [16.0.1](https://github.com/firebase/firebase-tools/releases) (2026-12-17).

| Topic | Finding |
|---|---|
| Java | CLI 16 [drops Java below 25 for emulators](https://github.com/firebase/firebase-tools/releases/tag/v16.0.0) (2026-12-16). CI's `rules` job uses 17, so a CLI bump must change it too. |
| Node | `@firebase/rules-unit-testing` 6.0.0 ([npm](https://www.npmjs.com/package/@firebase/rules-unit-testing), 2026-10-07) requires Node ≥ 24.12. CI uses 22 and prints `EBADENGINE` warnings, though the tests pass today. |
| Advisories | 14.27.0 pulls in `tar` 6.2.1, which has many open advisories, for example [GHSA-34x7-hfp2-rc4v](https://github.com/advisories/GHSA-34x7-hfp2-rc4v) (high, 2026-01-28) and [GHSA-23hp-3jrh-7fpw](https://github.com/advisories/GHSA-23hp-3jrh-7fpw) (critical, 2026-07-20). CLI 16 moves to `tar` 8.1.2. |
| Exposure | Test tooling only. Nothing from it ships in the APK, and it handles no untrusted archives in our use (inference). |
| `functions/` | The untouched template also has many advisories; `npm ci` reported 38 (5 critical) in the CI run. It exports nothing and is never deployed (D7). |

Moving to CLI 16.0.1 with Java 25 and Node 24 is worthwhile but does not block M4. It was not tested here.

**U-6 deploy:**
- `firebase deploy --only firestore:rules` deploys only the rules. It **overwrites** whatever is in the console: [Manage and deploy rules](https://firebase.google.com/docs/rules/manage-deploy) (undated). Copy the live rules first, as the rollback.
- Changes reach new queries within about 1 minute and active listeners within about 10: [Get started with rules](https://firebase.google.com/docs/firestore/security/get-started) (undated).
- Never run a bare `firebase deploy`. `firebase.json` also lists functions, indexes and storage.
- Accounts that made themselves admin **before** the deploy stay admin: `docs/progress/reviews/m3-security.md`, N1 (2026-12-17). Audit `users` for `role == 'admin'` straight after deploying.
- Deploy the rules **before** publishing the APK. Otherwise a public app points at a database where anyone can become admin (ARCHITECTURE.md F2).

**U-4 API key:** Firebase keys are created already limited to Firebase APIs and need not be secret, but the allowlist must not include the Generative Language API: [Firebase API keys](https://firebase.google.com/docs/projects/api-keys) (2026-12-18). Check that list as well as adding the SHA-1s.

## 7. M5 (README, media, LEARNING)
- No dependency or version blockers were found. `ffmpeg` and `gh` are installed; `actionlint` is not ([v1.7.12](https://github.com/rhysd/actionlint/releases), 2026-03-30).
- "Verify the APK" can add `gh release verify-asset <tag> <file>` if immutable releases are on: [Verify releases](https://docs.github.com/en/code-security/how-tos/secure-your-supply-chain/secure-your-dependencies/verify-release-integrity) (undated).
- The Limitations section should mention the 2027 verification change.
- Review note N2 says `debugPrint` still logs the FCM token in release builds. Capture media without a visible logcat.

## Facts, inferences, unknowns
- **Facts:** everything with a link, plus the local and API checks named above.
- **Inferences:** marked "(inference)" in the text.
- **Not verified:**
  - building with Flutter 3.47.9 or Gradle 9.9.4
  - firebase-tools 16 against the 18 rules tests
  - whether `com.example.*` can be registered
  - India's verification date
  - the live Firebase plan, rules and key settings

## Recommendations for the brief
1. **Adopt:** move Flutter to **3.47.9** in CI, the release workflow, the docs and the local SDK before any release build (GHSA-frr6-h895-5pxp). Do it as its own commit ahead of M4-01.
2. **Adopt:** fail the release unless the APK's signer SHA-256 equals an expected value stored as a non-secret repo variable. Call `$ANDROID_HOME/build-tools/36.0.0/apksigner`.
3. **Adopt:** compare the tag with the pubspec version after removing `v` and `+build` (`v1.0.0` matches `1.0.0+2`).
4. **Adopt:** in RELEASING.md, state that the key and store passwords must be identical (PKCS12), and that debug-signed installs must be removed first.
5. **Adopt:** in `release.yml`, use `runs-on: ubuntu-26.04`, keep Java 17, reuse the SHAs from `ci.yml`, and expose the `MRBS_*` secrets only to the steps that use them.
6. **Adopt:** user order for release: save the live rules → deploy with `--only firestore:rules` → audit admins → turn on secret scanning, push protection and immutable releases → push the tag.
7. **Consider:** Gradle 9.9.4 in a separate commit, kept only if `flutter build apk --release` passes. Exposure is low.
8. **Consider:** firebase-tools 16.0.1 with Java 25 and Node 24 in the `rules` job, as a follow-up after v1.0.0.
9. **Consider (user decision):** revisit D8 before the first release, because a unique application ID is hard to adopt later.
10. **Ignore for v1.0.0:** Flutter 3.50, AGP 9.5, the FlutterFire majors, Dependabot PRs #2-#7, `actions/attest`, post-quantum signing, Play and iOS work.

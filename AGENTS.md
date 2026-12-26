# AGENTS.md: meetingroombookingsys (instructions for coding agents, mainly Google Antigravity)

Category: **Flutter** · Path: `~/Projects/Flutter/meetingroombookingsys` · Created: 2026-12-16 (as a workspace; the app itself dates from 2025)

This project follows the global delegation-first workflow in `~/.claude/CLAUDE.md`. Claude owns planning, architecture and review. **Antigravity writes all code and tests.** This is a **polish pass on an existing app**: add tests, CI, a release and docs, and keep the existing README and code intact. The plan is binding. If you think it is wrong, stop and write the question into `docs/progress/TASKS.md` (Handoff → Blockers).

## 1. Read first, in this order
1. `docs/progress/TASKS.md`
2. `docs/plans/IMPLEMENTATION_PLAN.md`: your work queue
3. `docs/ARCHITECTURE.md`: test seams (§1), additions (§2–4), security review (§5), ownership (§6)
4. `docs/API_CONTRACTS.md`, `docs/REQUIREMENTS.md`, `docs/decisions/0001-*.md`
5. The code you are about to test (`lib/`) and the root `README.md` and `ARCHITECTURE.md` (read-only)

## 2. How to work
- **One milestone at a time (M0 → M5), task by task, in the plan's order.**
- **STOP at the end of the milestone you were briefed for. Do not start the next one, and do not push.**
- For every task:
  1. Write the tests named in the task.
  2. Run the task's acceptance commands. The base checks are:
     - `dart format --output=none --set-exit-if-changed .`
     - `flutter analyze --no-fatal-infos`
     - `flutter test`
     - `flutter build apk --release`
  3. Tick the checkbox in the plan, and update the board in `docs/progress/TASKS.md`.
  4. Make **one commit per task**: `type(scope): <TASK-ID> <summary>`. **Never push.** Never create remotes, tags or releases, and never run `firebase deploy`.
- Never delete, skip or weaken an existing test (including `test/widget_test.dart`). **Never lower a coverage threshold.** Report the numbers instead.
- Write **UNVERIFIED** for anything you couldn't run (no emulator, a killed Gradle daemon, CI not pushed, no demo account).
- Decisions D1–D8 belong to the user. Implement the documented default. **M3-02 stays BLOCKED until D2 is answered.**

## 3. Hard rules (never break these)
- **Keep existing code and docs intact.** Change production files only when a task names them, and only in the way it describes. Test seams are additive only.
- Read-only for M0 to M6 (in M7 and M8 a task may name them):
  - the root `ARCHITECTURE.md`, `FIXES_SUMMARY.md`, `RECENT_UPDATES.md`, `docs/dual_database.md`
  - `functions/**`, `meetingroombookingsys/**`, `ios/**`
  - `android/app/google-services.json`, `.firebaserc`, `firebase.json`
- `README.md` and `setup_api_keys.md` may only be **prepended to**.
- **No secrets.** No keystores, `key.properties`, passwords, service-account JSON or AI or Maps keys in the repo, tests, workflows or logs. Release signing uses only the `MRBS_*` GitHub secrets that the user sets. A throwaway test keystore may exist only in `$TMPDIR`.
- **Never pass `OPENAI_API_KEY`, `GEMINI_API_KEY` or a Maps key to a build.** Values passed with `--dart-define` end up inside the APK.
- **Never rewrite git history, change the remote, or touch the live Firebase project.** That rules out deploys, console changes and real-account test data. The Firestore rules tests use the emulator with project `demo-mrbs` only.
- Tests never use the network, real Firebase or real accounts. Fixtures use fictional people ("Asha Example").
- Free tier only: no paid APIs, no Play Store, no Blaze-only features.

## 4. Dependency allowlist (anything else needs an ADR and the user's approval)
- Existing runtime dependencies: unchanged. **Add no runtime dependencies.**
- Dart dev_dependencies you may add:
  - `fake_cloud_firestore ^4.4.0`
  - `firebase_auth_mocks ^0.15.2`
  - `mocktail ^1.0.5`
  - `integration_test` (sdk)
  - (`flutter_test` and `flutter_lints` are already present)
- `package:http/testing.dart` comes from the existing `http` dependency.
- npm, only in `firestore-tests/` and only if D2 = yes:
  - `firebase-tools` (exact pinned version)
  - `@firebase/rules-unit-testing`
  - one test runner (`vitest` or `mocha`)
- GitHub Actions, each pinned by full commit SHA:
  - `actions/checkout`
  - `actions/setup-java`
  - `actions/setup-node`
  - `subosito/flutter-action`
  - `actions/upload-artifact`
  - `reactivecircus/android-emulator-runner` (manual job only)
- Banned: state-management migrations (Riverpod, Bloc), any analytics or crash SDK, and `gitleaks-action` (it needs a licence for organisations; use `tool/secret_scan.sh`).

- **M7 and M8 (Allen, 2026-12-26):** `server/` may use `fastify`, `@fastify/rate-limit`, `@fastify/type-provider-typebox`, `typebox`, `ajv`, `ajv-formats`, `pg`, `jose`, and for development `typescript`, `vitest`, `@biomejs/biome`, `tsx`, `@types/node`, `@types/pg`, all pinned exactly. In the app, the Firebase packages and their mocks are removed and nothing is added.

## 5. Environment
- Flutter 3.47.9 / Dart 3.13.7 at `~/Apps/flutter-3.47.9/bin`. Android SDK at `~/Android/Sdk`. There's no AVD yet; creating one with `avdmanager` is allowed.
- The local Java is Android Studio's JBR 25. It doesn't support the project's Gradle 8.12, so the release build fails until M0-01 (D6).
- The host has about 7 GB of RAM. If Gradle's daemon is killed, use `org.gradle.jvmargs=-Xmx2G` and `--no-daemon`. If it still fails, mark the build UNVERIFIED and leave CI as the authority.
- `firebase-tools` is not installed globally. Use `npx` inside `firestore-tests/`.

## Commands
- Setup: `flutter pub get`
- Test: `flutter test`
- Run: `flutter run` (needs a device and the Firebase project; AI and Maps keys are optional and must never be committed)

## Module ownership
See `docs/ARCHITECTURE.md` §6. Two writers never own the same path. Each task's "Files (owned)" list is binding.

| Path | Owner role |
|---|---|
| `docs/progress/`, `docs/REQUIREMENTS.md`, `docs/PROJECT_BRIEF.md`, `AGENTS.md`, `CLAUDE.md`, `t3.json` | coordinator |
| `docs/ARCHITECTURE.md`, `docs/API_CONTRACTS.md`, `docs/decisions/`, `docs/plans/` | architect |
| `docs/progress/reviews/` | qa-reviewer |
| `test/**`, `integration_test/**`, `tool/**`, `.github/**`, `firestore-tests/**`, `LICENSE`, `SECURITY.md`, `CHANGELOG.md`, `docs/LEARNING.md`, `docs/RELEASING.md`, `docs/media/**` | implementation (Antigravity) |
| `lib/**`, `android/**`, `pubspec.yaml`, `firestore.rules`, `README.md` and `setup_api_keys.md` (prepend only) | implementation, only in the tasks that name them |

## 6. When you finish a milestone
1. Update the Handoff in `docs/progress/TASKS.md`: last verified state (commands and results), next action, and blockers.
2. Ask for the review named in the exit gate.
3. **Stop.**
